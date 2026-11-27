"""Does the recorded H sample belong to the H result it claims?

Two questions, kept apart:

  1. the sampling edge.  The four pre-clip lanes and horizontal_result_fire come
     out of the same combinational cone, so they describe one cycle - provided
     they are sampled at the same instant.  The TB records both the #1step
     sample and the same four signals one picosecond later, i.e. after the edge
     has been processed.  If the two agree everywhere, the recording cannot tell
     us anything about the edge; if they differ, then which of them the DUT
     acted on is decidable, and it is decidable without trusting either one:
     the k-th fire's clipped lanes must equal the k-th emitted output word,
     because the wrapper writes final_adapter(kernel_out_data[lane]) into the
     bank that the k-th output word reads back.

  2. the bins.  The covergroups' boundaries are checked against the values in
     the record, so a mis-ordered or off-by-one bin cannot hide behind a
     plausible percentage.
"""

import sys
from pathlib import Path

POS_RAIL = 511
NEG_RAIL = -512


def clip10(v):
    """final_adapter() in the wrapper, for one signed 16-bit lane."""
    if v > POS_RAIL:
        return POS_RAIL
    if v < NEG_RAIL:
        return NEG_RAIL
    return v


def rail_bin(v):
    """out_rail's three bins on a 10-bit signed value."""
    if v == NEG_RAIL:
        return "neg_rail"
    if v == POS_RAIL:
        return "pos_rail"
    assert NEG_RAIL < v < POS_RAIL, f"{v} is outside the 10-bit range"
    return "mid"


def clip_bin(v):
    """clip_signed10's two bins on a pre-clip 16-bit value."""
    if v > POS_RAIL:
        return "over"
    if v < NEG_RAIL:
        return "under"
    return None


def parse(path):
    """Rows from the TB audit.  X/Z fields are counted, not crashed on: an
    undriven tap is a fact about the run, and the judge reports it."""
    fires, posts, outs, raws = [], {}, [], []
    stats = {"h_rows": 0, "x_rows": 0, "x_fire": 0}

    def num(text):
        return int(text) if text.lstrip("-").isdigit() else None

    for line in Path(path).read_text(encoding="utf-8").splitlines():
        p = line.strip().split(",")
        if not p or p[0] in ("", "\ufeff"):
            continue
        kind = p[0]
        if kind == "H":
            stats["h_rows"] += 1
            t = num(p[1])
            fire = p[2]
            lanes = [num(x) for x in p[3:7]]
            if fire in ("x", "z"):
                stats["x_fire"] += 1
                continue
            if t is None or any(v is None for v in lanes):
                stats["x_rows"] += 1
                continue
            if int(fire):
                fires.append((t, tuple(lanes)))
        elif kind == "HP":
            t = num(p[1])
            lanes = [num(x) for x in p[2:6]]
            if t is not None and all(v is not None for v in lanes):
                posts[t] = tuple(lanes)
        elif kind == "O":
            # O rows carry the DUT's own output_index in field 2.
            t = num(p[1])
            lanes = [num(x) for x in p[3:7]]
            if t is not None and all(v is not None for v in lanes):
                outs.append((t, tuple(lanes)))
        elif kind == "R":
            # Raw, clocking-block-free reader: the same view the UVM monitor
            # has, and the only one that also covers the edge $finish lands on.
            t = num(p[1])
            lanes = [num(x) for x in p[4:8]]
            if (t is not None and p[2] == "1" and p[3] == "1"
                    and all(v is not None for v in lanes)):
                raws.append((t, tuple(lanes)))
    return fires, posts, outs, raws, stats


def boundary_selftest():
    """The bins at their boundaries, before any DUT record is involved."""
    faults = []
    cases = [(511, "pos_rail", None), (512, "pos_rail", "over"),
             (510, "mid", None), (-512, "neg_rail", None),
             (-513, "neg_rail", "under"), (-511, "mid", None),
             (0, "mid", None), (32767, "pos_rail", "over"),
             (-32768, "neg_rail", "under")]
    for v16, want_rail, want_clip in cases:
        clipped = clip10(v16)
        if rail_bin(clipped) != want_rail:
            faults.append(f"clip({v16})={clipped} lands in {rail_bin(clipped)}, "
                          f"expected {want_rail}")
        if clip_bin(v16) != want_clip:
            faults.append(f"clip_bin({v16})={clip_bin(v16)}, expected {want_clip}")
    return faults


