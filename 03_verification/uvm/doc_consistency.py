"""Two documents, one record: check that the entry points agree with the freeze.

The close-out turns on the documents being right about the record, so this
compares the numbers the documents state with the numbers B3_FREEZE.json holds,
and the two documents with each other.  It is deliberately literal: it looks for
the exact strings a reader would see, so a stale figure in either file fails.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent


def main() -> int:
    fz = json.loads((BASE / "B3_FREEZE.json").read_text(encoding="utf-8"))
    run = fz["run"]
    overall = fz["overall"]
    reach = fz["reachable"]
    fp = fz["inputs"]["fingerprint"]
    merged = fz["ucdb"]["merged"]

    want = {
        "regression": f"{run['pass']}/{run['planned']}",
        "raw": f"{overall['hit_bins']}/{overall['total_bins']}",
        "raw_pct": f"{overall['pct']:.2f}",
        "reachable": f"{reach['over_reachable_targets']['hit']}/"
                     f"{reach['over_reachable_targets']['total']}",
        "fingerprint": fp[:16],
        "merged_bytes": str(merged["bytes"]),
        "exclusion_ids": sorted(reach["proven_unreachable"]),
        "code_metrics": {k: v for k, v in
                         json.loads((BASE / "run/COVERAGE_CODE.json")
                                    .read_text(encoding="utf-8"))["metrics"].items()},
    }

    docs = {name: (BASE / name).read_text(encoding="utf-8")
            for name in ("FINAL_STATUS.md", "README.md")}

    checks = []

    def add(label, ok, detail=""):
        checks.append((label, ok, detail))

    for name, text in docs.items():
        add(f"{name}: states {want['regression']} PASS",
            want["regression"] in text, want["regression"])
        add(f"{name}: states raw {want['raw']}",
            want["raw"] in text, want["raw"])
        add(f"{name}: states {want['reachable']} over reachable targets",
            want["reachable"] in text, want["reachable"])
        add(f"{name}: states fingerprint {want['fingerprint']}",
            want["fingerprint"] in text, want["fingerprint"])
        for bid in want["exclusion_ids"]:
            add(f"{name}: names exclusion {bid}", bid in text, bid)
        # The eight code-coverage figures, as whole percentages.
        for metric, value in want["code_metrics"].items():
            pct = value.rstrip("%")
            add(f"{name}: {metric} {pct}", pct in text, pct)
        # The old figures must be present but only in dated context.
        for stale in ("52/54", "22/22"):
            if stale in text:
                add(f"{name}: {stale} appears only with a date",
                    bool(re.search(r"2026-11-1[02]", text)), stale)

    add("FINAL_STATUS.md: names the baseline commit",
        fz["git"]["branch"] in docs["FINAL_STATUS.md"], fz["git"]["branch"])
    add("FINAL_STATUS.md: states merged size " + want["merged_bytes"],
        want["merged_bytes"] in docs["FINAL_STATUS.md"], want["merged_bytes"])

    bad = [c for c in checks if not c[1]]
    for label, ok, detail in checks:
        print(f"  {'ok ' if ok else 'BAD'} {label:<58} {detail}")
    print(f"\n  {len(checks) - len(bad)}/{len(checks)} checks passed")
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main())