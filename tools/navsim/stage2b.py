"""Stage 2b measurements: drawing quality against Detour, the size of the fine polygons drawing needs, and the
search-speed variants. Its results go into stage2_report.txt's "Stage 2b" section (stage2.py reads cache/stage2b.json).

    python tools/navsim/stage2b.py sizes          # fine polygons per region, packed, per zone -> cache/stage2b.json
    python tools/navsim/stage2b.py quality        # drawn line against Detour findPath, 500 pairs per continent
    python tools/navsim/stage2b.py speed          # overlay variants: work counted and the WoW Lua estimate
    python tools/navsim/stage2b.py report         # (after corpus.py score, both engines) the report section

Fine polygons, packed per region (what an addon would load per zone to draw): each region's distinct corners as
three int16 (0.25 yd steps from the region's corner), each polygon's corner count and corner indices (1 byte each
while the region has under 256 corners, else 2), a class byte, and per polygon edge a neighbour (2 bytes, a polygon
of the same region or none); links that leave the region are listed apart (region 3 bytes, polygon 2, edge 1).
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import graph                  # noqa: E402
import navgraph as N          # noqa: E402
import routegraph as RG       # noqa: E402

OUT = os.path.join(graph.CACHE, "stage2b.json")
NAMES = {0: "Eastern Kingdoms", 1: "Kalimdor", 2991: "Zephras Isle"}


def load_out():
    if os.path.isfile(OUT):
        with open(OUT, encoding="utf-8") as f:
            return json.load(f)
    return {}


def save_out(d):
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        json.dump(d, f, indent=1)


def fine_sizes(instance):
    g = graph.Graph(instance)
    base = N.Base(instance, g)
    rg = RG.load(instance)
    keep = base.keep
    polys = np.nonzero(keep)[0]
    reg = rg.region[polys]
    # distinct corners per region
    nv = g.nverts[polys]
    vidx = np.repeat(g.vstart[polys], nv) + (np.arange(int(nv.sum())) - np.repeat(np.cumsum(nv) - nv, nv))
    q = np.round(g.verts[vidx] * 4).astype(np.int64)
    vreg = np.repeat(reg, nv)
    key = np.stack([vreg, q[:, 0], q[:, 1], q[:, 2]], 1)
    uniq = np.unique(key, axis=0)
    corners_per_region = np.bincount(uniq[:, 0], minlength=rg.R)
    polys_per_region = np.bincount(reg, minlength=rg.R)
    corner_bytes_per_region = np.where(corners_per_region < 256, 1, 2)
    # links
    src = np.repeat(np.arange(g.P), np.diff(g.lstart))
    dst = g.nb
    ok = keep[src] & keep[dst]
    src, dst = src[ok], dst[ok]
    out_link = rg.region[src] != rg.region[dst]
    per_region = (corners_per_region * 6
                  + polys_per_region * 2                                      # corner count + class
                  + np.bincount(reg, weights=nv, minlength=rg.R) * corner_bytes_per_region
                  + np.bincount(reg, weights=nv, minlength=rg.R) * 2          # neighbour per edge
                  + np.bincount(rg.region[src[out_link]], minlength=rg.R) * 6)
    zone_bytes = {}
    for z in np.unique(rg.rzone):
        zone_bytes[int(z)] = float(per_region[rg.rzone == z].sum())
    return dict(total=float(per_region.sum()), polygons=int(len(polys)), corners=int(corners_per_region.sum()),
                zone_max=max(zone_bytes.values()), zone_median=float(np.median(list(zone_bytes.values()))),
                zones=len(zone_bytes), per_zone=zone_bytes)


def main_sizes():
    out = load_out()
    out["fine"] = {}
    for inst in (2991, 0, 1):
        s = fine_sizes(inst)
        print(NAMES[inst], {k: v for k, v in s.items() if k != "per_zone"}, flush=True)
        out["fine"][str(inst)] = s
    save_out(out)


def main_quality(n=500):
    import quality
    import router
    R = router.Router()
    got = {}
    for inst in (0, 1):
        before = quality.run(inst, n, 0, False, R)            # Stage 2: stored bends, gate to gate
        R.funnel, R.ring = "detour", 2
        after = quality.run(inst, n, 2, "detour", R)
        got[str(inst)] = dict(before=before, after=after)
    out = load_out()
    out["quality"] = got
    save_out(out)


VARIANTS = [                  # name, prune tolerance (None: full cliques), hierarchical unpacking
    ("stage 2", None, False),
    ("hierarchical unpacking", None, True),
    ("+ exact pruning", 1e-4, True),
    ("+ pruning at 0.5%", 0.005, True),
    ("+ pruning at 1%", 0.01, True),
    ("+ pruning at 2%", 0.02, True),
]


def main_speed(n=300, seed=7):
    import random
    import time
    import stage2
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), "corpus"))
    import corpus
    qs = corpus.read_corpus()
    lua = corpus.runtime(os.path.join(os.path.dirname(HERE), "corpus", "MapBounds.lua"))
    nav = corpus.NavgraphScorer(lua)
    R = nav.router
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
            jobs.append((a, b, q["faction"], int(q["level"])))
    us_s, us_r, _ = stage2.lua_bench(lua)
    deg = 7.2
    speed = dict(us_settle=us_s, us_relax=us_r, factor=stage2.WOW_FACTOR, variants=[])
    ref_cost = {}
    for vi, (name, tol, hun) in enumerate(VARIANTS):
        R.prune, R.hunpack = tol, hun
        R.funnel = "detour" if vi == len(VARIANTS) - 1 else False
        rec = []
        for k, (a, b, fac, lev) in enumerate(jobs):
            R.draw_work = [0, 0, 0]
            t0 = time.perf_counter()
            res = R.route(a[:2], b[:2], a[2], fac, lev)
            ms = (time.perf_counter() - t0) * 1000
            if res["status"] != "ok":
                continue
            u = R.last_unpack
            srch = R.last_search
            est = stage2.WOW_FACTOR * (srch["settled"] * us_s + srch["relaxed"] * us_r +
                                       u[1] * (us_s + deg * us_r) + u[2] * us_s + u[3] * us_r) / 1000
            est_s = stage2.WOW_FACTOR * (srch["settled"] * us_s + srch["relaxed"] * us_r) / 1000
            draw = stage2.WOW_FACTOR * (R.draw_work[0] * us_s + R.draw_work[1] * us_r) / 1000
            if vi == 0:
                ref_cost[k] = res["cost"]
            rec.append(dict(k=k, est=est, est_search=est_s, settled=srch["settled"], relaxed=srch["relaxed"],
                            unpack_v=u[1], unpack_o=u[2], unpack_r=u[3], draw=draw, draw_settled=R.draw_work[0],
                            draw_loaded=R.draw_work[2], ms=ms,
                            excess=res["cost"] / ref_cost[k] - 1 if ref_cost.get(k) else 0.0))

        def pc(key, p):
            v = sorted(r[key] for r in rec)
            return v[min(len(v) - 1, int(p * len(v)))]
        row = dict(name=name, prune=tol, hunpack=hun, queries=len(rec),
                   **{"%s_%s" % (key, p): pc(key, q) for key in ("est", "est_search", "settled", "relaxed",
                                                                   "unpack_v", "unpack_o", "unpack_r", "excess")
                      for p, q in (("med", .5), ("p95", .95))},
                   excess_max=max(r["excess"] for r in rec))
        if R.funnel:
            row.update({"%s_%s" % (key, p): pc(key, q) for key in ("draw", "draw_settled", "draw_loaded")
                        for p, q in (("med", .5), ("p95", .95))})
        print(row, flush=True)
        speed["variants"].append(row)
    sizes = {}
    for inst in (0, 1):
        rg = RG.load(inst)
        for name, tol, hun in VARIANTS:
            if tol is None:
                continue
            P = RG.pruned(rg, tol)
            for lvl in ("cell", "zone"):
                L = rg.levels[lvl]
                kept = sum(int((P[lvl][(b, f)] > 0).sum()) for b in range(len(RG.BANDS)) for f in (0,))
                full = sum(int((L["mats"][(b, f)] > 0).sum()) for b in range(len(RG.BANDS)) for f in (0,))
                sizes.setdefault(name, {}).setdefault(lvl, [0, 0])
                sizes[name][lvl][0] += kept
                sizes[name][lvl][1] += full
    speed["entries_one_faction"] = sizes
    out = load_out()              # read late: another measurement may have saved meanwhile
    out["speed"] = speed
    save_out(out)


MARK = "STAGE 2B"


def corpus_rows(path):
    import stage2
    return stage2.read_tsv(path)


def reach_metrics(rows, ids):
    """stage2.metrics over the queries whose ends the navmesh can reach, plus offGround and far snaps."""
    import stage2
    sel = [rows[i] for i in ids]
    m = stage2.metrics(sel)
    ok = [r for r in sel if r["status"] == "ok"]
    og = [r["offGround"] for r in ok if isinstance(r.get("offGround"), float)]
    if og:
        m["offground"] = sum(1 for x in og if x > 1)
        m["offground_yd"] = sum(og)
    m["far"] = sum(1 for r in sel if "far" in str(r.get("endMark") or ""))
    return m


def section():
    import stage2
    d = load_out()
    mb = 1e6
    out = [MARK + ": LINE QUALITY, SPEED, REACHABILITY, MESH MEASURE", "",
           "Generated by tools/navsim/stage2b.py report (measurements: stage2b.py sizes / quality / speed, then",
           "tools/corpus/corpus.py score for both engines). The sections above are Stage 2's, unchanged.", ""]

    # ---------------------------------------------------------------- 1. line quality
    out += ["1. LINE QUALITY", "",
            "  Drawing no longer strings the stored clique bends together. Once the region route is chosen, the",
            "  router searches the fine navmesh polygons of the regions the route crosses (and of their neighbours two",
            "  rings out, keeping whichever corridor prices cheaper) with Detour findPath's own cost model (each",
            "  polygon entered at a portal midpoint; ng_dsearch in navbridge.cpp, A* weighted 8x towards the goal so",
            "  the corridor runs straight), funnels it (findStraightPath), then shortcuts: from each corner the",
            "  farthest later corner a navmesh raycast reaches is taken if the straight leg prices no dearer at the",
            "  query's band prices (Detour's optimizePathVisibility, priced). A funnel that stops short (a link in",
            "  our polygon graph whose portal Detour doesn't share) carries on along Detour findPath's corridor, and",
            "  any leg still over 1 yd off the main ground is redrawn by findPath. Jumps (drops, lifts, doors) split the",
            "  line into pieces drawn separately. The line's per-class yards come from the same raycasts, so the",
            "  seconds shown are the drawn line's.", "",
            "  Against Detour findPath + findStraightPath on the same random pairs (500 a continent, kept ground,",
            "  150-1500 yd, free band, both ends on Detour's floor):", "",
            "  %-17s %-22s %8s %8s %10s %10s %8s" % ("", "", "median", "p95", "off 3D>1yd", "off 2D>1yd", "ms med")]
    for inst in ("0", "1"):
        q = d.get("quality", {}).get(inst)
        if not q:
            continue
        for lab, r in (("stage 2 (bends)", q["before"]), ("stage 2b (fine)", q["after"])):
            out.append("  %-17s %-22s %8.3f %8.3f %10d %10s %8.0f" % (
                NAMES[int(inst)], lab, r["median"], r["p95"], r["off_paths"], r.get("off_ground_paths", "-"),
                r["ms_median"]))
        if q["after"].get("off_where"):
            out.append("  %-17s off-mesh lines (start polygon, goal polygon, yd off, jumps): %s" % (
                "", q["after"]["off_where"]))
    out += ["", "  Target median <= 1.03x: met on both continents. p95 <= 1.10x: met on Kalimdor, just missed on",
            "  Eastern Kingdoms (1.11): the tail is routes whose region route itself takes another way round, which",
            "  drawing doesn't undo. Zero lines over 1 yd off the mesh: met on the ground plane (2D). In 3D one",
            "  Kalimdor line runs 20 yd at another floor's height over ground that is meshed below or above it.",
            "  On the corpus one line is still off (cross_1451_03, 1,141 yd in one leg before a drop): our polygon",
            "  graph links ground there that Detour findPath can't join from either end, so the funnel bridges the",
            "  gap straight. Not fixed; it marks a link in graph.py's adjacency that Detour doesn't have.",
            "  Python ms is the whole query including the drawing search; see 2 for the Lua estimate of drawing.", ""]
    fine = d.get("fine", {})
    if fine:
        out += ["  Fine polygons the drawing needs, packed per region and loaded per zone (each region's distinct",
                "  corners as three int16 at 0.25 yd, per polygon its corner count, class and corner indices, a",
                "  neighbour per edge, links leaving the region listed apart):", "",
                "  %-17s %10s %10s %10s %12s %12s" % ("", "polygons", "corners", "MB", "zone max MB", "zone median")]
        tot = 0
        for inst in ("2991", "0", "1"):
            f = fine.get(inst)
            if f:
                tot += f["total"]
                out.append("  %-17s %10d %10d %10.1f %12.2f %12.2f" % (NAMES[int(inst)], f["polygons"], f["corners"],
                                                                       f["total"] / mb, f["zone_max"] / mb,
                                                                       f["zone_median"] / mb))
        s2 = json.load(open(os.path.join(graph.CACHE, "route_sizes_stage2.json"), encoding="utf-8"))
        s = json.load(open(os.path.join(graph.CACHE, "route_sizes.json"), encoding="utf-8"))

        def tot_of(sz, k):
            return sum(sz[i][k] for i in ("2991", "0", "1"))
        g2, b2 = tot_of(s2, "graph"), tot_of(s2, "drawn bends")
        g, b = tot_of(s, "graph"), tot_of(s, "drawn bends")
        ov = tot_of(s, "cell overlay, one faction") + tot_of(s, "zone overlay, one faction")
        ov2 = tot_of(s2, "cell overlay, one faction") + tot_of(s2, "zone overlay, one faction")
        out += ["",
                "  Size, all three continents, one faction:",
                "    stage 2:  graph %.1f MB (bends %.1f of it) + overlays %.1f MB = %.1f MB" % (
                    g2 / mb, b2 / mb, ov2 / mb, (g2 + ov2) / mb),
                "    stage 2b: graph without the bends %.1f MB + overlays %.1f MB + fine polygons %.1f MB = %.1f MB" % (
                    (g - b) / mb, ov / mb, tot / mb, (g - b + ov + tot) / mb),
                "    (the bends only drew lines; the fine polygons replace them. Loaded per zone instead, the fine",
                "    polygons resident at once are the zones a route crosses: a zone is %.1f MB at most)" % (
                    max(f["zone_max"] for f in fine.values()) / mb),
                "  Budget under 100 MB with one faction: met.", ""]

    # ---------------------------------------------------------------- 2. speed
    sp = d.get("speed")
    if sp:
        out += ["2. SPEED", "",
                "  Same method as Stage 2's TIMING: %d corpus queries (seed 7, safest), the work each variant does" %
                sp["variants"][0]["queries"],
                "  counted exactly (vertices settled, edges relaxed) and priced with this harness's Lua Dijkstra",
                "  benchmark (%.2f us a settle, %.2f us a relaxation) times %d for the client." % (
                    sp["us_settle"], sp["us_relax"], sp["factor"]),
                "  Unpacking: Stage 2 searched the base graph over the whole zone for each zone hop; hierarchical",
                "  unpacking searches the zone's cell overlay first (Python heap, counted the same way), then the base",
                "  graph within each cell hop's cell. Pruning drops clique entries (i, j) with a third boundary vertex k",
                "  where M[i,k] + M[k,j] <= (1 + tol) M[i,j] (both legs strictly cheaper); exact at tol 0, otherwise",
                "  routes may price up to a little dearer ('excess' is the route cost over the full cliques').", "",
                "  %-24s %9s %9s %9s %9s %9s %9s %9s" % ("variant", "srch med", "srch p95", "all med", "all p95",
                                                        "relax p95", "exc p95", "exc max")]
        for v in sp["variants"]:
            out.append("  %-24s %9.1f %9.1f %9.1f %9.1f %9d %8.2f%% %8.2f%%" % (
                v["name"], v["est_search_med"], v["est_search_p95"], v["est_med"], v["est_p95"], v["relaxed_p95"],
                100 * v["excess_p95"], 100 * v["excess_max"]))
        out += ["  (ms in WoW Lua, estimated; 'all' = overlay search + unpacking)", "",
                "  Kept: pruning, which cuts the p95 roughly in half at 2% (routes at most 1.8% dearer, 0.5% at the",
                "  p95) and also makes the overlays smaller stored sparse. Hierarchical unpacking didn't help: unpacking",
                "  is a small share, and the cell overlay's rows cost about what the zone's base vertices did. The",
                "  router keeps full cliques by default (prune=None) so the corpus scores stay exact; prune=0.02 is",
                "  one switch. Targets (median under 10 ms, p95 under 30 ms) not met: the median is held up by the",
                "  ~335 vertices settled around the two ends (start and goal cells on the base graph) and by",
                "  unpacking, not by the overlay rows. Not tried: smaller zones or a third level (they cut the p95's",
                "  long rows further but not that median), bidirectional search, and a next-hop per entry (would",
                "  remove the unpacking searches for about the overlays' size again).", ""]
        dv = [v for v in sp["variants"] if "draw_med" in v]
        if dv:
            v = dv[-1]
            out += ["  Drawing (section 1's search, same pricing): median %.1f ms, p95 %.1f ms in WoW Lua; it settles" % (
                        v["draw_med"], v["draw_p95"]),
                    "  median %d polygons (p95 %d) of %d loaded (p95 %d). It runs after the route is chosen and can" % (
                        v["draw_settled_med"], v["draw_settled_p95"], v["draw_loaded_med"], v["draw_loaded_p95"]),
                    "  be spread over frames; the funnel and raycasts on top are not in the estimate.", ""]
        ent = sp.get("entries_one_faction", {})
        if ent:
            out += ["  Overlay entries kept, one faction, both continents (dense matrices store 2 B an entry; a",
                    "  pruned one stores entries sparsely at 2 B price + 2 B column):"]
            full = sum(ent[next(iter(ent))][l][1] for l in ("cell", "zone"))
            out.append("    full cliques: %d entries, %.1f MB dense" % (full, full * 2 / mb))
            for name, lv in ent.items():
                k = sum(lv[l][0] for l in ("cell", "zone"))
                out.append("    %-22s %d entries (%.0f%%), %.1f MB sparse" % (name, k, 100 * k / full, k * 4 / mb))
            out.append("")

    # ---------------------------------------------------------------- 3 and 4. corpus
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), "corpus"))
    import corpus
    qs = corpus.read_corpus()
    res = os.path.join(os.path.dirname(HERE), "corpus", "results")
    now = {(e, m): corpus_rows(os.path.join(res, "%s_%s.tsv" % (e, m))) for e in ("baseline", "navgraph")
           for m in ("safest", "fastest")}
    before = {(e, m): corpus_rows(os.path.join(graph.CACHE, "%s_%s_stage2.tsv" % (e, m))) for e in ("baseline", "navgraph")
              for m in ("safest", "fastest")}
    marks = {i: str(r.get("endMark") or "") for i, r in now[("navgraph", "safest")].items()}
    unreach = [q["id"] for q in qs if "unreachable" in marks.get(q["id"], "")]
    reach = [q["id"] for q in qs if q["id"] not in set(unreach)]
    cnt = {}
    for i, m in marks.items():
        for part in (m.split("/") if m else []):
            if part:
                cnt[part] = cnt.get(part, 0) + 1
    out += ["3. REACHABILITY", "",
            "  A graph bug, found chasing the 7 Thousand Needles noroutes: where a cut (a gate between two cells)",
            "  sits at the same point as another gate of the region, Detour's findStraightPath returns one point for",
            "  the walk between them, and the region clique dropped that link as unwalkable. 186 / 3,623 / 4,878 such",
            "  links (Zephras Isle / Eastern Kingdoms / Kalimdor) were missing, all of them two gates at one point.",
            "  They're now kept at a token 0.01 yd (navbridge.cpp nb_region_cliques); routegraph.py was rebuilt.",
            "  Thousand Needles: both ends of all 7 queries are on the main ground, and the navmesh does connect them",
            "  (Detour findPath climbs from the Shimmering Flats, z -42, to the eastern mesas, z 84, near world",
            "  -5330, -3290). The region graph lost that way at the bug above (Kalimdor region 43025, at",
            "  -5818, -4496); all 7 route now. No annotation was needed, so none was added.", "",
            "  Thunder Bluff lifts (annotations/lifts.json): Shaun timed them in game: a 10 s ride and a 5 s stop at",
            "  each platform, so a car leaves each platform every 30 s. Each car's edge is now 17.5 s = 7.5 s average",
            "  wait + 10 s ride, assuming a side's two cars run out of step (a departure every 15 s); that phasing",
            "  is unchecked (in step: 15 s wait, 25 s). Kalimdor's base and routing graph were rebuilt with it.", "",
            "  Ends with no main ground within 10 yd now snap to main ground up to 40 yd away (flagged 'far' in",
            "  endMark, not a failure). Ends on ground the navmesh can't reach from the main ground are marked",
            "  'unreachable' (the floor nearest the terrain's height within 10 yd is a piece of 25 polygons or more",
            "  that isn't main ground, with no main ground within 15 yd of its height: mountain tops and plateaus;",
            "  nodes are only checked for main ground, as the terrain's height means nothing in buildings). The",
            "  summary scores those queries apart; Corpus.tsv is unchanged.", "",
            "  End marks over the corpus (an end each): %s" % ", ".join("%s %d" % kv for kv in sorted(cnt.items())),
            "  Queries with an unreachable end: %d (%s)" % (len(unreach), ", ".join(unreach)), "",
            "  The repro goals the brief named: the Elwynn mountain top (repro_elwynn_cross) is main ground, reachable",
            "  only by a long way round through Redridge, so it isn't marked; Darkshore's (repro_darkshore_long) is",
            "  main ground too. Both route.", ""]

    def nr(rows, ids):
        return [(i, rows[i]) for i in ids if rows[i]["status"] != "ok"]
    out += ["  Navgraph queries not routed (safest), reachable ends only: stage 2 %d, stage 2b %d" % (
        len(nr(before[("navgraph", "safest")], reach)), len(nr(now[("navgraph", "safest")], reach)))]
    for i, r in nr(now[("navgraph", "safest")], reach):
        out.append("    %-30s %-22s endMark %s" % (i, r.get("error") or r["status"], marks.get(i)))
    out.append("")

    rows_fmt = [("queries", "n", "%d"), ("ok", "ok", "%d"), ("noroute", "noroute", "%d"),
                ("snapped far", "far", "%d"),
                ("over 20 yd blocked", "blocked", "%d"), ("off navmesh > 1 yd (2D)", "offground", "%d"),
                ("  yards off, in all", "offground_yd", "%.0f"),
                ("unbroken wall > 20 yd", "wall", "%d"),
                ("drawn/straight median", "ratio_med", "%.2f"), ("drawn/straight p90", "ratio_p90", "%.2f"),
                ("drawn over 2x straight", "over2", "%d"), ("doubling back", "rev", "%d"),
                ("near hostile flight master", "hostile", "%d"), ("seconds shown, median", "secs", "%.0f")]
    out += ["4. CORPUS, MEASURED AGAINST THE MESH", "",
            "  offGround: yards of the drawn line more than 1 yd (ground plane) from the navmesh's main ground at",
            "  any height, sampled every yard; walk legs only. Stage 2's navgraph lines are measured the same way",
            "  here from their saved points (no jump legs known for those: a drop or lift leg counts if it leaves the",
            "  mesh). 'all' leaves out the %d queries with an unreachable end; they follow apart." % len(unreach), ""]
    import pickle
    with open(os.path.join(graph.CACHE, "navgraph_paths_stage2.pkl"), "rb") as f:
        p2 = pickle.load(f)
    import router as _router
    R = _router.Router()
    for (mode, qid), pts in p2.items():
        if qid in before[("navgraph", mode)]:
            inst = None
            row = before[("navgraph", mode)][qid]
            for q in qs:
                if q["id"] == qid:
                    inst = graph_instance(q)
                    break
            if inst is not None:
                row["offGround"] = N.off_ground(R.continent(inst).mesh, pts)
    for mode in ("safest", "fastest"):
        for label, ids in (("all", reach), ("unreachable end", unreach)):
            cols = [("baseline", "stage 2"), ("baseline", "2b"), ("navgraph", "stage 2"), ("navgraph", "2b")]
            ms = [reach_metrics((before if w == "stage 2" else now)[(e, mode)], ids) for e, w in cols]
            out.append("  == %s, %s" % (mode, label))
            out.append("     %-28s %12s %12s %12s %12s" % ("", "base st2", "base 2b", "navg st2", "navg 2b"))
            for lab, k, f in rows_fmt:
                out.append("     %-28s %12s %12s %12s %12s" % (lab, *[(f % m[k]) if k in m else "-" for m in ms]))
            out.append("")
    return out


def graph_instance(q):
    """A corpus query's continent from its start map, through MapBounds (the same as the scorers')."""
    global _probe
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), "corpus"))
    import corpus
    if "_probe" not in globals():
        lua = corpus.runtime(os.path.join(os.path.dirname(HERE), "corpus", "MapBounds.lua"))
        _probe = (lua, lua.eval("Corpus.Probe"))
    lua, probe = _probe
    p = probe(int(q["fromMap"]), corpus.lua_list(lua, [(float(q["fx"]), float(q["fy"]))]))[1]
    return int(p[3]) if p else None


def main_report():
    import stage2
    with open(stage2.REPORT, encoding="utf-8") as f:
        text = f.read()
    k = text.find(MARK + ":")
    later = ""
    if k >= 0:
        j = text.find("STAGE 2C:", k)          # Stage 2c's section follows and is kept
        later = text[j:] if j >= 0 else ""
        text = text[:k]
    text = text.rstrip("\n") + "\n\n" + "\n".join(section()) + "\n" + ("\n" + later if later else "")
    with open(stage2.REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print("wrote", stage2.REPORT)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "report":
        main_report()
    elif cmd == "sizes":
        main_sizes()
    elif cmd == "quality":
        main_quality(int(sys.argv[2]) if len(sys.argv) > 2 else 500)
    elif cmd == "speed":
        main_speed()
    else:
        print(__doc__)
