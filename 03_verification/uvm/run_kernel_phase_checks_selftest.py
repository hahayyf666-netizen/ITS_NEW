#!/usr/bin/env python3
"""Run five isolated ModelSim tests of the kernel-phase observer."""

import argparse
import hashlib
import json
import re
import shutil
import uuid
from contextlib import contextmanager
from pathlib import Path

import run_its_uvm as tools

HERE = Path(__file__).resolve().parent
SOURCES = (HERE / "its_kernel_phase_checks.sv",
           HERE / "its_kernel_phase_checks_selftest_tb.sv")
TOP = SOURCES[1].stem
CASES = {
    "legal": (None, None, None),
    "idle_run": ("phase=V_START running=0", "FSM_B2 idle_without_run", "a_idle_without_run"),
    "lfnst_overlap": ("phase=V_START running=1 lfnst_running=1",
                      "FSM_B2 lfnst_exclusive", "a_lfnst_exclusive"),
    "skip_feed": ("from=V_START to=V_DRAIN", "FSM_B2 illegal phase change 1 -> 3", None),
    "early_token": ("phase=FEED vector_done=1 prior_last_commit=0",
                    "FSM_B2 duplicate or premature completion token", None),
}

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def read(path):
    return path.read_text(encoding="utf-8", errors="replace")

def judge(case, rc, raw):
    injection, fatal, label = CASES[case]
    lines = [line.removeprefix("# ").strip() for line in raw.splitlines()]
    diagnostics = [line for line in lines
                   if re.match(r"\*\* (?:Error|Fatal|Assertion):", line)]
    summaries = [int(n) for n in re.findall(r"(?m)^(?:# )?Errors: (\d+), Warnings: \d+\s*$", raw)]
    begin = f"CHECKER_SELFTEST_BEGIN {case}"
    end = f"CHECKER_SELFTEST_COMPLETE {case}"
    expected = [] if fatal is None else [f"** Fatal: {fatal}"]
    unexpected_tool_diagnostic = any(
        re.search(r"licen[cs]e checkout failed|unable to checkout|unable to check out|error loading design",
                  line, re.I) for line in lines
    )
    criteria = {
        "simulator_returncode_zero": rc == 0,
        "case_started_once": lines.count(begin) == 1,
        "isolated_top_loaded": any(line.startswith(f"Loading work.{TOP}") for line in lines),
        "no_unrelated_diagnostic": diagnostics == expected and not unexpected_tool_diagnostic,
        "summary_matches_expected_diagnostics": summaries == [len(expected)],
        "only_legal_completed": lines.count(end) == (fatal is None),
        "injection_precedes_diagnostic": (
            not any(line.startswith("CHECKER_INJECT ") for line in lines)
            if injection is None else
            lines.count(f"CHECKER_INJECT {injection}") == 1
            and len(diagnostics) == 1 and diagnostics[0] in lines
            and lines.index(begin) < lines.index(f"CHECKER_INJECT {injection}")
            < lines.index(diagnostics[0])
            if begin in lines else False
        ),
        "legal_completed_a_tu": (fatal is not None or
                                 "FSM_B2_TU shape=0 lfnst=0 done=1" in lines),
        "assertion_scope_matches": label is None or any(
            re.search(rf"Scope: {TOP}\.checks\.{label}\b", line) for line in lines
        ),
    }
    return {"case": case, "pass": all(criteria.values()), "returncode": rc,
            "expected_fatal": fatal, "expected_assertion_scope": label,
            "observed_diagnostics": diagnostics, "criteria": criteria}

@contextmanager
def work_directory(parent):
    work = parent / f".checker_work_{uuid.uuid4().hex}"
    work.mkdir()
    try:
        yield work
    finally:
        if work.resolve().parent != parent:
            raise RuntimeError("temporary simulation directory escaped its parent")
        shutil.rmtree(work)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", type=Path,
                    default=HERE / "evidence" / "batch2_checker_selftest")
    out = ap.parse_args().out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    stage = []
    rows = []
    with work_directory(out) as cwd:
        for name, cmd in (
            ("version", [tools.VSIM, "-version"]),
            ("vlib", [tools.VLIB, "work"]),
            ("compile", [tools.VLOG, "-sv", *SOURCES]),
        ):
            log = out / f"checker_{name}.log"
            rc, _ = tools.run(cmd, log, cwd, 120)
            raw = read(log)
            passed = rc == 0 and not re.search(r"(?m)^(?:# )?\*\* (?:Error|Fatal):", raw)
            stage.append({"stage": name, "returncode": rc, "pass": passed,
                          "log": log.name, "sha256": sha(log)})
            if not passed:
                break
        if len(stage) == 3 and all(row["pass"] for row in stage):
            for case in CASES:
                log = out / f"checker_{case}.log"
                cmd = [tools.VSIM, "-batch", "-t", "1ps", f"+CASE={case}",
                       "-do", "run -all; quit -f", f"work.{TOP}"]
                rc, _ = tools.run(cmd, log, cwd, 120)
                rows.append({**judge(case, rc, read(log)), "log": log.name,
                             "sha256": sha(log)})
    passed = sum(row["pass"] for row in rows)
    version = [line.strip() for line in read(out / "checker_version.log").splitlines()
               if re.search(r"ModelSim.*vsim", line, re.I)]
    report = {
        "schema": "its.kernel_phase_checker_selftest.v1",
        "tools": version,
        "sources_sha256": {p.name: sha(p) for p in (*SOURCES, Path(__file__),
                                                     HERE / "run_its_uvm.py")},
        "coverage_database_generated": False,
        "stages": stage, "passed": passed, "planned": len(CASES), "cases": rows,
    }
    (out / "CHECKER_SELFTEST.json").write_text(json.dumps(report, indent=2) + "\n",
                                             encoding="utf-8")
    for row in rows:
        print(f"{row['case']}: {'PASS' if row['pass'] else 'FAIL'}")
        if not row["pass"]:
            print("  failed:", ", ".join(k for k,v in row["criteria"].items() if not v))
    print(f"Checker selftest {passed}/{len(CASES)}")
    return 0 if passed == len(CASES) and version else 1

if __name__ == "__main__":
    raise SystemExit(main())
