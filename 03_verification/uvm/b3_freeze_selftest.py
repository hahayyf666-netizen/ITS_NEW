"""The freeze gate has to reject a damaged baseline, not just describe one.

Three counterexamples were found on 5d50cc3, all of them silent passes:

  1. the merged UCDB hash in the record set to 64 zeros -> check() returned [];
  2. one regression row flipped to FAIL with a foreign fingerprint -> same;
  3. build() fed 25 rows with the first case replacing the second -> FROZEN,
     faults=[], and 24 artefacts frozen.

Every case here runs on an in-memory copy of the real run records, so it proves
the gate and touches nothing.  The last case is the positive control: the freeze
on disk, against the run on disk, must still pass - a gate that rejects
everything is as useless as one that accepts everything.
"""
import copy
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import b3_freeze as b3


def relabel(freeze, new_label):
    freeze = copy.deepcopy(freeze)
    freeze["label"] = new_label
    return freeze


def main():
    reg, man = b3.load_run()
    freeze = json.loads(b3.FREEZE.read_text(encoding="utf-8"))
    results = []

    def check(label, problems, want_substr=None):
        ok = bool(problems)
        detail = "; ".join(problems[:2]) if problems else "no problem reported"
        if ok and want_substr:
            ok = any(want_substr in p for p in problems)
            if not ok:
                detail = f"reported, but nothing mentions {want_substr!r}: {detail}"
        results.append((label, ok, detail))

    # ---- positive control: the shipped record against the shipped run ----
    problems = b3.check(freeze, reg=reg, man=man)
    results.append(("undamaged freeze still passes", not problems,
                    "; ".join(problems[:2]) if problems else "ok"))

    # ---- 1. merged UCDB hash in the record is wrong ----------------------
    broken = relabel(freeze, "merged ucdb hash zeroed")
    broken["ucdb"]["merged"]["sha256"] = "0" * 64
    check("merged UCDB hash zeroed -> rejected",
          b3.check(broken, reg=reg, man=man), "merged UCDB")

    # ---- 1b. merged UCDB entry removed altogether ------------------------
    broken = relabel(freeze, "merged ucdb entry removed")
    broken["ucdb"]["merged"] = None
    check("merged UCDB entry removed -> rejected",
          b3.check(broken, reg=reg, man=man), "merged UCDB")

    # ---- 1c. one input UCDB hash wrong -----------------------------------
    broken = relabel(freeze, "one input ucdb hash zeroed")
    broken["ucdb"]["per_case"][0]["sha256"] = "0" * 64
    case = broken["ucdb"]["per_case"][0]["case"]
    check(f"input UCDB hash zeroed ({case}) -> rejected",
          b3.check(broken, reg=reg, man=man), "UCDB sha256")

    # ---- 2. a row flipped to FAIL with a foreign fingerprint -------------
    reg2 = copy.deepcopy(reg)
    reg2["cases"][0]["status"] = "FAIL"
    reg2["cases"][0]["fingerprint"] = "f" * 64
    check("row FAIL + foreign fingerprint -> rejected",
          b3.check(freeze, reg=reg2, man=man), "not PASS")
    # and the same damage must also stop generation
    built = b3.build(reg=reg2, man=man)
    results.append(("row FAIL + foreign fingerprint -> NOT FROZEN",
                    built["verdict"] == "NOT FROZEN",
                    f"verdict={built['verdict']} faults={built['faults'][:1]}"))

    # ---- 2b. only the fingerprint is foreign ------------------------------
    reg3 = copy.deepcopy(reg)
    reg3["cases"][3]["fingerprint"] = "e" * 64
    check("one foreign fingerprint -> rejected",
          b3.check(freeze, reg=reg3, man=man), "fingerprint")

    # ---- 3. duplicate case row, total length unchanged -------------------
    reg4 = copy.deepcopy(reg)
    reg4["cases"][1] = copy.deepcopy(reg["cases"][0])
    built = b3.build(reg=reg4, man=man)
    dropped = reg["cases"][1]["name"]
    dup = reg["cases"][0]["name"]
    wants = [built["verdict"] == "NOT FROZEN",
             any("repeats" in f for f in built["faults"]),
             any(dropped in f for f in built["faults"])]
    results.append((f"duplicate {dup} replacing {dropped} -> NOT FROZEN",
                    all(wants),
                    f"verdict={built['verdict']} faults={built['faults'][:2]}"))
    check("duplicate row also rejected when re-verifying a written record",
          b3.check(freeze, reg=reg4, man=man), dropped)

    # ---- 4. an artefact hash changed in the run record -------------------
    reg5 = copy.deepcopy(reg)
    reg5["cases"][2]["artifact"]["sha256"] = "0" * 64
    check("artefact hash in the run record changed -> rejected",
          b3.check(freeze, reg=reg5, man=man), "sha256")

    # ---- 5. a frozen bin count edited ------------------------------------
    broken = relabel(freeze, "one bin count edited")
    edited = None
    for group, g in broken["groups"].items():
        for b in g["bins"]:
            if b["hit"]:
                b["count"] += 1
                edited = f"{group}.{b['id']}"
                break
        if edited:
            break
    check(f"frozen bin count edited ({edited}) -> rejected",
          b3.check(broken, reg=reg, man=man), edited)

    # ---- 7. the reachable block itself -----------------------------------------
    # Reported on 098d6c5: the reachable block was only checked "if present",
    # and an unknown bin id scored as a zero-count bin, so all three of these
    # passed.  Re-verification now recomputes both denominators from the
    # declared bin list, the per-bin counts and the approved exclusion set.
    broken = relabel(freeze, "reachable raw hit zeroed")
    broken["reachable"]["raw"]["hit"] = 0
    check("reachable raw hit 54 -> 0 (pct kept) -> rejected",
          b3.check(broken, reg=reg, man=man), "reachable.raw.hit")

    broken = relabel(freeze, "unreachable id replaced by a nonexistent bin")
    unb = broken["reachable"]["proven_unreachable"]
    victim = sorted(unb)[0]
    unb["stall_phase.99"] = unb.pop(victim)
    check("unreachable id replaced by stall_phase.99 -> rejected",
          b3.check(broken, reg=reg, man=man), "stall_phase.99")

    broken = relabel(freeze, "reachable block deleted")
    del broken["reachable"]
    check("reachable block deleted -> rejected",
          b3.check(broken, reg=reg, man=man), "no reachable block")

    broken = relabel(freeze, "reachable denominator edited")
    broken["reachable"]["over_reachable_targets"]["total"] = 56
    check("reachable denominator 54 -> 56 -> rejected",
          b3.check(broken, reg=reg, man=man), "over_reachable_targets.total")

    broken = relabel(freeze, "unreachable set emptied")
    broken["reachable"]["proven_unreachable"] = {}
    check("unreachable set emptied -> rejected",
          b3.check(broken, reg=reg, man=man), "omits")

    broken = relabel(freeze, "overall hit_bins edited")
    broken["overall"]["hit_bins"] = 56
    check("overall hit_bins edited -> rejected",
          b3.check(broken, reg=reg, man=man), "overall.hit_bins")

    # ---- 8. a run that is self-consistent but names a tree that is not here -
    # This one is not invented: it happened, by editing a fingerprinted tool
    # after the run.  Every row and the manifest agreed on the old digest, so
    # only a comparison against the inputs on disk can catch it.
    reg6 = copy.deepcopy(reg)
    for r in reg6["cases"]:
        r["fingerprint"] = "d" * 64
    man6 = copy.deepcopy(man)
    if isinstance(man6.get("fingerprint"), dict):
        man6["fingerprint"]["digest"] = "d" * 64
    else:
        man6["fingerprint"] = "d" * 64
    built = b3.build(reg=reg6, man=man6)
    results.append(("run fingerprint is not the tree's -> NOT FROZEN",
                    built["verdict"] == "NOT FROZEN"
                    and any("on disk" in f for f in built["faults"]),
                    f"verdict={built['verdict']} faults={built['faults'][:1]}"))
    foreign = copy.deepcopy(freeze)
    foreign["inputs"]["fingerprint"] = "d" * 64
    check("record naming a foreign tree -> rejected",
          b3.check(foreign, reg=reg6, man=man6), "on disk")

    bad = [r for r in results if not r[1]]
    for label, ok, detail in results:
        print(f"  {'ok ' if ok else 'BAD'} {label:<52} {detail}")
    print(f"\n  {len(results) - len(bad)}/{len(results)} checks passed")
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main())