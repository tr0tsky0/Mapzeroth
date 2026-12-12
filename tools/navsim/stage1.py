"""Stage 1 of the navmesh routing spec: is the ground graph sound, and how big is it? -> stage1_report.txt

    python tools/navsim/detour.py world      # once (or when the mesh inputs change): the continents' navmeshes
    python tools/navsim/graph.py export      # each mesh -> its polygon graph (cache/w<instance>_dt/graph.bin)
    python tools/navsim/stage1.py            # this report, ~3 min

Checks, per continent:
  snap        every node has a polygon within 5 yd (nodes have no height: the floor nearest the terrain is taken,
              unless annotations/floors.json gives one)
  components  how many, the biggest; every node reaches a flight master of its zone (TAXI_ nodes, either faction,
              cities folded into their zones as the corpus does) over the mesh, drops and annotations
  pockets     ground you can drop into but not walk out of
  links       each hand-drawn road link (tools/roads/links/<zone>.json) and each walking edge in Edges.lua, as a mesh
              path between its ends: "walks" (at most 1.3x the link), "needs annotation" (no path, or longer),
              "suspect" (the mesh walks it, but the drawn line crosses ground the mesh doesn't cover)
  size        polygons, edges, vertices; packed size at 32 bits a field; build time
"""
import json
import math
import os
import re
import sys
import time
from collections import Counter, defaultdict, deque

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(TOOLS, "roads"))
sys.path.insert(0, os.path.join(TOOLS, "roads", "links"))

import annotations as ann       # noqa: E402
import graph                    # noqa: E402
import nodes as nodes_mod       # noqa: E402

REPORT = os.path.join(HERE, "stage1_report.txt")
SNAP_R = 5.0
LINK_RATIO = 1.3
UNWALKABLE_RUN = 12.0   # yd of drawn link in a row over quads the mesh's main ground doesn't cover: "crosses"


