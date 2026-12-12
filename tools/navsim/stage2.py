"""Stage 2 report of the navmesh routing spec: tools/navsim/stage2_report.txt and the pictures in cache/stage2_pics/.

    python tools/navsim/routegraph.py build 2991 0 1                  # the routing graphs and overlays (cache/)
    python tools/corpus/corpus.py score --engine navgraph              # results/navgraph_*.tsv, cache/navgraph_paths.pkl
    python tools/navsim/stage2.py                                      # this report (timing pass, pictures, lift list)
    python tools/navsim/stage2.py --timing 0 --no-pics                 # tables only

Reads the corpus results of both engines, the routing graph sizes (cache/route_sizes.json), the lift scan
(cache/lift_candidates.json, lift_scan.py) and the annotations; runs a timing pass of the router with its work
counters and a Lua heap-search benchmark for the WoW estimate; draws the 10 most-changed routes.
"""
import argparse
import json
import math
import os
import pickle
import statistics
import sys
import time

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(TOOLS, "corpus"))
import corpus                 # noqa: E402
import graph                  # noqa: E402
import routegraph as RG       # noqa: E402

CACHE = os.path.join(HERE, "cache")
RESULTS = os.path.join(TOOLS, "corpus", "results")
REPORT = os.path.join(HERE, "stage2_report.txt")
PICS = os.path.join(CACHE, "stage2_pics")
NAMES = {0: "Eastern Kingdoms", 1: "Kalimdor", 2991: "Zephras Isle"}
ADDED_NOW = {"Great Lift, north car", "Great Lift, south car", "Gnomeregan lift"}
WOW_FACTOR = 7                # client Lua against the lupa harness (notes/wow-api.md)

