
"""Freeze the V2 regression and link its independent RTL qualification."""
from __future__ import annotations

import argparse
from collections import Counter
import copy
import json
from pathlib import Path
import re
import subprocess

import coverage_v2
import run_regress as rr


OUT = rr.OUT
FREEZE = rr.HERE / "COVERAGE_V2_FREEZE.json"
BASELINE = "2325d595ab016cb48c2efa0f51839c02624922c9"
PROJECTIONS = {"shape", "xform", "lfnst_enable", "lfnst_idx", "lfnst_tr_set_idx",
               "backpressure"}
BIN_NAMES = {
    "descriptor_fifo": ["empty", "partial", "full", "push_and_bind"],
    "tu_lifecycle": ["free_to_scrub", "scrub_to_fill", "scrub_to_ready",
                     "fill_to_ready", "ready_to_compute", "last_output_releases_slot",
                     "commit_barrier_then_bind"],
    "dual_slot": ["both_occupied", "compute_and_fill", "output_and_fill", "output_and_scrub"],
    "reset_stage": ["fill", "scrub", "lfnst", "kernel_v", "kernel_h", "after_last_v_commit",
                    "output", "stalled_output", "dual_slot"],
    "end_arrival": ["scrub", "scrub_last", "fill_empty", "last_input_same_edge",
                    "after_last_input", "queue_head_bind", "queue_head_store", "queue_second_store"],
    "end_full_bind": ["old_head", "old_second"],
    "sparse_input": ["zero_tu", "explicit_zero_value", "dc_only", "sparse", "dense",
                     "support_boundary", "coefficient_gap"],
    "intermediate_clip": ["v_over", "v_under", "h_over", "h_under", "lfnst_over", "lfnst_under"],
    "lfnst_path": ["16x16terms", "16x8terms", "48x16terms", "48x8terms"],
    "output_position_depth": [f"{pos}_{depth}" for pos in ("first", "middle", "last")
                              for depth in ("depth0", "depth1", "depth2", "depth3plus")],
}
GAP_CONTEXT = {
    ("descriptor_fifo", "3"): "Same-edge push/bind has independent S01 and S02 evidence",
    ("reset_stage", "0"): "Fill reset has independent fixture R2 evidence",
    ("reset_stage", "1"): "Scrub reset has independent fixture R1 and C11a evidence",
    ("reset_stage", "2"): "LFNST-phase reset has independent fixture R3 evidence",
    ("reset_stage", "3"): "V-phase reset has independent full-spatial evidence",
    ("reset_stage", "4"): "Requires reset on an active H token",
    ("reset_stage", "5"): "Reset after final V write commit has independent full-spatial evidence",
    ("reset_stage", "6"): "Requires reset with an output pending",
    ("reset_stage", "7"): "Stalled-output reset has independent R4 and full-spatial evidence",
    ("reset_stage", "8"): "Requires reset while both physical slots are occupied",
    ("end_arrival", "7"): "Queue-second owner exercised by independent C13 and S02",
    ("end_full_bind", "0"): "Full-queue push/bind with an end for old head covered by independent S01",
    ("end_full_bind", "1"): "Full-queue push/bind with an end for old second covered by independent S02",
    ("dual_slot", "1"): "Requires a compute owner and distinct active fill slot on one edge",
    ("dual_slot", "2"): "Requires an output owner and distinct active fill slot on one edge",
    ("dual_slot", "3"): "Requires an output owner and distinct active scrub slot on one edge",
}
WITNESS = re.compile(r"\[ITS_COVERAGE_WITNESS\] group=(\S+) bin=(\d+)(.*)$", re.M)
ACCEPT = re.compile(r"\[ITS_DESC_ACCEPT\] epoch=(\d+) seq=(\d+) desc=([0-9a-fA-F]+)")
RETIRE = re.compile(r"\[ITS_DESC_RETIRED\] epoch=(\d+) seq=(\d+) desc=([0-9a-fA-F]+)")


def check(condition, message):
    if not condition:
        raise ValueError(message)


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def recorded_file(path):
    check(path.is_file(), f"missing {path}")
    return {"file": path.relative_to(OUT).as_posix(), "sha256": rr.sha256_file(path),
            "bytes": path.stat().st_size}


