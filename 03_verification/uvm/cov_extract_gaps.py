#!/usr/bin/env python
"""Itemise this round's code-coverage gaps from the merged UCDB.

The classification script needs one row per uncovered statement and branch, with
a line number it can attribute to an RTL routine.  That list has to be produced
from the databases this round actually merged - not from a copy left over from an
earlier baseline - so this script derives it from `run/v2/uvm_merged.ucdb` and
writes the provenance next to it.

Scope, stated because two different ones exist and they are not comparable:

    -du=unified_its_wrapper   one design unit, every instance of it OR-ed
                              together by vcover.  A zero count here therefore
                              means "no instance ever covered it", which is what
                              `global_gap=True` records.  This is the same scope
                              as D8_CODE_COVERAGE.json and D8_GAPS.csv.

    whole design (no -du)     every instance reported separately.  A zero count
                              there may be one cold instance, not a real gap.
                              Nothing in this file uses that scope.

Provenance is not optional: the run/v2/COVERAGE_CODE.json written by
run_regress.py coverage names the 25 input UCDBs with their hashes and the merged
database with its hash.  If the merged file on disk is not the one that record
describes, this script refuses to produce a gap list rather than label the gaps
with the wrong inputs.
"""
from __future__ import annotations

import csv
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
from run_its_uvm import OUT as RUN
RTL = BASE.parents[1] / "02_rtl" / "rtl" / "unified_its_wrapper.sv"
VCOVER = Path(r"D:\software\Modelsim\win64\vcover.exe")
DUT = "unified_its_wrapper"

DETAIL = RUN / "coverage_uvm_details.txt"
ROUND_CSV = RUN / "UVM_GAPS.csv"
ROUND_JSON = RUN / "UVM_GAPS.json"

SECTION = re.compile(r"^=+(\w+) Details=+\s*$")
FILE_LINE = re.compile(r"^\s*File (.+?)\s*$")
# vcover prints a zero-count statement as "line item" with an empty count column.
STMT_ZERO = re.compile(r"^\s*(\d+)\s+(\d+)\s*$")
# A branch block prints the guard's own count, then one row per numbered item,
# then - for a compound condition - an unnumbered "All False Count" bin.  The
# numbered items and the all-false bin are the bins; the incoming count is not.
COUNT_IN = re.compile(r"^\s*(\d+)\s+\*\*\*0\*\*\*\s+Count coming in to \w+\s*$")
BRANCH_ITEM = re.compile(r"^\s*(\d+)\s+(\d+)\s+\*\*\*0\*\*\*\s*$")
ALL_FALSE = re.compile(r"^\s*\*\*\*0\*\*\*\s+All\s+False\s+Count\s*$")
TOTALS = re.compile(r"^\s*(Statements|Branches)\s+(\d+)\s+(\d+)\s+(\d+)\s")


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def provenance() -> dict:
    """What the merge used, and whether the file on disk still matches."""
    rec_path = RUN / "COVERAGE_CODE.json"
    if not rec_path.exists():
        raise SystemExit(f"missing {rec_path}; run the coverage stage first")
    rec = json.loads(rec_path.read_text(encoding="utf-8"))
    merged = RUN / "uvm_merged.ucdb"
    if not merged.exists():
        raise SystemExit(f"missing {merged}")
    got = sha256(merged)
    want = (rec.get("merged") or {}).get("sha256")
    if got != want:
        raise SystemExit(f"{merged} is {got[:16]}, the merge record says "
                         f"{(want or 'nothing')[:16]}; regenerate the coverage "
                         f"report instead of labelling gaps with stale inputs")
    return {"merged_ucdb": {"file": "run/v2/uvm_merged.ucdb", "sha256": got,
                            "bytes": merged.stat().st_size},
            "input_ucdbs": rec.get("ucdb_sha256") or [],
            "input_count": rec.get("ucdbs"),
            "ignored_in_ucdb_dir": rec.get("ignored_in_ucdb_dir") or [],
            "metrics": rec.get("metrics") or {}}


def run_vcover(merged: Path) -> None:
    """Ask for the uncovered items only (-zeros), with per-line detail."""
    cmd = [str(VCOVER), "report", "-details", "-zeros", f"-du={DUT}",
           "-output", str(DETAIL), str(merged)]
    proc = subprocess.run(cmd, cwd=str(BASE), capture_output=True, text=True)
    tail = (proc.stdout or proc.stderr or "").strip().splitlines()[-1:] or [""]
    print(f"[gaps] vcover report -details -zeros -> exit={proc.returncode} {tail[0]}")
    if proc.returncode != 0 or not DETAIL.exists():
        raise SystemExit("vcover could not produce the detail report")


