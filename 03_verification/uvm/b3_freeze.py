"""B3: freeze the functional-coverage record of one regression, and re-verify it.

The record is only worth something if a damaged one cannot be produced and a
damaged one cannot pass.  So generation and re-verification share one body of
checks (identity_problems / ucdb_problems / bin_list_check), and both are fed
the run records rather than reaching for globals, which is also what makes the
counterexamples in b3_freeze_selftest.py possible without touching the repo.

What is checked, in both directions:

  * the planned case list, the executed rows and the artefact rows correspond
    one to one: each planned case appears exactly once, no extra row, no
    duplicate name, every row PASS;
  * every row carries one and the same input fingerprint, and the manifest
    agrees with the rows;
  * every artefact still hashes to what the manifest recorded;
  * the 25 input UCDBs and the merged UCDB are bound to this run's case list by
    name, and each one is re-hashed - not just the merged one;
  * the bin list a run reports is exactly the bin list the groups define.

A failure in any of these means NOT FROZEN when generating, and a non-empty
problem list when re-verifying.

Usage:
    python b3_freeze.py            write B3_FREEZE.json
    python b3_freeze.py --check    re-verify a written freeze against the run
"""
import copy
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
UCDB_DIR = "run/ucdb"
MERGED_UCDB = "run/uvm_merged.ucdb"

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
    "stall_phase": "4 of 6 bins are reachable; lfnst and compute are proven "
                   "structurally unreachable in A_STALL_UNREACHABILITY.md and stay "
                   "in the raw denominator (54/56 raw, 54/54 over reachable targets)",
}

MISS_NOTES = {
    ("stall_phase", "2"): "measured zero hits, and structurally unreachable: the "
                          "LFNST engine cannot be started while output is active "
                          "(A_STALL_UNREACHABILITY.md section 3).  Kept in the raw "
                          "denominator.",
    ("stall_phase", "3"): "measured zero hits, and structurally unreachable: no new "
                          "kernel run can be admitted while output is active "
                          "(A_STALL_UNREACHABILITY.md section 2).  Kept in the raw "
                          "denominator.",
}

# Bins proven unreachable by construction rather than merely unhit.  They are not
# removed from the denominator; they are reported separately, and if one of them
# is ever sampled the record says so instead of quietly re-scoring.
PROVEN_UNREACHABLE = {
    "stall_phase.2": "A_STALL_UNREACHABILITY.md section 3 (lfnst_busy)",
    "stall_phase.3": "A_STALL_UNREACHABILITY.md section 2 (kernel_busy)",
}

REACHABLE_NOTE = ("the raw denominator is unchanged; reclaiming these bins as hits "
                  "would require sampling them, which would contradict the proof")


def bin_count(counts, key):
    group, binn = key.split(".", 1)
    return counts.get(group, {}).get(binn, 0)


def reachable_from_counts(counts):
    """Recompute both denominators from the declared bins and the counts.

    One implementation, used to write the record and to re-verify it.  The
    exclusion set is the approved constant, never the record's own claim, and
    the counts are the run's - so a record cannot carry a hit count, an id or a
    denominator that its bins and the approved set do not produce.
    """
    total = hit = 0
    for group, ids in rr.CG_BIN_IDS.items():
        for binn in ids:
            total += 1
            if counts.get(group, {}).get(binn, 0) > 0:
                hit += 1
    approved = sorted(k for k in PROVEN_UNREACHABLE if not bin_count(counts, k))
    reach_total = total - len(approved)
    return {
        "raw": {"hit": hit, "total": total, "pct": round(100.0 * hit / total, 2)},
        "proven_unreachable": {k: PROVEN_UNREACHABLE[k] for k in approved},
        "over_reachable_targets": {
            "hit": hit, "total": reach_total,
            "pct": round(100.0 * hit / reach_total, 2) if reach_total else 0.0},
        "note": REACHABLE_NOTE,
    }


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def rel_to_workspace(path):
    """Repository-relative form of a path, the same shape artefacts use."""
    p = Path(path)
    try:
        return str(p.relative_to(rr.ROOT.parent)).replace('\\', '/')
    except ValueError:
        return str(p).replace('\\', '/')