def identity(man, reg, planned, fp):
    check(man.get("record") == "end" and man.get("end"), "manifest is unfinished")
    check(man["planned_cases"] == planned, "plan differs from cases.json")
    check(man["cases"] == reg["cases"] and man["runs_completed"] == len(planned),
          "regression and manifest rows differ")
    rows = man["cases"]
    check(Counter(x["name"] for x in rows) == Counter(planned), "duplicate or missing case")
    check(all(row["status"] == "PASS" for row in rows), "regression contains a failed case")
    check(len({row["run_id"] for row in rows}) == len(planned), "duplicate run IDs")
    check(man["fingerprint"] == fp and all(row["fingerprint"] == fp["digest"] for row in rows),
          "current sources differ from the recorded inputs")
    check(not man["missing_inputs"] and not reg["artifact_drift"], "incomplete input or artifact drift")
    return rows


def build(independent_dir, fixture_dir):
    manifest_path = OUT / "RUN_MANIFEST.json"
    reg_path = OUT / "REGRESSION.json"
    code_path = OUT / "COVERAGE_CODE.json"
    gaps_path = OUT / "UVM_GAPS.json"
    man, reg, code, gaps = map(read, (manifest_path, reg_path, code_path, gaps_path))
    _, cases = rr.load_cases()
    cases_by_name = {c["name"]: c for c in cases}
    planned = list(cases_by_name)
    fingerprint = rr.fingerprint()
    rows = identity(man, reg, planned, fingerprint)
    config = coverage_v2.manifest()
    check(read(OUT / "COVERAGE_CONFIGS.json") == config, "coverage configuration file differs from matrices")
    files, _, problems = rr.merge_inputs(rows, man)
    check(not problems, problems)
    check(code["ucdbs"] == len(planned), "merge used a different number of cases")
    ucdb_files = [recorded_file(p) for p in files]
    check({x["file"]: x["sha256"] for x in ucdb_files} ==
          {f"ucdb/{x['file']}": x["sha256"] for x in code["ucdb_sha256"]},
          "input UCDB hashes disagree with merge record")
    merged_ucdb = recorded_file(OUT / "uvm_merged.ucdb")
    check(code["merged"]["sha256"] == gaps["merged_ucdb"]["sha256"] == merged_ucdb["sha256"],
          "merged UCDB hash mismatch")

    merged = rr.merge_coverage([row["coverage"] for row in rows], require_complete=True)
    check(merged == reg["merged_coverage"] and merged["_evidence"]["ok"],
          "functional merge disagrees with counted result")
    artifacts = []
    witnesses = {}
    config_keys = {group: {int(entry["descriptor"], 16): str(entry["id"]) for entry in entries}
                   for group, entries in config.items()}
    positive_hits = set()
    negative_hits = set()
    for row in rows:
        case = row["name"]
        check(row["artifact"] is not None, f"{case}: missing result binding")
        result_path = Path(row["artifact"]["path"])
        check(result_path == OUT / "results" / f"{case}.result", f"{case}: unexpected result path")
        result = recorded_file(result_path)
        check(result["sha256"] == row["artifact"]["sha256"], f"{case}: bad result hash")
        fields, error = rr.parse_result(result_path)
        check(error is None and fields["run_id"] == row["run_id"], f"{case}: wrong result identity")
        counters, problems = rr.coverage_bins(fields)
        check(not problems and counters == row["coverage"], f"{case}: coverage counters differ")
        check(all(set(counters.get(group, {})) == ids for group, ids in rr.CG_BIN_IDS.items()),
              f"{case}: incomplete per-case bin list")
        evidence = {}
        for e in row["evidence"]:
            file = recorded_file(Path(e["path"]))
            check(file["sha256"] == e["sha256"], f"{case}: {e['role']} hash differs")
            check(e["role"] not in evidence, f"{case}: duplicate evidence role")
            evidence[e["role"]] = file
        log = (OUT / evidence["log"]["file"]).read_text(encoding="utf-8", errors="replace")
        accepts = ACCEPT.findall(log)
        retired = RETIRE.findall(log)
        check(len(accepts) == int(fields["accepted_tus"]), f"{case}: missing descriptor acceptance records")
        check([int(item[1]) for item in accepts] == list(range(1, len(accepts) + 1)),
              f"{case}: discontinuous descriptor IDs")
        check(set(retired) <= set(accepts) and len(set(retired)) == len(retired),
              f"{case}: unmatched or duplicate retired descriptor")
        check(retired == sorted(retired, key=lambda item: int(item[1])),
              f"{case}: retired descriptors are out of order")
        counts_from_log = Counter()
        for epoch, sequence, payload in accepts:
            key = int(payload, 16)
            group = "lfnst_config" if key >> 20 else "transform_config"
            if group == "transform_config":
                key &= ~(3 << 18)
            binn = config_keys[group][key]
            counts_from_log[group, binn] += 1
            witnesses.setdefault((group, binn), {"case": case, "epoch": int(epoch),
                                               "seq": int(sequence), "descriptor": payload})
        for group in config:
            check(all(value == counts_from_log[group, binn] for binn, value in counters[group].items()),
                  f"{case}: configuration count disagrees with accepted descriptors")
        for group, binn, details in WITNESS.findall(log):
            check(counters.get(group, {}).get(binn, 0) > 0, f"{case}: witness for an unhit bin")
            witnesses.setdefault((group, binn), {"case": case, "event": details.strip()})
        classified = negative_hits if "uvm_error_ids" in cases_by_name[case]["expect"] else positive_hits
        classified.update((group, binn) for group, values in counters.items()
                          for binn, count in values.items() if count > 0)
        artifacts.append({"case": case, "run_id": row["run_id"], "command": row["command"],
                          "result": result, "evidence": evidence})

    all_counts = Counter()
    for row in rows:
        for group, bins in row["coverage"].items():
            for binn, count in bins.items():
                all_counts[group, binn] += count
    bins = []
    for (group, binn), count in sorted(all_counts.items()):
        bins.append({"group": group, "bin": binn, "count": count,
                     "positive_case_hit": (group, binn) in positive_hits,
                     "negative_case_hit": (group, binn) in negative_hits,
                     "name": BIN_NAMES[group][int(binn)] if group in BIN_NAMES else binn,
                     "witness": witnesses.get((group, binn))})
    open_targets = [{"group": group, "bin": binn,
                     "status": "OPEN_IN_UVM",
                     "note": GAP_CONTEXT.get((group, binn), "Requires a directed UVM hit")}
                    for (group, binn), count in sorted(all_counts.items()) if not count]

    closure_path = independent_dir / "FUNCTIONAL_CLOSURE.json"
    closure = read(closure_path)
    supplemental = []
    qualification_mode = "fresh_native_reference"
    if closure.get("status") != "PASS_FUNCTIONAL_ENGINEERING_CONTRACT":
        qualification_mode = "replayed_verified_reference_vectors"
        existing_path = independent_dir / "qualification/05_existing/evidence/STEP12F_COVERAGE_MODELSIM_RUN.json"
        spatial_path = OUT / "spatial_reference_reuse/FULL_SPATIAL_REGRESSION.json"
        reference_path = spatial_path.parent / "reference/FULL_SPATIAL_REFERENCE.json"
        vectors = reference_path.parent / "full_spatial_vectors.txt"
        existing, spatial, reference = map(read, (existing_path, spatial_path, reference_path))
        check(len(closure["records"]) == 14 and existing["status"] == "PASS"
              and len(existing["command_records"]) == 36, "independent protocol or 36-case replay incomplete")
        check(spatial["status"] == "PASS_FULL_SPATIAL_REPAIR_REGRESSION" and spatial["simulations"] == 6
              and spatial["baseline_negative_control"] == "EXPECTED_FAIL_DETECTED",
              "spatial replay incomplete")
        check(reference["status"] == "PASS_NATIVE_VTM_FULL_SPATIAL_REFERENCE"
              and rr.sha256_file(vectors) == reference["vectors_sha256"], "reference vector provenance mismatch")
        supplemental = [recorded_file(path) for path in (existing_path, spatial_path, reference_path, vectors)]
    fixture_path = fixture_dir / "RESULTS.json"
    fixtures = read(fixture_path)
    check(set(fixtures) == {f"P{i}_{mode}" for i in (1, 2, 4) for mode in ("normal", "synthesis")}
          and all(item["ok"] for item in fixtures.values()), "independent fixture suite is incomplete")

    independent_logs = []
    for record in closure["records"]:
        check(record["expected_outcome_matched"], f"unmatched independent case {record['log']}")
        log = recorded_file(independent_dir / record["log"])
        check(log["sha256"] == record["log_sha256"], f"independent log drift: {log['file']}")
        independent_logs.append(log)
    for info in fixtures.values():
        for name, digest in info["input_sha256"].items():
            check(rr.sha256_file(rr.ROOT / name) == digest, f"independent fixture input drift: {name}")

    xz_path = OUT / "V2_XZ_NEGATIVE_CONTROL.json"
    xz = read(xz_path)
    check(xz["actual"]["h_error_count"] == 1 and xz["truncating_mutant"]["h_error_count"] == 0,
          "partial X/Z negative control failed")
    xz_logs = []
    for record in xz.values():
        log = recorded_file(OUT / record["log"])
        check(log["sha256"] == record["sha256"], f"X/Z negative control log drift: {log['file']}")
        xz_logs.append(log)

    legacy_path = rr.HERE / "B3_FREEZE.json"
    legacy = subprocess.check_output(["git", "show", f"{BASELINE}:03_verification/uvm/B3_FREEZE.json"],
                                     cwd=rr.ROOT)
    check(legacy_path.read_bytes().replace(b"\r\n", b"\n") == legacy.replace(b"\r\n", b"\n"),
          "legacy freeze changed")
    return {
        "model": "ITS Functional Coverage V2",
        "official_equivalence": "NOT_PROVEN",
        "baseline": BASELINE,
        "inputs": fingerprint,
        "planned": planned,
        "passed": len(rows),
        "tools": {"simulator": subprocess.check_output([rr.env_mod.VSIM, "-version"],
                                                       text=True).strip(),
                  "uvm": "1.1d"},
        "reports": [recorded_file(path) for path in (manifest_path, reg_path, code_path, gaps_path)],
        "artifacts": artifacts,
        "input_ucdbs": ucdb_files,
        "merged_ucdb": merged_ucdb,
        "raw": merged["_overall"],
        "groups": {k: v for k, v in merged.items() if not k.startswith("_")},
        "diagnostic_projections": sorted(PROJECTIONS),
        "explicit_zero_class": "engineering robustness (not required by sparse input specification)",
        "bins": bins,
        "open_targets": open_targets,
        "independent_reference_mode": qualification_mode,
        "independent": [*supplemental, recorded_file(closure_path), recorded_file(fixture_path),
                        *independent_logs,
                        *[recorded_file(OUT / item["log"]) for item in fixtures.values()]],
        "xz_negative_control": [recorded_file(xz_path), *xz_logs],
        "freeze_verifier_sha256": rr.sha256_file(Path(__file__).resolve()),
        "legacy_freeze_sha256": rr.sha256_file(legacy_path),
    }