def ground_fn(instance):
    import detour
    import quads
    q = detour.quads_of(instance)
    G, r0, c0 = q["ground"], q["q0r"], q["q0c"]

    def f(x, y):
        r, k = int((quads.ORIGIN - x) // quads.SP) - r0, int((quads.ORIGIN - y) // quads.SP) - c0
        if 0 <= r < G.shape[0] and 0 <= k < G.shape[1]:
            return float(G[r, k])
        return float("nan")
    return f, q


def terrain_area(g, q):
    import quads
    r = ((quads.ORIGIN - g.centre[:, 0]) // quads.SP).astype(int) - q["q0r"]
    k = ((quads.ORIGIN - g.centre[:, 1]) // quads.SP).astype(int) - q["q0c"]
    ok = (r >= 0) & (r < q["area"].shape[0]) & (k >= 0) & (k < q["area"].shape[1])
    out = np.zeros(g.P, np.int64)
    out[ok] = q["area"][r[ok], k[ok]]
    return out


def where(zones, bounds, instance, x, y):
    """'Zone name-free' map spot: uiMapID x, y (percent) of the zone holding world (x, y)."""
    m = int(zones.tag(instance, [x], [y])[0])
    if m and m in bounds:
        mx, my = graph.to_map(bounds[m], x, y)
        return "%d %.1f, %.1f" % (m, mx * 100, my * 100)
    return "world %.0f, %.0f" % (x, y)


def condensed(lab, edges):
    """Component graph: comp -> set of comps reachable in one annotation edge."""
    adj = defaultdict(set)
    for a, b, *_ in edges:
        ca, cb = lab[a], lab[b]
        if ca != cb:
            adj[ca].add(cb)
    return adj


def reach_from(start, adj):
    seen = {start}
    dq = deque([start])
    while dq:
        u = dq.popleft()
        for v in adj.get(u, ()):
            if v not in seen:
                seen.add(v)
                dq.append(v)
    return seen


def hand_links():
    """[(name, instance, [(world x, y), ...])] from tools/roads/links/<zone>.json."""
    import zones as lz
    out = []
    for name, zone in lz.ZONES.items():
        path = lz.lines_path(name)
        if not os.path.exists(path):
            continue
        for k, line in enumerate(json.load(open(path, encoding="utf-8"))):
            pts = [lz.px_to_world(zone, x, y) for x, y in line]
            if len(pts) >= 2:
                out.append(("%s #%d" % (name, k + 1), zone["instance"], pts))
    return out


def walk_edges():
    """[(from, to, note)] walking edges of Data/Forever/Edges.lua."""
    text = open(os.path.join(REPO, "Data", "Forever", "Edges.lua"), encoding="utf-8").read()
    out = []
    for m in re.finditer(r'\{ from = "([^"]+)", to = "([^"]+)", method = "walk"([^}]*)\}', text):
        out.append((m.group(1), m.group(2), m.group(3).strip(" ,")))
    return out


def line_length(pts):
    return sum(math.dist(a, b) for a, b in zip(pts, pts[1:]))


def uncovered_run(pts, cover, r0, c0):
    """Longest run (yd) of the polyline over quads not covered by the main mesh's ground or swim (cover.npz)."""
    import quads
    best = run = 0.0
    step = 2.0
    for (ax, ay), (bx, by) in zip(pts, pts[1:]):
        L = math.hypot(bx - ax, by - ay)
        n = max(1, int(L / step))
        for i in range(n):
            x, y = ax + (bx - ax) * i / n, ay + (by - ay) * i / n
            r, c = int((quads.ORIGIN - x) // quads.SP) - r0, int((quads.ORIGIN - y) // quads.SP) - c0
            ok = 0 <= r < cover.shape[0] and 0 <= c < cover.shape[1] and cover[r, c] in (1, 2)
            run = 0.0 if ok else run + L / n
            best = max(best, run)
    return best


def main():
    t_all = time.time()
    out = []

    def log(s=""):
        print(s, flush=True)
        out.append(s)

    bounds = graph.map_bounds()
    zones = graph.Zones(bounds)
    roads = graph.read_roads()
    all_nodes = nodes_mod.load(bounds)
    by_id = {n["id"]: n for n in all_nodes}
    world_log = open(os.path.join(graph.CACHE, "world_dt.log"), encoding="utf-8").read() \
        if os.path.exists(os.path.join(graph.CACHE, "world_dt.log")) else ""

    summary, sizes, snap_rows, reach_rows, pocket_rows, link_rows, ambiguous = [], [], [], [], [], [], []
    comp_rows, annot_rows, nofm = [], [], Counter()
    lifts_json = ann.load("lifts")
    import detour
    for inst, cname in graph.CONTINENTS.items():
        log("%s (instance %d)" % (cname, inst))
        t0 = time.time()
        _, t_export = graph.export(inst)
        g = graph.Graph(inst)
        t1 = time.time()
        g.build_index()
        g.tag_zones(zones)
        g.tag_roads(roads.get(inst, []))
        t_tags = time.time() - t1
        ground, q = ground_fn(inst)
        area = terrain_area(g, q)
        here = {n["id"]: n for n in all_nodes if n["instance"] == inst}
        cut, cut_rows = ann.cut_mask(g, inst, area, here)
        res = ann.Resolver(g, here, ground, cut)

        # Components of the mesh, cut-outs taken out.
        keep = ~cut[g.ea] & ~cut[g.eb]
        lab = graph.components(g.P, g.ea[keep], g.eb[keep])
        lab_live = lab[~cut]
        u, cnt = np.unique(lab_live, return_counts=True)
        order = np.argsort(-cnt)
        main_lab = u[order[0]]
        big_labs = u[cnt >= ann.BIG]
        res.set_main((lab == main_lab) & ~cut, np.isin(lab, big_labs) & ~cut)
        extra, missed = ann.extra_edges(g, res, inst, log)
        t_build = time.time() - t0
        log("  graph: %d polygons, %d edges, export %.1fs, load %.1fs, tags %.1fs (%.0fs in all)" % (
            g.P, g.E, t_export, g.load_time, t_tags, t_build))
        comp_rows.append((cname, len(u), cnt[order[:6]].tolist(), int((cnt == 1).sum()), int((cnt < 10).sum()),
                          int(cnt[order[0]]), int((~cut).sum())))
        size_of = dict(zip(u.tolist(), cnt.tolist()))
        adj = condensed(lab, extra)
        main_reach = reach_from(main_lab, adj)
        # Undirected merge (annotations both ways) for the "with annotations" count.
        und = defaultdict(set)
        for a, bs in adj.items():
            for b in bs:
                und[a].add(b)
                und[b].add(a)
        seen, merged = set(), 0
        for c in u.tolist():
            if c not in seen:
                merged += 1
                seen |= reach_from(c, und)
        annot_rows.append((cname, len(extra), sum(1 for e in extra if e[3] == "drop"), missed, cut_rows, merged))

        # Snap every node.
        node_poly = {}
        for n in sorted(here.values(), key=lambda n: n["id"]):
            p = res.node_poly(n, SNAP_R)
            if p is None:
                far = res.node_poly(n, 200.0)
                d = "%.0f yd" % far[1] if far else "none within 200 yd"
                snap_rows.append((cname, n["id"], "%d %.1f, %.1f" % (n["map"], n["mx"] * 100, n["my"] * 100), d))
                continue
            node_poly[n["id"]] = p[0]
            gz = ground(n["x"], n["y"])
            if n["id"] not in res.floors and gz == gz and abs(p[2] - gz) > 8:
                ambiguous.append("%s %+.0f" % (n["id"], p[2] - gz))

        # Each node to its zone's flight masters.
        fm_by_zone = defaultdict(list)
        for i, p in node_poly.items():
            if i.startswith("TAXI_"):
                fm_by_zone[graph.CITY_FOLD.get(here[i]["map"], here[i]["map"])].append(i)
        reach_cache = {}
        for i, p in node_poly.items():
            if i.startswith("TAXI_"):
                continue
            z = graph.CITY_FOLD.get(here[i]["map"], here[i]["map"])
            fms = fm_by_zone.get(z)
            if not fms:
                nofm[(cname, z)] += 1
                continue
            c = lab[p]
            if c not in reach_cache:
                reach_cache[c] = reach_from(c, adj)
            if not any(lab[node_poly[f]] in reach_cache[c] for f in fms):
                n = here[i]
                reach_rows.append((cname, i, "%d %.1f, %.1f" % (n["map"], n["mx"] * 100, n["my"] * 100),
                                   "%d polygons" % size_of.get(int(c), 0), ", ".join(fms)))

        # One-way pockets: components reached from the main ground that can't get back to it.
        back = defaultdict(set)
        for a, bs in adj.items():
            for b in bs:
                back[b].add(a)
        to_main = reach_from(main_lab, back)
        both = main_reach & to_main
        useful = sum(size_of.get(int(c), 0) for c in both)
        comp_rows[-1] = comp_rows[-1] + (useful, len(both))
        for c in sorted(main_reach - to_main - {main_lab}, key=lambda c: -size_of.get(int(c), 0)):
            polys = np.nonzero(lab == c)[0]
            cx, cy = g.centre[polys, 0].mean(), g.centre[polys, 1].mean()
            ins = [e[4] for e in extra if lab[e[1]] == c and lab[e[0]] != c]
            pocket_rows.append((cname, size_of.get(int(c), len(polys)), where(zones, bounds, inst, cx, cy),
                                "; ".join(ins[:3]) + (" (+%d more)" % (len(ins) - 3) if len(ins) > 3 else "")))

        # Hand-drawn links and Edges.lua's walks, on the mesh.
        m = detour.Mesh("w%d" % inst)
        g.csr(keep)
        cv = np.load(os.path.join(graph.mesh_dir(inst), "cover.npz"))
        cover, cr0, cc0 = cv["cover"], int(cv["r0"]), int(cv["c0"])
        tasks = []
        for name, li, pts in hand_links():
            if li != inst:
                continue
            ends = []
            for x, y in (pts[0], pts[-1]):
                p = res.poly(x, y, None, r=15.0)
                ends.append(None if p is None else (x, y, p[2], p[0]))
            tasks.append(("link " + name, pts, ends))
        for a, b, note in walk_edges():
            if a not in here or b not in here:
                continue
            na, nb = here[a], here[b]
            ends = []
            for n in (na, nb):
                p = res.node_poly(n, 15.0)
                ends.append(None if p is None else (n["x"], n["y"], p[2], p[0]))
            tasks.append(("edge %s -> %s%s" % (a, b, " (%s)" % note if note else ""), [(na["x"], na["y"]), (nb["x"], nb["y"])], ends))
        for name, pts, ends in tasks:
            L = line_length(pts)
            spot = "%s -> %s" % (where(zones, bounds, inst, *pts[0]), where(zones, bounds, inst, *pts[-1]))
            if None in ends:
                link_rows.append((cname, "needs annotation", name, spot, "%.0f yd drawn; an end has no mesh within 15 yd" % L))
                continue
            r = None
            if lab[ends[0][3]] == lab[ends[1][3]]:
                r = m.path(ends[0][:3], ends[1][:3], ext=(2.0, 4.0, 2.0))
                if r is None or not r[3]:       # Detour's search ran out of nodes (65535): the graph's own A*
                    a_ = g.astar(ends[0][3], ends[1][3])
                    r = None if a_ is None else (a_[0], 0.0, None, True)
            run = uncovered_run(pts, cover, cr0, cc0)
            lifted = any({e["node"] for e in (it["a"], it["b"]) if "node" in e} >= set(name.split()[1:4:2])
                         for it in lifts_json["lifts"]) if name.startswith("edge ") else False
            if r is None or not r[3]:
                verdict, why = "needs annotation", "%.0f yd drawn; no mesh path (the ends are on different pieces)%s" % (
                    L, "; lifts.json has it" if lifted else "")
            elif r[0] > LINK_RATIO * L + 5:
                verdict, why = "needs annotation", "%.0f yd drawn; mesh path %.0f yd (%.1fx)" % (L, r[0], r[0] / max(L, 1))
            elif run >= UNWALKABLE_RUN:
                verdict, why = "suspect", "%.0f yd drawn, %.0f yd of it in a row off the mesh; mesh path %.0f yd" % (L, run, r[0])
            else:
                verdict, why = "walks", "%.0f yd drawn; mesh path %.0f yd%s" % (L, r[0], ", %.0f swum" % r[1] if r[1] > 1 else "")
            link_rows.append((cname, verdict, name, spot, why))
        m.lib.nb_close(m.h)

        # Size.
        uv = g.unique_vertices()
        sizes.append(dict(name=cname, P=g.P, E=g.E, V=g.V, UV=uv, X=len(extra), idx=int(g.nverts.sum()),
                          swim=int(g.swim.sum()), road=int(g.on_road.sum()), zones=len(np.unique(g.zone)),
                          untagged=int((g.zone == 0).sum()), build=t_build, export=t_export, load=g.load_time,
                          tags=t_tags, graph_mb=os.path.getsize(os.path.join(graph.mesh_dir(inst), "graph.bin")) / 2 ** 20,
                          mesh_mb=os.path.getsize(os.path.join(graph.mesh_dir(inst), "navmesh.bin")) / 2 ** 20))
        # Tag sanity: the zone tagged under each snapped node, against the node's own map.
        agree = sum(1 for i, p in node_poly.items()
                    if g.zone[p] == graph.CITY_FOLD.get(here[i]["map"], here[i]["map"]))
        sizes[-1]["tag_agree"] = (agree, len(node_poly))
        log("  %d nodes snapped of %d; %d components (%.0fs)" % (len(node_poly), len(here), len(u), time.time() - t0))
        del g, lab

    # ------------------------------------------------------------------------------------------------ report
    R = []
    R.append("Stage 1: the ground graph (tools/navsim/stage1.py, %s)" % time.strftime("%Y-%m-%d"))
    R.append("")
    R.append("Built from each continent's Detour navmesh (detour.py world; agent 2 yd tall, 0.5 yd radius, climb 1 yd,")
    R.append("slope 50 degrees, 0.52 yd cells), unchanged since 2026-12-10, so not rebuilt. Build times from that run's log:")
    built = [re.search(r"(\d+) mesh tiles -> .*navmesh\.bin \((\d+) MB, (\d+)s\)", line).groups()
             for line in world_log.splitlines() if "mesh tiles ->" in line]
    for cname, b in zip(graph.CONTINENTS.values(), built):
        R.append("  %s: %s mesh tiles, navmesh.bin %s MB, built in %s s" % ((cname,) + b))
    cls = Counter(r[1] for r in link_rows)
    tp, te = sum(s["P"] for s in sizes), sum(s["E"] for s in sizes)
    R.append("")
    R.append("Headlines: %d polygons and %d portal edges on three continents, %.0f MB packed as a bare graph (%.0f MB with"
             % (tp, te, sum(s["P"] * 20 + s["E"] * 12 for s in sizes) / 2 ** 20,
                sum(s["UV"] * 12 + s["P"] * 16 + s["idx"] * 4 + s["E"] * 12 for s in sizes) / 2 ** 20))
    R.append("geometry); %s mesh components; %d nodes don't snap within %.0f yd; %d can't reach their zone's flight master;"
             % (" / ".join(str(c[1]) for c in comp_rows), len(snap_rows), SNAP_R, len(reach_rows)))
    R.append("%d one-way pockets; links and walk edges: %s." % (
        len(pocket_rows), ", ".join("%s %d" % (k, cls[k]) for k in ("walks", "needs annotation", "suspect"))))
    R.append("")
    R.append("== Size")
    R.append("")
    for s in sizes:
        R.append("%s: %d polygons (%d swum, %d on or within %.0f yd of a road), %d portal edges, %d annotation edges;" % (
            s["name"], s["P"], s["swim"], s["road"], graph.ROAD_YD, s["E"], s["X"]))
        R.append("  %d polygon corners, %d distinct vertices; %d zones tagged, %d polygons in no zone;" % (
            s["idx"], s["UV"], s["zones"], s["untagged"]))
        R.append("  zone tag under each snapped node = the node's own map (cities folded): %d of %d" % s["tag_agree"])
        full = s["UV"] * 3 * 4 + s["P"] * 4 * 4 + s["idx"] * 4 + s["E"] * 3 * 4
        lean = s["P"] * 5 * 4 + s["E"] * 3 * 4
        R.append("  packed, every field 32 bits:")
        R.append("    with geometry: vertices %d x 3 x 4 = %d; polygons %d x 4 fields (first corner, area, zone, road) x 4 = %d;"
                 % (s["UV"], s["UV"] * 12, s["P"], s["P"] * 16))
        R.append("      corners %d x 4 = %d; edges %d x 3 (a, b, weight) x 4 = %d; total %d B = %.1f MB"
                 % (s["idx"], s["idx"] * 4, s["E"], s["E"] * 12, full, full / 2 ** 20))
        R.append("    graph only: polygons %d x 5 fields (centre x, y, z, zone, flags) x 4 = %d; edges %d x 12 = %d; total %d B = %.1f MB"
                 % (s["P"], s["P"] * 20, s["E"], s["E"] * 12, lean, lean / 2 ** 20))
        R.append("  time: export %.1f s, read and portals %.1f s, tags %.1f s, with annotations %.0f s; navmesh.bin %.0f MB, graph.bin %.0f MB"
                 % (s["export"], s["load"], s["tags"], s["build"], s["mesh_mb"], s["graph_mb"]))
    tp = sum(s["P"] for s in sizes)
    te = sum(s["E"] for s in sizes)
    tl = sum(s["P"] * 20 + s["E"] * 12 for s in sizes)
    tf = sum(s["UV"] * 12 + s["P"] * 16 + s["idx"] * 4 + s["E"] * 12 for s in sizes)
    R.append("All three: %d polygons, %d edges; %.1f MB with geometry, %.1f MB graph only." % (tp, te, tf / 2 ** 20, tl / 2 ** 20))
    R.append("")
    R.append("== Annotations")
    R.append("")
    for cname, nx, nd, missed, cuts, merged in annot_rows:
        R.append("%s: %d edges (%d from drops); cut-outs: %s" % (cname, nx, nd, ", ".join("%s %d polygons" % c for c in cuts) or "none"))
        dm = [x for x in missed if x[0].startswith("drop ")]
        R.append("  drops with no polygon within %.0f yd and %.0f yd of height at an end: %d (top %d, foot %d; listed at the end)"
                 % (ann.DROP_R, ann.DROP_DZ, len(dm), sum(1 for x in dm if x[1] == "top"), sum(1 for x in dm if x[1] == "foot")))
        for name, which, x, y in missed:
            if not name.startswith("drop "):
                R.append("  no polygon for %s's %s (world %.0f, %.0f)" % (name, which, x, y))
    lifts = ann.load("lifts")
    for u_ in lifts.get("unplaced", []):
        R.append("Not placed: %s. %s" % (u_["name"], u_["why"]))
    R.append("")
    R.append("== Connected components (mesh links only, cut-outs removed)")
    R.append("")
    for (cname, n, top, single, small, main, live, useful, nboth), a in zip(comp_rows, annot_rows):
        R.append("%s: %d components (%d with the annotations joining them); the largest %s polygons; %d single polygons, %d under 10."
                 % (cname, n, a[5], ", ".join(str(t) for t in top), single, small))
        R.append("  the largest holds %.1f%% of the %d polygons left; with the annotations, %d pieces (%d polygons, %.1f%%) can"
                 % (100.0 * main / live, live, nboth, useful, 100.0 * useful / live))
        R.append("  be reached from it and left again: the ground a router needs. The rest can't be walked to (plateaus behind")
        R.append("  cliffs, roofs, furniture, walled-off ground), or is reached only over something not annotated yet, like")
        R.append("  Light's Hope's piece; Stage 2 can drop it before packing once the big pieces have been looked at.")
    R.append("")
    R.append("== Snap: nodes with no polygon within %.0f yd (%d)" % (SNAP_R, len(snap_rows)))
    R.append("")
    for cname, i, spot, d in snap_rows:
        R.append("%s  %s  (map %s)  nearest %s" % (cname, i, spot, d))
    R.append("")
    R.append("Nodes have no height: each takes the nearest polygon of its continent's main ground within %.0f yd, else of a"
             % SNAP_R)
    R.append("piece of %d polygons or more, else the floor nearest the terrain there, unless annotations/floors.json gives its"
             % ann.BIG)
    R.append("height. Nodes whose floor so taken is")
    R.append("more than 8 yd off the terrain's height (cities on models, caves; the yards over or under it) (%d):" % len(ambiguous))
    for k in range(0, len(ambiguous), 6):
        R.append("  " + ", ".join(sorted(ambiguous)[k:k + 6]))
    R.append("")
    R.append("== Nodes that can't reach a flight master of their zone (%d)" % len(reach_rows))
    R.append("")
    for cname, i, spot, comp, fms in reach_rows:
        R.append("%s  %s  (map %s)  on a piece of %s; zone's: %s" % (cname, i, spot, comp, fms))
    R.append("")
    R.append("Nodes in zones with no flight master, not checked: %d (%s)" % (
        sum(nofm.values()), ", ".join("%d: %d" % (z, c) for (_, z), c in sorted(nofm.items()))))
    R.append("")
    R.append("== One-way pockets: reached from the main ground, no way back (%d)" % len(pocket_rows))
    R.append("   Small ones are most likely a drop's foot taken onto a rock or a ledge beside the real foot.")
    R.append("")
    for cname, n, spot, ins in pocket_rows:
        R.append("%s  %d polygons at map %s; in by %s" % (cname, n, spot, ins))
    R.append("")
    cls = Counter(r[1] for r in link_rows)
    R.append("== Hand-drawn links and Edges.lua walks on the mesh (%d: %s)" % (
        len(link_rows), ", ".join("%s %d" % (k, cls[k]) for k in ("walks", "needs annotation", "suspect"))))
    R.append("   walks: mesh path at most %.1fx the drawn length; needs annotation: no path or longer; suspect: the mesh"
             % LINK_RATIO)
    R.append("   walks it, but the drawn line runs %.0f yd or more in a row off the mesh's main ground (cover.npz)." % UNWALKABLE_RUN)
    R.append("   Spots are uiMapID x, y (percent), start -> end.")
    R.append("")
    for verdict in ("needs annotation", "suspect", "walks"):
        for cname, v, name, spot, why in link_rows:
            if v == verdict:
                R.append("%-16s %s  %s  %s" % (v, name, spot, why))
    R.append("")
    R.append("== Drops whose top or foot found no polygon (Drops.lua cell centres, world x, y)")
    R.append("")
    for cname, nx, nd, missed, cuts, merged in annot_rows:
        dm = ["%s %s" % (x[0][5:].replace(" at ", " @ "), x[1]) for x in missed if x[0].startswith("drop ")]
        for k in range(0, len(dm), 4):
            R.append("%s  %s" % (cname, "; ".join(dm[k:k + 4])))
    R.append("")
    R.append("Report written in %.0f s." % (time.time() - t_all))
    with open(REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(R) + "\n")
    print("wrote %s" % REPORT)


if __name__ == "__main__":
    main()
