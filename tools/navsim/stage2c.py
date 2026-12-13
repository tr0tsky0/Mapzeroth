"""Stage 2c measurements: search-speed variants on the same 300 corpus queries as Stage 2b's, each counted and turned
into the WoW Lua estimate (harness Lua per settle / relax, x7). Each graph variant is its own build (routegraph.py
with NAVSIM_CELL_POLYS / NAVSIM_DISTRICT_CELLS and NAVSIM_ROUTE_TAG), so each runs in its own process:

    NAVSIM_ROUTE_TAG=<tag> python tools/navsim/stage2c.py speed <variant> [<variant> ...]   # -> cache/stage2c.json
    python tools/navsim/stage2c.py quality          # drawn line against Detour, final settings
    python tools/navsim/stage2c.py sizes            # bytes of the layout and of each variant's tables
    python tools/navsim/stage2c.py report           # (after corpus.py score --engine navgraph) the Stage 2c section
    python tools/navsim/stage2c.py show

A heuristic call is charged as one relax, plus one relax per landmark when the landmark bound is on.
"""
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import graph                  # noqa: E402
import routegraph as RG       # noqa: E402

OUT = os.path.join(graph.CACHE, "stage2c.json")

# name -> (graph tag, landmark bound, prune tolerance, hierarchical unpacking, end tables, next-hop unpacking)
VARIANTS = {
    "2b": ("", False, None, True, False, False),
    "landmarks": ("", True, None, True, False, False),
    "landmarks + pruning 2%": ("", True, 0.02, True, False, False),
    "pruning 2%": ("", False, 0.02, True, False, False),
    "500-polygon cells + landmarks + pruning 2%": ("_c500", True, 0.02, True, False, False),
    "districts + landmarks + pruning 2%": ("_d8", True, 0.02, True, False, False),
    "districts + landmarks": ("_d8", True, None, True, False, False),
    "end tables": ("", False, None, True, True, False),
    "end tables + pruning 2%": ("", False, 0.02, True, True, False),
    "end tables + next-hop + pruning 2%": ("", False, 0.02, True, True, True),
    "next-hop + pruning 2%": ("", False, 0.02, True, False, True),
    "500-polygon cells + end tables + next-hop + pruning 2%": ("_c500", False, 0.02, True, True, True),
    "2 landmarks + pruning 2%": ("", 2, 0.02, True, False, False),
    "2 landmarks + end tables + pruning 2%": ("", 2, 0.02, True, True, False),
    "final": ("", False, 0.02, True, True, False),
    "end tables (1 B) + pruning 2%": ("", False, 0.02, True, True, False),
}


# Every variant is priced with one Lua bench (us a settle, us a relax): the median of 7 runs of stage2.lua_bench on
# an idle machine (2.08-2.54 / 0.137-0.165). The bench taken with each run moved from 2.15 to 4.0 us a settle with
# what else was running, so per-run benches don't compare.
REF_US = (2.20, 0.157)


def renorm(row):
    """The row's estimates recomputed from its counts at REF_US (in place)."""
    us_s0, us_r0, F = row["us_settle"], row["us_relax"], row["factor"]
    us_s, us_r = REF_US
    alt = row.get("alt")
    k = 0 if not alt else (row.get("alt_k") or (6 if alt is True else int(alt)))
    deg = 7.2
    for r in row["rec"]:
        r["search"] = F * (r["settled"] * us_s + r["relaxed"] * us_r + r["hcalls"] * us_r * (1 + k)) / 1000
        if row.get("nexthop"):
            r["unpack"] *= us_s / us_s0
        else:
            r["unpack"] = F * (r["unpack_v"] * (us_s + deg * us_r) + r["unpack_o"] * us_s + r["unpack_r"] * us_r) / 1000
        dr = (r["draw"] * 1000 / F - r["draw_settled"] * us_s0) / us_r0 if us_r0 else 0.0
        r["draw"] = F * (r["draw_settled"] * us_s + max(dr, 0.0) * us_r) / 1000
        r["est"] = r["search"] + r["unpack"]
    for key in ("est", "search", "unpack", "draw"):
        row[key + "_med"] = pc([r[key] for r in row["rec"]], .5)
        row[key + "_p95"] = pc([r[key] for r in row["rec"]], .95)
    row["us_settle"], row["us_relax"] = us_s, us_r
    return row


