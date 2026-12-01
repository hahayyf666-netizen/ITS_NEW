
from collections import Counter
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MATRIX_DIR = ROOT / "05_audit/current/27/step12d_engineering"
TRANSFORM_MATRIX = MATRIX_DIR / "LEGAL_TRANSFORM_MATRIX.json"
LFNST_MATRIX = MATRIX_DIR / "LFNST_CASE_MATRIX.json"
ENGINEERING = ROOT / "03_verification/step12d_engineering"
CANONICAL = ROOT / "03_verification/output/canonical_matrices.json"

CONFIG_GROUPS = {"transform_config": 169, "lfnst_config": 200}


def manifest():
    transform = json.loads(TRANSFORM_MATRIX.read_text(encoding="utf-8"))
    active = json.loads(LFNST_MATRIX.read_text(encoding="utf-8"))["active_cases"]
    codes = {"DCT2": 0, "DST7": 1, "DCT8": 2}

    def decode(row):
        w, h = row["width"], row["height"]
        hor, ver = [codes[row["tr_type_" + axis]] for axis in ("hor", "ver")]
        idx, tr_set = row["lfnst_idx"], row.get("lfnst_tr_set_idx", 0)
        if (w not in (4, 8, 16, 32, 64) or h not in (4, 8, 16, 32, 64)
                or w == 64 and hor or h == 64 and ver
                or idx not in (0, 1, 2) or not 0 <= tr_set < 4
                or idx and (hor or ver) or not idx and tr_set):
            raise ValueError(f"invalid configuration: {row}")
        return w | h << 7 | hor << 14 | ver << 16 | tr_set << 18 | idx << 20

    config = {}
    for group, rows in (("transform_config", transform["lfnst_off"]["tuples"]),
                        ("lfnst_config", active)):
        ordered = sorted((decode(row), row) for row in rows)
        if len({key for key, _ in ordered}) != CONFIG_GROUPS[group] or len(ordered) != CONFIG_GROUPS[group]:
            raise ValueError(f"{group}: invalid configuration key set")
        config[group] = [
            {"id": i, "descriptor": f"{key:06x}", **row,
             "source_scope": ("active_engineering_profile" if group == "lfnst_config" else
                              "contest_same_type_shape" if row["tr_type_hor"] == row["tr_type_ver"]
                              else "engineering_mixed_axes")}
            for i, (key, row) in enumerate(ordered)
        ]
    if {int(row["descriptor"], 16) for row in config["lfnst_config"]} != {
            decode(row) for row in transform["lfnst_on"]["tuples"]}:
        raise ValueError("Transform and LFNST matrices disagree")
    scope = Counter(row["source_scope"] for row in config["transform_config"])
    if scope != {"contest_same_type_shape": 57, "engineering_mixed_axes": 112}:
        raise ValueError(f"unexpected source scopes: {scope}")
    return config


def prepare(out):
    """Emit static dense IDs and directed vectors without changing the sweep."""
    out.mkdir(parents=True, exist_ok=True)
    manifest_data = manifest()
    (out / "COVERAGE_CONFIGS.json").write_text(
        json.dumps(manifest_data, indent=2) + "\n", encoding="utf-8")
    sv = []
    for group, rows in manifest_data.items():
        sv.append(f"function automatic int {group}_id(logic [21:0] descriptor);")
        sel = "{descriptor[21:20], 2'b0, descriptor[17:0]}" if group == "transform_config" else "descriptor"
        sv.append(f"    case ({sel})")
        sv += [f"        22'h{row['descriptor']}: return {row['id']};" for row in rows]
        sv += ["        default: return -1;", "    endcase", "endfunction"]
    (out / "its_cov_config_ids.svh").write_text("\n".join(sv) + "\n", encoding="ascii")

    sys.path.insert(0, str(ENGINEERING))
    from validate_gate_c_model import inverse_2d, load_json, output_beats, LFNST_INPUT_SCAN
    from generate_gate_c_hdl_vectors import pack_beat

    canon = load_json(CANONICAL)
    vectors = [(4, 4, 0, []), (4, 4, 0, [(0, 0)]), (4, 4, 0, [(0, 512)]),
               (64, 4, 0, [(0, 512), (3 * 64 + 31, 1024)])]
    lrow = canon["lfnst"]["16"]["0"]["1"][0]
    for sign in (1, -1):
        vectors.append((32, 4, 0, [(i, 32767 if sign > 0 else -32768) for i in range(128)]))
        vectors.append((4, 4, 1, sorted(
            (row * 4 + col, 32767 if sign * lrow[k] > 0 else -32768)
            for k, (row, col) in enumerate(LFNST_INPUT_SCAN[:8]))))
    words = [str(len(vectors))]
    for w, h, idx, points in vectors:
        coeffs = [[0] * w for _ in range(h)]
        for address, value in points:
            row, col = divmod(address, w)
            coeffs[row][col] = value
        beats = output_beats(inverse_2d(coeffs, w, h, 0, 0, 0, idx, canon), "SAT10")
        words.append(f"{w | h << 7 | idx << 20:06x} {len(points)} {len(beats)}")
        words.extend(f"{address} {value}" for address, value in points)
        words.extend(f"{pack_beat(beat):010x}" for beat in beats)
    (out / "coverage_v2_vectors.txt").write_text("\n".join(words) + "\n", encoding="ascii")