DECISIONS = """\
DECISIONS AND WHY

1. Graph: region merging, regions keyed by zone, radius 60 yd (one vertex per neighbouring region pair, at the
   midpoint of their widest portal). Trial on Eastern Kingdoms, 500 random pairs 150-1500 yd on main ground
   (seed 20261212), 489 of them reached by Detour findPath; ratios are our drawn length over Detour's:

     graph                        routed  fail  funnel med/p95   piecewise med/p95  off-mesh paths  packed (EK)
     region, full key, r=20        482     7    1.052 / 1.172     1.205 / 1.430      5 (max 7 yd)  18.9 MB tight
     region, zone key, r=30        488     1    1.051 / 1.170     1.158 / 1.338      1 (max 3 yd)  11.4 MB tight
     region, zone key, r=45        489     0    1.060 / 1.168     1.135 / 1.287      1 (max 2 yd)   7.8 MB tight
     region, zone key, r=60        489     0    1.073 / 1.194     1.134 / 1.269      3 (max 5 yd)   5.9 MB tight
     corner, tol 3 yd, cap 120     434    55    1.003 / 1.159        (same)          0             36.7 MB
     corner, tol 3 yd, cap 60      418    71    1.049 / 1.684        (same)          0             25.0 MB

   "funnel" string-pulls the whole polygon corridor the graph's route crosses: it needs the fine polygons at draw
   time (51.2 MB for Eastern Kingdoms alone), so it is not an option for the addon. "piecewise" is what the graph
   draws from its own data: each in-region hop's stored string-pulled bends, gate to gate.
   Why regions at r=60: every pair routed, smallest graph, and every edge carries its exact yards per ground class
   (swim, road, hostile), which the level-aware overlays need. The corner graph is shorter where it works (straight
   corner-to-corner lines need no bends stored) but missed 11-15% of pairs (no visible corner near an end: in the
   addon an end has to see a corner, which needs the geometry again), is 4-6x bigger, and its queries were 2.4x
   slower. Its edges would also need the class split along each raycast, which nb_raycast can give, but the misses
   decide it. Cost of the choice: the drawn line is about 13% longer than Detour's at the median, 27% at p95 (gate
   midpoints, see "Drawing" below).

2. Costs and tags (navgraph.py base, routegraph.py).
   - Swimming costs 1.5x its yards; roads 1x in every band; off-road 1.0 / 1.67 / 2.33 / 3.0 in the free / light /
     firm / roads bands; ground hostile to the character's faction 10x in every band, multiplied (a hostile swim on
     the roads band costs 1.5 x 3 x 10).
   - Hostile ground: polygons within 120 yd of a TOWN_, TAXI_ or CITY_ node owned by the other faction (owner from
     addon:GetFlightOwner, Towns[..].faction, Cities[..].faction: Alliance 32 + 16 + 4, Horde 31 + 17 + 3 nodes;
     neutral and "Both" nodes, the goblin towns among them, are not hostile).
   - Zones: each polygon's uiMapID from the continent grid (cities folded into their zone, as the corpus does);
     polygons the grid gives to no zone (coast ribbons, the continent's own map) adopt a neighbouring zone, so no
     overlay has a zone of scraps.
   - Drops one-way (the Stage 1 drops), lifts as timed edges (seconds x 7 yd), doors and Edges.lua transitions
     as fixed edges; none of these is priced by band.

3. Overlays (customizable route planning, partitioned by zone). Cells grow inside one zone, over the region graph,
   to about 2,000 polygons; cells under a quarter of that are folded into their smallest neighbour in the zone.
   A gate between two cells becomes two vertices joined by a free cut edge. For each cell, and each zone, the
   boundary-to-boundary costs for every band and faction; identical matrices are stored once. A query runs
   Dijkstra over: base edges in the start and goal cells, cell cliques elsewhere in the start and goal zones, zone
   cliques everywhere else.
   Deviation: the brief asked to keep each clique's corridor so drawing needs no re-search. Stored at 3 B a hop,
   the corridors come to 116 MB + 366 MB (Eastern Kingdoms, cells + zones, every band and faction) and 106 MB +
   332 MB (Kalimdor): infeasible. The router unpacks each overlay hop instead with a search restricted to that cell
   or zone on the base graph (same weights, so the same cost); its time is in "Timing".
   Cells average 470-700 polygons, not 2,000: a cell can't cross a zone border, and the crumb fold only takes
   cells under 500 polygons.

4. Router (router.py). An end snaps to the nearest main-ground polygon within 5 yd, else 10 yd, else the query is
   flagged ("start off the mesh" / "goal off the mesh"). Without a height, stacked floors are told apart as in
   Stage 1 (Resolver.poly: main ground first, then the floor nearest the terrain). Seconds = (yards + 0.5 x swum
   yards) / 7 + lift seconds (the corpus baseline walks at 7 yd/s). One-to-many is the same search with several
   goals, stopped when the frontier passes the dearest goal found. The search is A*: every yard costs at least 1,
   so the straight distance to the nearest goal bounds the rest, with the fixed edges that save over 20 yd of
   ground (the Rut'theran portal, long drops: 7 in Eastern Kingdoms, 24 in Kalimdor, 1 on Zephras) as waypoints of
   the bound. Shorter drops are left out of it (their ends sit at polygon centres a few yards apart), so the bound
   can overestimate by a few yards; on 150 corpus queries every cost matched plain Dijkstra's, with 35% fewer
   vertices settled and 52% fewer edges relaxed at the median (64% fewer at p95).

5. Corpus engine (corpus.py --engine navgraph): safest = the character's level picks each zone's band from
   ZoneLevels.lua (free at zone max - 2 and above, roads below the middle of the range, light / firm in between);
   fastest = free everywhere, hostile ground still 10x. Blocked, wet, worst wall, reversals and the hostile flight
   master distance are measured by the same Lua as the baseline (Corpus.Measure, factored out of Corpus.Score).
   priced = shown = the router's seconds.

6. Drawing. The line is the stored in-region bends, gate midpoint to gate midpoint; on 118 random Eastern Kingdoms
   pairs it is 1.132x Detour's straight path at the median, 1.275x at p95, with 0 lines off the mesh. Tried and
   dropped: sliding each gate along its portal, or along every portal its two regions share, to shorten the line.
   It won under 1% (1.126x) and put 23 of the 118 lines over 1 yd off the mesh, because the stored bends beside a
   gate were pulled for its midpoint. Doubling back is mostly real ground: the corpus measure counts turns over 135
   degrees between legs of 20 yd or more, and Detour's own paths have one on 15 of those 118 pairs (ours: 23). The
   baseline scores lower on it because its lines cut straight through rock.

7. Lifts: the Great Lift (two cars) and the Gnomeregan lift (ring landing down to the instance entrance only) are
   placed from the mesh and the lift models, times estimated and marked "unchecked": true in lifts.json. The
   Skywatcher Plateau lift is left unplaced (no lift model near DOCK_SKYWATCHER; see "Lift candidates").
"""


def num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return v


def read_tsv(path):
    import csv
    with open(path, encoding="utf-8") as f:
        return {r["id"]: {k: num(v) for k, v in r.items()} for r in csv.DictReader(f, delimiter="\t")}


def pct(values, p):
    return corpus.pct(list(values), p) if values else float("nan")


