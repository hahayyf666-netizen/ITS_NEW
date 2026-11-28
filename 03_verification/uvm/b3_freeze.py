"""B3: freeze the functional-coverage record of one regression.

Reads what the run itself wrote - never a hand-copied number - and refuses to
produce a freeze record unless the evidence is complete:

  * every planned case ran and passed;
  * every row carries the same input fingerprint, and it is the fingerprint of
    the tree this file is being generated from;
  * every artefact still hashes to what the manifest recorded;
  * the bin list a run reports is exactly the bin list the groups define: no
    extra identifier, no missing one.  This is the check that a frozen per-bin
    table depends on - a table frozen over a different bin set is not a
    baseline.

Usage:
    python b3_freeze.py            write B3_FREEZE.json
    python b3_freeze.py --check    re-verify a written freeze against the run
"""
import hashlib
import json
import subprocess
import sys
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import run_regress as rr

OUT = rr.OUT
FREEZE = HERE / "B3_FREEZE.json"

# Bin names, for a record a human can read without the covergroup source.
BIN_NAMES = {
    "out_rail": {0: "neg_rail", 1: "mid", 2: "pos_rail"},
    "clip_signed10": {0: "over", 1: "under"},
    "backpressure": {0: "depth0", 1: "depth1", 2: "depth2", 3: "depth3plus"},
    "stall_phase": {0: "scrub", 1: "fill", 2: "lfnst", 3: "compute",
                    4: "output", 5: "none"},
    "lfnst_mode": {0: "off", 1: "set1", 2: "set2"},
    "lfnst_idx": {0: "idx0", 1: "idx1", 2: "idx2", 3: "idx3"},
}

GROUP_NOTES = {
    "out_rail": "one sample per output beat lane, on the clamped 10-bit word",
    "clip_signed10": "one sample per H result lane, on the pre-clip signed16 lane; "
                     "a different population from out_rail",
    "stall_phase": "4 of 6 bins reachable in this regression; lfnst and compute "
                   "measured zero hits, constructive-unreachability proof pending",
}

MISS_NOTES = {
    ("stall_phase", "2"): "measured zero hits; structural unreachability not yet "
                          "proven, so the bin stays in the denominator",
    ("stall_phase", "3"): "measured zero hits; structural unreachability not yet "
                          "proven, so the bin stays in the denominator",
}


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def git(*args):
    try:
        return subprocess.run(["git", *args], cwd=HERE, capture_output=True,
                              text=True, check=False).stdout.strip()
    except OSError:
        return ""


def load_run():
    reg = json.loads((OUT / "REGRESSION.json").read_text(encoding="utf-8"))
    man = json.loads((OUT / "RUN_MANIFEST.json").read_text(encoding="utf-8"))
    return reg, man


def bin_list_check(rows):
    """Every run must report exactly the bins its groups define."""
    problems = []
    for row in rows:
        cov = row.get("coverage") or {}
        name = row.get("name", "?")
        for group, ids in rr.CG_BIN_IDS.items():
            if group not in cov:
                # A case that produced no beats legitimately reports nothing.
                if row.get("fields", {}).get("beats", 0):
                    problems.append(f"{name}: group {group} missing")
                continue
            got = set(cov[group])
            illegal = sorted(got - ids)
            absent = sorted(ids - got)
            if illegal:
                problems.append(f"{name}: {group} reports undefined bin(s) {illegal}")
            if absent:
                problems.append(f"{name}: {group} omits declared bin(s) {absent}")
        for group in cov:
            if group not in rr.CG_BIN_IDS:
                problems.append(f"{name}: unknown group {group}")
    return problems


def merged_counts(rows):
    counts = {}
    for row in rows:
        for group, hits in (row.get("coverage") or {}).items():
            acc = counts.setdefault(group, {})
            for binn, n in hits.items():
                acc[binn] = acc.get(binn, 0) + n
    return counts


