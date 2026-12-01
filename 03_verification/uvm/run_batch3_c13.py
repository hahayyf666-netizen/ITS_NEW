#!/usr/bin/env python3
"""Run C13 and three queue neighbors in an isolated ModelSim output directory."""

import argparse
import json
import re
from pathlib import Path

import run_regress as rr
from run_batch3_queue_group import DIRECTED, read_result, require, verify_dc

C13 = "b3_queue_second_store_c13"
CASES = ("queued_end_store", *DIRECTED, C13)
EVENTS = ("STORE", "STORED", "BIND", "BOUND", "REUSE", "CLEARED", "NEW_BIND", "NEW_OPEN", "FILL")

def check_log(text):
    records = re.findall(r"(?m)^# ITS_C13 (\w+) (.+)$", text)
    require(tuple(name for name,_ in records) == EVENTS, "C13 event sequence is incomplete")
    events = {name: {key:int(value) for key,value in (token.split("=") for token in row.split())}
              for name,row in records}
    store, stored, bind, bound, reuse, clear, new_bind, new_open, fill = events.values()
    old_cell = store["cell"]
    for a,b in ((store,stored),(bind,bound),(reuse,clear),(new_bind,new_open)):
        require(b["edge"] == a["edge"] + 1 and b["t"] - a["t"] == 2000,
                "C13 pre/post observations are not one rising edge apart")
    require(store == {"edge":store["edge"],"t":store["t"],"depth":2,"bind":0,
                      "push":0,"store":1,"pop":0,"seq":4,"cell":old_cell},
            "C13 End did not store on a no-Bind edge")
    require(stored["seq"] == bind["seq"] == bound["seq"] == 4 and
            stored["cell"] == bind["cell"] == old_cell and stored["end"] == 1 and
            bound["slot"] == bind["slot"] and bound["slot_end"] == 1,
            "C13 stored End did not follow old second to its slot")
    require(reuse["seq"] == clear["seq"] == new_bind["seq"] == new_open["seq"] == 6 and
            reuse["cell"] == clear["cell"] == new_bind["cell"] == old_cell and
            reuse["old_end"] == 1 and clear["end"] == new_bind["new_end"] == new_open["slot_end"] == 0 and
            new_bind["slot"] == new_open["slot"], "C13 recycled cell or new slot was not cleared")
    require(fill["seq"] == 6 and fill["slot"] == new_open["slot"] and
            fill["edge"] > new_open["edge"] and fill["dc"] == -512 and fill["end"] == 1,
            "C13 new TU did not take its own explicit payload and End")
    matches = re.findall(
        r"\[ITS_COVERAGE_WITNESS\] group=end_arrival bin=7 epoch=(\d+) seq=(\d+) t=(\d+)", text
    )
    require(matches == [("1","4",str(store["t"]))], "C13 bin witness disagrees with the store edge")
    accepted = re.findall(r"\[ITS_DESC_ACCEPT\] epoch=(\d+) seq=(\d+) desc=([0-9a-f]+)", text)
    descriptors = [f"{(height << 7) | 4:06x}" for height in (4,8,16,32,4,64)]
    require(accepted == [("1",str(i),bits) for i,bits in enumerate(descriptors,1)],
            "C13 accepted TU sequence or epoch mismatch")
    retired = [int(n) for n in re.findall(r"(?m)^# ITS_B3_RETIRED scenario=3 seq=(\d+) ", text)]
    require(retired == list(range(1,7)), "C13 retirement order mismatch")
    return {"events":events,"retired_sequence":retired,"accepted_descriptors":descriptors,"epoch":1}

def verify(out):
    reg = json.loads((out/"REGRESSION.json").read_text(encoding="utf-8"))
    man = json.loads((out/"RUN_MANIFEST.json").read_text(encoding="utf-8"))
    require(man["fingerprint"] == rr.fingerprint() and not reg["artifact_drift"],
            "C13 input or artifact drift")
    rows = {r["name"]:r for r in reg["cases"] if r["status"] == "PASS"}
    require(list(rows) == list(CASES) == man["planned_cases"], "C13 group roster mismatch")
    entries = []
    for name,row in rows.items():
        logfile = out/"logs"/f"regress_{name}.log"
        resultfile = out/"results"/f"{name}.result"
        log_info, = [e for e in row["evidence"] if e["role"] == "log"]
        log_sha, result_sha = map(rr.sha256_file,(logfile,resultfile))
        require(log_sha == log_info["sha256"] and result_sha == row["artifact"]["sha256"],
                f"evidence drift: {name}")
        entries.append({"case":name,"status":row["status"],"run_id":row["run_id"],
                        "log_sha256":log_sha,"result_sha256":result_sha})
    for i,name in enumerate(DIRECTED,1):
        read_result(rows[name],out,i)
    row = rows[C13]
    c13 = check_log((out/"logs"/f"regress_{C13}.log").read_text(encoding="utf-8",errors="replace"))
    cov = row["coverage"]
    require(cov["end_arrival"]["7"] == 1 and cov["descriptor_fifo"]["3"] == 0 and
            cov["end_full_bind"] == {"0":0,"1":0}, "C13 was not isolated from full-bind coverage")
    fields = row["fields"]
    expected = {"tus":"6","beats":"128","pending":"0","data_errors":"0",
                "done_errors":"0","uvm_error":"0","protocol_errors":"0"}
    require(all(fields[key] == value for key,value in expected.items()), "C13 scoreboard mismatch")
    c13.update(scoreboard=expected,coverage={"end_arrival.7":1,"descriptor_fifo.3":0,
                 "end_full_bind.0":0,"end_full_bind.1":0})
    return {"input_fingerprint":man["fingerprint"]["digest"],"planned":list(CASES),
            "verified_cases":entries,"c13":c13,
            "v2_freeze_sha256":rr.sha256_file(Path(__file__).with_name("COVERAGE_V2_FREEZE.json")),
            "production_rtl_sha256":rr.sha256_file(rr.ROOT/"02_rtl/rtl/unified_its_wrapper.sv"),
            "runner_sha256":rr.sha256_file(Path(__file__))}

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("out", type=Path)
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()
    out = args.out.resolve()
    require(not out.is_relative_to(rr.env_mod.OUT.resolve()), "use an output outside the V2 run tree")
    if not args.check:
        out.mkdir(parents=True,exist_ok=True)
        require(not any(out.iterdir()), "output directory must be empty")
        rr.env_mod.OUT = rr.OUT = out
        rr.RESULT_DIR, rr.UCDB_DIR = out/"results", out/"ucdb"
        rr.stage_prep()
        require(rr.stage_run(set(CASES)) == 0, "C13 group regression failed")
    summary = verify(out)
    summary["scoreboard_reference"] = verify_dc()
    from validate_gate_c_model import CANONICAL, inverse_2d, load_json, output_beats
    coeff = [[0] * 4 for _ in range(4)]
    coeff[0][0] = 512
    beats = output_beats(inverse_2d(coeff,4,4,0,0,0,0,load_json(CANONICAL)),"SAT10")
    require(len(beats) == 4 and all(tuple(b) == (16,)*4 for b in beats),
            "reference disagrees with explicit E payload")
    summary["scoreboard_reference"]["checks"].append(
        {"width":4,"height":4,"dc":512,"expected_sample":16})
    (out/"BATCH3_C13_EVIDENCE.json").write_text(json.dumps(summary,indent=2)+"\n",encoding="utf-8")
    print("C13 PASS: no-Bind store, old TU handoff, recycled entry cleared; four selected cases PASS")

if __name__ == "__main__":
    main()