def resolve(path):
    """Absolute path for a recorded, repository-relative one."""
    p = Path(path)
    return p if p.is_absolute() else rr.ROOT.parent / p


def git(*args):
    try:
        return subprocess.run(["git", *args], cwd=HERE, capture_output=True,
                              text=True, check=False).stdout.strip()
    except OSError:
        return ""


def load_run(out=None):
    out = Path(out or OUT)
    reg = json.loads((out / "REGRESSION.json").read_text(encoding="utf-8"))
    man = json.loads((out / "RUN_MANIFEST.json").read_text(encoding="utf-8"))
    return reg, man


def manifest_fingerprint(man):
    fp = man.get("fingerprint")
    return fp.get("digest") if isinstance(fp, dict) else fp


def identity_problems(reg, man, verify_disk=True, root=None):
    """Planned cases, executed rows and artefacts must correspond one to one.

    Counting rows is not enough: a record built from 25 rows where one planned
    case was overwritten by a duplicate has the right length and the wrong
    content, and a name-keyed artefact table then quietly loses the missing
    case.  Every correspondence is therefore checked by name.
    """
    problems = []
    root = Path(root or rr.ROOT.parent)
    rows = reg.get("cases") or []
    planned = man.get("planned_cases") or []

    # The manifest stores the planned cases as bare names; dicts are accepted
    # too so the check does not depend on that encoding.
    pnames = [c if isinstance(c, str) else c.get("name") for c in planned]
    rnames = [r.get("name") for r in rows]
    if len(pnames) != len(set(pnames)):
        dup = sorted({n for n in pnames if pnames.count(n) > 1})
        problems.append(f"planned case list repeats {dup}")
    if len(rnames) != len(set(rnames)):
        dup = sorted({n for n in rnames if rnames.count(n) > 1})
        problems.append(f"the run repeats case(s) {dup}")
    if not pnames:
        problems.append("the manifest lists no planned cases")

    missing = [n for n in pnames if n not in set(rnames)]
    extra = [n for n in rnames if n not in set(pnames)]
    if missing:
        problems.append(f"planned case(s) with no executed row: {missing}")
    if extra:
        problems.append(f"executed row(s) that were not planned: {extra}")
    if len(rows) != len(pnames):
        problems.append(f"{len(rows)} executed rows for {len(pnames)} planned cases")

    not_pass = [r.get("name") for r in rows if r.get("status") != "PASS"]
    if not_pass:
        problems.append(f"case(s) not PASS: {not_pass}")

    fps = {r.get("fingerprint") for r in rows}
    if len(fps) != 1:
        problems.append(f"rows carry {len(fps)} different fingerprints: "
                        f"{sorted(fps)}")
    man_fp = manifest_fingerprint(man)
    if not man_fp:
        problems.append("the manifest records no fingerprint")
    elif fps and man_fp not in fps:
        problems.append(f"manifest fingerprint {man_fp} is not the fingerprint any "
                        f"row carries ({sorted(fps)})")

    # Artefacts: one per case, unique path, hash still true on disk.
    seen_paths, seen_names = {}, set()
    for r in rows:
        name = r.get("name")
        art = r.get("artifact")
        if not art:
            problems.append(f"{name}: no artefact recorded")
            continue
        seen_names.add(name)
        rel = art.get("path")
        if rel in seen_paths:
            problems.append(f"{name}: artefact path {rel} is also claimed by "
                            f"{seen_paths[rel]}")
        seen_paths[rel] = name
        if not verify_disk:
            continue
        p = Path(rel)
        if not p.is_absolute():
            p = root / p
        if not p.exists():
            problems.append(f"{name}: artefact {rel} is missing")
        elif sha256(p) != art.get("sha256"):
            problems.append(f"{name}: artefact {rel} sha256 differs from the "
                            f"manifest")
    if len(seen_names) != len(pnames):
        problems.append(f"{len(seen_names)} artefact(s) for {len(pnames)} planned "
                        f"case(s)")
    return problems


