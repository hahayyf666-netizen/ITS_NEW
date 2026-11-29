#!/usr/bin/env python
"""Classify this round's code-coverage gaps.

Three questions, and one scope statement that has to come first:

    scope   Every number below is the `-du=unified_its_wrapper` view: one design
            unit, every instance of it OR-ed by vcover.  A bin that is uncovered
            in that view is uncovered for the design unit as a whole, so
            `global_gap` is true for every row of this round's list.  Nothing
            here uses the whole-design (per-instance) view, where a zero can be
            one cold instance rather than a real gap.  The two views are not
            comparable and are never mixed in one count.

    1. Which RTL routine does each uncovered statement/branch belong to?  A gap
       inside a function that nothing calls is dead code; a gap inside an
       always_comb is missing stimulus or a structurally unreachable path.

    2. Which lines did the D1 directed suite cover that this UVM regression does
       not?  Those are the gaps that are actually this testbench's fault.

    3. What changed against the D8 snapshot?  D8_GAPS.csv is a frozen copy of
       the earlier baseline; it is read, never written, so the comparison stays
       traceable in both directions.

Inputs are this round's own evidence: run/UVM_GAPS.csv comes from
cov_extract_gaps.py, which derives it from run/uvm_merged.ucdb and refuses if
that database is not the one run/COVERAGE_CODE.json describes.
"""
from __future__ import annotations

import csv
import json
import os
import re
import sys
from collections import defaultdict
from pathlib import Path

BASE = Path(__file__).resolve().parent
RUN = BASE / "run"
RTL = BASE.parents[1] / "02_rtl" / "rtl" / "unified_its_wrapper.sv"
ROUND_CSV = RUN / "UVM_GAPS.csv"
ROUND_JSON = RUN / "UVM_GAPS.json"
D8_CSV = BASE / "D8_GAPS.csv"
# The D1 directed suite lives outside this repo; when it is not checked out,
# the D1 comparison is skipped and said out loud rather than silently empty.
D1_CSV = Path(os.environ.get("ITS_D1_GAPS")
              or (BASE.parents[2] / "closure_audit" / "d1" / "GAPS.csv"))

FUNC_OPEN = re.compile(r"^\s*(?:automatic\s+|static\s+)*function\b")
TASK_OPEN = re.compile(r"^\s*task\b")
# The name is the identifier in front of the argument list, on the `function`
# line or on a continuation of it.  A blanket "last identifier before a
# semicolon" lookahead grabs body text instead - it labelled coeff_base() as
# "0()" because line 845 begins "{2'd0,7'd4}: coeff_base = 0;".
SIG_CALL = re.compile(r"([A-Za-z_]\w*)\s*\(")
SIG_NAME = re.compile(r"([A-Za-z_]\w*)\s*;")
ALWAYS = re.compile(r"^\s*(always_ff|always_comb|always_latch|always)\b")
INITIAL = re.compile(r"^\s*initial\b")


def routine_name(lines: list[str], i: int) -> str | None:
    """Name of the routine opened at line index i, or None."""
    sig = " ".join(lines[i:i + 4])
    m = SIG_CALL.search(sig)
    if m and m.group(1) not in ("function", "task", "automatic", "static"):
        return m.group(1)
    m = SIG_NAME.search(sig)
    if m and m.group(1) not in ("function", "task", "automatic", "static"):
        return m.group(1)
    return None


def routine_map(path: Path) -> dict[int, str]:
    """line number -> enclosing routine label.

    Function/task signatures wrap across lines in this RTL, so the name is not
    on the `function` line itself; look ahead a few lines for it.
    """
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    owner: dict[int, str] = {}
    stack: list[str] = []
    i = 0
    while i < len(lines):
        raw = lines[i]
        ln = i + 1
        if FUNC_OPEN.match(raw) or TASK_OPEN.match(raw):
            name = routine_name(lines, i)
            stack.append(f"{name}()" if name else f"anonymous@{ln}")
            owner[ln] = stack[-1]
            i += 1
            continue
        if re.match(r"^\s*endfunction|^\s*endtask", raw):
            if stack:
                stack.pop()
            owner[ln] = stack[-1] if stack else "<top>"
            i += 1
            continue
        if ALWAYS.match(raw):
            stack.append(f"always@{ln}")
            owner[ln] = stack[-1]
            i += 1
            continue
        if INITIAL.match(raw):
            stack.append(f"initial@{ln}")
            owner[ln] = stack[-1]
            i += 1
            continue
        if re.match(r"^\s*end\b", raw) and stack and stack[-1].startswith(("always@", "initial@")):
            stack.pop()
        owner[ln] = stack[-1] if stack else "<top>"
        i += 1
    return owner


def load(path: Path) -> list[dict]:
    with open(path, encoding="utf-8-sig") as fh:
        return list(csv.DictReader(fh))


def global_only(rows: list[dict]) -> list[dict]:
    """Rows that are uncovered for the whole design unit.

    Both the round list and the snapshots carry a `global_gap` column.  In the
    round list it is true by construction (the report is -du scoped); in the
    older snapshots it distinguishes a whole-DU gap from one cold instance.
    Keeping the filter explicit is the point: an instance-level row must never
    be counted as a design-unit gap.
    """
    return [r for r in rows
            if str(r.get("global_gap", "")).strip().lower() == "true"]


