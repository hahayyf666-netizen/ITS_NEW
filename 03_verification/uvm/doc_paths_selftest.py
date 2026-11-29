"""Check every claim the README makes about b3_freeze.py's failure paths.

Three paths, each exercised on a temporary OUT directory so this round's run/ is
never read or written:

  1. no run/REGRESSION.json                 -> "no REGRESSION.json", exit 1
  2. REGRESSION.json present, UCDBs absent  -> missing-UCDB problems, FREEZE BROKEN, exit 1
  3. inputs on disk changed                 -> "the record describes a different
                                               tree" among the problems, FREEZE BROKEN, exit 1

Path 3 is produced by patching tree_fingerprint() in memory to a different value,
which is what a changed source file would look like to check().
"""
import io
import json
import shutil
import sys
import tempfile
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import b3_freeze  # noqa: E402

real_out = b3_freeze.OUT
real_tree = b3_freeze.tree_fingerprint


def run_check():
    buf = io.StringIO()
    with redirect_stdout(buf):
        rc = b3_freeze.main(["--check"])
    return rc, buf.getvalue()


results = []


def path1():
    tmp = Path(tempfile.mkdtemp(prefix="b3_p1_"))
    try:
        b3_freeze.OUT = tmp
        rc, text = run_check()
        results.append(("path1 empty OUT: exit 1 and the exact message",
                        rc == 1 and "no REGRESSION.json; run the regression first"
                        in text))
        results.append(("path1 never reaches the record comparison",
                        "FREEZE" not in text))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def path2():
    tmp = Path(tempfile.mkdtemp(prefix="b3_p2_"))
    try:
        for name in ("REGRESSION.json", "RUN_MANIFEST.json"):
            shutil.copy(real_out / name, tmp / name)
        b3_freeze.OUT = tmp
        rc, text = run_check()
        results.append(("path2 missing UCDBs: exit 1 and FREEZE BROKEN",
                        rc == 1 and "FREEZE BROKEN" in text))
        results.append(("path2 names the missing UCDB class",
                        "UCDB(s) missing for planned case(s)" in text))
        results.append(("path2 does NOT claim a different tree",
                        "different tree" not in text))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def path3():
    tmp = Path(tempfile.mkdtemp(prefix="b3_p3_"))
    try:
        for name in ("REGRESSION.json", "RUN_MANIFEST.json"):
            shutil.copy(real_out / name, tmp / name)
        b3_freeze.OUT = tmp
        b3_freeze.tree_fingerprint = lambda *a, **k: "0" * 64
        rc, text = run_check()
        results.append(("path3 changed inputs: exit 1 and FREEZE BROKEN",
                        rc == 1 and "FREEZE BROKEN" in text))
        results.append(("path3 says the record describes a different tree",
                        "the record describes a different tree" in text))
    finally:
        b3_freeze.tree_fingerprint = real_tree
        shutil.rmtree(tmp, ignore_errors=True)


path1()
path2()
path3()
b3_freeze.OUT = real_out

rc, text = run_check()
results.append(("real OUT still FREEZE INTACT",
                rc == 0 and "FREEZE INTACT" in text))

bad = [r for r in results if not r[1]]
for label, ok in results:
    print(f"  {'ok ' if ok else 'BAD'} {label}")
print(f"\n  {len(results) - len(bad)}/{len(results)} checks passed")
sys.exit(0 if not bad else 1)