def ucdb_record():
    # stage_coverage_merge() writes run/uvm_merged.ucdb; the per-case files stay
    # in run/ucdb/.  Both are recorded, because the merged file is only evidence
    # together with the inputs it was merged from.
    per_case = sorted((OUT / "ucdb").glob("*.ucdb"))
    merged = OUT / "uvm_merged.ucdb"
    rec = {"per_case_files": len(per_case)}
    if merged.exists():
        rec["merged"] = {"path": "run/uvm_merged.ucdb",
                         "sha256": sha256(merged),
                         "bytes": merged.stat().st_size}
    else:
        rec["merged"] = None
        rec["note"] = "run the coverage stage to produce it"
    return rec


def build():
    reg, man = load_run()
    rows = reg["cases"]
    faults = []

    planned = man.get("planned_cases") or []
    if len(rows) != len(planned):
        faults.append(f"{len(rows)} rows but {len(planned)} planned cases")
    not_pass = [r["name"] for r in rows if r["status"] != "PASS"]
    if not_pass:
        faults.append(f"not PASS: {not_pass}")

    fps = {r.get("fingerprint") for r in rows}
    if len(fps) != 1:
        faults.append(f"rows carry {len(fps)} different fingerprints: {sorted(fps)}")
    fingerprint = next(iter(fps), "unrecorded")
    man_fp = man.get("fingerprint")
    if isinstance(man_fp, dict):
        man_fp = man_fp.get("digest")
    if man_fp and man_fp != fingerprint:
        faults.append(f"manifest fingerprint {man_fp} != rows {fingerprint}")

    drift = reg.get("artifact_drift") or []
    if drift:
        faults.append(f"artifact drift: {drift}")

    evidence = (reg.get("merged_coverage") or {}).get("_evidence") or {}
    for problem in evidence.get("problems", []):
        faults.append(f"coverage evidence: {problem}")

    faults.extend(bin_list_check(rows))

    counts = merged_counts(rows)
    groups = {}
    for group, ids in rr.CG_BIN_IDS.items():
        hits = counts.get(group, {})
        bins = []
        for binn in sorted(ids, key=lambda x: (len(x), x)):
            n = hits.get(binn, 0)
            entry = {"id": binn, "count": n, "hit": n > 0}
            name = BIN_NAMES.get(group, {}).get(
                int(binn) if binn.isdigit() else -1)
            if name:
                entry["name"] = name
            bins.append(entry)
        hit_bins = sum(1 for b in bins if b["hit"])
        g = {"total_bins": len(ids), "hit_bins": hit_bins,
             "pct": round(100.0 * hit_bins / len(ids), 2),
             "bins": bins}
        if group in GROUP_NOTES:
            g["note"] = GROUP_NOTES[group]
        groups[group] = g

    total_bins = sum(g["total_bins"] for g in groups.values())
    total_hit = sum(g["hit_bins"] for g in groups.values())

    misses = []
    for group, g in groups.items():
        for b in g["bins"]:
            if not b["hit"]:
                m = {"group": group, "bin": b["id"], "count": b["count"]}
                if "name" in b:
                    m["name"] = b["name"]
                note = MISS_NOTES.get((group, b["id"]))
                if note:
                    m["note"] = note
                misses.append(m)

    artifacts = {}
    for r in rows:
        art = r.get("artifact")
        if art:
            p = Path(art["path"])
            try:
                p = p.relative_to(rr.ROOT.parent)
            except ValueError:
                pass
            artifacts[r["name"]] = {
                "path": str(p).replace("\\", "/"),
                "sha256": art["sha256"]}

    freeze = {
        "label": "B3 functional-coverage freeze",
        "generated_at": datetime.now().isoformat(timespec="seconds"),
        "generated_by": "03_verification/uvm/b3_freeze.py",
        "git": {"branch": git("rev-parse", "--abbrev-ref", "HEAD"),
                "commit": git("rev-parse", "HEAD"),
                # Untracked files are excluded on purpose: this record is
                # generated before it is committed, so counting itself as dirt
                # would make every honest freeze look dirty.
                "status_porcelain": git("status", "--porcelain",
                                        "--untracked-files=no")},
        "inputs": {"fingerprint": fingerprint,
                   "manifest": "run/RUN_MANIFEST.json",
                   "regression": "run/REGRESSION.json"},
        "run": {"planned": len(planned), "executed": len(rows),
                "pass": len(rows) - len(not_pass)},
        "denominator": {"groups": len(groups), "bins": total_bins},
        "overall": {"hit_bins": total_hit, "total_bins": total_bins,
                    "pct": round(100.0 * total_hit / total_bins, 2)},
        "bin_list": {"ok": not [f for f in faults if "bin(" in f or "group" in f],
                     "problems": [f for f in faults if "bin(" in f
                                  or "group" in f]},
        "groups": groups,
        "misses": misses,
        "ucdb": ucdb_record(),
        "artifacts": {"count": len(artifacts), "per_case": artifacts},
        "faults": faults,
        "verdict": "FROZEN" if not faults else "NOT FROZEN",
    }
    return freeze