def load():
    if os.path.isfile(OUT):
        with open(OUT, encoding="utf-8") as f:
            return json.load(f)
    return {}


def load_norm():
    d = load()
    for row in d.get("speed", {}).values():
        renorm(row)
    return d


def jobs_for(nav, n=300, seed=7):
    import random
    import corpus
    qs = corpus.read_corpus()
    rng = random.Random(seed)
    sample = rng.sample(qs, min(n, len(qs)))
    jobs = []
    for q in sample:
        a = nav.world(int(q["fromMap"]), float(q["fx"]), float(q["fy"]))
        if q["toNode"]:
            nd = nav.node(q["toNode"])
            b = (float(nd[1]), float(nd[2]), int(nd[3])) if nd else None
        else:
            b = nav.world(int(q["toMap"]), float(q["tx"]), float(q["ty"]))
        if a and b and a[2] == b[2]:
            jobs.append((q["id"], a, b, q["faction"], int(q["level"])))
    return jobs


def pc(vals, p):
    v = sorted(vals)
    return v[min(len(v) - 1, int(p * len(v)))] if v else 0.0


def main_speed(names, draw=False):
    import stage2
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), "corpus"))
    import corpus
    lua = corpus.runtime(os.path.join(os.path.dirname(HERE), "corpus", "MapBounds.lua"))
    nav = corpus.NavgraphScorer(lua)
    R = nav.router
    jobs = jobs_for(nav, n=int(os.environ.get("NAVSIM_SPEED_N", 300)))
    us_s, us_r, _ = stage2.lua_bench(lua)
    deg = 7.2
    F = stage2.WOW_FACTOR
    for name in names:
        tag, alt, tol, hun, et, nh = VARIANTS[name]
        assert tag == RG.ROUTE_TAG, "run %r with NAVSIM_ROUTE_TAG=%s" % (name, tag)
        R.alt, R.prune, R.hunpack, R.endtab = bool(alt), tol, hun, et
        R.alt_k = 6 if alt is True else int(alt or 6)
        R.funnel = "detour" if draw else False
        rec = []
        for qid, a, b, fac, lev in jobs:
            R.draw_work = [0, 0, 0]
            t0 = time.perf_counter()
            res = R.route(a[:2], b[:2], a[2], fac, lev)
            ms = (time.perf_counter() - t0) * 1000
            if res["status"] != "ok":
                continue
            u = R.last_unpack
            s = R.last_search
            hc = s.get("hcalls", 0) * us_r * (1 + (R.alt_k if s.get("alt") else 0))
            search = F * (s["settled"] * us_s + s["relaxed"] * us_r + hc) / 1000
            if nh:
                # next-hop tables: unpacking walks the path, one lookup per vertex on it (base and overlay hops)
                unpack = F * (2 * len(R.last_hops) + 1) * us_s / 1000
            else:
                unpack = F * (u[1] * (us_s + deg * us_r) + u[2] * us_s + u[3] * us_r) / 1000
            d = F * (R.draw_work[0] * us_s + R.draw_work[1] * us_r) / 1000
            rec.append(dict(id=qid, cost=res["cost"], search=search, unpack=unpack, est=search + unpack, draw=d,
                            settled=s["settled"], relaxed=s["relaxed"], hcalls=s.get("hcalls", 0),
                            unpack_v=u[1], unpack_o=u[2], unpack_r=u[3], ms=ms, draw_settled=R.draw_work[0]))
        row = dict(name=name, tag=tag, alt=alt, alt_k=R.alt_k, prune=tol, hunpack=hun, endtab=et, nexthop=nh,
                   queries=len(rec),
                   us_settle=us_s, us_relax=us_r, factor=F, rec=rec)
        for key in ("est", "search", "unpack", "settled", "relaxed", "hcalls", "unpack_v", "draw"):
            row[key + "_med"] = pc([r[key] for r in rec], .5)
            row[key + "_p95"] = pc([r[key] for r in rec], .95)
        print({k: (round(v, 2) if isinstance(v, float) else v) for k, v in row.items() if k != "rec"}, flush=True)
        out = load()
        out.setdefault("speed", {})[name + (" (drawn)" if draw else "")] = row
        with open(OUT, "w", encoding="utf-8", newline="\n") as f:
            json.dump(out, f, indent=1)