def ucdb_problems(planned_names, out=None, expected=None, verify_disk=True):
    """Bind the per-case UCDBs to the case list, and check the merged one.

    The merged database is only evidence together with the inputs it came from,
    so 'the merged hash matches' alone is not enough: the set of per-case files
    has to be the planned set, each hash true, and the merged record has to claim
    exactly that many inputs.
    """
    problems = []
    out = Path(out or OUT)

    have = sorted(p.name for p in (out / "ucdb").glob("*.ucdb"))
    expect_files = sorted(f"{n}.ucdb" for n in planned_names)
    if have != expect_files:
        missing = [f for f in expect_files if f not in have]
        extra = [f for f in have if f not in expect_files]
        if missing:
            problems.append(f"UCDB(s) missing for planned case(s): {missing}")
        if extra:
            problems.append(f"UCDB(s) with no planned case: {extra}")

    merged = out / "uvm_merged.ucdb"
    if verify_disk and not merged.exists():
        problems.append(f"the merged UCDB {MERGED_UCDB} is missing")

    if expected is not None:
        # Re-verifying a written record: it has to describe this run.
        exp_files = sorted(x.get("case") for x in (expected.get("per_case") or []))
        if exp_files != sorted(planned_names):
            problems.append(f"the frozen record binds UCDB(s) {exp_files[:4]}"
                            f"{'...' if len(exp_files) > 4 else ''} but the run "
                            f"has {sorted(planned_names)[:4]}"
                            f"{'...' if len(planned_names) > 4 else ''}")
        for entry in (expected.get("per_case") or []):
            p = resolve(entry.get("path") or "")
            if not p.exists():
                problems.append(f"{entry.get('case')}: UCDB {entry.get('path')} "
                                f"is missing")
            elif sha256(p) != entry.get("sha256"):
                problems.append(f"{entry.get('case')}: UCDB sha256 differs from "
                                f"the frozen value")
        m = expected.get("merged") or {}
        if not m:
            problems.append("the frozen record has no merged UCDB entry")
        else:
            mp = resolve(m.get("path") or "")
            if not mp.exists():
                problems.append(f"merged UCDB {m.get('path')} is missing")
            elif sha256(mp) != m.get("sha256"):
                problems.append("merged UCDB sha256 differs from the frozen value")
            if m.get("inputs") != len(planned_names):
                problems.append(f"the frozen merged UCDB claims {m.get('inputs')} "
                                f"inputs, the run has {len(planned_names)}")
    return problems


def ucdb_record(planned_names, out=None):
    out = Path(out or OUT)
    per_case = []
    for name in sorted(planned_names):
        p = out / "ucdb" / f"{name}.ucdb"
        entry = {"case": name, "path": rel_to_workspace(p)}
        if p.exists():
            entry["sha256"] = sha256(p)
            entry["bytes"] = p.stat().st_size
        else:
            entry["missing"] = True
        per_case.append(entry)
    merged = out / "uvm_merged.ucdb"
    rec = {"per_case": per_case}
    if merged.exists():
        rec["merged"] = {"path": rel_to_workspace(merged),
                         "sha256": sha256(merged),
                         "bytes": merged.stat().st_size,
                         "inputs": len(per_case)}
    else:
        rec["merged"] = None
        rec["note"] = "run the coverage stage to produce it"
    return rec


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


def run_fingerprint(reg):
    """The single fingerprint the run's rows carry."""
    fps = {r.get("fingerprint") for r in (reg.get("cases") or [])}
    return next(iter(fps), "unrecorded") if len(fps) == 1 else "inconsistent"


def tree_fingerprint():
    """Fingerprint of the fingerprinted inputs as they are on disk right now."""
    try:
        return rr.fingerprint().get("digest")
    except Exception:      # a fingerprinted input is missing; identity reports it
        return None