def metrics(rows):
    ok = [r for r in rows if r["status"] == "ok"]
    ratio = [r["drawn"] / r["straight"] for r in ok if r["straight"] > 50 and r["drawn"] > 0]
    m = dict(n=len(rows), ok=len(ok), noroute=sum(1 for r in rows if r["status"] == "noroute"))
    if ok:
        m.update(blocked=sum(1 for r in ok if r["blocked"] > 20), wall=sum(1 for r in ok if r["worstWall"] > 20),
                 blocked_yd=pct([r["blocked"] for r in ok], .5),
                 ratio_med=pct(ratio, .5), ratio_p90=pct(ratio, .9), over2=sum(1 for x in ratio if x > 2),
                 rev=sum(1 for r in ok if r["reversals"] > 0), hostile=sum(1 for r in ok if r["hostile"] >= 0),
                 secs=pct([r["shown"] for r in ok], .5), wet=pct([r["wet"] for r in ok], .5))
        if "offmesh" in ok[0]:
            m["offmesh"] = sum(1 for r in ok if r["offmesh"] > 1)
    ms = [r["ms"] for r in rows if isinstance(r["ms"], float)]
    m.update(ms_med=pct(ms, .5), ms_p95=pct(ms, .95))
    return m


def compare_tables(base, nav, qs):
    out = ["CORPUS: BASELINE (today's engine) AGAINST NAVGRAPH", "",
           "Same 1,120 queries (tools/corpus/Corpus.tsv), walking only. 'blocked' is still measured against",
           "Data/Forever/Blocked.lua, the map the baseline routes on: the navmesh disagrees with it in places (it walks",
           "slopes and bridges the raster calls blocked), so navgraph's blocked yards are a measure of that disagreement",
           "as much as of the route. off-mesh counts lines with over 1 yd off the kept navmesh (jumps left out).", ""]
    rows_fmt = [("queries", "n", "%d"), ("ok", "ok", "%d"), ("noroute / flagged", "noroute", "%d"),
                ("over 20 yd blocked", "blocked", "%d"), ("blocked yd, median", "blocked_yd", "%.0f"),
                ("unbroken wall > 20 yd", "wall", "%d"),
                ("drawn/straight median", "ratio_med", "%.2f"), ("drawn/straight p90", "ratio_p90", "%.2f"),
                ("drawn over 2x straight", "over2", "%d"), ("doubling back", "rev", "%d"),
                ("near hostile flight master", "hostile", "%d"), ("wet yd, median", "wet", "%.0f"),
                ("seconds shown, median", "secs", "%.0f"), ("off the mesh > 1 yd", "offmesh", "%d"),
                ("ms median", "ms_med", "%.0f"), ("ms p95", "ms_p95", "%.0f")]
    kinds = ["all"] + sorted({q["kind"] for q in qs})
    for mode in ("safest", "fastest"):
        out.append("== %s" % mode)
        for kind in kinds:
            sel = [q["id"] for q in qs if kind == "all" or q["kind"] == kind]
            mb = metrics([base[mode][i] for i in sel])
            mn = metrics([nav[mode][i] for i in sel])
            out.append("  %-6s %-28s %10s %10s" % (kind, "", "baseline", "navgraph"))
            for label, k, f in rows_fmt:
                vb = (f % mb[k]) if k in mb else "-"
                vn = (f % mn[k]) if k in mn else "-"
                out.append("         %-28s %10s %10s" % (label, vb, vn))
        out.append("")
    return out


def failures(base, nav, qs):
    out = ["NAVGRAPH QUERIES NOT ROUTED (safest; fastest has the same ends)", "",
           "  'start/goal off the mesh': no kept polygon within 10 yd of the spot (inside a building or rock, or ground",
           "  the reduction dropped as unreachable or unleavable); 'noroute': both ends snapped but lie on different",
           "  pieces of ground.", ""]
    for q in qs:
        r = nav["safest"][q["id"]]
        if r["status"] == "ok":
            continue
        b = base["safest"][q["id"]]
        out.append("  %-32s %-20s baseline %-8s %d %.1f,%.1f -> %d %.1f,%.1f %s" % (
            q["id"], r.get("error") or r["status"], b["status"], q["fromMap"], 100 * q["fx"], 100 * q["fy"],
            q["toMap"], 100 * q["tx"], 100 * q["ty"], q["toNode"]))
    return out + [""]