def check(freeze):
    """Re-verify a written freeze against the current run on disk."""
    reg, _ = load_run()
    rows = reg["cases"]
    faults = []
    if freeze["inputs"]["fingerprint"] not in {
            r.get("fingerprint") for r in rows}:
        faults.append("the frozen fingerprint is not the fingerprint on disk")
    counts = merged_counts(rows)
    for group, g in freeze["groups"].items():
        for b in g["bins"]:
            now = counts.get(group, {}).get(b["id"], 0)
            if now != b["count"]:
                faults.append(f"{group}.{b['id']}: frozen {b['count']} but the "
                              f"run says {now}")
    for name, art in freeze["artifacts"]["per_case"].items():
        p = Path(art["path"])
        if not p.is_absolute():
            p = rr.ROOT.parent / p
        if not p.exists():
            faults.append(f"{name}: artefact missing")
        elif sha256(p) != art["sha256"]:
            faults.append(f"{name}: artefact sha256 differs")
    return faults


def main(argv):
    if not (OUT / "REGRESSION.json").exists():
        print("[b3] no REGRESSION.json; run the regression first")
        return 1
    if "--check" in argv:
        if not FREEZE.exists():
            print("[b3] no B3_FREEZE.json to check")
            return 1
        freeze = json.loads(FREEZE.read_text(encoding="utf-8"))
        faults = check(freeze)
        for f in faults:
            print(f"[b3]   {f}")
        print(f"[b3] {'FREEZE INTACT' if not faults else 'FREEZE BROKEN'}")
        return 0 if not faults else 1

    freeze = build()
    FREEZE.write_text(json.dumps(freeze, indent=2) + "\n", encoding="utf-8")

    print(f"[b3] fingerprint {freeze['inputs']['fingerprint']}")
    print(f"[b3] run {freeze['run']['pass']}/{freeze['run']['planned']} PASS")
    print(f"[b3] bin list: {'ok' if freeze['bin_list']['ok'] else 'PROBLEM'}")
    for p in freeze["bin_list"]["problems"]:
        print(f"[b3]   {p}")
    print(f"[b3] denominator {freeze['denominator']['groups']} groups / "
          f"{freeze['denominator']['bins']} bins")
    print(f"[b3] overall {freeze['overall']['hit_bins']}/"
          f"{freeze['overall']['total_bins']} = {freeze['overall']['pct']}%")
    for group, g in freeze["groups"].items():
        print(f"[b3]   {group:<14} {g['hit_bins']:>2}/{g['total_bins']:<2} "
              f"{g['pct']:6.2f}%")
    for m in freeze["misses"]:
        print(f"[b3]   miss {m['group']}.{m['bin']} "
              f"({m.get('name', '?')}) count={m['count']}")
    u = freeze["ucdb"]["merged"]
    print(f"[b3] ucdb merged: {u['path']} {u['bytes']} B {u['sha256'][:16]}..."
          if u else "[b3] ucdb merged: absent")
    for f in freeze["faults"]:
        print(f"[b3]   FAULT {f}")
    print(f"[b3] {freeze['verdict']} -> {FREEZE.name}")
    return 0 if freeze["verdict"] == "FROZEN" else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))