def build(reg=None, man=None, out=None, verify_disk=True):
    out = Path(out or OUT)
    if reg is None or man is None:
        reg, man = load_run(out)
    rows = reg.get("cases") or []
    planned_names = [(c if isinstance(c, str) else c.get("name"))
                          for c in (man.get("planned_cases") or [])]

    faults = list(identity_problems(reg, man, verify_disk=verify_disk))
    faults.extend(ucdb_problems(planned_names, out, verify_disk=verify_disk))

    # The rows agree with the manifest, but do they describe the tree that is
    # actually here?  A record can be internally consistent and still name a
    # fingerprint the inputs no longer produce - that happened once, when a tool
    # was edited after the run.  The fingerprint is only worth something if the
    # inputs on disk still hash to it.
    on_disk = tree_fingerprint()
    if on_disk and run_fingerprint(reg) != on_disk:
        faults.append(f"the run's fingerprint {run_fingerprint(reg)[:16]} is not "
                      f"the fingerprint of the inputs on disk ({on_disk[:16]})")

    drift = reg.get("artifact_drift") or []
    if drift:
        faults.append(f"artifact drift: {drift}")
    evidence = (reg.get("merged_coverage") or {}).get("_evidence") or {}
    for problem in evidence.get("problems", []):
        faults.append(f"coverage evidence: {problem}")
    faults.extend(bin_list_check(rows))

    counts = merged_counts(rows)
    # A bin claimed unreachable that was nonetheless sampled means the proof is
    # wrong (or the RTL changed); the record must refuse rather than re-score.
    for key in PROVEN_UNREACHABLE:
        group, binn = key.split(".", 1)
        if counts.get(group, {}).get(binn, 0):
            faults.append(f"{key} is claimed structurally unreachable but was "
                          f"sampled {counts[group][binn]} time(s)")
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

    # A list, not a dict keyed by case name: a duplicate row must not be able to
    # replace another case's artefact silently.
    artifacts = []
    for r in rows:
        art = r.get("artifact")
        if not art:
            continue
        p = Path(art["path"])
        try:
            p = p.relative_to(rr.ROOT.parent)
        except ValueError:
            pass
        artifacts.append({"case": r.get("name"),
                          "path": str(p).replace("\\", "/"),
                          "sha256": art.get("sha256")})
    artifacts.sort(key=lambda a: a["case"] or "")

    fps = {r.get("fingerprint") for r in rows}
    fingerprint = next(iter(fps), "unrecorded")

    # Both forms of the score, computed by the same function re-verification
    # uses.  The raw denominator is not rewritten: 56/56 would only be right if
    # the two bins had actually been sampled.
    reachable = reachable_from_counts(counts)

    return {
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
        "run": {"planned": len(planned_names), "executed": len(rows),
                "pass": sum(1 for r in rows if r.get("status") == "PASS")},
        "denominator": {"groups": len(groups), "bins": total_bins},
        "overall": {"hit_bins": total_hit, "total_bins": total_bins,
                    "pct": round(100.0 * total_hit / total_bins, 2)},
        "reachable": reachable,
        "bin_list": {"ok": not bin_list_check(rows),
                     "problems": bin_list_check(rows)},
        "groups": groups,
        "misses": misses,
        "ucdb": ucdb_record(planned_names, out),
        "artifacts": {"count": len(artifacts), "per_case": artifacts},
        "faults": faults,
        "verdict": "FROZEN" if not faults else "NOT FROZEN",
    }


def artifact_map(freeze):
    """The frozen artefacts as {case: entry}, from either record shape.

    Early records stored this as a dict keyed by case name, which can silently
    lose a case when two rows collide; the current record stores a list.  Both
    are read here so an older record is measured, not skipped - a repeated case
    name shows up as a short map and is reported.
    """
    per_case = (freeze.get("artifacts") or {}).get("per_case") or []
    if isinstance(per_case, dict):
        return {name: entry for name, entry in per_case.items()}
    out = {}
    for entry in per_case:
        out[entry.get("case")] = entry
    return out


