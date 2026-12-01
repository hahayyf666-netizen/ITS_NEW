#!/usr/bin/env python3
"""Run or verify the Batch 3 reset group outside the V2 output tree."""

import argparse
import json
import re
from pathlib import Path

import run_regress as rr
from run_batch3_queue_group import require

TARGETS = {
    "b3_reset_fill_r2": 0, "b3_reset_lfnst_r3": 2,
    "b3_reset_last_v_r5": 5, "b3_reset_stalled_output_r4": 7,
}
NEIGHBORS = ("reset_mid_tu", "v2_reset_h", "v2_reset_dual", "b3_queue_second_store_c13")

def check_log(log, stage):
    rows = re.findall(r"(?m)^# ITS_B3_RESET (\w+) stage=(\d+) (.+)$", log)
    require([(phase, int(i)) for phase,i,_ in rows] ==
            [(x,stage) for x in ("PRE","CLEARED","ACCEPT","RECOVERED")],
            "missing/duplicate reset phase records")
    events = {phase:dict(field.split("=") for field in fields.split()) for phase,_,fields in rows}
    pre, clear, accept, done = events.values()
    times = [int(event["t"]) for event in events.values()]
    require(times == sorted(set(times)) and times[1] - times[0] == 1000,
            "reset state was not checked on the first sampled reset edge")
    require(pre["old_tag"] == "1" and pre["old_beats"] == ("3" if stage == 7 else "0"),
            "stale-input witness or pre-reset accounting missing")
    targets = {0: {"fill":"1","fifo":"1"}, 2: {"lfnst_busy":"1"},
               5: {"last_v":"1"}, 7: {"out_idx":"3","slots":"3,2","fifo":"1"}}
    require(all(pre[key] == value for key,value in targets[stage].items()) and
            (stage != 7 or int(pre["end_desc"],2) != 0), "wrong pre-reset target")
    require(clear == {"t":clear["t"],"slots":"0,0","fifo":"0","pointers":"0,0",
                      "ends":"0","stale_tag":"1"}, "control was not cleared with stale RAM present")
    require(accept["reset_edges"] == "4" and
            done == {"t":done["t"],"scrub_edges":"1024","tag":"0","payload":"512",
                     "beats":"4","done":"1"}, "reset width or recovery mismatch")
    witnesses = re.findall(
        rf"\[ITS_COVERAGE_WITNESS\] group=reset_stage bin={stage} epoch=(\d+) seq=(\d+) t=(\d+)",log)
    require(witnesses == [("1","1",pre["t"])], "target coverage has wrong TU/epoch/time")
    accepts = re.findall(r"\[ITS_DESC_ACCEPT\] epoch=(\d+) seq=(\d+) desc=([0-9a-f]+)",log)
    new = [row for row in accepts if row[0] == "2"]
    require(new == [("2",str(len(accepts)),"000204")],
            "recovery did not accept exactly one new-epoch descriptor")
    return {"phase_events":events, "aborted_epoch":1, "aborted_sequence":1,
            "recovery_epoch":2,"recovery_sequence":int(new[0][1])}

def verify(out):
    regression = json.loads((out/"REGRESSION.json").read_text(encoding="utf-8"))
    manifest = json.loads((out/"RUN_MANIFEST.json").read_text(encoding="utf-8"))
    require(manifest["fingerprint"] == rr.fingerprint() and not regression["artifact_drift"],
            "run provenance mismatch")
    rows = [r for r in regression["cases"] if r["status"] == "PASS"]
    require([r["name"] for r in rows] == manifest["planned_cases"] == [*NEIGHBORS,*TARGETS],
            "missing reset/neighbor case")
    evidence = []
    for row in rows:
        name = row["name"]
        log = out/"logs"/f"regress_{name}.log"
        res = out/"results"/f"{name}.result"
        log_info, = [e for e in row["evidence"] if e["role"] == "log"]
        log_sha, result_sha = map(rr.sha256_file,(log,res))
        require(log_sha == log_info["sha256"] and result_sha == row["artifact"]["sha256"],
                f"artifact hash mismatch in {name}")
        entry = {"case":name,"run_id":row["run_id"],"status":row["status"],
                 "log_sha256":log_sha,"result_sha256":result_sha}
        if name in TARGETS:
            stage = TARGETS[name]
            entry.update(check_log(log.read_text(encoding="utf-8",errors="replace"),stage))
            counts = row["coverage"]["reset_stage"]
            require(counts[str(stage)] == 1, f"{name}: target count must be exactly one")
            fields = row["fields"]
            entry["scoreboard"] = {k:int(fields[k]) for k in
                 ("tus","beats","resets","data_errors","done_errors","protocol_errors","pending")}
            require(entry["scoreboard"] == {"tus":1, "beats":7 if stage==7 else 4,
                    "resets":1,"data_errors":0,"done_errors":0,"protocol_errors":0,"pending":0},
                    f"{name}: scoreboard mismatch")
            entry["reset_stage_bins"] = counts
        evidence.append(entry)
    return {"selected_pass":len(evidence),"input_fingerprint":manifest["fingerprint"]["digest"],
            "run_manifest_sha256":rr.sha256_file(out/"RUN_MANIFEST.json"),
            "v2_freeze_sha256":rr.sha256_file(Path(__file__).with_name("COVERAGE_V2_FREEZE.json")),
            "production_rtl_sha256":rr.sha256_file(rr.ROOT/"02_rtl/rtl/unified_its_wrapper.sv"),
            "runner_sha256":rr.sha256_file(Path(__file__)), "cases":evidence}

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("out",type=Path)
    ap.add_argument("--check",action="store_true")
    args = ap.parse_args()
    out = args.out.resolve()
    require(not out.is_relative_to(rr.env_mod.OUT.resolve()), "use output outside V2")
    if not args.check:
        out.mkdir(parents=True,exist_ok=True)
        require(not any(out.iterdir()), "output directory must be empty")
        rr.env_mod.OUT = rr.OUT = out
        rr.RESULT_DIR, rr.UCDB_DIR = out/"results", out/"ucdb"
        rr.stage_prep()
        require(rr.stage_run(set(NEIGHBORS)|set(TARGETS)) == 0, "reset group regression failed")
    record = verify(out)
    (out/"BATCH3_RESET_EVIDENCE.json").write_text(json.dumps(record,indent=2)+"\n",encoding="utf-8")
    print("BATCH3 RESET PASS: four target checks and four neighboring regressions")

if __name__ == "__main__":
    main()
