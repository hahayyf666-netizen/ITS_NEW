#!/usr/bin/env python3
"""Run or check the Batch 2 FSM audit in a separate output directory."""

import argparse
import hashlib
import json
import re
from collections import Counter
from pathlib import Path

import run_regress as rr

ASSERTIONS = (
    "idle_without_run", "run_without_idle", "lfnst_exclusive", "busy_exclusive",
    "admit_lfnst", "admit_main", "lfnst_handoff", "start_accepted",
    "start_arms_feed", "no_start_done", "enter_feed", "commit_last",
    "done_after_commit", "one_group_start", "enter_drain",
)
ARCS = {(0, 1), (1, 2), (2, 3), (3, 1), (3, 4), (4, 5),
        (5, 6), (6, 7), (7, 5), (7, 8), (8, 0)}
FSM_GAPS = {
    1: (1, 3), 4: (2, 1), 5: (2, 0), 8: (3, 0), 10: (4, 1),
    11: (4, 0), 13: (5, 7), 14: (5, 1), 17: (6, 1), 18: (6, 0),
    21: (7, 1), 22: (7, 0), 24: (8, 1),
}
FORMAT = {
    "SAMPLES": ("active", "reset"),
    "HIT": ("index", "count"),
    "AXIS": ("axis", "same_edge", "later_last", "feed", "drain"),
    "TU": ("shape", "lfnst", "done"),
    "RESET": ("from_phase", "count"),
    "ARC": ("from_phase", "to_phase", "count"),
}

def require(condition, message):
    if not condition:
        raise ValueError(message)

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def read_samples(log):
    records = {kind: [] for kind in FORMAT}
    for line in log.splitlines():
        match = re.fullmatch(r"(?:# )?FSM_B2_([A-Z]+) (.*)", line)
        if match:
            kind, fields = match.groups()
            keys = FORMAT[kind]
            pattern = " ".join(rf"{key}=([0-9]+)" for key in keys)
            row = re.fullmatch(pattern, fields)
            require(row is not None, f"malformed {kind}: {line}")
            records[kind].append(tuple(map(int, row.groups())))
    require(len(records["SAMPLES"]) == 1 and records["SAMPLES"][0][0] > 0,
            "missing or empty active sample summary")
    for kind, width, expected in (
        ("HIT", 1, {(i,) for i in range(len(ASSERTIONS))}),
        ("AXIS", 1, {(0,), (1,)}),
        ("TU", 2, {(i,j) for i in range(3) for j in range(2)}),
        ("RESET", 1, {(i,) for i in range(9)}),
        ("ARC", 2, {row[:2] for row in records["ARC"]}),
    ):
        rows = records[kind]
        require(len(rows) == len(expected) and {row[:width] for row in rows} == expected,
                f"missing or duplicate {kind} key")
    require(all(row[:2] in ARCS and row[2] > 0 for row in records["ARC"]),
            "unexpected recorded operational arc")
    return records

def observed_gaps(report):
    standalone = report.split("FSM_ID: kernel_phase_q", 1)[1]
    uncovered = standalone.split("Uncovered Transitions", 1)[1].split("Summary", 1)[0]
    states = ("K_IDLE", "K_V_START", "K_V_FEED", "K_V_DRAIN", "K_V_WAIT_COMMIT",
              "K_H_START", "K_H_FEED", "K_H_DRAIN", "K_H_WAIT_COMMIT")
    rows = re.findall(r"(?m)^\s*(\d+)\s+(\d+)\s+(K_\w+)\s*->\s*(K_\w+)\s*$", uncovered)
    require(len(rows) == len(FSM_GAPS), "unexpected number of current FSM gaps")
    found = {int(ident): (states.index(src), states.index(dst))
             for _, ident, src, dst in rows}
    require(found == FSM_GAPS, "current FSM gaps differ from the candidate list")
    return {ident: {"line": int(line), "from": src, "to": dst}
            for line, ident, src, dst in rows}

def report_from_ucdb(out, db, name, *options):
    report = out / f"{name}.txt"
    rc, _ = rr.env_mod.run(
        [rr.env_mod.MS / "vcover.exe", "report", "-details", *options,
         "-output", report, out / db],
        out / "logs" / f"{name}.log", out, 300,
    )
    require(rc == 0, f"could not report {db}")
    return report


def verify_assertions(out):
    report = report_from_ucdb(out, "ucdb/sweep.ucdb", "assertion_sweep_report",
                              "-du=its_kernel_phase_checks")
    text = report.read_text(encoding="utf-8", errors="replace").split("ASSERTION RESULTS:", 1)[0]
    rows = re.findall(
        r"(?m)^work\.its_kernel_phase_checks::a_(\w+)\s*\n"
        r"[^\n]+\n[ \t]*(\d+)[ \t]+(\d+)[ \t]*$", text)
    require(len(rows) == len(ASSERTIONS) and {name for name,_,_ in rows} == set(ASSERTIONS),
            "tool report has missing or duplicate assertion labels")
    require(all(int(failed) == 0 and int(passed) > 0 for _,failed,passed in rows),
            "an assertion has no recorded pass or reported a failure in sweep")
    return digest(report)


