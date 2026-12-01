#!/usr/bin/env python3
"""Export Batch 2 assertion evidence from a verified, separate replay directory."""

import argparse
import hashlib
import json
import re
import shutil
from pathlib import Path

import batch2_fsm_evidence as audit

HERE = Path(__file__).resolve().parent
OBSERVER = "its_kernel_phase_checks"
WRAPPER = "unified_its_wrapper"
SCENARIOS = (
    "Idle, scrub and output intervals outside the kernel run",
    "Both V/H kernel passes",
    "LFNST paths before the V pass",
    "LFNST engine busy with P4 engine idle",
    "LFNST-on descriptor admitted to compute",
    "LFNST-off descriptor admitted to compute",
    "LFNST done hands ownership to V_START",
    "Accepted start on V and H",
    "Start arms start_sent for both axes",
    "V_START and H_START, including same-edge final accept",
    "V/H start_sent followed by FEED",
    "Last group accepted on V/H",
    "Last ingress commit before V/H completion token",
    "Start and last group accepted on the same edge",
    "V_FEED and H_FEED consume the completion token",
)

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def read(path):
    return path.read_text(encoding="utf-8", errors="replace")

def report(out, ucdb, unit, name):
    path = out / f"{name}.txt"
    tool = audit.rr.env_mod
    cmd = [tool.MS / "vcover.exe", "report", "-assert", "-details",
           f"-du={unit}", "-output", path.name, ucdb]
    rc, _ = tool.run(cmd, out / f"{name}.log", out, 120)
    audit.require(rc == 0 and path.is_file(), f"cannot report {unit} / {ucdb}")
    text = read(path).split("ASSERTION RESULTS:", 1)[0]
    summary = re.search(r"(?m)^\s*Assertions\s+(\d+)\s+(\d+)\s+(\d+)\s+(\S+%)", text)
    audit.require(summary is not None and f"Design Unit: work.{unit}" in text,
                  f"assertion summary missing for {unit}")
    rows = re.findall(
        rf"(?m)^work\.{unit}::([^\n]+)\n[^\n]+\n[ \t]*(\d+)[ \t]+(\d+)[ \t]*$",
        text,
    )
    stats = {"design_unit": f"work.{unit}", "bins": int(summary[1]),
             "hit": int(summary[2]), "miss": int(summary[3]), "coverage": summary[4],
             "ucdb": ucdb, "ucdb_sha256": sha(out / ucdb),
             "raw_report": path.name, "raw_report_sha256": sha(path)}
    return stats, {name.strip(): (int(fails), int(passes)) for name,fails,passes in rows}

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("replay", type=Path)
    ap.add_argument("--out", type=Path, default=HERE / "evidence" / "batch2_checker_selftest")
    opts = ap.parse_args()
    source, out = opts.replay.resolve(), opts.out.resolve()
    frozen = audit.rr.env_mod.OUT.resolve()
    audit.require(source != frozen and not source.is_relative_to(frozen),
                  "use a separate Batch 2 replay directory")
    audit.require(out != source and out != frozen and not out.is_relative_to(frozen),
                  "export outside the replay root and original V2 run directory")
    audit.check(source)
    out.mkdir(parents=True, exist_ok=True)
    extracts = {
        "batch2_sweep.ucdb": "ucdb/sweep.ucdb",
        "batch2_uvm_merged.ucdb": "uvm_merged.ucdb",
        "regress_sweep.log": "logs/regress_sweep.log",
        "BATCH2_FSM_EVIDENCE.json": "BATCH2_FSM_EVIDENCE.json",
    }
    for target, relative in extracts.items():
        shutil.copyfile(source / relative, out / target)
        audit.require(sha(source / relative) == sha(out / target), f"copy drift: {target}")

    sweep, single = report(out, "batch2_sweep.ucdb", OBSERVER, "sva_sweep")
    merged, all_cases = report(out, "batch2_uvm_merged.ucdb", OBSERVER, "sva_merged")
    wrapper, _ = report(out, "batch2_uvm_merged.ucdb", WRAPPER, "wrapper_assertions")
    logged = read(out / "regress_sweep.log")
    samples = audit.read_samples(logged)
    hits = dict(samples["HIT"])
    names = [f"a_{name}" for name in audit.ASSERTIONS]
    audit.require(set(names) == set(single) == set(all_cases), "assertion label set mismatch")
    evidence = json.loads(read(out / "BATCH2_FSM_EVIDENCE.json"))
    audit.require(hits == dict(enumerate(evidence["assertion_antecedents_sweep"].values())),
                  "sweep events differ from verified replay")
    rows = []
    for index, (name, scenario) in enumerate(zip(names, SCENARIOS, strict=True)):
        fail, passed = single[name]
        merged_fail, merged_pass = all_cases[name]
        audit.require(hits[index] > 0 and passed > 0 and merged_pass > 0
                      and fail == merged_fail == 0, f"unverified assertion: {name}")
        rows.append({"assertion": name, "antecedent_hits_in_sweep": hits[index],
                     "sweep_ucdb_pass_count": passed, "sweep_ucdb_failure_count": fail,
                     "merged_ucdb_pass_count": merged_pass, "merged_ucdb_failure_count": merged_fail,
                     "attempt_count": None, "cycle_success_count": None,
                     "vacuity": "Antecedent positively observed in sweep; do not infer attempts from UCDB pass counts.",
                     "scenario": scenario, "evidence": [sweep["ucdb"], merged["ucdb"], "regress_sweep.log"]})
    result = {
        "input_fingerprint": evidence["input_sha256"],
        "sources_sha256": {p.name: sha(p) for p in (Path(__file__), HERE / f"{OBSERVER}.sv")},
        "simulator": "ModelSim SE-64 2020.4",
        "counting": "Pass/Failure Count are vcover UCDB fields. Sweep antecedents are separate posedge counters. No tool attempt or per-edge success totals exported.",
        "observer_sweep": sweep, "observer_merged": merged, "wrapper_merged": wrapper,
        "sweep_log_sha256": sha(out / "regress_sweep.log"), "rows": rows,
    }
    (out / "BATCH2_ASSERTION_COVERAGE.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")

    lines = [
        "# Batch 2 assertion coverage", "",
        f"- Wrapper, merged 30-case UCDB: **{wrapper['hit']}/{wrapper['bins']} ({wrapper['coverage']})**. See [raw wrapper report](wrapper_assertions.txt).",
        f"- Observer, merged 30-case UCDB: **{merged['hit']}/{merged['bins']} ({merged['coverage']})**. See [raw observer report](sva_merged.txt).",
        f"- Observer, sweep UCDB: **{sweep['hit']}/{sweep['bins']} ({sweep['coverage']})**. See [raw sweep report](sva_sweep.txt).", "",
        "UCDB pass/fail columns below are the actual ModelSim vcover 2020.4 fields. They are not counts of successes or attempts per clock edge. The tool report used here has no assertion attempt or per-edge success field. Antecedents are the independent posedge counters from the same [sweep log](regress_sweep.log). Each has positive activity during sweep, so the evidence for any row does not rest on vacuous evaluation. Sweep has startup reset and no in-flight reset.", "",
        "| Assertion | Sweep antecedent hits | Sweep UCDB pass / fail | Merged UCDB pass / fail | Scene |",
        "| --- | ---: | ---: | ---: | --- |",
    ]
    for row in rows:
        lines.append(f"| `{row['assertion']}` | {row['antecedent_hits_in_sweep']:,} | "
                     f"{row['sweep_ucdb_pass_count']}/{row['sweep_ucdb_failure_count']} | "
                     f"{row['merged_ucdb_pass_count']}/{row['merged_ucdb_failure_count']} | {row['scenario']} |")
    lines += ["", "The matrix is backed by the [sweep UCDB](batch2_sweep.ucdb) and [30-case UCDB](batch2_uvm_merged.ucdb). The isolated self-test produced no UCDB.", ""]
    (out / "BATCH2_ASSERTION_COVERAGE.md").write_text("\n".join(lines), encoding="utf-8")
    print(f"Exported {len(rows)} assertion rows and separate wrapper report to {out}")

if __name__ == "__main__":
    main()