def check(freeze, reg=None, man=None, out=None, verify_disk=True):
    """Re-verify a written freeze against the run on disk.

    Uses the same identity and UCDB checks generation used, then compares the
    frozen numbers with the run: bin counts, artefact hashes, UCDB hashes, case
    counts and the fingerprint.  Nothing here trusts the record's own claims.
    """
    out = Path(out or OUT)
    if reg is None or man is None:
        reg, man = load_run(out)
    rows = reg.get("cases") or []
    planned_names = [(c if isinstance(c, str) else c.get("name"))
                          for c in (man.get("planned_cases") or [])]
    problems = list(identity_problems(reg, man, verify_disk=verify_disk))
    problems.extend(ucdb_problems(planned_names, out,
                                  expected=freeze.get("ucdb") or {},
                                  verify_disk=verify_disk))

    fps = {r.get("fingerprint") for r in rows}
    frozen_fp = (freeze.get("inputs") or {}).get("fingerprint")
    if frozen_fp not in fps:
        problems.append(f"the frozen fingerprint {frozen_fp} is not the "
                        f"fingerprint the run carries ({sorted(fps)})")
    if len(fps) != 1:
        problems.append(f"the run carries {len(fps)} fingerprints: {sorted(fps)}")
    on_disk = tree_fingerprint()
    if on_disk and frozen_fp and frozen_fp != on_disk:
        problems.append(f"the frozen fingerprint {frozen_fp[:16]} is not the "
                        f"fingerprint of the inputs on disk ({on_disk[:16]}): the "
                        f"record describes a different tree")

    run = freeze.get("run") or {}
    if run.get("planned") != len(planned_names):
        problems.append(f"the record says {run.get('planned')} planned cases, the "
                        f"manifest lists {len(planned_names)}")
    if run.get("executed") != len(rows):
        problems.append(f"the record says {run.get('executed')} executed cases, the "
                        f"run has {len(rows)}")
    n_pass = sum(1 for r in rows if r.get("status") == "PASS")
    if run.get("pass") != n_pass:
        problems.append(f"the record says {run.get('pass')} PASS, the run has "
                        f"{n_pass}")

    counts = merged_counts(rows)
    for group, g in (freeze.get("groups") or {}).items():
        for b in g.get("bins") or []:
            now = counts.get(group, {}).get(b.get("id"), 0)
            if now != b.get("count"):
                problems.append(f"{group}.{b.get('id')}: frozen "
                                f"{b.get('count')} but the run says {now}")

    frozen_arts = artifact_map(freeze)
    if len(frozen_arts) != len(planned_names):
        problems.append(f"the record freezes {len(frozen_arts)} artefacts for "
                        f"{len(planned_names)} planned cases")
    for r in rows:
        name = r.get("name")
        art = r.get("artifact")
        frozen = frozen_arts.get(name)
        if not art or not frozen:
            problems.append(f"{name}: artefact not bound in the record")
            continue
        if frozen.get("sha256") != art.get("sha256"):
            problems.append(f"{name}: artefact sha256 differs from the frozen value")

    # The two forms of the score are recomputed from the declared bin list, the
    # run's per-bin counts and the approved exclusion set, then compared field by
    # field.  Checking only the pieces the record happens to contain would let a
    # record state a hit count, an id or a denominator that nothing produces -
    # and an unknown id would quietly score as a zero-count bin.
    expected = reachable_from_counts(counts)
    frozen_reach = freeze.get("reachable")
    if not isinstance(frozen_reach, dict):
        problems.append("the record has no reachable block; both denominators must "
                        "be stated")
    else:
        for key in ("raw", "over_reachable_targets"):
            got = frozen_reach.get(key) or {}
            want = expected[key]
            for field in ("hit", "total", "pct"):
                if got.get(field) != want[field]:
                    problems.append(f"reachable.{key}.{field}: the record says "
                                    f"{got.get(field)}, the bins say {want[field]}")
        declared = {f"{g}.{b}" for g, ids in rr.CG_BIN_IDS.items() for b in ids}
        unb = frozen_reach.get("proven_unreachable")
        if not isinstance(unb, dict):
            problems.append("reachable.proven_unreachable is missing or not a map")
        else:
            stray = sorted(set(unb) - declared)
            if stray:
                problems.append(f"reachable.proven_unreachable names bin(s) no group "
                                f"declares: {stray}")
            want_unb = expected["proven_unreachable"]
            missing = sorted(set(want_unb) - set(unb))
            extra = sorted(set(unb) - set(want_unb))
            if missing:
                problems.append(f"reachable.proven_unreachable omits {missing}")
            if extra:
                problems.append(f"reachable.proven_unreachable claims {extra}, which "
                                f"the approved exclusion set does not")
            for key in sorted(set(unb) & set(want_unb)):
                if unb[key] != want_unb[key]:
                    problems.append(f"reachable.proven_unreachable[{key!r}]: evidence "
                                    f"text is not the approved one")

    # Same principle for the headline numbers: recomputed, not read back.
    denom = freeze.get("denominator") or {}
    if denom.get("bins") != expected["raw"]["total"]:
        problems.append(f"denominator.bins: the record says {denom.get('bins')}, the "
                        f"declared bin list has {expected['raw']['total']}")
    overall = freeze.get("overall") or {}
    for field, want in (("hit_bins", expected["raw"]["hit"]),
                        ("total_bins", expected["raw"]["total"]),
                        ("pct", expected["raw"]["pct"])):
        if overall.get(field) != want:
            problems.append(f"overall.{field}: the record says {overall.get(field)}, "
                            f"the bins say {want}")
    return problems