def main_quality(n=500):
    """Drawn line against Detour findPath on Stage 2b's 500 pairs a continent, with the final settings."""
    import quality
    import router
    R = router.Router()
    got = {}
    for inst in (0, 1):
        got[str(inst)] = quality.run(inst, n, 2, "detour", R)
    out = load()
    out["quality"] = got
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        json.dump(out, f, indent=1)


def main_sizes():
    """Bytes, one faction, all three continents: the Stage 2b layout after the adjacency fix, and what each speed
    variant would add or change (the 500-polygon-cell and district builds from their own route_sizes files)."""
    import numpy as np
    import stage2b
    import router
    B = len(RG.BANDS)
    got = dict(fine=0, graph=0, bends=0, overlays=0, pruned_sparse=0, landmarks=0, end_tables=0, end_next=0,
               zone_next=0, one_sided={}, height_gaps={})
    for inst in (2991, 0, 1):
        f = stage2b.fine_sizes(inst)
        got["fine"] += f["total"]
        rg = RG.load(inst)
        sz = rg.sizes()
        got["graph"] += sz["graph"]
        got["bends"] += sz["drawn bends"]
        got["overlays"] += sz["cell overlay, one faction"] + sz["zone overlay, one faction"]
        P = RG.pruned(rg, 0.02)
        for lvl in ("cell", "zone"):
            L = rg.levels[lvl]
            kept = sum(int((P[lvl][(b, 0)] > 0).sum()) for b in range(B))
            rows = int(L["cnt"].sum()) * B
            got["pruned_sparse"] += kept * 4 + rows * 2
        got["landmarks"] += router.Continent.LANDMARKS * rg.V * 2 * 2
        L = rg.levels["cell"]
        vc = np.bincount(rg.vcell, minlength=rg.C)
        k = L["cnt"][:rg.C]
        one_way = np.zeros(rg.C, bool)
        ann = (rg.ekind > 0) & (rg.ekind < 9)
        one_way[rg.vcell[rg.src[ann]]] = True
        one_way[rg.vcell[rg.dst[ann]]] = True
        t1 = int((vc * k).sum()) + int((vc * k)[one_way].sum())
        got["end_tables"] += t1 * B * 2
        got["end_next"] += t1 * B * (1 if vc.max() < 256 else 2)
        Z = rg.levels["zone"]
        got["zone_next"] += sum(int((P["zone"][(b, 0)] > 0).sum()) for b in range(B)) * 2
        g = graph.Graph(inst)
        got["one_sided"][str(inst)] = g.one_sided
    for tag in ("_c500", "_d8"):
        p = os.path.join(graph.CACHE, "route_sizes%s.json" % tag)
        if os.path.isfile(p):
            with open(p, encoding="utf-8") as f:
                s = json.load(f)
            got["overlays" + tag] = sum(v.get("cell overlay, one faction", 0) + v.get("zone overlay, one faction", 0) +
                                        v.get("district overlay, one faction", 0) for v in s.values())
    out = load()
    out["sizes"] = got
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        json.dump(out, f, indent=1)
    print({k: v for k, v in got.items()})


MARK = "STAGE 2C"
KINDS = ("repro", "zone", "dest", "cross")