def worst_lists(base, nav, qs):
    out = []
    kind = {q["id"]: q for q in qs}
    ok = [i for i, r in nav["safest"].items() if r["status"] == "ok" and r["straight"] > 50]
    out += ["WORST 20 NAVGRAPH ROUTES BY DRAWN / STRAIGHT (safest)", "",
            "  %-32s %8s %8s %6s %9s  %s" % ("id", "straight", "drawn", "ratio", "baseline", "start -> goal (map %)")]
    for i in sorted(ok, key=lambda i: -nav["safest"][i]["drawn"] / nav["safest"][i]["straight"])[:20]:
        r, b, q = nav["safest"][i], base["safest"][i], kind[i]
        out.append("  %-32s %8.0f %8.0f %6.2f %9s  %d %.1f,%.1f -> %d %.1f,%.1f %s" % (
            i, r["straight"], r["drawn"], r["drawn"] / r["straight"],
            "%.2f" % (b["drawn"] / b["straight"]) if b["status"] == "ok" and b["straight"] > 0 else b["status"],
            q["fromMap"], 100 * q["fx"], 100 * q["fy"], q["toMap"], 100 * q["tx"], 100 * q["ty"], q["toNode"]))
    out += ["", "WORST 20 NAVGRAPH ROUTES BY BLOCKED YARDS (safest; Blocked.lua under the drawn line)", "",
            "  %-32s %8s %8s %9s %9s %8s" % ("id", "drawn", "blocked", "worstWall", "baseline", "offmesh")]
    for i in sorted(ok, key=lambda i: -nav["safest"][i]["blocked"])[:20]:
        r, b = nav["safest"][i], base["safest"][i]
        out.append("  %-32s %8.0f %8.0f %9.0f %9s %8.1f" % (
            i, r["drawn"], r["blocked"], r["worstWall"], "%.0f" % b["blocked"] if b["status"] == "ok" else b["status"],
            r["offmesh"]))
    return out + [""]


def repro_table(base, nav, qs):
    out = ["REPRO QUERIES SIDE BY SIDE", "",
           "  per mode: status, seconds shown, drawn yd, blocked yd, worst wall, reversals, hostile flight master yd"]
    for q in qs:
        if q["kind"] != "repro":
            continue
        out.append("  %s  (%s %d; %s)" % (q["id"], q["faction"], q["level"], q["note"]))
        for mode in ("safest", "fastest"):
            for eng, res in (("baseline", base), ("navgraph", nav)):
                r = res[mode][q["id"]]
                if r["status"] != "ok":
                    out.append("    %-8s %-8s %s %s" % (mode, eng, r["status"], r.get("error") or ""))
                    continue
                extra = ""
                if eng == "navgraph":
                    extra = "  swum %.0f, drops %d, lifts %d, off-mesh %.1f" % (r["swum"], r["drops"], r["lifts"],
                                                                                r["offmesh"])
                out.append("    %-8s %-8s %5.0f s %7.0f yd  blocked %5.0f  wall %5.0f  rev %d  hostile %5.0f%s" % (
                    mode, eng, r["shown"], r["drawn"], r["blocked"], r["worstWall"], r["reversals"], r["hostile"],
                    extra))
    return out + [""]


def base_section():
    out = ["BASE: REACHABLE AND LEAVABLE GROUND", ""]
    for inst in (2991, 0, 1):
        d = np.load(os.path.join(graph.mesh_dir(inst), "base.npz"))
        keep = d["keep"]
        out.append("  %-17s %9d of %9d polygons kept, %d pieces; %d annotation edges kept, %d ends with no polygon; "
                   "roads %d, swim %d, hostile to Alliance %d, to Horde %d" % (
                       NAMES[inst], keep.sum(), len(keep), len(np.unique(d["lab"][keep])), len(d["xa"]),
                       len(d["missed"]), (d["road"] & keep).sum(), (d["swim"] & keep).sum(), (d["hostA"] & keep).sum(),
                       (d["hostH"] & keep).sum()))
    return out + [""]


