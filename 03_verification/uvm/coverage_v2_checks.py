
"""Run supplemental independent RTL fixtures and the partial-X/Z counterexample."""

import hashlib
import importlib.util
import json
from pathlib import Path
import re
import shutil
import sys
from time import time_ns

import run_its_uvm as ms


def run(cmd, log, work, timeout=120):
    rc, _ = ms.run(cmd, log, work, timeout)
    return rc, log.read_text(encoding="utf-8", errors="replace")


def require_clean(cmd, log, work):
    rc, text = run(cmd, log, work)
    if rc or re.search(r"\*\* (?:Fatal|Error):", text):
        raise RuntimeError(f"tool failed: {log}")
    return text


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save(path, data):
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def independent_fixtures():
    audit = (ms.REPO / "05_audit/current/106_verification_hardening_20261104/snapshot")
    spec = importlib.util.spec_from_file_location("closure_judge", audit / "run/closure_runner.py")
    judge = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(judge)
    out = ms.OUT / f"fixtures_{time_ns()}"
    results = {}
    for suite, (module, _, _) in judge.SUITES.items():
        for mode in ("normal", "synthesis"):
            key = f"{suite}_{mode}"
            work = out / key
            rom = work / "03_verification/sim"
            rom.mkdir(parents=True)
            for name in ("rom_coeffs.hex", "lfnst_coeffs.hex", "lfnst_packed_coeffs.hex"):
                shutil.copy2(ms.REPO / "02_rtl/rtl" / name, rom / name)
            fixtures = audit / "fixtures"
            if suite == "P2":
                for name in ("p2_stim.hex", "p2_sat.hex", "p2_low.hex"):
                    shutil.copy2(fixtures / name, work / name)
            sources = [ms.REPO / "02_rtl/rtl" / name for name in judge.RTL]
            sources.append(fixtures / f"{module}.sv")
            require_clean([ms.VLIB, "work"], work / "vlib.log", work)
            defines = ["+define+SYNTHESIS"] if mode == "synthesis" else []
            require_clean([ms.VLOG, "-sv", *defines, *sources], work / "compile.log", work)
            sim = work / "simulation.log"
            rc, log = run([ms.VSIM, "-batch", "-t", "1ps", "-do",
                           "run -all; quit -f", f"work.{module}"], sim, work)
            ok = judge.assess(suite, log, rc)
            results[key] = {"ok": ok, "log": sim.relative_to(ms.OUT).as_posix(),
                            "sha256": sha(sim), "input_sha256": {
                                p.relative_to(ms.REPO).as_posix(): sha(p) for p in sources}}
            print(f"{key}: {'PASS' if ok else 'FAIL'}", flush=True)
    save(out / "RESULTS.json", results)
    print(out, flush=True)
    return all(item["ok"] for item in results.values())


def partial_xz():
    out = ms.OUT / f"xz_ab_{time_ns()}"
    out.mkdir()
    interface, package = [out / source.name for source in ms.SRC[:2]]
    shutil.copy2(ms.SRC[0], interface)
    original = ms.SRC[1].read_text(encoding="utf-8")
    mutant, replacements = re.subn(r"\$isunknown\(vif\.dbg_h_lane([0-3])\)",
                                   r"not_two_state(vif.dbg_h_lane\1)", original)
    if replacements != 4:
        raise RuntimeError("expected four full-width checks in the monitor")
    require_clean([ms.VLIB, "work"], out / "vlib.log", out)
    results = {}
    for label, source in (("actual", original), ("truncating_mutant", mutant)):
        package.write_text(source, encoding="utf-8")
        require_clean([ms.VLOG, "-sv", "+define+UVM_NO_DPI", f"+incdir+{ms.UVM}",
                       f"+incdir+{ms.OUT}", ms.UVM / "uvm_pkg.sv", interface, package,
                       ms.HERE / "b2_xz_selftest_tb.sv"], out / f"{label}_compile.log", out)
        path = out / f"{label}.log"
        log = require_clean([ms.VSIM, "-batch", "-t", "1ps", "+UVM_NO_DPI", "+SCEN=h_x_case",
                             "-do", "run -all; quit -f", "work.b2_xz_selftest_tb"], path, out)
        if "ITS_B2XZ_RAN scen=h_x_case" not in log or "x_h=2" not in log:
            raise RuntimeError(f"missing scenario or excluded lane count: {path}")
        results[label] = {"h_error_count": log.count("[ITS_H_DATA_X] H result carries an unknown"),
                          "log": path.relative_to(ms.OUT).as_posix(), "sha256": sha(path)}
    save(ms.OUT / "V2_XZ_NEGATIVE_CONTROL.json", results)
    print(json.dumps(results, indent=2))
    return results["actual"]["h_error_count"] == 1 and results["truncating_mutant"]["h_error_count"] == 0


if __name__ == "__main__":
    checks = {"fixtures": independent_fixtures, "xz": partial_xz}
    if len(sys.argv) != 2 or sys.argv[1] not in checks:
        sys.exit("Usage: coverage_v2_checks.py {fixtures|xz}")
    sys.exit(0 if checks[sys.argv[1]]() else 1)

