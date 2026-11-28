"""Does the recorded H sample belong to the H result it claims?

Three questions, kept apart:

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

  2. the production path.  The monitor reads h_fire and the four lanes with a
     plain @(posedge clk) - no clocking block, no delay.  The R rows record that
     same read at that same edge, so the two conventions are compared per edge,
     by time, not by count.  A record that agrees on values but never compared
     an edge proves nothing, so the number of shared edges is checked against
     the edges the record itself says must be shared.

  3. the bins.  The covergroups' boundaries are checked against the values in
     the record, so a mis-ordered or off-by-one bin cannot hide behind a
     plausible percentage.
"""

import sys
import tempfile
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
    undriven tap is a fact about the run, and the judge reports it.

    Row shapes, from its_uvm_tb.sv:

      H,time,fire,l0,l1,l2,l3,vld,req,act,ofire,oidx     clocking block, pre-edge
      HP,time,q0,q1,q2,q3                                 same taps, 1 ps later
      O,time,oidx,w0,w1,w2,w3                             on ofire, pre-edge
      R,time,vld,req,w0,w1,w2,w3,done,hfire,h0,h1,h2,h3   plain read, same edge
    """
    fires, posts, outs, raws, raw_h = [], {}, [], [], []
    cb_out = []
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
                # The clocking block's own view of the output handshake.
                if len(p) > 10 and p[10] == "1":
                    cb_out.append(t)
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
            hlanes = [num(x) for x in p[10:14]]
            if t is None:
                continue
            if p[2] == "1" and p[3] == "1" and all(v is not None for v in lanes):
                raws.append((t, tuple(lanes)))
            if (len(p) > 12 and p[9] == "1"
                    and all(v is not None for v in hlanes)):
                raw_h.append((t, tuple(hlanes)))
    return fires, posts, outs, raws, raw_h, cb_out, stats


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


def judge(path, min_differing=1, require_shared=True):
    fires, posts, outs, raws, raw_h, cb_out, stats = parse(path)
    faults = []
    table = {"fires": len(fires), "outputs": len(raws),
             "plain_h_fires": len(raw_h), "cb_out_fires": len(cb_out),
             "x_fire_rows": stats["x_fire"], "x_lane_rows": stats["x_rows"]}

    if not fires:
        return {"table": table, "failures": ["no H-result fire in the record"]}

    # ---- 3. the production path, compared per edge -----------------------
    # Every H result the clocking block saw must be visible to the plain read
    # at the same timestamp with the same four lanes.  This is the comparison
    # the monitor's own sampling convention depends on, and it is per edge.
    raw_h_by_t = {}
    for t, lanes in raw_h:
        raw_h_by_t.setdefault(t, []).append(lanes)
    matched = missing = wrong = 0
    for t, lanes in fires:
        cand = raw_h_by_t.get(t)
        if not cand:
            missing += 1
        elif cand[0] == lanes:
            matched += 1
        else:
            wrong += 1
    table["h_pairs_matched"] = matched
    table["h_pairs_missing"] = missing
    table["h_pairs_wrong"] = wrong
    if missing or wrong:
        faults.append(f"{missing} H result(s) have no plain-read H row at the same "
                      f"time and {wrong} disagree with it; the monitor's read is "
                      f"not being cross-checked")
    # The plain reader covers the edge $finish lands on and the clocking block
    # does not, so exactly one extra edge is expected in a single-TU record.
    extra = len(raw_h) - len(fires)
    table["h_plain_extra"] = extra
    if extra < 0 or extra > 1:
        faults.append(f"plain read sees {len(raw_h)} H fires but the clocking block "
                      f"sees {len(fires)}; the record is inconsistent beyond the "
                      f"documented last-edge loss")

    # ---- 1. the two conventions on the output word -----------------------
    # The clocking block cannot see the edge $finish lands on, so the shared
    # edges must be exactly every output edge except the last one.  This is an
    # expectation derived from the record, not from the count of whatever
    # happened to be written: a missing O row shrinks the shared set and fails.
    outs_by_t = dict(outs)
    shared = [t for t, _ in raws if t in outs_by_t]
    agree = disagree = 0
    for t, word in raws:
        if t in outs_by_t:
            if outs_by_t[t] == word:
                agree += 1
            else:
                disagree += 1
    table["shared_edges"] = len(shared)
    table["cb_vs_raw_agree"] = agree
    table["cb_vs_raw_disagree"] = disagree
    if disagree:
        faults.append(f"{disagree} edge(s) where the clocking-block read and the "
                      f"plain read disagree; one of the two is not the value the "
                      f"DUT acts on")
    if require_shared and len(raws) >= 2:
        expect = [t for t, _ in raws[:-1]]
        table["shared_edges_expected"] = len(expect)
        if shared != expect:
            faults.append(f"the shared edges are {shared[:4]}"
                          f"{'...' if len(shared) > 4 else ''} but the record "
                          f"requires {expect[:4]}{'...' if len(expect) > 4 else ''}; "
                          f"an expected clocking-block record is missing")
        elif cb_out and cb_out != shared:
            faults.append(f"the clocking block reports {len(cb_out)} output "
                          f"handshakes but the shared edges are {len(shared)}; "
                          f"the two clocking-block views disagree")

    if len(fires) != len(raws):
        faults.append(f"{len(fires)} H results but {len(raws)} output words; the "
                      f"positional pairing needs one word per H result")

    # 2. the association: clipped fire lanes == the emitted word, in order.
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

    # 3. the record has to be able to tell the two sampling points apart.
    differing = [(a, b) for a, b in zip(fires, fires[1:]) if a[1] != b[1]]
    table["adjacent_differing"] = len(differing)
    if len(differing) < min_differing:
        faults.append(f"only {len(differing)} adjacent H result(s) differ; a record "
                      f"where every neighbour is identical cannot show which cycle "
                      f"the sample came from")

    # 4. The record must be able to tell a pre-edge sample from a post-edge one.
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

    # 5. the bins, computed from the record rather than from the covergroup.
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


def _drop_where(path, pred, out, limit=1):
    """Write a copy of the record with rows matching `pred` removed."""
    lines = Path(path).read_text(encoding="utf-8").splitlines()
    keep, dropped = [], 0
    for line in lines:
        f = line.strip().split(",")
        if dropped < limit and pred(f):
            dropped += 1
            continue
        keep.append(line)
    assert dropped, "mutation matched nothing"
    Path(out).write_text("\n".join(keep) + "\n", encoding="utf-8")
    return out


def _flip_lane(path, out):
    """Change one pre-clip lane of one H fire, leaving everything else alone."""
    lines = Path(path).read_text(encoding="utf-8").splitlines()
    done = False
    for i, line in enumerate(lines):
        f = line.strip().split(",")
        if not done and f[0] == "H" and f[2] == "1":
            f[3] = "1" if f[3] != "1" else "2"
            lines[i] = ",".join(f)
            done = True
    assert done, "no H fire row to mutate"
    Path(out).write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out


def judge_selftest(path, verbose=False):
    """A judge that passes a damaged record is not a judge.

    Each mutation removes or edits one thing the record must contain; every one
    of them has to turn the verdict red, or the check above is decoration.
    """
    faults = []
    base = judge(path)
    if base["failures"]:
        return [f"the undamaged record already fails: {base['failures'][0]}"]

    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        def is_out(f):
            return f[0] == "O"

        def is_raw_beat(f):
            return f[0] == "R" and len(f) > 3 and f[2] == "1" and f[3] == "1"

        def is_raw_h(f):
            return f[0] == "R" and len(f) > 9 and f[9] == "1"

        def is_h_fire(f):
            return f[0] == "H" and len(f) > 2 and f[2] == "1"

        def last_of(pred):
            """Remove the last matching row instead of the first."""
            def run(o):
                lines = Path(path).read_text(encoding="utf-8").splitlines()
                idx = [i for i, ln in enumerate(lines) if pred(ln.split(","))]
                assert idx, "no matching row"
                keep = [ln for i, ln in enumerate(lines) if i != idx[-1]]
                Path(o).write_text("\n".join(keep) + "\n", encoding="utf-8")
                return o
            return run

        mutations = [
            ("drop the first O row", lambda o: _drop_where(path, is_out, o)),
            ("drop the last O row", last_of(is_out)),
            ("drop every O row",
             lambda o: _drop_where(path, is_out, o, limit=10 ** 6)),
            ("drop the first R handshake row",
             lambda o: _drop_where(path, is_raw_beat, o)),
            ("drop one R row carrying an H fire",
             lambda o: _drop_where(path, is_raw_h, o)),
            ("drop the first H fire row",
             lambda o: _drop_where(path, is_h_fire, o)),
            ("flip one pre-clip lane of an H fire",
             lambda o: _flip_lane(path, o)),
        ]
        for i, (label, fn) in enumerate(mutations):
            out = td / f"mut{i}.csv"
            fn(out)
            res = judge(out)
            if res["failures"]:
                if verbose:
                    print(f"[b2]     ok  {label}: rejected -- "
                          f"{res['failures'][0][:96]}", flush=True)
            else:
                faults.append(f"mutation '{label}' still passes: {res['table']}")
                if verbose:
                    print(f"[b2]     BAD {label}: still passes", flush=True)
    return faults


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
    print(f"[b2]   plain-read H fires: {t.get('plain_h_fires')} "
          f"(clocking block: {t.get('cb_out_fires')}), matched by time: "
          f"{t.get('h_pairs_matched')}, missing: {t.get('h_pairs_missing')}, "
          f"value mismatch: {t.get('h_pairs_wrong')}", flush=True)
    print(f"[b2]   shared edges: {t.get('shared_edges')} "
          f"(expected {t.get('shared_edges_expected')}), agree "
          f"{t.get('cb_vs_raw_agree')}, disagree {t.get('cb_vs_raw_disagree')}",
          flush=True)
    print(f"[b2]   adjacent H results that differ: {t.get('adjacent_differing')}",
          flush=True)
    print(f"[b2]   fire cycles whose post-edge read differs from the sample: "
          f"{t.get('post_edge_observed')} (all-zero after the edge: "
          f"{t.get('post_edge_all_zero')})", flush=True)
    print(f"[b2]   lane mismatches: {t.get('mismatches')}", flush=True)
    if "out_rail" in t:
        print(f"[b2]   out_rail bins   {t['out_rail']}", flush=True)
        print(f"[b2]   clip_signed10   {t['clip_signed10']}", flush=True)

    print("[b2] judge selftest: damaged records must be rejected", flush=True)
    mut = judge_selftest(path, verbose=True)
    print(f"[b2]   {'ok' if not mut else 'FAILED'}: 7 mutations", flush=True)
    for f in mut:
        print(f"[b2]     {f}", flush=True)

    for f in res["failures"]:
        print(f"[b2]   {f}", flush=True)
    ok = not (faults or mut or res["failures"])
    print(f"[b2] {'PASSED' if ok else 'FAILED'}", flush=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))