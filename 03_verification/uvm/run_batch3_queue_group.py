#!/usr/bin/env python3
"""Run and validate the first Batch 3 directed group outside the V2 output tree."""

import argparse
import json
import re
import sys
from pathlib import Path

import run_regress as rr

DIRECTED = ("b3_full_queue_s01", "b3_full_queue_s02")
NEIGHBORS = ("single_tu", "queued_end", "queued_end_store")

def require(condition, message):
    if not condition:
        raise ValueError(message)

def verify_dc():
    sys.path.insert(0, str(rr.ROOT / "03_verification/step12d_engineering"))
    from validate_gate_c_model import CANONICAL, inverse_2d, load_json, output_beats

    canonical = load_json(CANONICAL)
    checks = []
    for height, dc, expected in ((4,0,0),(8,0,0),(16,0,0),(32,0,0),(32,512,16),(64,-512,-16)):
        coeff = [[0] * 4 for _ in range(height)]
        coeff[0][0] = dc
        beats = output_beats(inverse_2d(coeff, 4, height, 0, 0, 0, 0, canonical), "SAT10")
        require(len(beats) == height and all(tuple(beat) == (expected,) * 4 for beat in beats),
                f"project reference mismatch for 4x{height} DC={dc}")
        checks.append({"width": 4, "height": height, "dc": dc, "expected_sample": expected})
    return {"model": "project Python model, SAT10", "canonical_sha256": rr.sha256_file(CANONICAL),
            "checks": checks}

def read_result(row, out, scenario):
    name = row["name"]
    log = out / "logs" / f"regress_{name}.log"
    result = out / "results" / f"{name}.result"
    log_info, = [item for item in row["evidence"] if item["role"] == "log"]
    require(rr.sha256_file(log) == log_info["sha256"] and
            rr.sha256_file(result) == row["artifact"]["sha256"], f"{name}: evidence drift")
    text = log.read_text(encoding="utf-8", errors="replace")
    pairs = {}
    for stage in ("PRE", "POST"):
        lines = re.findall(rf"(?m)^# ITS_B3_REPLACEMENT scenario={scenario} {stage} (.+)$", text)
        require(len(lines) == 1, f"{name}: missing/duplicate {stage} witness")
        pairs[stage] = {k:int(v) for k,v in (token.split("=") for token in lines[0].split())}
    pre, post = pairs["PRE"], pairs["POST"]
    require(pre == {"edge":pre["edge"],"depth":2,"rd":0,"wr":0,"slot":0,
                    "old_head":3,"old_second":4,"new_tail":5,"end_tu":scenario+2},
            f"{name}: unexpected pre-edge state")
    require(post == {"edge":pre["edge"]+1,"depth":2,"rd":1,"wr":1,"slot":0,
                     "slot_tu":3,"head":4,"tail":5,"head_end":int(scenario==2),
                     "tail_end":0,"slot_end":1}, f"{name}: unexpected post-edge state")
    ids = [int(n) for n in re.findall(rf"(?m)^# ITS_B3_RETIRED scenario={scenario} seq=(\d+) ", text)]
    require(ids == [1,2,3,4,5], f"{name}: unexpected completion order")
    bin_keys = (("descriptor_fifo","3"), ("end_full_bind","0"),
                ("end_full_bind","1"), ("end_arrival","7"))
    bins = {f"cg.{group}.{number}":int(row["coverage"][group][number])
            for group,number in bin_keys}
    accepts = re.findall(
        r"(?m)^# UVM_INFO .* @ (\d+): .*\[ITS_DESC_ACCEPT\] epoch=(\d+) seq=(\d+) desc=([0-9a-f]+)$",
        text,
    )
    expected_desc = [f"{(height<<7)|4:06x}" for height in (4,8,16,32,64)]
    require([(int(epoch),int(seq),desc) for _,epoch,seq,desc in accepts] ==
            [(1,i,desc) for i,desc in enumerate(expected_desc,1)], f"{name}: acceptance identities differ")
    target_time = int(accepts[-1][0])
    witnesses = re.findall(
        r"\[ITS_COVERAGE_WITNESS\] group=(\w+) bin=(\d+) epoch=(\d+) seq=(\d+) t=(\d+)",
        text,
    )
    target_keys = {("descriptor_fifo","3"), ("end_full_bind",str(scenario-1))}
    if scenario == 2:
        target_keys.add(("end_arrival","7"))
    saw = [(group,number,int(epoch),int(seq),int(t)) for group,number,epoch,seq,t in witnesses
           if (group,number) in target_keys]
    require(len(saw) == len(target_keys) and set(saw) == {
        (group,number,1,0 if group == "descriptor_fifo" else scenario+2,target_time)
        for group,number in target_keys
    }, f"{name}: UVM witness did not identify the accepted replacement edge")
    require(list(bins.values()) == [1,int(scenario==1),int(scenario==2),int(scenario==2)],
            f"{name}: incorrect coverage witnesses")
    require((row["fields"]["tus"],row["fields"]["beats"]) == ("5","124"),
            f"{name}: incomplete scoreboard accounting")
    return {"case": name, "run_id": row["run_id"], "pre":pre,"post":post,
            "retired_sequence":ids, "tus":5,"beats":124,"coverage_counts":bins,
            "accepted_descriptors":expected_desc, "epoch":1, "replacement_time_ps":target_time,
            "log_sha256":rr.sha256_file(log),"result_sha256":rr.sha256_file(result)}

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("out", type=Path)
    ap.add_argument("--check", action="store_true", help="verify an existing group run")
    args = ap.parse_args()
    out = args.out.resolve()
    original = rr.env_mod.OUT.resolve()
    require(not out.is_relative_to(original), "choose a separate directory outside V2 outputs")
    references = verify_dc()
    if not args.check:
        out.mkdir(parents=True, exist_ok=True)
        require(not any(out.iterdir()), "output directory must be empty")
        rr.env_mod.OUT = rr.OUT = out
        rr.RESULT_DIR, rr.UCDB_DIR = out / "results", out / "ucdb"
        rr.stage_prep()
        require(rr.stage_run(set(DIRECTED + NEIGHBORS)) == 0, "group regression failed")
    reg = json.loads((out/"REGRESSION.json").read_text(encoding="utf-8"))
    man = json.loads((out/"RUN_MANIFEST.json").read_text(encoding="utf-8"))
    fp = rr.fingerprint()
    require(man["fingerprint"] == fp and not reg["artifact_drift"], "run provenance mismatch")
    rows = {row["name"]:row for row in reg["cases"] if row["status"] == "PASS"}
    require(set(rows) == set(DIRECTED + NEIGHBORS) == set(man["planned_cases"]),
            "unexpected group roster")
    evidence = {"input_fingerprint":fp["digest"],"scoreboard_reference":references,
                "runner_sha256":rr.sha256_file(Path(__file__)),
                "selected_cases":list(man["planned_cases"]),
                "results":[read_result(rows[name],out,i) for i,name in enumerate(DIRECTED,1)],
                "production_rtl_sha256":rr.sha256_file(rr.ROOT/"02_rtl/rtl/unified_its_wrapper.sv"),
                "v2_freeze_sha256":rr.sha256_file(Path(__file__).with_name("COVERAGE_V2_FREEZE.json"))}
    (out/"BATCH3_QUEUE_GROUP.json").write_text(json.dumps(evidence,indent=2)+"\n",encoding="utf-8")
    print("BATCH3 QUEUE GROUP PASS: S01/S02 and 3 neighboring cases")

if __name__ == "__main__":
    main()