def kind_of(qid):
    for k in KINDS:
        if qid.startswith(k):
            return k
    return qid.split("_")[0]


def section():
    import stage2b
    d = load_norm()
    mb = 1e6
    sp = d.get("speed", {})
    sz = d.get("sizes", {})
    ref = {r["id"]: r["cost"] for r in sp.get("2b", {}).get("rec", [])}
    out = ["%s: SPEED, ADJACENCY, DRAWING OVER FRAMES" % MARK, "=" * 41, "",
           "  Thunder Bluff lifts: Shaun confirmed in game that a side's two cars run out of step, so each car stays",
           "  at 17.5 s (7.5 s average wait + 10 s ride), now all checked in game (2026-12-12). Skywatcher Plateau has",
           "  no lift, only the ramp (checked in game 2026-12-12); the router's ramp walk stands.", "",
           "1. ADJACENCY DETOUR DOESN'T HAVE", "",
           "  graph.py read every Detour link and kept a pair of polygons linked when either linked the other. Detour",
           "  sometimes links one way only (an off-tile neighbour that doesn't link back), and findPath can't take",
           "  such a link backwards. cross_1451_03 crossed one in Un'Goro at (-6356, -533) -> (-6375, -534), 9 yd",
           "  lower, on the way to a drop: the funnel couldn't follow it and bridged 1,141 yd straight. graph.py now",
           "  drops one-sided links. Directed links with no link back: %s (Zephras Isle, Eastern Kingdoms, Kalimdor);" %
           ", ".join(str(sz.get("one_sided", {}).get(i, "-")) for i in ("2991", "0", "1")),
           "  135 of them joined two kept polygons (4, 60 and 71). Links whose two polygons stand more than the 1 yd",
           "  climb apart at the portal: in a sample of 200,000 kept links a continent, 326 (EK) and 324 (Kalimdor),",
           "  91 of Zephras's 39,091; Detour links these both ways itself (its portal test allows the detail mesh's",
           "  height error), so they stay. After the fix the base and routing graphs were rebuilt; cross_1451_03's",
           "  line is now on the mesh.", ""]
    q = d.get("quality")
    if q:
        out += ["  Drawn line against Detour findPath (Stage 2b's 500 pairs a continent), after the fix:", "",
                "  %-17s %8s %8s %10s %10s" % ("", "median", "p95", "off 3D>1yd", "off 2D>1yd")]
        for inst in ("0", "1"):
            r = q.get(inst)
            if r:
                out.append("  %-17s %8.3f %8.3f %10d %10s" % (stage2b.NAMES[int(inst)], r["median"], r["p95"],
                                                            r["off_paths"], r.get("off_ground_paths", "-")))
        out.append("  (Stage 2b: Eastern Kingdoms 1.024 / 1.111, 0 off; Kalimdor 1.019 / 1.091, 1 off in 3D, 0 in 2D)")
        out += ["  No line is off the mesh now, in 3D either. Kalimdor's p95 went from 1.091 to 1.113: 1.109 of that",
                "  with the full cliques, so it comes from the adjacency fix, not pruning. Detour's findPath does",
                "  use a one-sided link forwards, and dropping it outright makes a few of our routes go round.",
                "  Keeping such links as one-way edges would get that back; it needs directed adjacency through the",
                "  region graph and was left for later.", ""]

    out += ["2. SPEED", "",
            "  Stage 2b's method: the same %d corpus queries (seed 7, safest), the work counted and turned into a" %
            sp.get("2b", {}).get("queries", 0),
            "  WoW Lua estimate: harness Lua per settled vertex and relaxed edge (binary heap, prices read from a",
            "  packed string) x7. Search is the overlay search that prices the route; unpacking turns its overlay hops",
            "  back into region edges (needed to draw, not to price). A heuristic call counts as one relax, plus one",
            "  per landmark. ms, median / p95; excess: route price over the full cliques' (p95 / max).", "",
            "  %-46s %15s %15s %15s %15s" % ("", "search", "unpack", "search+unpack", "excess")]
    order = ["2b", "pruning 2%", "landmarks", "landmarks + pruning 2%", "2 landmarks + pruning 2%",
             "500-polygon cells + landmarks + pruning 2%", "districts + landmarks",
             "districts + landmarks + pruning 2%", "end tables", "end tables + pruning 2%",
             "2 landmarks + end tables + pruning 2%", "next-hop + pruning 2%", "end tables + next-hop + pruning 2%",
             "500-polygon cells + end tables + next-hop + pruning 2%", "end tables (1 B) + pruning 2%"]
    for name in order:
        row = sp.get(name)
        if not row:
            continue
        ex = [r["cost"] / ref[r["id"]] - 1 for r in row["rec"] if ref.get(r["id"])]
        out.append("  %-46s %6.1f / %6.1f %6.1f / %6.1f %6.1f / %6.1f %6.2f%% / %.2f%%" % (
            name, row["search_med"], row["search_p95"], row["unpack_med"], row["unpack_p95"], row["est_med"],
            row["est_p95"], 100 * pc(ex, .95), 100 * max(ex or [0])))
    g = sz.get("graph", 0) - sz.get("bends", 0)
    base = g + sz.get("overlays", 0) + sz.get("fine", 0)
    pr = g + sz.get("pruned_sparse", 0) + sz.get("fine", 0)
    out += ["",
            "  Size, one faction, all three continents (graph without bends + overlays + fine polygons):",
            "    Stage 2b layout after the fix:   %.1f MB (graph %.1f, overlays %.1f dense, fine polygons %.1f)" % (
                base / mb, g / mb, sz.get("overlays", 0) / mb, sz.get("fine", 0) / mb),
            "    pruning 2%%, overlays sparse:     %.1f MB (overlays %.1f: 2 B price + 2 B column an entry)" % (
                pr / mb, sz.get("pruned_sparse", 0) / mb),
            "    landmarks (16, both ways, 2 B):  + %.1f MB" % (sz.get("landmarks", 0) / mb),
            "    end tables (2 B a band):         + %.1f MB (each vertex's price to its cell's boundary, 4 bands;" % (
                sz.get("end_tables", 0) / mb),
            "                                       both ways only in the cells holding a one-way drop or lift)",
            "    next-hop for the end tables:     + %.1f MB, and for the zone overlay + %.1f MB (2 B a kept entry)" % (
                sz.get("end_next", 0) / mb, sz.get("zone_next", 0) / mb),
            "    500-polygon cells: overlays %.1f MB dense; districts: %.1f MB dense (against %.1f)" % (
                sz.get("overlays_c500", 0) / mb, sz.get("overlays_d8", 0) / mb, sz.get("overlays", 0) / mb),
            "    final (pruning 2%%, end tables at 1 B): %.1f + %.1f = %.1f MB. Under 100 MB: met, by a little;" % (
                pr / mb, sz.get("end_tables", 0) / 2 / mb, (pr + sz.get("end_tables", 0) / 2) / mb),
            "    loading the fine polygons per zone (a zone is 3.0 MB at most) would free most of their %.1f MB." % (
                sz.get("fine", 0) / mb), "",
            "  What each did:",
            "  - Pruning at 2% (Stage 2b's) is now on: search 12.9 / 92.0 -> 10.6 / 52.2 ms, routes at most 1.8%",
            "    dearer, overlays smaller stored sparse.",
            "  - Landmarks (ALT, 16 landmarks picked farthest-first on zone boundaries, the best 6 or 2 per query,",
            "    every edge at its cheapest band) settle 15-20% fewer vertices, but the bound costs a lookup per",
            "    landmark at every heuristic call, which eats the gain (6: slower; 2: 0.3 ms off the median, for",
            "    %.1f MB of tables). Off." % (sz.get("landmarks", 0) / mb),
            "  - 500-polygon cells halve the base settles at the ends but double the cells the end zones' searches",
            "    cross; slower overall. A third level (districts of about 8 cells, by k-means within a zone) did no",
            "    better than pruning alone (12.3 / 56.3 with landmarks): district boundaries are nearly as many as",
            "    cell boundaries (cells are long and thin along regions), so the end zones' rows got denser, not",
            "    fewer, and it costs %.1f MB more of overlays." % ((sz.get("overlays_d8", 0) - sz.get("overlays", 0)) / mb),
            "  - End tables (each vertex's price to its own cell's boundary, so the search starts and ends on the",
            "    end cells' boundaries) cut search to 7.5 / 48.0 ms, the only change that meets the 10 ms median,",
            "    with identical routes. At 2 B an entry they cost %.0f MB, over the budget; at 1 B, each cell's" % (
                sz.get("end_tables", 0) / mb),
            "    entries in steps of its largest clique price / 254 (rounded up, so a route's price is at most",
            "    two steps high), they cost half that and fit. Kept, at 1 B; the timings below simulate the rounding.",
            "    The excess against the full cliques then counts the rounding too (p95 1.1%, at most 3.7% on short",
            "    routes); the routes themselves barely change. Unpacking goes up because the simulation charges a",
            "    whole end cell's search to it; a real table walk would charge less.",
            "  - Next-hop unpacking (unpack as a walk) takes unpacking from 3.6 / 20 ms to 0.9 / 3.2 ms, but only with",
            "    next-hops inside cells too (%.0f MB); the zone overlay's alone (%.1f MB) saves little, as the time" % (
                sz.get("end_next", 0) / mb, sz.get("zone_next", 0) / mb),
            "    is in the cell searches. Unpacking only serves drawing, so it moves to the frames drawing uses.",
            "  - Bidirectional search: not built. The p95 queries are long cross-zone walks whose work is in the",
            "    zone-overlay rows (20,000-65,000 relaxed); a backward search would settle the same rows from the",
            "    other end, and the A* bound would have to be dropped or made symmetric (it is what keeps the median",
            "    down), so it couldn't halve the work.", ""]
    fin = sp.get("final (drawn)")
    if fin:
        recs = fin["rec"]
        out += ["3. DRAWING, OVER FRAMES", "",
                "  Final settings (pruning 2%%, 1-byte end tables), all %d corpus queries with both ends on one" % len(recs),
                "  continent:",
                "  search %.1f / %.1f ms, unpack %.1f / %.1f ms, drawing (fine-polygon search) %.1f / %.1f ms." % (
                    fin["search_med"], fin["search_p95"], fin["unpack_med"], fin["unpack_p95"], fin["draw_med"],
                    fin["draw_p95"])]
        fr = [max(1, -(-(r["unpack"] + r["draw"]) // 5)) for r in recs]
        sfr = [max(1, -(-r["search"] // 5)) for r in recs]
        out += ["  In game, at 5 ms of work a frame (a coroutine that yields when its frame's budget is spent):",
                "  - search: a binary-heap search yields between settles; %d frame(s) median, %d at p95 (the route's" % (
                    pc(sfr, .5), pc(sfr, .95)),
                "    price and seconds are known once it ends);",
                "  - unpacking, one overlay hop a step (a cell search each): yields between hops;",
                "  - drawing, one region leg a step: the fine-polygon search for a leg, then its funnel and raycasts;",
                "    a leg's search yields between settles like the route search;",
                "  - unpacking + drawing together: %d frames median, %d at p95 (60 fps: %.2f s / %.2f s)." % (
                    pc(fr, .5), pc(fr, .95), pc(fr, .5) / 60, pc(fr, .95) / 60),
                "  The first legs can be shown as soon as they are drawn: the arrow needs only the first one.", ""]
        out += ["4. CORPUS WITH THE FINAL SETTINGS", "",
                "  WoW Lua estimate per kind of query, ms, median / p95:", "",
                "  %-8s %6s %17s %17s %17s %17s" % ("kind", "n", "search", "unpack", "drawing", "all")]
        for k in KINDS:
            rr = [r for r in recs if kind_of(r["id"]) == k]
            if rr:
                out.append("  %-8s %6d %7.1f / %7.1f %7.1f / %7.1f %7.1f / %7.1f %7.1f / %7.1f" % (
                    k, len(rr), pc([r["search"] for r in rr], .5), pc([r["search"] for r in rr], .95),
                    pc([r["unpack"] for r in rr], .5), pc([r["unpack"] for r in rr], .95),
                    pc([r["draw"] for r in rr], .5), pc([r["draw"] for r in rr], .95),
                    pc([r["est"] + r["draw"] for r in rr], .5), pc([r["est"] + r["draw"] for r in rr], .95)))
        out.append("")
    out += corpus_rows()
    out += floor(fin)
    return out


def floor(fin):
    if not fin:
        return []
    recs = fin["rec"]
    loc = [r for r in recs if kind_of(r["id"]) in ("zone", "dest", "repro")]
    far = [r for r in recs if kind_of(r["id"]) == "cross"]
    us = fin["us_settle"] * fin["factor"]
    return [
        "5. THE FLOOR, AND WHAT IT WOULD TAKE", "",
        "  Median: met (search %.1f ms against 10). p95: not met (%.1f ms against 30). The tail is the long" % (
            fin["search_med"], fin["search_p95"]),
        "  walks: the cross-zone queries' search is %.1f / %.1f ms, the rest's %.1f / %.1f ms. A long walk settles" % (
            pc([r["search"] for r in far], .5), pc([r["search"] for r in far], .95),
            pc([r["search"] for r in loc], .5), pc([r["search"] for r in loc], .95)),
        "  1,000-3,000 overlay vertices with a 20,000-60,000-entry fan-out, at about %.0f us a settle in WoW Lua;" % us,
        "  the straight-line A* bound is weak under safest pricing (a dangerous zone costs several times its",
        "  yards), and a tighter bound (landmarks) costs as much to evaluate as it saves. With these structures",
        "  the floor for a long walk is some tens of ms; under 30 ms needs either less work per query or not",
        "  doing it in one frame.", "",
        "  What it would take:",
        "  - Spread the search over frames, as drawing is: at 5 ms a frame the p95 search ends in about %d frames" % (
            -(-fin["search_p95"] // 5)),
        "    (%.2f s at 60 fps) and the median in %d. Nothing else changes. This is what I'd do." % (
            -(-fin["search_p95"] // 5) / 60, -(-fin["search_med"] // 5)),
        "  - Precompute the long walks offline (the brief's option). All zone-boundary pairs can't ship: prices",
        "    depend on the player's level through each zone's band, 35 distinct band settings over levels 1-60 in",
        "    Eastern Kingdoms and 30 in Kalimdor, and 3,924 / 4,350 zone-boundary vertices make 31 / 38 MB for",
        "    each setting and faction. Hub-to-hub walks can: the planner's hubs on a continent (flight masters,",
        "    docks, zeppelins, trams, portals, zone borders, towns, inns, instance entrances: 196 in Eastern",
        "    Kingdoms and 180 in Kalimdor) make 38,000 and 32,000 pairs, 2 B a price, about 4.6 MB for every band",
        "    setting and one faction. Mapzeroth's planner would then price every walk between hubs from the table",
        "    and only search from the player to nearby hubs and from hubs to the destination, the short kinds of",
        "    query above (p95 %.1f ms). A walk drawn between two hubs is searched only once it's chosen, over" % (
            pc([r["search"] for r in loc], .95)),
        "    frames. What it costs: a hub table rebuild whenever the mesh or the bands change, and walks that",
        "    don't pass through a hub (start and goal both far from any) still need the full search.", ""]


def corpus_rows():
    """Corpus (both modes, reachable ends), navgraph: Stage 2b's committed scores against now."""
    import subprocess
    import stage2b
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), "corpus"))
    import corpus
    root = os.path.dirname(os.path.dirname(HERE))
    res = os.path.join(os.path.dirname(HERE), "corpus", "results")
    qs = corpus.read_corpus()
    out = ["  Corpus, navgraph, Stage 2b (committed) against now; 'all' leaves out the queries with an",
           "  unreachable end:", ""]
    fmt = [("queries", "n", "%d"), ("ok", "ok", "%d"), ("noroute", "noroute", "%d"), ("snapped far", "far", "%d"),
           ("over 20 yd blocked", "blocked", "%d"), ("off navmesh > 1 yd (2D)", "offground", "%d"),
           ("  yards off, in all", "offground_yd", "%.0f"), ("unbroken wall > 20 yd", "wall", "%d"),
           ("drawn/straight median", "ratio_med", "%.2f"), ("drawn/straight p90", "ratio_p90", "%.2f"),
           ("drawn over 2x straight", "over2", "%d"), ("doubling back", "rev", "%d"),
           ("near hostile flight master", "hostile", "%d"), ("seconds shown, median", "secs", "%.0f")]
    for mode in ("safest", "fastest"):
        rel = "tools/corpus/results/navgraph_%s.tsv" % mode
        try:
            old = subprocess.run(["git", "-C", root, "show", "HEAD:" + rel], capture_output=True, text=True,
                                 check=True, encoding="utf-8").stdout
        except Exception:
            continue
        tmp = os.path.join(graph.CACHE, "navgraph_%s_2b.tsv" % mode)
        with open(tmp, "w", encoding="utf-8", newline="") as f:
            f.write(old)
        before = stage2b.corpus_rows(tmp)
        now = stage2b.corpus_rows(os.path.join(res, "navgraph_%s.tsv" % mode))
        marks = {i: str(r.get("endMark") or "") for i, r in now.items()}
        reach = [q["id"] for q in qs if "unreachable" not in marks.get(q["id"], "")]
        a, b = stage2b.reach_metrics(before, reach), stage2b.reach_metrics(now, reach)
        out.append("  == %s, all" % mode)
        out.append("     %-28s %12s %12s" % ("", "navg 2b", "navg 2c"))
        for lab, k, f in fmt:
            out.append("     %-28s %12s %12s" % (lab, *[(f % m[k]) if k in m else "-" for m in (a, b)]))
        out.append("")
    return out


def main_report():
    import stage2
    with open(stage2.REPORT, encoding="utf-8") as f:
        text = f.read()
    k = text.find(MARK + ":")
    if k >= 0:
        text = text[:k]
    text = text.rstrip("\n") + "\n\n" + "\n".join(section()) + "\n"
    with open(stage2.REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print("wrote", stage2.REPORT)


def main_show():
    out = load_norm()
    ref = {r["id"]: r["cost"] for r in out.get("speed", {}).get("2b", {}).get("rec", [])}
    for name, row in out.get("speed", {}).items():
        ex = [r["cost"] / ref[r["id"]] - 1 for r in row["rec"] if ref.get(r["id"])]
        print("%-48s est %5.1f / %6.1f  search %5.1f / %6.1f  unpack %4.1f / %5.1f  draw %5.1f / %6.1f  "
              "excess p95 %.2f%% max %.2f%%" % (
                  name, row["est_med"], row["est_p95"], row["search_med"], row["search_p95"], row["unpack_med"],
                  row["unpack_p95"], row["draw_med"], row["draw_p95"], 100 * pc(ex, .95), 100 * max(ex or [0])))


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "show"
    if cmd == "speed":
        args = [a for a in sys.argv[2:] if a != "--draw"]
        main_speed(args, draw="--draw" in sys.argv)
    elif cmd == "quality":
        main_quality()
    elif cmd == "sizes":
        main_sizes()
    elif cmd == "report":
        main_report()
    else:
        main_show()
