"""Reproduce or verify the final ITS coverage freeze in an isolated directory."""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

import coverage_v2_freeze as v2
import run_regress as rr


BASE = "bd1144fd8ec5c344b2dbb68c9a17dbfcf785b84e"
HISTORY = "84baf2ebd8f58343ce690381e51224a4a4bd17609f14e9ef99c323a68de10379"
ARCHIVE = rr.HERE / "evidence" / "final_closure"
FREEZE = rr.HERE / "FINAL_COVERAGE_FREEZE.json"
AXES = {
    "neg_axis_h_type3": ("00c204", 0, 1, 0),
    "neg_axis_v_type3": ("030204", 1, 0, 0),
    "neg_axis_h64_non_dct2": ("004240", 0, 1, 0),
    "neg_axis_v64_non_dct2": ("012004", 1, 0, 0),
    "neg_lfnst_v_axis": ("110204", 1, 1, 1),
}
SLOT = "final_reset_slot1_reuse"
R5 = "b3_reset_last_v_r5"
EXPRESSION = {
    "h": "axis_supported(it_info[15:14],it_info[6:0])_0",
    "v": "axis_supported(it_info[17:16],it_info[13:7])_0",
    "lfnst": "(it_info[17:16] == 0)_0",
}
PROBES = {
    "write_enable": ("single_tu", "FINAL_WRITE_MUT=1", "FINAL_WRITE_WE", "FINAL_WRITE ACCEPT"),
    "write_address": ("single_tu", "FINAL_WRITE_MUT=2", "FINAL_WRITE_ADDRESS", "FINAL_WRITE ACCEPT"),
    "write_payload_x": ("single_tu", "FINAL_WRITE_MUT=3", "FINAL_WRITE_DATA", "FINAL_WRITE ACCEPT"),
    "write_valid": ("single_tu", "FINAL_WRITE_MUT=4", "FINAL_WRITE_VALID", "FINAL_WRITE ACCEPT"),
    "slot1_tag": (SLOT, "FINAL_SLOT1_MUT", "FINAL_SLOT1_TAG", "FINAL_SLOT1 BIND"),
    "axis_legal_control": ("neg_axis_h_type3", "FINAL_AXIS_DESC=000204", "FINAL_AXIS_STATE", "RNTST"),
}
STANDALONE = {
    "end_attribution_ordering_tb": "S03_final_write_commit_overlaps_next_bind",
    "end_attribution_barrier_queue_tb": "S04_full_queue_pop_push_end_after_commit_barrier",
}
REQUIRED = [
    "RUN_MANIFEST.json", "REGRESSION.json", "COVERAGE_CONFIGS.json", "its_cov_config_ids.svh",
    "unified_gate_c_vectors.txt", "coverage_v2_vectors.txt",
    "COVERAGE_CODE.json", "UVM_GAPS.json", "UVM_GAPS.csv",
    "coverage_uvm_dut.txt", "coverage_uvm_details.txt",
    "logs/vcover_merge.log", "logs/vcover_report_dut.log",
    "uvm_merged.ucdb", "FINAL_MUTATIONS.json", "FINAL_STANDALONE.json",
    *(f"details/{name}.txt" for name in (*AXES, R5)),
]
AXIS_WITNESS = re.compile(
    r"(?m)^# FINAL_AXIS t=(\d+) desc=([0-9a-f]+) shape=1 h_ok=([01]) v_ok=([01]) lfnst=([01]) push=0$"
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def raw(path):
    return path.read_text(encoding="utf-8-sig", errors="replace")


def read(path):
    return json.loads(raw(path))


def write(path, data):
    path.write_bytes((json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode())


def rel(path):
    return path.relative_to(rr.ROOT).as_posix()


def source_files():
    # Preserve the runner's byte-exact fingerprint in the manifest, alongside
    # an LF-normalised comparison for fresh checkouts with different autocrlf.
    paths = [*rr.FINGERPRINT_FILES, Path(__file__),
             *(rr.ROOT / "03_verification" / "tb" / f"{top}.sv" for top in STANDALONE),
             rr.ROOT / "02_rtl" / "rtl" / "its_unified_submission_top.sv"]
    return {rel(p): hashlib.sha256(p.read_bytes().replace(b"\r\n", b"\n")).hexdigest()
            for p in paths}


def bind_out(out):
    rr.env_mod.OUT = rr.OUT = out
    rr.RESULT_DIR, rr.UCDB_DIR = out / "results", out / "ucdb"


def mutation_ok(out, label, record, names):
    case, _, expected, witness = PROBES[label]
    path = out / "logs" / f"regress_closure_{label}.log"
    log = raw(path)
    fatal = re.findall(r"(?m)^# \*\* Fatal:\s*(\S+)", log)
    return (
        record["name"] == case and record["run_id"] not in names and
        record["status"] == "FAIL" and record["reason"] == "NATIVE_FATAL" and
        not record["timed_out"] and record["artifact"] is None and
        record["log"]["native_error"] == record["log"]["uvm_fatal_lines"] == 0 and
        fatal == [expected] and witness in log.split("** Fatal:", 1)[0] and
        [e["sha256"] for e in record["evidence"] if e["role"] == "log"] ==
        [rr.sha256_file(path)]
    )


def execute_probes(out, vector, cases):
    fp = rr.fingerprint()
    rows = {}
    for label, (case_name, arg, _, _) in PROBES.items():
        case = cases[case_name].copy()
        if label == "axis_legal_control":
            case["plusargs"] = []
        row = rr.run_one(case, vector, fp=fp, extra_plusargs=(arg,),
                         artifact_name=f"closure_{label}", result_dir=out / "probes")
        require(mutation_ok(out, label, row, set()), f"mutation escaped or aborted for the wrong reason: {label}")
        print(f"[final] probe {label}: rejected by {PROBES[label][2]}", flush=True)
        rows[label] = row
    write(out / "FINAL_MUTATIONS.json", rows)


def execute_independent(out):
    e = rr.env_mod
    names = list(STANDALONE)
    extra_rtl = rr.ROOT / "02_rtl" / "rtl" / "its_unified_submission_top.sv"
    extra_tb = [rr.ROOT / "03_verification" / "tb" / f"{name}.sv" for name in names]
    run_id = rr.new_run_id("final-standalone")
    steps = [("compile", [e.VLOG, "-sv", *e.RTL, extra_rtl, *extra_tb])]
    steps += [(name, [e.VSIM, "-batch", "-t", "1ps", "-voptargs=+acc",
                      f"+AUDIT_RUN_ID={run_id}-{name}", "-do", "run -all; quit -f",
                      f"work.{name}"]) for name in names]
    rows = {}
    for name, cmd in steps:
        log = out / "logs" / f"closure_{name}.log"
        rc, _ = e.run(cmd, log, out, 180)
        body = raw(log)
        require(rc == 0 and not re.search(r"(?m)^#?\s*\*\* (Error|Fatal):", body)
                and not re.search(r"(?m)^\s*(?:#\s+)?FAIL\s", body),
                f"independent {name} failed")
        if name in STANDALONE:
            results = re.findall(r"(?m)^# CASE (\S+) RESULT=(\S+)$", body)
            require(results == [(STANDALONE[name], "PASS")] and "Note: $finish" in body
                    and re.search(r"(?m)^# Errors: 0, Warnings: \d+$", body),
                    f"independent {name} did not finish its checks")
        rows[name] = {"run_id": f"{run_id}-{name}", "returncode": rc,
                      "command": [str(x) for x in cmd], "sha256": rr.sha256_file(log)}
    write(out / "FINAL_STANDALONE.json", rows)


def execute_reports(out):
    directory = out / "details"
    directory.mkdir(exist_ok=True)
    for name in (*AXES, R5):
        target = directory / f"{name}.txt"
        rc, _ = rr.env_mod.run([rr.env_mod.MS / "vcover.exe", "report", "-details",
                                "-du=unified_its_wrapper", "-output", target,
                                out / "ucdb" / f"{name}.ucdb"],
                               out / "logs" / f"closure_vcover_{name}.log", out, 180)
        require(rc == 0 and target.is_file(), f"{name}: no isolated vcover report")


def verify(out, cases, sources, fresh):
    files = {}
    def recorded(name):
        p = out / name
        require(p.is_file() and p.stat().st_size > 0, f"missing {name}")
        files[name] = {"sha256": rr.sha256_file(p), "bytes": p.stat().st_size}
        return p

    for name in REQUIRED:
        recorded(name)
    man, reg, code, gaps = (read(out / name) for name in
                            ("RUN_MANIFEST.json", "REGRESSION.json", "COVERAGE_CODE.json", "UVM_GAPS.json"))
    names = [c["name"] for c in cases]
    require(len(names) == len(set(names)) == 43 and names[-6:] == [*AXES, SLOT],
            "unexpected final roster")
    rows = v2.identity(man, reg, names, rr.fingerprint() if fresh else man["fingerprint"])
    require(read(out / "COVERAGE_CONFIGS.json") == v2.coverage_v2.manifest(),
            "configuration declaration drift")
    require(reg["status_counts"] == {"PASS": len(rows)}, "incomplete or failed regression")
    witness = {}
    all_counts = Counter()
    witnesses = {}
    for row, case in zip(rows, cases, strict=True):
        name = case["name"]
        require(row["name"] == name and not row["missing_inputs"], f"{name}: wrong execution row")
        result = recorded(f"results/{name}.result")
        fields, error = rr.parse_result(result)
        require(error is None and fields["run_id"] == row["run_id"]
                and files[f"results/{name}.result"]["sha256"] == row["artifact"]["sha256"],
                f"{name}: result identity or hash differs")
        dirs = {"log": f"logs/regress_{name}.log", "grant_audit_csv": f"results/{name}.edges.csv"}
        roles = [e["role"] for e in row["evidence"]]
        require(set(roles) == (set(dirs) if case.get("audit") else {"log"})
                and len(roles) == len(set(roles)), f"{name}: incomplete evidence binding")
        for e in row["evidence"]:
            path = dirs[e["role"]]
            recorded(path)
            require(files[path]["sha256"] == e["sha256"], f"{name}: {path} hash differs")
        log = recorded(dirs["log"])
        native = rr.scan_log(log)
        status, _, _ = rr.classify(fields, case, error, native, row["timed_out"],
                                  expected_run_id=row["run_id"], returncode=row["returncode"])
        require(status == "PASS", f"{name}: archived evidence no longer passes")
        cov, problems = rr.coverage_bins(fields)
        require(not problems and cov == row["coverage"], f"{name}: result bins differ")
        all_counts.update({(g, b): count for g, bins in cov.items() for b, count in bins.items()})
        body = raw(log)
        for group, bin_id, event in v2.WITNESS.findall(body):
            require(cov[group][bin_id] > 0, f"{name}: phantom coverage witness")
            witnesses.setdefault((group, bin_id), {})[name] = event.strip()
        if name in AXES:
            recorded(f"logs/closure_vcover_{name}.log")
            desc, h, v, lfnst = AXES[name]
            hit = AXIS_WITNESS.findall(body)
            require(len(hit) == 1 and hit[0][1:] == (desc, str(h), str(v), str(lfnst))
                    and fields.get("err.error.ITS_PROTOCOL_ERROR") == "1",
                    f"{name}: axis rejection was not witnessed")
            term = EXPRESSION["lfnst" if lfnst else "v" if h else "h"]
            detail = raw(out / f"details/{name}.txt")
            matches = re.findall(r"(?m)^\s*Row\s+\d+:\s+([1-9]\d*)\s+" +
                                 re.escape(term) + r"\s.*$", detail)
            require(matches == ["1"], f"{name}: RTL rejection expression not hit once")
            witness[name] = {"time_ps": int(hit[0][0]), "descriptor_hex": desc,
                             "h_ok": h, "v_ok": v, "lfnst": lfnst,
                             "rtl_expression": term, "rtl_expression_hits": int(matches[0])}
        if name in ("single_tu", SLOT):
            key = "FINAL_WRITE " if name == "single_tu" else "FINAL_SLOT1 "
            marks = re.findall(rf"(?m)^# {key}([A-Z_]+) t=(\d+)([^\n]*)$", body)
            expected = (["ACCEPT", "COMMIT", "RAM_READY"] if name == "single_tu" else
                        ["PRE", "BIND", "SCRUB", "DONE"])
            times = [int(t) for _, t, _ in marks]
            require([event for event, _, _ in marks] == expected and
                    all(a < b for a, b in zip(times, times[1:])), f"{name}: missing checker milestones")
            if name == "single_tu":
                require([times[1]-times[0], times[2]-times[1]] == [2000, 2000], "wrong write cadence")
            witness[name] = [{"event": event, "time_ps": int(t), "detail": rest.strip()}
                             for event, t, rest in marks]
    recorded(f"logs/closure_vcover_{R5}.log")
    require(re.search(r"(?m)^\s*\d+\s+11\s+1\s+K_V_WAIT_COMMIT -> K_IDLE",
                      raw(out / f"details/{R5}.txt")), "missing R5 FSM edge witness")
    merged = rr.merge_coverage([r["coverage"] for r in rows], require_complete=True)
    require(merged == reg["merged_coverage"] and merged["_evidence"]["ok"] and
            merged["_overall"]["total_bins"] == 485, "functional merge differs")
    ucdbs = [{"file": f"{name}.ucdb", "sha256": rr.sha256_file(recorded(f"ucdb/{name}.ucdb"))}
             for name in names]
    require(code["ucdbs"] == gaps["input_count"] == len(names) and
            code["ucdb_sha256"] == gaps["input_ucdbs"] == ucdbs and
            code["merged"]["sha256"] == gaps["merged_ucdb"]["sha256"] ==
            files["uvm_merged.ucdb"]["sha256"], "UCDB lineage mismatch")
    mutations = read(out / "FINAL_MUTATIONS.json")
    run_ids = {r["run_id"] for r in rows}
    require(set(mutations) == set(PROBES), "missing mutation")
    for label, data in mutations.items():
        recorded(f"logs/regress_closure_{label}.log")
        require(mutation_ok(out, label, data, run_ids), f"invalid mutation: {label}")
        run_ids.add(data["run_id"])
    standalone = read(out / "FINAL_STANDALONE.json")
    require(set(standalone) == {"compile", *STANDALONE}, "missing standalone run")
    for name, row in standalone.items():
        path = f"logs/closure_{name}.log"
        require(rr.sha256_file(recorded(path)) == row["sha256"] and row["returncode"] == 0,
                f"standalone evidence mismatch: {name}")
    prior = read(v2.FREEZE)
    prior_lf = v2.FREEZE.read_bytes().replace(b"\r\n", b"\n")
    require(hashlib.sha256(prior_lf.replace(b"\n", b"\r\n")).hexdigest() == HISTORY,
            "historical V2 freeze changed")
    prior_open = [(b["group"], str(b["bin"])) for b in prior["bins"] if not b["count"]]
    require(len(prior_open) == 8, "historical open target count changed")
    final_open = [f"{g}.{b}" for (g, b), count in sorted(all_counts.items()) if not count]
    require(all(not all_counts[pair] or witnesses.get(pair) for pair in prior_open),
            "newly hit bins lack DUT witnesses")
    return {
        "schema": "its.final_coverage_freeze.v1", "starting_commit": BASE,
        "official_equivalence": "NOT_PROVEN", "open_specifications": [f"Q{i:02}" for i in range(1, 7)],
        "historical_v2_freeze_sha256": HISTORY, "fingerprint": man["fingerprint"],
        "source_sha256_lf": sources, "original_cases": names[:37],
        "regression": {"planned": len(rows), "pass": len(rows)},
        "functional": {"scope": "43 UVM result files; independent TB and fault injections excluded",
                       "overall": merged["_overall"], "open": final_open,
                       "previously_open": {f"{g}.{b}": {"count": all_counts[g, b],
                                                         "witnesses": witnesses.get((g, b), {})}
                                           for g, b in prior_open},
                       "bins": {g: {b: all_counts[g,b] for b in sorted(ids, key=int)}
                                for g, ids in rr.CG_BIN_IDS.items()}},
        "code": {"scope": code["dut"], "metrics": code["metrics"], "input_ucdbs": len(ucdbs)},
        "witness": witness, "mutations": len(mutations), "standalone": list(STANDALONE),
        "artifacts": files,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    m = parser.add_mutually_exclusive_group(required=True)
    m.add_argument("--run", type=Path, help="prepare and run a fresh full regression, then collect")
    m.add_argument("--collect", type=Path, help="collect a completed full regression")
    m.add_argument("--check", action="store_true", help="verify archived or supplied artefacts")
    m.add_argument("--freeze", type=Path, help="produce a candidate JSON in a completed run")
    parser.add_argument("--archive", type=Path, default=None, help="evidence directory for --check")
    args = parser.parse_args()
    vector, cases = rr.load_cases()
    by_name = {c["name"]: c for c in cases}
    sources = source_files()
    if args.check:
        out = args.archive or ARCHIVE
        rec = read((out / FREEZE.name) if args.archive else FREEZE)
        require(verify(out, cases, sources, fresh=False) == rec, "archived freeze differs from verified evidence")
    elif args.freeze:
        out = args.freeze.resolve()
        rec = verify(out, cases, sources, fresh=True)
        require(not rec["functional"]["open"], f"unhit targets: {rec['functional']['open']}")
        write(out / FREEZE.name, rec)
    else:
        out = (args.run or args.collect).resolve()
        require(not out.is_relative_to(rr.OUT.resolve()), "use a directory outside the historical V2 run")
        bind_out(out)
        if args.run:
            out.mkdir(exist_ok=True, parents=True)
            require(not any(out.iterdir()), "use an empty directory")
            rr.stage_prep()
            require(rr.stage_b2_selftest() == 0 and rr.stage_run(set()) == 0, "regression failed")
        require(rr.stage_coverage_merge() is not None, "code coverage merge failed")
        execute_probes(out, vector, by_name)
        execute_independent(out)
        execute_reports(out)
        rec = verify(out, cases, sources, fresh=True)
        require(not rec["functional"]["open"], f"unhit targets: {rec['functional']['open']}")
        write(out / FREEZE.name, rec)
    print(f"FINAL COVERAGE FREEZE {'INTACT' if args.check else 'GENERATED'}: "
          f"{rec['regression']['pass']} cases, {rec['functional']['overall']}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError) as err:
        sys.exit(f"FINAL COVERAGE FREEZE REJECTED: {err}")