def check(out):
    reg = json.loads((out / "REGRESSION.json").read_text(encoding="utf-8"))
    man = json.loads((out / "RUN_MANIFEST.json").read_text(encoding="utf-8"))
    current = rr.fingerprint()
    require(man["fingerprint"] == current, "regression inputs differ from current tree")
    require(not reg["artifact_drift"], "regression reported artifact drift")
    _, plan = rr.load_cases()
    expected = [case["name"] for case in plan]
    require([row["name"] for row in reg["cases"]] == expected == man["planned_cases"],
            "regression case identities differ from cases.json")
    require(man["runs_completed"] == len(expected) == 30, "incomplete V2 regression")
    require(not man["missing_inputs"], "regression had missing inputs")
    aggregate = Counter()
    per_case = {}
    for row in reg["cases"]:
        name = row["name"]
        require(row["status"] == "PASS" and row["fingerprint"] == current["digest"],
                f"{name}: regression did not pass with current inputs")
        log_info, = [entry for entry in row["evidence"] if entry["role"] == "log"]
        log = out / "logs" / f"regress_{name}.log"
        require(digest(log) == log_info["sha256"], f"{name}: log hash mismatch")
        artifact = out / "results" / f"{name}.result"
        require(digest(artifact) == row["artifact"]["sha256"], f"{name}: result hash mismatch")
        samples = read_samples(log.read_text(encoding="utf-8", errors="replace"))
        require(sum(n for _,_,n in samples["TU"]) == int(row["fields"]["tus"]),
                f"{name}: pin-level completions differ from scoreboard")
        for a,b,n in samples["ARC"]:
            aggregate[a,b] += n
        per_case[name] = samples

    require(set(aggregate) == ARCS, "the regression missed a legal operational arc")
    sweep = per_case["sweep"]
    require(all(count > 0 for _, count in sweep["HIT"]),
            "a sweep assertion antecedent was never exercised")
    require(all(count > 0 for row in sweep["AXIS"] for count in row[1:]),
            "sweep missed a V/H token timing scenario")
    require(all(count > 0 for shape, _, count in sweep["TU"] if shape < 2),
            "sweep missed a min/max TU x LFNST combination")
    require(all(count > 0 for _, count in sweep["SAMPLES"]), "sweep sample summary has a zero")
    require(not any(count for phase,count in sweep["RESET"] if phase != 0),
            "sweep had an in-flight reset")
    require(any(phase != 0 and count for s in per_case.values()
                for phase,count in s["RESET"]), "no in-flight kernel reset was exercised")

    frozen = Path(__file__).with_name("COVERAGE_V2_FREEZE.json")
    code = json.loads((out / "COVERAGE_CODE.json").read_text(encoding="utf-8"))
    require(code["ucdbs"] == len(expected) and code["metrics"]["FSM Transitions"] == "50.00%",
            "unexpected wrapper FSM coverage")
    require({e["file"] for e in code["ucdb_sha256"]} == {f"{name}.ucdb" for name in expected},
            "incomplete UCDB identity list")
    require(all(digest(out / "ucdb" / e["file"]) == e["sha256"] for e in code["ucdb_sha256"]),
            "input UCDB hash mismatch")
    require(digest(out / "uvm_merged.ucdb") == code["merged"]["sha256"], "merged UCDB hash mismatch")
    report = report_from_ucdb(out, "uvm_merged.ucdb", "fsm_wrapper_report",
                              "-du=unified_its_wrapper", "-zeros")
    gaps = observed_gaps(report.read_text(encoding="utf-8", errors="replace"))
    assertion_report_sha = verify_assertions(out)
    coverage = reg["merged_coverage"]["_overall"]
    baseline = json.loads(frozen.read_text(encoding="utf-8"))
    require(coverage == baseline["raw"], "V2 raw coverage totals changed")
    bins = Counter()
    for row in reg["cases"]:
        for group, counts in row["coverage"].items():
            for key, count in counts.items():
                bins[group, key] += count
    frozen_bins = {(row["group"], row["bin"]): row["count"] for row in baseline["bins"]}
    require(dict(bins) == frozen_bins, "one or more V2 bin counts changed")
    result = {
        "input_sha256": current["digest"],
        "v2_freeze_sha256": digest(frozen),
        "regression_pass": len(expected),
        "functional_coverage": coverage,
        "all_v2_bin_counts_preserved": len(frozen_bins),
        "evidence_checker_sha256": digest(Path(__file__)),
        "wrapper_code_coverage": code["metrics"],
        "wrapper_fsm_gaps": gaps,
        "operational_arcs": {f"{a}->{b}": count for (a,b),count in sorted(aggregate.items())},
        "assertion_antecedents_sweep": {ASSERTIONS[i]: count for i,count in sweep["HIT"]},
        "assertion_antecedents_total": {
            name: sum(s["HIT"][i][1] for s in per_case.values())
            for i,name in enumerate(ASSERTIONS)
        },
        "regression_sha256": digest(out / "REGRESSION.json"),
        "manifest_sha256": digest(out / "RUN_MANIFEST.json"),
        "vcover_details_sha256": digest(report),
        "assertion_sweep_report_sha256": assertion_report_sha,
        "per_case": per_case,
    }
    (out / "BATCH2_FSM_EVIDENCE.json").write_text(json.dumps(result, indent=2)+"\n", encoding="utf-8")
    print("BATCH2 FSM PASS (30 regression cases; all 15 assertion antecedents exercised in sweep)")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--run", action="store_true", help="generate a new regression before checking")
    args = parser.parse_args()
    out = args.out.resolve()
    historical = rr.env_mod.OUT.resolve()
    require(out != historical and not out.is_relative_to(historical),
            "choose a separate directory outside the original V2 run directory")
    if args.run:
        out.mkdir(parents=True, exist_ok=True)
        require(not any(out.iterdir()), "run directory must be empty")
        rr.env_mod.OUT = rr.OUT = out
        rr.RESULT_DIR, rr.UCDB_DIR = out / "results", out / "ucdb"
        rr.stage_prep()
        require(rr.stage_b2_selftest() == 0, "infrastructure self-test failed")
        require(rr.stage_run(set()) == 0, "regression failed")
        require(rr.stage_coverage_merge() is not None, "code coverage merge failed")
    check(out)

if __name__ == "__main__":
    main()