def main() -> int:
    if not ROUND_CSV.exists():
        print(f"missing {ROUND_CSV}; run cov_extract_gaps.py first")
        return 1
    prov = json.loads(ROUND_JSON.read_text(encoding="utf-8")) \
        if ROUND_JSON.exists() else {}

    owner = routine_map(RTL)
    src = RTL.read_text(encoding="utf-8", errors="replace").splitlines()
    uvm = global_only(load(ROUND_CSV))
    d8_raw = load(D8_CSV) if D8_CSV.exists() else []
    d8 = global_only(d8_raw)
    d1 = global_only(load(D1_CSV)) if D1_CSV.exists() else []

    print("=== scope ===")
    print(f"  this round : {ROUND_CSV.relative_to(BASE.parents[1])}  "
          f"{len(uvm)} gap row(s)")
    if prov:
        merged = (prov.get("merged_ucdb") or {}).get("sha256", "")[:16]
        print(f"  derived from: run/uvm_merged.ucdb {merged} "
              f"from {prov.get('input_count')} input UCDB(s)")
        print(f"  vcover scope: {prov.get('scope')}")
        print(f"  global_gap   : {prov.get('global_gap')}")
    print(f"  D8 snapshot: {D8_CSV.name}  {len(d8_raw)} row(s), {len(d8)} global "
          f"(frozen baseline, read only)")
    if d1:
        print(f"  D1 set     : {D1_CSV}  {len(d1)} row(s), global only")
    else:
        print(f"  D1 set     : unavailable at {D1_CSV}; "
              f"the D1 comparison below is skipped")

    print("\n=== UVM gap count by type ===")
    by_type = defaultdict(int)
    for r in uvm:
        by_type[r["coverage_type"]] += 1
    for k, v in sorted(by_type.items()):
        print(f"  {k:<12} {v}")

    print("\n=== uncovered statements grouped by enclosing routine ===")
    stmt = [r for r in uvm if r["coverage_type"] == "Statement"]
    groups = defaultdict(list)
    for r in stmt:
        groups[owner.get(int(r["line"]), "?")].append(int(r["line"]))
    for name, lines in sorted(groups.items(), key=lambda kv: -len(kv[1])):
        print(f"  {name:<28} {len(lines):>4}   lines {min(lines)}-{max(lines)}")

    print("\n=== branches by routine ===")
    br = [r for r in uvm if r["coverage_type"] == "Branch"]
    bg = defaultdict(list)
    for r in br:
        bg[owner.get(int(r["line"]), "?")].append(int(r["line"]))
    for name, lines in sorted(bg.items(), key=lambda kv: -len(kv[1])):
        print(f"  {name:<28} {len(lines):>4}   lines {min(lines)}-{max(lines)}")

    if d1:
        d1_stmt = {int(r["line"]) for r in d1 if r["coverage_type"] == "Statement"}
        d1_branch = {int(r["line"]) for r in d1 if r["coverage_type"] == "Branch"}
        uvm_stmt_lines = {int(r["line"]) for r in stmt}
        uvm_br_lines = {int(r["line"]) for r in br}

        only_uvm = sorted(uvm_stmt_lines - d1_stmt)
        print("\n=== statements this round misses that D1 covered (true TB gaps) ===")
        print(f"  {len(only_uvm)} line(s)")
        for ln in only_uvm:
            text = src[ln - 1].strip()[:78] if 0 < ln <= len(src) else ""
            print(f"    {ln:>5}  [{owner.get(ln,'?'):<24}] {text}")

        only_uvm_br = sorted(uvm_br_lines - d1_branch)
        print("\n=== branches this round misses that D1 covered ===")
        print(f"  {len(only_uvm_br)} line(s): {only_uvm_br[:40]}")

        print("\n=== both flows miss (dead or structurally unreachable candidates) ===")
        print(f"  statements: {len(uvm_stmt_lines & d1_stmt)}")
        print(f"  branches:   {len(uvm_br_lines & d1_branch)}")

    if d8_raw:
        d8_stmt = {int(r["line"]) for r in d8 if r["coverage_type"] == "Statement"}
        d8_branch = {int(r["line"]) for r in d8 if r["coverage_type"] == "Branch"}
        cur_stmt = {int(r["line"]) for r in stmt}
        cur_branch = {int(r["line"]) for r in br}
        print("\n=== against the D8 snapshot ===")
        if not d8_stmt and not d8_branch:
            # Every row of that snapshot is an instance-level miss (global_gap
            # false), so none of it is a gap in the -du view this round uses.
            # Diffing the two would compare two different scopes.
            print(f"  D8_GAPS.csv holds {len(d8_raw)} instance-level row(s) and no "
                  f"global row: it is not comparable with this round's -du list "
                  f"and is kept as the earlier baseline only")
        else:
            print(f"  statements: D8 {len(d8_stmt)}, round {len(cur_stmt)}, "
                  f"closed {sorted(d8_stmt - cur_stmt)[:20] or '-'}, "
                  f"new {sorted(cur_stmt - d8_stmt)[:20] or '-'}")
            print(f"  branches  : D8 {len(d8_branch)}, round {len(cur_branch)}, "
                  f"closed {sorted(d8_branch - cur_branch)[:20] or '-'}, "
                  f"new {sorted(cur_branch - d8_branch)[:20] or '-'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())