def main(argv):
    if rr.OUT == HERE / "run" / "v2":
        print("[b3] reproduce the historical freeze from commit 2325d59")
        return 1
    if not (OUT / "REGRESSION.json").exists():
        print("[b3] no REGRESSION.json; run the regression first")
        return 1
    if "--check" in argv:
        if not FREEZE.exists():
            print("[b3] no B3_FREEZE.json to check")
            return 1
        freeze = json.loads(FREEZE.read_text(encoding="utf-8"))
        problems = check(freeze)
        for p in problems:
            print(f"[b3]   {p}")
        print(f"[b3] {'FREEZE INTACT' if not problems else 'FREEZE BROKEN'}")
        return 0 if not problems else 1

    freeze = build()
    FREEZE.write_text(json.dumps(freeze, indent=2) + "\n", encoding="utf-8")

    print(f"[b3] fingerprint {freeze['inputs']['fingerprint']}")
    print(f"[b3] run {freeze['run']['pass']}/{freeze['run']['planned']} PASS, "
          f"{freeze['run']['executed']} rows")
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
    reach = freeze.get("reachable") or {}
    if reach:
        raw = reach["raw"]
        over = reach["over_reachable_targets"]
        print(f"[b3] raw {raw['hit']}/{raw['total']} = {raw['pct']}%, of which "
              f"{len(reach['proven_unreachable'])} proven unreachable")
        print(f"[b3] over reachable targets {over['hit']}/{over['total']} = "
              f"{over['pct']}%")
    n_ucdb = len(freeze["ucdb"]["per_case"])
    u = freeze["ucdb"]["merged"]
    print(f"[b3] ucdb: {n_ucdb} input file(s)"
          + (f", merged {u['bytes']} B {u['sha256'][:16]}... inputs={u['inputs']}"
             if u else ", no merged file"))
    print(f"[b3] artefacts frozen: {freeze['artifacts']['count']}")
    for f in freeze["faults"]:
        print(f"[b3]   FAULT {f}")
    print(f"[b3] {freeze['verdict']} -> {FREEZE.name}")
    return 0 if freeze["verdict"] == "FROZEN" else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))