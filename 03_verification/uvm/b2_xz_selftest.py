"""B2 reverse self-test: the numeric coverage paths must reject unknown lanes.

Runs the real its_out_coverage and its_monitor from b2_xz_selftest_tb.sv with
injected X/Z and asserts the exact counts, so a two-state lane, an unbinned
unknown or a silent exclusion cannot pass.  Also checks that each path can turn
a case red on its own.
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_regress as rr
import run_its_uvm as env_mod
import b1_grant_audit as b1

HERE = Path(__file__).resolve().parent
TB_SRC = HERE / "b2_xz_selftest_tb.sv"
TB = "work.b2_xz_selftest_tb"
LOG_DIR = rr.OUT / "logs"

COUNTS_RE = re.compile(
    r"ITS_B2XZ_COUNTS scen=(\S+) neg=(\d+) mid=(\d+) pos=(\d+) x_out=(\d+) "
    r"over=(\d+) under=(\d+) x_h=(\d+) h_results=(\d+)")


def run_scen(name):
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    log = LOG_DIR / f"b2xz_{name}.log"
    cmd = [env_mod.VSIM, "-batch", "-t", "1ps", "+UVM_NO_DPI",
           f"+SCEN={name}", "-do", "run -all; quit -f", TB]
    rc, _ = env_mod.run(cmd, log, rr.OUT, 300)
    text = log.read_text(encoding="utf-8", errors="replace")
    m = COUNTS_RE.search(text)
    counts = None
    if m:
        counts = {"scen": m.group(1), "neg": int(m.group(2)),
                  "mid": int(m.group(3)), "pos": int(m.group(4)),
                  "x_out": int(m.group(5)), "over": int(m.group(6)),
                  "under": int(m.group(7)), "x_h": int(m.group(8)),
                  "h_results": int(m.group(9))}
    return rc, rr.scan_log(log), text, counts


def main():
    # The package must be recompiled first: the self-test imports its_uvm_pkg
    # from work, and a stale library would test the previous counter set.
    b1.compile_sources()
    print("[B2XZ] compiling the reverse self-test testbench", flush=True)
    rc, _ = env_mod.run(
        [env_mod.VLOG, "-sv", "+define+UVM_NO_DPI",
         f"+incdir+{env_mod.UVM}", f"+incdir+{HERE}",
         str(TB_SRC)],
        LOG_DIR / "b2xz_compile.log", rr.OUT, 600)
    if rc != 0:
        print("  compile FAILED; see run/logs/b2xz_compile.log")
        return 1
    print("  compile ok", flush=True)

    results = []

    def check(label, ok, detail=""):
        results.append((label, ok, detail))
        print(f"  {'ok ' if ok else 'BAD'} {label:<54} {detail}", flush=True)

    # 1. the boundary neighbours, nothing unknown
    rc, log, text, c = run_scen("classic")
    check("classic: scenario executed", "ITS_B2XZ_RAN scen=classic" in text)
    check("classic: neg=1 mid=2 pos=1, no exclusions, no clip",
          c is not None and (c["neg"], c["mid"], c["pos"], c["x_out"],
                             c["over"], c["under"]) == (1, 2, 1, 0, 0, 0),
          str(c))
    check("classic: no UVM error", log["uvm_error_lines"] == 0,
          f"uvm_error_lines={log['uvm_error_lines']}")

    # 2. an output word with two unknown lanes
    rc, log, text, c = run_scen("rail_x")
    check("rail_x: scenario executed", "ITS_B2XZ_RAN scen=rail_x" in text)
    check("rail_x: neg=1 mid=0 pos=1 (unknowns not counted as mid)",
          c is not None and (c["neg"], c["mid"], c["pos"]) == (1, 0, 1), str(c))
    check("rail_x: both unknown lanes excluded", c is not None and c["x_out"] == 2,
          str(c))
    check("rail_x: excluded lanes reported on the real covergroup line",
          "x_lanes=2" in text)

    # 3. an H result with two unknown lanes
    rc, log, text, c = run_scen("clip_x")
    check("clip_x: scenario executed", "ITS_B2XZ_RAN scen=clip_x" in text)
    check("clip_x: over=1 under=1", c is not None and
          (c["over"], c["under"]) == (1, 1), str(c))
    check("clip_x: both unknown lanes excluded", c is not None and c["x_h"] == 2,
          str(c))

    # 4. the output path alone must be able to fail a case
    rc, log, text, c = run_scen("out_x_case")
    check("out_x_case: scenario executed", "ITS_B2XZ_RAN scen=out_x_case" in text)
    check("out_x_case: ITS_DATA_X raised", "ITS_DATA_X" in text)
    check("out_x_case: reported as a UVM error", log["uvm_error_lines"] > 0,
          f"uvm_error_lines={log['uvm_error_lines']}")
    check("out_x_case: beat still published, unknown lanes still excluded",
          c is not None and (c["x_out"], c["pos"], c["mid"]) == (2, 1, 1), str(c))

    # 5. the H path alone must be able to fail a case
    rc, log, text, c = run_scen("h_x_case")
    check("h_x_case: scenario executed", "ITS_B2XZ_RAN scen=h_x_case" in text)
    check("h_x_case: ITS_H_DATA_X raised", "ITS_H_DATA_X" in text)
    check("h_x_case: reported as a UVM error", log["uvm_error_lines"] > 0,
          f"uvm_error_lines={log['uvm_error_lines']}")
    check("h_x_case: unknown lanes excluded from the clip bins",
          c is not None and (c["x_h"], c["over"], c["under"], c["h_results"])
          == (2, 1, 1, 1), str(c))

    bad = [r for r in results if not r[1]]
    print(f"\n  {len(results) - len(bad)}/{len(results)} checks passed", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())