def dut_totals() -> dict[str, tuple[int, int, int]]:
    """(items, hits, misses) per metric, from the -du report the merge wrote."""
    rpt = RUN / "coverage_uvm_dut.txt"
    if not rpt.exists():
        raise SystemExit(f"missing {rpt}; the merge report is the cross-check")
    out: dict[str, tuple[int, int, int]] = {}
    # vcover labels the rows in the plural ("Branches"); the detail sections and
    # the CSV use the singular.  Normalise here so the two can be compared.
    label = {"Branches": "Branch", "Statements": "Statement"}
    for line in rpt.read_text(encoding="utf-8", errors="replace").splitlines():
        m = TOTALS.match(line)
        if m:
            out[label[m.group(1)]] = (int(m.group(2)), int(m.group(3)),
                                      int(m.group(4)))
    return out


def parse_details(src: list[str]) -> tuple[list[dict], dict]:
    """One row per uncovered bin, straight from the -zeros report."""
    rows: list[dict] = []
    kind = None
    last_line = None
    block_line = None
    for raw in DETAIL.read_text(encoding="utf-8", errors="replace").splitlines():
        m = SECTION.match(raw.strip())
        if m:
            kind = m.group(1)
            continue
        if kind not in ("Statement", "Branch"):
            continue
        if FILE_LINE.match(raw):
            continue

        if kind == "Statement":
            r = STMT_ZERO.match(raw)
            if not r:
                continue
            line, item, bin_kind = int(r.group(1)), int(r.group(2)), "statement"
        else:
            r = COUNT_IN.match(raw)
            if r:
                block_line = last_line = int(r.group(1))
                continue
            r = BRANCH_ITEM.match(raw)
            if r:
                line, item, bin_kind = int(r.group(1)), int(r.group(2)), "branch"
                block_line = last_line = line
            else:
                r = ALL_FALSE.match(raw)
                if not r:
                    continue
                # The all-false bin carries no line of its own: it belongs to
                # the block whose guard line was printed just above it.
                if block_line is None:
                    block_line = last_line
                if block_line is None:
                    continue
                line, item, bin_kind = block_line, 0, "all_false"

        text = src[line - 1].strip() if 0 < line <= len(src) else ""
        rows.append({"design_unit": DUT,
                     "coverage_type": kind,
                     "line": line,
                     "item": item,
                     "bin_kind": bin_kind,
                     "count": 0,
                     # -zeros plus -du scope: the bin was never hit by any
                     # instance of the design unit, i.e. a gap for the design
                     # unit as a whole, not for one cold instance.
                     "global_gap": True,
                     "scope": f"-du={DUT}",
                     "source_text": text})
    return rows, {}


def main() -> int:
    prov = provenance()
    run_vcover(RUN / "uvm_merged.ucdb")
    src = RTL.read_text(encoding="utf-8", errors="replace").splitlines()
    rows, seen = parse_details(src)
    if not rows:
        raise SystemExit("the -zeros detail report contained no gap rows")

    # The gap rows and the -du totals must agree, per metric.  If they do not,
    # the parser is wrong and the list would be a plausible-looking lie.
    totals = dut_totals()
    gaps_by_type: dict[str, int] = {}
    for r in rows:
        gaps_by_type[r["coverage_type"]] = gaps_by_type.get(r["coverage_type"], 0) + 1
    mismatched = []
    for kind, count in gaps_by_type.items():
        expect = (totals.get(kind) or (0, 0, None))[2]
        if expect != count:
            mismatched.append(f"{kind}: {count} rows vs {expect} misses")
    if mismatched:
        raise SystemExit("gap rows disagree with the -du totals: "
                         + "; ".join(mismatched))

    fields = ["design_unit", "coverage_type", "line", "item", "bin_kind", "count",
              "global_gap", "scope", "source_text"]
    with open(ROUND_CSV, "w", encoding="utf-8", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=fields)
        w.writeheader()
        w.writerows(rows)

    by_type = {k: {"items": v[0], "hits": v[1], "gaps": v[2]}
               for k, v in sorted(totals.items())}

    prov.update({
        "generated_by": "03_verification/uvm/cov_extract_gaps.py",
        "detail_report": DETAIL.name,
        "scope": f"-du={DUT} (instances OR-ed; a zero count is a gap for the "
                 f"whole design unit)",
        "global_gap": "uncovered under -du scope (-zeros report)",
        "cross_check": "row count per metric equals the misses in "
                       "run/v2/coverage_uvm_dut.txt",
        "sections_itemised": sorted(gaps_by_type),
        "sections_not_itemised": ["Condition", "Expression"],
        "gaps": len(rows),
        "by_type": by_type,
    })
    ROUND_JSON.write_text(json.dumps(prov, indent=2, ensure_ascii=False),
                          encoding="utf-8")

    print(f"[gaps] {len(rows)} uncovered item(s) -> {ROUND_CSV.name}")
    for t in sorted(by_type):
        print(f"[gaps]   {t:<11} {by_type[t]['gaps']:>4} uncovered of "
              f"{by_type[t]['items']:>4} items")
    print(f"[gaps] scope {prov['scope']}")
    print(f"[gaps] merged {prov['merged_ucdb']['sha256'][:16]} from "
          f"{prov['input_count']} input UCDB(s); rows match the -du totals")
    return 0


if __name__ == "__main__":
    sys.exit(main())