"""One-off: run a case with +H_AUDIT and judge the recorded H samples."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_regress as rr
import b1_grant_audit as b1
import b2_h_sample as hs

b1.compile_sources()

case_name = sys.argv[1] if len(sys.argv) > 1 else "single_tu"
vfile, cases = rr.load_cases()
case = next(c for c in cases if c["name"] == case_name)
out = rr.OUT / "probe" / f"b2_h_{case_name}.csv"
out.parent.mkdir(parents=True, exist_ok=True)
if out.exists():
    out.unlink()

rec = rr.run_one(
    case, vfile, artifact_name=f"b2_probe_{case_name}",
    result_dir=rr.OUT / "probe", extra_plusargs=[f"H_AUDIT={out}"])

print(f"[b2] case {case_name}: {rec['status']}/{rec['reason']}", flush=True)
print(f"[b2] csv {out.name}: {out.stat().st_size if out.exists() else 0} bytes",
      flush=True)
res = hs.judge(str(out))
t = res["table"]
for key in ("fires", "outputs", "paired", "mismatches", "adjacent_differing",
            "post_edge_observed", "post_edge_all_zero", "x_fire_rows",
            "x_lane_rows", "out_rail", "clip_signed10"):
    if key in t:
        print(f"[b2]   {key} = {t[key]}", flush=True)
for f in res["failures"][:6]:
    print(f"[b2]   {f}", flush=True)
print(f"[b2] {'PASSED' if not res['failures'] else 'FAILED'}", flush=True)