def sizes_section():
    s = json.load(open(os.path.join(CACHE, "route_sizes.json"), encoding="utf-8"))
    out = ["SIZES (packed estimates: 4 B per float, 2-4 B per index, strings in Lua so packed = resident)", "",
           "  %-17s %8s %6s %8s %8s %11s %11s %11s %11s" % ("", "regions", "cells", "vertices", "edges", "graph",
                                                          "of it bends", "cell ovl 1f", "zone ovl 1f")]
    tot = dict(g=0, b=0, c=0, z=0, cd=0, zd=0)
    for inst in ("2991", "0", "1"):
        v = s[inst]
        out.append("  %-17s %8d %6d %8d %8d %11d %11d %11d %11d" % (
            NAMES[int(inst)], v["regions"], v["cells"], v["vertices"], v["edges"], v["graph"], v["drawn bends"],
            v["cell overlay, one faction"], v["zone overlay, one faction"]))
        tot["g"] += v["graph"]
        tot["b"] += v["drawn bends"]
        tot["c"] += v["cell overlay, one faction"]
        tot["z"] += v["zone overlay, one faction"]
        tot["cd"] += v["cell overlay, distinct matrices"]
        tot["zd"] += v["zone overlay, distinct matrices"]
    mb = 1e6
    out += ["",
            "  routing graph, all three continents: %.1f MB (drawn bends %.1f MB of it; target about 25 MB)" % (
                tot["g"] / mb, tot["b"] / mb),
            "  overlays, one faction loaded: cells %.1f MB + zones %.1f MB = %.1f MB" % (
                tot["c"] / mb, tot["z"] / mb, (tot["c"] + tot["z"]) / mb),
            "  overlays, both factions (distinct matrices shared): %.1f MB" % ((tot["cd"] + tot["zd"]) / mb),
            "  total with one faction: %.1f MB (budget: under 100 MB resident)" % ((tot["g"] + tot["c"] + tot["z"]) / mb),
            "  not stored: overlay corridors (see decision 3); the fine polygons (51 MB for Eastern Kingdoms alone)", ""]
    return out


def lift_section(router):
    cands = json.load(open(os.path.join(CACHE, "lift_candidates.json"), encoding="utf-8"))
    lifts = json.load(open(os.path.join(HERE, "annotations", "lifts.json"), encoding="utf-8"))
    nodes = {n["id"]: n for n in router.nodes}
    bounds = router.bounds
    zones = graph.Zones(bounds)
    ends = []
    for lf in lifts["lifts"]:
        for e in (lf["a"], lf["b"]):
            if "node" in e:
                n = nodes.get(e["node"])
                if n:
                    ends.append((lf["instance"], n["x"], n["y"], lf["name"]))
            else:
                ends.append((lf["instance"], e["x"], e["y"], lf["name"]))
    out = ["LIFT CANDIDATES", "",
           "Every M2 and WMO placed on the three continents (and every doodad inside their WMOs) whose model, group or",
           "doodad name matches elevator|lift|gondola|cablecar|funicular|winch|pulley (lift_scan.py). Status: annotated",
           "(a lift in lifts.json before this stage), added now (this stage), or not a lift. 'stacked' is the height",
           "span of navmesh floors within 15 yd: a lift needs ground well above and below.", ""]
    rows = []
    for c in cands:
        inst, x, y, z = c["instance"], c["x"], c["y"], c["z"]
        zone = int(zones.tag(inst, [x], [y])[0])
        mx = my = float("nan")
        if zone in bounds:
            mx, my = graph.to_map(bounds[zone], x, y)
        reach = 150 if "levator" in c["name"] and c["kind"] == "wmo" else 60     # a WMO's origin can sit off its shaft
        near = [e for e in ends if e[0] == inst and math.hypot(e[1] - x, e[2] - y) < reach]
        cont = router.continent(inst)
        hs = [cont.g.dist2d(p, x, y)[1] for _, _, p in cont.g.snap(x, y, None, 15.0, None)]
        span = (max(hs) - min(hs)) if hs else 0.0
        if near:
            names = sorted({e[3] for e in near})
            status = ("added now: " if any(n in ADDED_NOW for n in names) else "annotated: ") + "; ".join(names)
        elif "ulley" in c["name"]:
            status = "not a lift (mine/crate pulley decor)"
        else:
            status = "not a lift"
        rows.append((0 if near else 1, c["name"], inst, x, y, z, zone, mx, my, span, status, c["kind"]))
    rows.sort(key=lambda r: (r[0], r[2], r[1], r[3]))
    for _, name, inst, x, y, z, zone, mx, my, span, status, kind in rows:
        out.append("  %-46s %-17s %9.1f %9.1f %7.1f  zone %4d  map %5.1f, %5.1f  stacked %5.0f  %s  [%s]" % (
            name[:46], NAMES[inst], x, y, z, zone, 100 * mx, 100 * my, span, status, kind))
    out += ["", "  Unplaced:"]
    for u in lifts.get("unplaced", []):
        out.append("    %s: %s" % (u["name"], u["why"]))
    return out + [""]