def selftest():
    fp = {"digest": "current"}
    row = {"name": "first", "status": "PASS", "run_id": "one", "fingerprint": "current"}
    man = {"record": "end", "end": {"time": "done"}, "planned_cases": ["first"],
           "cases": [row], "runs_completed": 1, "fingerprint": fp, "missing_inputs": []}
    reg = {"cases": [row], "artifact_drift": []}
    check(identity(man, reg, ["first"], fp) == [row], "valid fixture rejected")
    changes = [
        (lambda m, r: m.update(record="start"), "unfinished"),
        (lambda m, r: m.update(planned_cases=["other"]), "plan differs"),
        (lambda m, r: r.update(cases=[]), "rows differ"),
        (lambda m, r: (m["cases"][0].update(status="FAIL"), r["cases"][0].update(status="FAIL")), "failed case"),
        (lambda m, r: m.update(fingerprint={"digest": "stale"}), "current sources"),
        (lambda m, r: r["artifact_drift"].append("bad"), "artifact drift"),
    ]
    for mutate, expected in changes:
        m, r = copy.deepcopy((man, reg))
        mutate(m, r)
        try:
            identity(m, r, ["first"], fp)
        except ValueError as exc:
            check(expected in str(exc), f"counterexample rejected for wrong reason: {exc}")
        else:
            raise ValueError(f"counterexample escaped: {expected}")
    print(f"V2 freeze identity self-test: {len(changes)+1}/{len(changes)+1}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--qualification", type=Path)
    parser.add_argument("--fixtures", type=Path, default=OUT / "standalone_fixtures_v2")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--selftest", action="store_true")
    args = parser.parse_args()
    try:
        if args.selftest:
            selftest()
            return 0
        if args.qualification is None:
            parser.error("--qualification is required to identify the completed independent run")
        record = build(args.qualification.resolve(), args.fixtures.resolve())
        if args.check:
            check(read(FREEZE) == record, "V2 freeze differs from re-verified evidence")
            print("V2 FREEZE INTACT")
        else:
            FREEZE.write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
            print(f"V2 FROZEN: {record['passed']} cases, raw {record['raw']}, "
                  f"{len(record['open_targets'])} open UVM targets")
        return 0
    except (ValueError, KeyError, OSError) as exc:
        print(f"V2 FREEZE REJECTED: {exc}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

