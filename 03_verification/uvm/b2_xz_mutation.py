"""One-off mutation test: does the rail_x counterexample actually discriminate?

Removes the unknown-lane guard from the rail path, reruns only rail_x, and shows
the counts a two-state classifier produces.  Restores the package afterwards and
recompiles, so the working tree is unchanged either way.
"""
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_regress as rr
import run_its_uvm as env_mod
import b1_grant_audit as b1
import b2_xz_selftest as xz

PKG = Path(__file__).resolve().parent / "its_uvm_pkg.sv"
BAK = PKG.with_suffix(".sv.mutation_backup")

GUARD = """                if ($isunknown(item.data[i*10 +: 10])) begin
                    x_lanes_out++;
                    continue;
                end
"""


def main():
    src = PKG.read_text(encoding="utf-8")
    assert GUARD in src, "guard anchor missing"
    shutil.copy2(PKG, BAK)
    try:
        PKG.write_text(src.replace(GUARD, "", 1), encoding="utf-8")
        print("[mut] guard removed from the rail path", flush=True)
        b1.compile_sources()
        rc, log, text, c = xz.run_scen("rail_x")
        print(f"[mut] rail_x with the guard removed: {c}", flush=True)
        two_state = c is not None and (c["neg"], c["mid"], c["pos"],
                                       c["x_out"]) == (1, 2, 1, 0)
        print(f"[mut] reproduces the two-state defect (1 neg / 2 mid / 1 pos, "
              f"nothing excluded): {two_state}", flush=True)
        return 0 if two_state else 1
    finally:
        shutil.copy2(BAK, PKG)
        BAK.unlink()
        print("[mut] package restored", flush=True)
        b1.compile_sources()


if __name__ == "__main__":
    sys.exit(main())