def lua_bench(lua):
    """Microseconds per settled vertex and per relaxed edge of a binary-heap Dijkstra in this Lua, with edge weights
    read from a packed string (string.byte) as the addon would store them."""
    code = """
    local V, D = ...
    local adj, wts = {}, {}
    math.randomseed(12345)
    local function rnd(n) return math.random(0, n - 1) end
    local bytes = {}
    for v = 1, V do
        local a = {}
        for k = 1, D do a[k] = rnd(V) + 1; bytes[#bytes + 1] = string.char(rnd(200) + 1, rnd(256)) end
        adj[v] = a
    end
    local W = table.concat(bytes)
    local function run()
        local dist, heap, hk, n = {}, {}, {}, 0
        local function push(v, d)
            n = n + 1
            local i = n
            while i > 1 do
                local p = math.floor(i / 2)
                if hk[p] <= d then break end
                heap[i], hk[i] = heap[p], hk[p]
                i = p
            end
            heap[i], hk[i] = v, d
        end
        local function pop()
            local v, d = heap[1], hk[1]
            local lv, ld = heap[n], hk[n]
            heap[n], hk[n] = nil, nil
            n = n - 1
            local i = 1
            while true do
                local c = i * 2
                if c > n then break end
                if c < n and hk[c + 1] < hk[c] then c = c + 1 end
                if hk[c] >= ld then break end
                heap[i], hk[i] = heap[c], hk[c]
                i = c
            end
            if n > 0 then heap[i], hk[i] = lv, ld end
            return v, d
        end
        dist[1] = 0
        push(1, 0)
        local settled, relaxed = 0, 0
        local done = {}
        while n > 0 do
            local u, d = pop()
            if not done[u] then
                done[u] = true
                settled = settled + 1
                local a = adj[u]
                local base = ((u - 1) * D) * 2
                for k = 1, D do
                    local b1, b2 = string.byte(W, base + k * 2 - 1, base + k * 2)
                    local nd = d + b1 * 256 + b2
                    local v = a[k]
                    relaxed = relaxed + 1
                    if nd < (dist[v] or 1e30) then dist[v] = nd push(v, nd) end
                end
            end
        end
        return settled, relaxed
    end
    local t0 = os.clock()
    local s, r = run()
    return os.clock() - t0, s, r
    """
    f = lua.execute("return function(...) " + code + " end")
    out = []
    for D in (4, 16, 64):
        V = 400000 // D
        secs, s, r = f(V, D)
        out.append((D, secs, s, r))
    # Fit secs = a * settled + b * relaxed over the three runs (least squares).
    A = np.array([[s, r] for _, _, s, r in out], float)
    y = np.array([t for _, t, _, _ in out], float)
    a, b = np.linalg.lstsq(A, y, rcond=None)[0]
    return max(a, 0) * 1e6, max(b, 0) * 1e6, out


def timing_section(nav, qs, n, lua, rng_seed=7):
    out = ["TIMING", ""]
    import random
    rng = random.Random(rng_seed)
    sample = rng.sample(qs, min(n, len(qs)))
    router = nav.router
    rec = []
    for q in sample:
        a = nav.world(int(q["fromMap"]), float(q["fx"]), float(q["fy"]))
        if q["toNode"]:
            nd = nav.node(q["toNode"])
            b = (float(nd[1]), float(nd[2]), int(nd[3])) if nd else None
        else:
            b = nav.world(int(q["toMap"]), float(q["tx"]), float(q["ty"]))
        if not a or not b or a[2] != b[2]:
            continue
        t0 = time.perf_counter()
        res = router.route(a[:2], b[:2], a[2], q["faction"], int(q["level"]))
        total = (time.perf_counter() - t0) * 1000
        if res["status"] != "ok":
            continue
        rec.append(dict(total=total, search=router.last_search["ms"], settled=router.last_search["settled"],
                        relaxed=router.last_search["relaxed"], unpack_ms=router.last_unpack[0],
                        unpack_v=router.last_unpack[1]))
    if not rec:
        return out + ["  (no timed queries)", ""]

    def mp(k):
        v = [r[k] for r in rec]
        return pct(v, .5), pct(v, .95)
    us_settle, us_relax, runs = lua_bench(lua)
    deg = 7.2                 # base-graph edges per vertex (442,627 / 61,882 in Eastern Kingdoms)
    est = [WOW_FACTOR * (r["settled"] * us_settle + r["relaxed"] * us_relax +
                         r["unpack_v"] * (us_settle + deg * us_relax)) / 1000 for r in rec]
    est_search = [WOW_FACTOR * (r["settled"] * us_settle + r["relaxed"] * us_relax) / 1000 for r in rec]
    out += ["  Router, Python (numpy + heapq; unpacking in C), %d corpus queries in safest mode, continents loaded:" % len(rec),
            "    whole query    median %.0f ms, p95 %.0f ms" % mp("total"),
            "    overlay search median %.0f ms, p95 %.0f ms; settled median %.0f, p95 %.0f; edges relaxed median %.0f, "
            "p95 %.0f" % (mp("search") + mp("settled") + mp("relaxed")),
            "    unpacking      median %.0f ms, p95 %.0f ms; vertices settled by its restricted searches median %.0f, p95 %.0f" % (
                mp("unpack_ms") + mp("unpack_v")),
            "",
            "  WoW Lua estimate. Benchmark in this harness's Lua (lupa): a binary-heap Dijkstra reading 2-byte weights",
            "  from a packed string costs %.2f us per settled vertex and %.2f us per relaxed edge (fit over runs of %s)." % (
                us_settle, us_relax, ", ".join("%d settled / %d relaxed in %.2f s" % (s, r, t) for _, t, s, r in runs)),
            "  Client Lua is about %dx slower than this harness (notes/wow-api.md), so:" % WOW_FACTOR,
            "    overlay search alone       median %.1f ms, p95 %.1f ms" % (pct(est_search, .5), pct(est_search, .95)),
            "    search + unpacking         median %.1f ms, p95 %.1f ms" % (pct(est, .5), pct(est, .95)),
            "  Budget: well under 10 ms typical. %s" % (
                "Met." if pct(est, .5) < 10 else "Not met: the estimate's median is over 10 ms."),
            "  What a Lua port keeps: the same vertices settled and edges relaxed (the same algorithm over the same",
            "  data), so the counts above carry over exactly. What differs: Python's per-vertex overhead is far above",
            "  Lua's for this loop, so Python's milliseconds don't predict WoW's; the Lua figure rests on the benchmark",
            "  and the 7x factor, not on a port, and the benchmark's heap and string reads are simpler than a real",
            "  port's (overlay rows hold 4-byte prices and a vertex lookup per entry).",
            "  Where the time goes: relaxations, not settles. A zone's clique row has as many entries as the zone has",
            "  boundary vertices (up to 420 in Eastern Kingdoms, 610 in Kalimdor), so the p95 query relaxes ~%dk edges." % (
                mp("relaxed")[1] / 1000),
            "  Levers, not tried: smaller zone overlays (split the biggest zones in two), dropping dominated clique",
            "  entries (a boundary pair whose best path runs through a third boundary vertex), a third overlay level",
            "  over zones, and for unpacking a stored next-hop per clique entry (about the overlays' size again) instead",
            "  of a restricted search; drawing can also be spread over frames after the route is chosen.", ""]
    return out