def judge(path, min_differing=1):
    fires, posts, outs, raws, stats = parse(path)
    faults = []
    table = {"fires": len(fires), "outputs": len(raws),
             "x_fire_rows": stats["x_fire"], "x_lane_rows": stats["x_rows"]}

    if not fires:
        return {"table": table, "failures": ["no H-result fire in the record"]}

    # The two readers must agree wherever both recorded the same edge.  The
    # clocking-block reader cannot see the edge $finish lands on, so the plain
    # reader is the one that carries the last beat of every TU.
    outs_by_t = dict(outs)
    agree = disagree = 0
    for t, word in raws:
        if t in outs_by_t:
            if outs_by_t[t] == word:
                agree += 1
            else:
                disagree += 1
    table["cb_vs_raw_agree"] = agree
    table["cb_vs_raw_disagree"] = disagree
    if disagree:
        faults.append(f"{disagree} edge(s) where the clocking-block read and the "
                      f"plain read disagree; one of the two is not the value the "
                      f"DUT acts on")

    if len(fires) != len(raws):
        faults.append(f"{len(fires)} H results but {len(raws)} output words; the "
                      f"positional pairing needs one word per H result")

    # 1. the association: clipped fire lanes == the emitted word, in order.
    mism = []
    for k, ((t, pre), (to, word)) in enumerate(zip(fires, raws)):
        got = tuple(clip10(v) for v in pre)
        if got != word:
            mism.append((k, t, got, word))
    table["paired"] = min(len(fires), len(raws))
    table["mismatches"] = len(mism)
    for k, t, got, word in mism[:3]:
        faults.append(f"H result {k} at t={t}: clipped lanes {got} but the output "
                      f"word carries {word}")

    # 2. the record has to be able to tell the two sampling points apart.
    differing = [(a, b) for a, b in zip(fires, fires[1:]) if a[1] != b[1]]
    table["adjacent_differing"] = len(differing)
    if len(differing) < min_differing:
        faults.append(f"only {len(differing)} adjacent H result(s) differ; a record "
                      f"where every neighbour is identical cannot show which cycle "
                      f"the sample came from")

    # 3. The record must be able to tell a pre-edge sample from a post-edge one.
    #    Measured fact about this DUT: the pre-clip lanes are a one-cycle pulse
    #    at fire time and read all zero after the edge, so a sample taken after
    #    the edge would carry zeros rather than the result.  Count how many fire
    #    cycles actually show that difference; if none do, a record could not
    #    distinguish the two sampling points and would prove nothing.
    distinct = zeroed = 0
    for t, pre in fires:
        post = posts.get(t)
        if post is None:
            continue
        if post != pre:
            distinct += 1
        if all(v == 0 for v in post):
            zeroed += 1
    table["post_edge_observed"] = distinct
    table["post_edge_all_zero"] = zeroed
    if not distinct:
        faults.append("no fire cycle has a post-edge read that differs from its "
                      "own sample; the record cannot show which instant was read")

    # 4. the bins, computed from the record rather than from the covergroup.
    rail = {"neg_rail": 0, "mid": 0, "pos_rail": 0}
    clip = {"over": 0, "under": 0}
    for _, word in raws:
        for lane in word:
            rail[rail_bin(lane)] += 1
    for _, pre in fires:
        for lane in pre:
            b = clip_bin(lane)
            if b:
                clip[b] += 1
    table["out_rail"] = rail
    table["clip_signed10"] = clip

    return {"table": table, "failures": faults}


def main(argv):
    path = argv[1] if len(argv) > 1 else None
    print("[b2] boundary selftest", flush=True)
    faults = boundary_selftest()
    print(f"[b2]   {'ok' if not faults else 'FAILED'}: 511/512, 510, "
          f"-512/-513, extremes", flush=True)
    for f in faults:
        print(f"[b2]     {f}", flush=True)
    if path is None:
        return 1 if faults else 0

    res = judge(path)
    t = res["table"]
    print(f"[b2] record: {t.get('fires')} H results, {t.get('outputs')} output "
          f"words, {t.get('paired')} paired", flush=True)
    print(f"[b2]   adjacent H results that differ: {t.get('adjacent_differing')}",
          flush=True)
    print(f"[b2]   fire cycles whose post-edge read differs from the sample: "
          f"{t.get('post_edge_observed')} (all-zero after the edge: "
          f"{t.get('post_edge_all_zero')})", flush=True)
    print(f"[b2]   lane mismatches: {t.get('mismatches')}", flush=True)
    if "out_rail" in t:
        print(f"[b2]   out_rail bins   {t['out_rail']}", flush=True)
        print(f"[b2]   clip_signed10   {t['clip_signed10']}", flush=True)
    for f in res["failures"]:
        print(f"[b2]   {f}", flush=True)
    print(f"[b2] {'PASSED' if not (faults or res['failures']) else 'FAILED'}",
          flush=True)
    return 1 if (faults or res["failures"]) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))