def pictures(nav, qs, base, navr, paths, lua, count=10):
    os.makedirs(PICS, exist_ok=True)
    score = lua.eval("Corpus.Score")
    grid = lua.eval("Corpus.BlockedGrid")
    cand = []
    for q in qs:
        b, n = base["safest"][q["id"]], navr["safest"][q["id"]]
        if b["status"] == "ok" and n["status"] == "ok" and n["straight"] > 300 and ("safest", q["id"]) in paths:
            change = max(b["drawn"], n["drawn"]) / max(1.0, min(b["drawn"], n["drawn"]))
            change += abs(b["blocked"] - n["blocked"]) / max(1.0, n["straight"])
            cand.append((change, q))
    cand.sort(key=lambda c: -c[0])
    out = ["PICTURES (the %d most-changed routes, safest; grey = kept navmesh shaded by height, blue = swim," % count,
           "purple = mesh not kept, orange tint = Blocked.lua, red = baseline line, green = navgraph line,",
           "white dot = start, yellow = goal)", ""]
    for change, q in cand[:count]:
        qd = dict(faction=q["faction"], level=int(q["level"]), fromMap=int(q["fromMap"]), fx=float(q["fx"]),
                  fy=float(q["fy"]), toMap=int(q["toMap"]), tx=float(q["tx"]), ty=float(q["ty"]), toNode=q["toNode"])
        score(lua.table_from(qd), "safest")
        bl = [(float(p[1]), float(p[2]), int(p[3])) for p in lua.eval("Corpus.lastLine").values()]
        nl = paths[("safest", q["id"])]
        inst = bl[0][2] if bl else nav.world(qd["fromMap"], qd["fx"], qd["fy"])[2]
        bl = np.array([(x, y) for x, y, c in bl if c == inst]) if bl else np.zeros((0, 2))
        nl = np.asarray(nl)[:, :2]
        allp = np.vstack([bl, nl]) if len(bl) else nl
        x0, y0 = allp.max(0) + 150
        x1, y1 = allp.min(0) - 150
        span = max(x0 - x1, y0 - y1)
        px = max(1.0, span / 1000.0)            # yards per pixel
        W, H = int((y0 - y1) / px) + 1, int((x0 - x1) / px) + 1

        def to_px(x, y):
            return (y0 - y) / px, (x0 - x) / px
        c = nav.router.continent(inst)
        g, keep, swim = c.g, c.base.keep, c.base.swim
        sel = np.nonzero((g.lo[:, 0] <= x0) & (g.hi[:, 0] >= x1) & (g.lo[:, 1] <= y0) & (g.hi[:, 1] >= y1))[0]
        zc = g.centre[sel, 2]
        lo, hi = (np.percentile(zc, 2), np.percentile(zc, 98)) if len(zc) else (0, 1)
        im = Image.new("RGB", (W, H), (90, 20, 20))
        dr = ImageDraw.Draw(im)
        for p in sel[np.argsort(g.centre[sel, 2])]:
            v = g.poly(p)
            pts = [to_px(vx, vy) for vx, vy, _ in v]
            if not keep[p]:
                col = (130, 60, 170)
            elif swim[p]:
                col = (60, 110, 220)
            else:
                s = int(110 + 120 * min(1, max(0, (g.centre[p, 2] - lo) / max(1, hi - lo))))
                col = (s, s, s)
            dr.polygon(pts, fill=col)
        step = max(4.0, px * 4)
        nx, ny = int((x0 - x1) / step) + 1, int((y0 - y1) / step) + 1
        blk = grid(inst, x0, y0, step, nx, ny)
        tint = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        td = ImageDraw.Draw(tint)
        for j in range(ny):
            for i in range(nx):
                if blk[j * nx + i + 1] == 1:
                    cx, cy = to_px(x0 - i * step, y0 - j * step)
                    td.rectangle([cx, cy, cx + step / px, cy + step / px], fill=(255, 140, 0, 120))
        im = Image.alpha_composite(im.convert("RGBA"), tint).convert("RGB")
        dr = ImageDraw.Draw(im)
        if len(bl) > 1:
            dr.line([to_px(x, y) for x, y in bl], fill=(230, 40, 40), width=3)
        dr.line([to_px(x, y) for x, y in nl], fill=(40, 220, 60), width=3)
        for (x, y), col in ((nl[0], (255, 255, 255)), (nl[-1], (255, 230, 0))):
            cx, cy = to_px(x, y)
            dr.ellipse([cx - 6, cy - 6, cx + 6, cy + 6], fill=col, outline=(0, 0, 0))
        path = os.path.join(PICS, "%s.png" % q["id"])
        im.save(path)
        b, n = base["safest"][q["id"]], navr["safest"][q["id"]]
        out.append("  %s  baseline %.0f yd (%.0f blocked), navgraph %.0f yd (%.0f blocked), %.1f yd/px" % (
            os.path.relpath(path, REPO).replace("\\", "/"), b["drawn"], b["blocked"], n["drawn"], n["blocked"], px))
    return out + [""]


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--timing", type=int, default=300, help="queries in the timing pass (0: skip)")
    p.add_argument("--no-pics", action="store_true")
    args = p.parse_args()
    qs = corpus.read_corpus()
    for q in qs:
        for k in ("fx", "fy", "tx", "ty"):
            q[k] = float(q[k])
        q["fromMap"], q["toMap"], q["level"] = int(q["fromMap"]), int(q["toMap"]), int(q["level"])
    base = {m: read_tsv(os.path.join(RESULTS, "baseline_%s.tsv" % m)) for m in ("safest", "fastest")}
    navr = {m: read_tsv(os.path.join(RESULTS, "navgraph_%s.tsv" % m)) for m in ("safest", "fastest")}
    with open(os.path.join(CACHE, "navgraph_paths.pkl"), "rb") as f:
        paths = pickle.load(f)
    lua = corpus.runtime(os.path.join(TOOLS, "corpus", "MapBounds.lua"))
    nav = corpus.NavgraphScorer(lua)
    out = ["Stage 2 of the navmesh routing spec: the routing graph, level-aware overlays and router (Forever)",
           "Generated by tools/navsim/stage2.py, %s. Offline tools only: no addon code or Data/ changes." %
           time.strftime("%Y-%m-%d %H:%M"), ""]
    out += DECISIONS.split("\n") + [""]
    out += base_section()
    out += sizes_section()
    out += compare_tables(base, navr, qs)
    out += failures(base, navr, qs)
    out += worst_lists(base, navr, qs)
    out += repro_table(base, navr, qs)
    if args.timing:
        out += timing_section(nav, qs, args.timing, lua)
    if not args.no_pics:
        out += pictures(nav, qs, base, navr, paths, lua)
    out += lift_section(nav.router)
    with open(REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print("wrote %s (%d lines)" % (os.path.relpath(REPORT, REPO), len(out)))


if __name__ == "__main__":
    main()
