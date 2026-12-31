"""Stage 2's offline router over the routing graph (routegraph.py) and its overlays.

    from router import Router
    r = Router()
    r.route((x, y), (x2, y2), instance, "Alliance", 25)          # level-aware (bands by zone from the level)
    r.route((x, y), (x2, y2), instance, "Horde", 40, free=True)  # free everywhere (hostile towns still priced)
    r.one_to_many((x, y), [(x1, y1), ...], instance, "Horde", 40)

Points are world x, y (yards; x north, y west) on one continent. Each end goes to the nearest kept polygon within 5 yd,
else 10 yd (nodes and corpus spots have no height: annotations.Resolver's rules pick the floor), else the query is
flagged ("start off the mesh" / "goal off the mesh") and not routed.

The search (customizable route planning): the base graph in the start's and goal's cells, each other cell of their
zones by its cell overlay, every other zone by its zone overlay, all in the bands the query's level gives each zone.
The line is unpacked from the overlays by a search restricted to the cell or zone it crosses, then drawn region by
region: each hop's string-pulled walk through its region's polygons (what routegraph.py priced), so the price is
exactly the line drawn's. Ends join their region's vertices the same way.

python tools/navsim/router.py <instance> <x> <y> <x2> <y2> [faction] [level]   # one route, printed
"""
import heapq
import math
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import annotations as ann     # noqa: E402
import graph                  # noqa: E402
import navgraph as N          # noqa: E402
import routegraph as RG       # noqa: E402

SHORTCUT = 20.0              # yd: fixed edges saving more ground than this are waypoints of the A* bound
RUN = 7.0                     # yd a second on foot (annotations.RUN; the corpus' baseline walks at 7)
SNAP = (5.0, 10.0)
FAR_SNAP = 40.0               # an end with no main ground within 10 yd snaps to main ground this far away, flagged "far"
UNREACH_DZ = 15.0             # an end whose own ground (the floor nearest the terrain) isn't main ground, while the
                              # nearest main ground stands this far above or below it, is marked "unreachable"
UNREACH_PIECE = 25            # ... when that ground is a piece of this many polygons or more (not a rock or a roof)


def corner_polys(c, p):
    """The kept polygons under point p (2D within 0.05 yd, height within 2 yd): a line's corner sits on several."""
    return [q for _, _, q in c.g.snap(float(p[0]), float(p[1]), float(p[2]), 0.05, 2.0) if c.base.keep[q]]


def leg_rays(c, pts, gi):
    """Each leg's raycast from its corner's polygon gi[k]. A corner lies on the edges of several polygons and
    findNearestPoly picks one of them, often one the leg doesn't run through, whose ray then fails at once (Stage 3:
    on Zephras Isle about a third of a funnelled line's legs). A failed leg is tried again from the corner's other
    polygons. Returns (gi, rr) with gi updated where another polygon's ray got through."""
    gi = np.array(gi, np.int32)
    rr = c.mesh.raycast(gi, pts[:-1], np.full(len(pts) - 1, -1), pts[1:])
    for k in np.nonzero(rr[:, 0] <= 0)[0].tolist():
        alt = [q for q in corner_polys(c, pts[k]) if q != gi[k]]
        if not alt:
            continue
        r2 = c.mesh.raycast(np.array(alt, np.int32), np.repeat(pts[k][None, :], len(alt), 0),
                            np.full(len(alt), -1), np.repeat(pts[k + 1][None, :], len(alt), 0))
        ok = np.nonzero(r2[:, 0] > 0)[0]
        if len(ok):
            gi[k], rr[k] = alt[int(ok[0])], r2[int(ok[0])]
    return gi, rr


def c_classify(c, pts, pa):
    """Per-class yards along a funnelled line (raycast leg by leg; a leg the ray can't finish counts by its start
    polygon's class)."""
    cls = np.zeros(16)
    if len(pts) > 1:
        gi, _ = c.mesh.nearest(pts[:-1], ext=(0.3, 2.0, 0.3))
        gi = np.where(gi >= 0, gi, pa)
        gi, rr = leg_rays(c, pts, gi)
        for k in range(len(pts) - 1):
            if rr[k, 0] > 0:
                cls += rr[k, 1:]
            else:
                cls[int(c._cls[gi[k]])] += math.dist(pts[k][:2], pts[k + 1][:2])
    return cls


class Continent:
    def __init__(self, instance, nodes):
        import stage1
        self.instance = instance
        self.rg = RG.load(instance)
        self.g = graph.Graph(instance)
        self.g.build_index()
        self.base = N.Base(instance, self.g)
        self.mesh = N.Mesh(instance, exclude=np.nonzero(~self.base.keep)[0])
        self.mesh.set_class(self.base.cls())
        self.start, self.to, self.w, _ = self.base.fine_csr(False)
        k = self.base.kept_edge                       # each directed edge's portal midpoint, in fine_csr's order
        src = np.concatenate([self.g.ea[k], self.g.eb[k]])
        self.fmid = N.f32(np.concatenate([self.g.emid[k], self.g.emid[k]])[np.argsort(src, kind="stable")])
        ground, _ = stage1.ground_fn(instance)
        here = {n["id"]: n for n in nodes if n["instance"] == instance}
        self.res = ann.Resolver(self.g, here, ground, ~self.base.keep)
        self.res.set_main(self.base.keep, self.base.keep)
        rg = self.rg
        # region -> polygons
        o = np.argsort(rg.region, kind="stable")
        self._rpo = o
        self._rpb = np.searchsorted(rg.region[o], np.arange(rg.R + 1))
        self._rp = {}
        self._hop = {}
        # overlay lookups: vertex -> its index in its cell's / zone's boundary list
        self.ix = {}
        for name in rg.levels:
            L = rg.levels[name]
            idx = np.full(rg.V, -1, np.int64)
            for c in range(L["n"]):
                b0, b1 = L["bstart"][c], L["bstart"][c + 1]
                idx[L["bv"][b0:b1]] = np.arange(b1 - b0)
            self.ix[name] = idx
        self.zid = np.array([rg.zone_ids[z] for z in rg.vzone], np.int64)
        # Levels above the base graph, finest first, each with its group per vertex and hop letter.
        self.lv = [n for n in ("cell", "district", "zone") if n in rg.levels]
        self.lab = {"cell": rg.vcell.astype(np.int64), "zone": self.zid}
        if "district" in rg.levels:
            self.lab["district"] = rg.levels["district"]["lab"].astype(np.int64)
            self.cdist = np.full(rg.C, -1, np.int64)
            self.cdist[rg.vcell] = self.lab["district"]
        self.swim_cols = [c for c in range(16) if c & N.C_SWIM]
        self.price_cache = {}
        self.pruned = {}
        # Region adjacency (gates and cuts), for the corridor's slack when drawing.
        radj = [set() for _ in range(rg.R)]
        both = np.nonzero(rg.vreg[:, 1] >= 0)[0]
        for a_, b_ in zip(rg.vreg[both, 0].tolist(), rg.vreg[both, 1].tolist()):
            radj[a_].add(b_)
            radj[b_].add(a_)
        cut = rg.ekind == 9
        csrc = np.repeat(np.arange(rg.V), np.diff(rg.start))[cut]
        for a_, b_ in zip(rg.vreg[csrc, 0].tolist(), rg.vreg[rg.dst[cut], 0].tolist()):
            radj[a_].add(b_)
            radj[b_].add(a_)
        self.radj = radj
        self.pzone = np.asarray(rg.zone, np.int64)
        self.lab_n = np.bincount(self.base.lab)
        self.pcls = self.base.cls().astype(np.int64) & ~N.C_SWIM
        # Polygon -> its kept portals (undirected edge ids), for the portal-to-portal search Detour's A* does.
        ke = np.nonzero(self.base.kept_edge)[0]
        inc_p = np.concatenate([self.g.ea[ke], self.g.eb[ke]])
        inc_e = np.concatenate([ke, ke])
        o = np.argsort(inc_p, kind="stable")
        self.inc_e = inc_e[o]
        self.inc_start = np.searchsorted(inc_p[o], np.arange(self.g.P + 1))
        # A* bound: every yard costs at least 1 (roads, free band), so the straight distance is a lower bound,
        # except over fixed-cost edges (drops, lifts, doors, transitions) that cover more ground than they cost.
        # Those saving over SHORTCUT yd (portals, long drops) are waypoints of the bound; shorter ones are ignored
        # (a drop's ends sit at its polygons' centres, a few yards apart: the bound can overestimate by that).
        fixed = np.nonzero((rg.ekind >= 1) & (rg.ekind <= 4))[0]
        src_v = np.repeat(np.arange(rg.V), np.diff(rg.start))[fixed]
        span = np.hypot(*(rg.vpt[src_v, :2] - rg.vpt[rg.dst[fixed], :2]).T)
        k = span - rg.efix[fixed] > SHORTCUT
        self.via_a = rg.vpt[src_v[k], :2]
        self.via_b = rg.vpt[rg.dst[fixed][k], :2]
        self.via_c = rg.efix[fixed][k].astype(np.float64)
        self.landmarks()
        self.price_cache_steps = {}

    LANDMARKS = 16

    def cell_step(self, band, f):
        """Per cell, the step of a 1-byte end table in this band: the largest price it holds / 254, either way (a
        vertex to a boundary vertex, on the graph and on the reversed graph), rounded up to 1/65536 yd as pack.py
        ships it. Stage 2c took the cell's largest clique price, but a vertex inside a cell can be farther from a
        boundary vertex than any two boundary vertices are from each other (Stage 3 found 28% of Zephras Isle's
        entries over 254 steps; the median cell's table reaches 1.14 times its clique's largest price)."""
        key = ("step", band, f)
        if key not in self.price_cache_steps:
            L = self.rg.levels["cell"]
            m = L["mats"][(band, f)]
            st = np.full(self.rg.C, 0.0)
            for cc in range(self.rg.C):
                k = int(L["cnt"][cc])
                if k:
                    blk = m[L["boff"][cc]:L["boff"][cc] + k * k]
                    blk = blk[(blk > 0) & (blk < 1e29)]
                    if len(blk):
                        st[cc] = float(blk.max())
            st = np.maximum(st, self.table_max(band, f))
            st = np.maximum(st / 254.0, 0.01)
            self.price_cache_steps[key] = np.maximum(np.ceil(st * 65536), 1) / 65536.0
        return self.price_cache_steps[key]

    def cell_tables(self, band, f, reverse=False):
        """A cell's end table, exactly (pack.py quantises it): (costs float32, offsets int64[C], vertices per cell,
        boundary count per cell, the cells' vertex order, its starts). Row a of cell c (its a-th vertex, ascending
        ids) holds the costs to each of the cell's boundary vertices, -1 where there's no way inside the cell;
        reverse: from each boundary vertex instead (on the reversed graph)."""
        rg = self.rg
        L = rg.levels["cell"]
        o = np.lexsort((np.arange(rg.V), rg.vcell))
        cvs = np.searchsorted(rg.vcell[o], np.arange(rg.C + 1))
        vc = np.diff(cvs)
        k = L["cnt"][:rg.C].astype(np.int64)
        toff = np.concatenate([[0], np.cumsum(vc * k)[:-1]]).astype(np.int64)
        out = np.zeros(max(int((vc * k).sum()), 1), np.float32)
        w = np.ascontiguousarray(rg.W[band, f])
        if reverse:
            ro, st, to = self.reverse()
            w = N.f32(w[ro])
        else:
            st, to = rg.start, rg.dst
        self.mesh.lib.ng_tables(rg.V, N.LL(st), N.I(N.i32(to)), N.F(w), N.I(rg.vcell.astype(np.int32)), rg.C,
                                N.I(N.i32(cvs)), N.I(N.i32(o)), N.I(N.i32(L["bstart"])), N.I(N.i32(L["bv"])),
                                N.LL(toff), N.F(out), N.THREADS)
        out[out >= RG.BIG / 2] = -1.0                  # only by a drop over the configuration's tier: none
        return out, toff, vc, k, o, cvs

    def table_max(self, band, f):
        """Per cell, the largest end-table price either way (cached beside route.pkl)."""
        path = os.path.join(graph.mesh_dir(self.instance), "tablemax%s.npz" % RG.route_tag(self.instance))
        key = "b%d_f%d" % (band, f)
        have = {}
        if os.path.isfile(path) and os.path.getmtime(path) >= os.path.getmtime(RG.route_path(self.instance)):
            have = dict(np.load(path))
        if key not in have:
            mx = np.zeros(self.rg.C)
            for rev in (False, True):
                out, toff, vc, k, _, _ = self.cell_tables(band, f, rev)
                for cc in range(self.rg.C):
                    blk = out[toff[cc]:toff[cc] + vc[cc] * k[cc]]
                    blk = blk[blk >= 0]
                    if len(blk):
                        mx[cc] = max(mx[cc], float(blk.max()))
            have[key] = mx
            np.savez(path, **have)
        return have[key]

    def reverse(self):
        """Reversed region graph: (order of forward edges, start int64[V + 1], source vertex per reversed edge)."""
        if getattr(self, "_rev", None) is None:
            rg = self.rg
            src = np.repeat(np.arange(rg.V), np.diff(rg.start))
            o = np.argsort(rg.dst, kind="stable")
            st = np.zeros(rg.V + 1, np.int64)
            np.add.at(st, rg.dst.astype(np.int64) + 1, 1)
            self._rev = (o, np.cumsum(st), N.i32(src[o]))
        return self._rev

    def landmarks(self):
        """ALT tables: from / to each of LANDMARKS landmarks (zone-boundary vertices picked farthest-first), every
        region-graph vertex's distance with each edge at its cheapest price over all bands and factions (so the
        bound holds for any query). Cached beside route.pkl. lm_from[L, v] = d(L, v), lm_to[L, v] = d(v, L)."""
        rg = self.rg
        path = os.path.join(graph.mesh_dir(self.instance), "landmarks%s_%d.npz" % (RG.route_tag(self.instance), self.LANDMARKS))
        if os.path.isfile(path) and os.path.getmtime(path) >= os.path.getmtime(RG.route_path(self.instance)):
            d = np.load(path)
            self.lm, self.lm_from, self.lm_to = d["lm"], d["lm_from"], d["lm_to"]
            return
        pmin = np.min([RG.class_price(b, f) for b in range(len(RG.BANDS)) for f in RG.FACTIONS], axis=0)
        wlb = N.f32(rg.ecls @ pmin.astype(np.float32) + rg.efix)
        src = np.repeat(np.arange(rg.V), np.diff(rg.start))
        o = np.argsort(rg.dst, kind="stable")                 # reversed graph
        rstart = np.zeros(rg.V + 1, np.int64)
        np.add.at(rstart, rg.dst.astype(np.int64) + 1, 1)
        rstart = np.cumsum(rstart)
        rdst, rw = N.i32(src[o]), N.f32(wlb[o])
        xy = N.f32(rg.vpt[:, :2])

        def sssp(st, to, w, v0):
            dist = np.zeros(rg.V, np.float32)
            pred = np.zeros(rg.V, np.int32)
            self.mesh.lib.ng_search(rg.V, N.LL(st), N.I(to), N.F(w), N.F(xy), 1, N.I(N.i32([v0])),
                                    N.F(N.f32([0.0])), None, 0, None, 0.0, 0.0, 0.0, N.F(dist), N.I(pred))
            dist[(pred < 0)] = np.inf
            dist[v0] = 0.0
            return dist
        zb = np.nonzero(rg.zone_bnd)[0] if rg.zone_bnd.any() else np.nonzero(rg.cell_bnd)[0]
        cand = zb if len(zb) else np.arange(rg.V)
        main = sssp(rg.start, rg.dst, wlb, int(cand[0]))
        cand = cand[np.isfinite(main[cand])]
        lm, F, T = [], [], []
        far = np.full(len(cand), np.inf)
        cur = int(cand[np.argmax(main[cand])])
        for _ in range(self.LANDMARKS):
            lm.append(cur)
            f = sssp(rg.start, rg.dst, wlb, cur)
            t = sssp(rstart, rdst, rw, cur)
            F.append(f)
            T.append(t)
            far = np.minimum(far, np.where(np.isfinite(f[cand]), f[cand], 0.0))
            cur = int(cand[np.argmax(far)])
        F, T = np.array(F), np.array(T)
        # unreachable pairs bound nothing: 0 keeps the bound admissible (the max with the straight line remains)
        big = 1e7
        F = np.where(np.isfinite(F), F, -big)
        T = np.where(np.isfinite(T), T, big)
        self.lm, self.lm_from, self.lm_to = np.array(lm), F.astype(np.float32), T.astype(np.float32)
        np.savez(path, lm=self.lm, lm_from=self.lm_from, lm_to=self.lm_to)

    def polys_of(self, r):
        if r not in self._rp:
            self._rp[r] = set(self._rpo[self._rpb[r]:self._rpb[r + 1]].tolist())
        return self._rp[r]

    def snap(self, x, y, z=None, far=True):
        for r in SNAP + ((FAR_SNAP,) if far else ()):
            p = self.res.poly(x, y, z, r=r)
            if p is not None:
                poly, d, h = p
                return poly, np.array([x, y, h]) if d < 0.05 else self.on_poly(poly, x, y), d
        return None

    def end_mark(self, x, y, node=False):
        """How an end sits on the navmesh: "" on main ground (within 10 yd), "far" when the nearest main ground is
        10-40 yd off and the spot has no ground of its own, "unreachable" when the spot stands on ground that isn't
        main ground (a mountain top or ledge the mesh can't reach from the main ground: the floor nearest the terrain's
        height within 10 yd isn't kept, and no kept floor is within UNREACH_DZ of that height), "none" when there's
        no main ground within 40 yd. Nodes (towns, trainers, flight masters) stand in buildings and cities, where the
        terrain's height is no guide: they're only checked for main ground within 40 yd."""
        gz = self.res.ground(x, y)
        cand = self.g.snap(x, y, None, SNAP[-1])
        if cand and gz == gz and not node:
            own = min(cand, key=lambda c: c[0] + abs(self.g.dist2d(c[2], x, y)[1] - gz))
            h = self.g.dist2d(own[2], x, y)[1]
            if not self.base.keep[own[2]] and self.lab_n[self.base.lab[own[2]]] >= UNREACH_PIECE:
                kept_near = [c for c in cand if self.base.keep[c[2]] and
                             abs(self.g.dist2d(c[2], x, y)[1] - h) < UNREACH_DZ]
                if not kept_near:
                    return "unreachable"
        p = self.snap(x, y, None)
        if p is None:
            return "none"
        return "far" if p[2] > SNAP[-1] else ""
    def on_poly(self, poly, x, y):
        _, pt = self.mesh.nearest(np.array([[x, y, self.g.dist2d(poly, x, y)[1]]]), ext=(12.0, 6.0, 12.0))
        return pt[0]

    def walk(self, r, pa, a, pb, b):
        """String-pulled walk inside region r from point a (polygon pa) to b (pb): (points, per-class yards)."""
        cor = N.restricted_path(self.start, self.to, self.w, self.polys_of(r), pa, pb)
        if cor is None:
            return None
        pts, L, S = self.mesh.straight(cor, a, b)
        if pts is None:
            return None
        return pts, c_classify(self, pts, pa)

    def attach(self, poly, pt, reverse=False):
        """{vertex: (points from the end to the vertex (reverse: vertex to end), class yards)} for the end's region."""
        rg = self.rg
        r = int(rg.region[poly])
        out = {}
        for k in range(rg.rstart[r], rg.rstart[r + 1]):
            v, vp = int(rg.rverts[k]), int(rg.rpolys[k])
            got = self.walk(r, vp, rg.vpt[v], poly, pt) if reverse else self.walk(r, poly, pt, vp, rg.vpt[v])
            if got:
                out[v] = got
        return r, out


DETOUR_CAP = float(os.environ.get("NAVSIM_DETOUR_CAP", "1.5"))   # see Router.one_to_many (0: off)


class Router:
    def __init__(self, bounds=None, astar=True, funnel="detour", ring=2):
        import nodes as nodes_mod
        self.astar = astar
        self.funnel = funnel
        self.hunpack = True         # unpack a zone hop through the cell overlay, then each cell hop on the base graph
        self.endtab = True          # end tables: an end's cell searched as precomputed lookups (vertex -> boundary)
        self.endtab_q = True        # ... read from 1-byte entries (each cell's step: its largest clique price / 254)
        self.alt = False            # landmark (ALT) A* bound on top of the straight line (Stage 2c: not worth its tables)
        self.alt_k = 6              # landmarks used per query (the best for its start), of Continent.LANDMARKS
        self.prune = 0.02           # tolerance of the pruned overlays to search (None: the full cliques; Stage 2c: 2%)
        self.refunnelled = 0        # drawn pieces whose funnel stopped short and were redrawn on Detour's corridor
        self.repaired = 0           # drawn pieces with a leg redrawn by repair_line
        self.draw_work = [0, 0, 0]  # drawing: polygons settled, portals relaxed, polygons loaded (summed)
        self.shortcut = True        # after the funnel, raycast shortcuts (Detour's optimizePathVisibility, priced)
        self.window = 200           # points ahead a shortcut may reach
        self.hweight = 8.0          # A* heuristic weight of the drawing search (over 1: straighter corridors)
        self.ring = ring
        self.bounds = bounds or graph.map_bounds()
        self.nodes = nodes_mod.load(self.bounds)
        self.levels = RG.zone_levels()
        self.drop_tier = None       # the drop tier every zone takes (0-2, NavGround's groundDrops setting); None: by level
        self.cont = {}

    def continent(self, instance):
        if instance not in self.cont:
            c = Continent(instance, self.nodes)
            c._cls = c.base.cls()
            self.cont[instance] = c
        return self.cont[instance]

    def zone_bands(self, c, level, free):
        zones = set(c.rg.zone_ids)
        if free:
            return {z: RG.cfg_for(level, self.levels.get(z), "fastest", self.drop_tier) for z in zones}
        return {z: RG.cfg_for(level, self.levels.get(z), "auto", self.drop_tier) for z in zones}

    def _prices(self, c, faction, bands):
        key = (faction, tuple(sorted(bands.items())))
        if key not in c.price_cache:
            c.price_cache.clear()
            f = RG.FACTIONS.index(faction)
            W = c.rg.weights(bands, faction)
            prices = np.array([RG.class_price(b, faction) for b in range(RG.NCFG)])
            c.price_cache[key] = (f, W, prices)
        return c.price_cache[key]

    def route(self, a, b, instance, faction, level, free=False, za=None, zb=None):
        out = self.one_to_many(a, [b], instance, faction, level, free, za, [zb])
        return out[0]

    def one_to_many(self, a, targets, instance, faction, level, free=False, za=None, zts=None):
        """[result per target]: dict(status, points (world xyz), yards, swum, drops, lifts, cost, seconds, snap
        distances, settled). The detour cap (DETOUR_CAP, NavGround.lua's alike): a walk whose banded cost is over
        DETOUR_CAP times the free walk's is the free walk; only targets whose banded cost is over DETOUR_CAP times the
        straight line are searched again."""
        res = self._one_to_many(a, targets, instance, faction, level, free, za, zts)
        if free or not DETOUR_CAP:
            return res
        idx = [i for i, r in enumerate(res) if r["status"] == "ok" and
               r["cost"] > DETOUR_CAP * math.hypot(targets[i][0] - a[0], targets[i][1] - a[1])]
        if not idx:
            return res
        fr = self._one_to_many(a, [targets[i] for i in idx], instance, faction, level, True, za,
                               [zts[i] for i in idx] if zts else None)
        for k, i in enumerate(idx):
            if fr[k]["status"] == "ok" and res[i]["cost"] > DETOUR_CAP * fr[k]["cost"]:
                fr[k]["capped"] = res[i]["cost"]
                res[i] = fr[k]
        return res

    def _one_to_many(self, a, targets, instance, faction, level, free=False, za=None, zts=None):
        t0 = time.time()
        c = self.continent(instance)
        rg = c.rg
        s = c.snap(a[0], a[1], za)
        if s is None:
            return [dict(status="start off the mesh") for _ in targets]
        bands = self.zone_bands(c, level, free)
        f, W, prices = self._prices(c, faction, bands)

        def band_of(z):
            return bands.get(int(z), 0)

        def price(cls, zone):
            return float(cls @ prices[band_of(zone)])

        sp, spt, sd = s
        rs, satt = c.attach(sp, spt)
        goals = []
        for i, t in enumerate(targets):
            g_ = c.snap(t[0], t[1], zts[i] if zts else None)
            if g_ is None:
                goals.append(None)
                continue
            tp, tpt, td = g_
            rt, tatt = c.attach(tp, tpt, reverse=True)
            goals.append((tp, tpt, td, rt, tatt))
        results = [None] * len(targets)
        cs = {int(rg.cell[rs])}
        zs = {int(rg.rzone[rs])}

        for gl in goals:
            if gl:
                cs.add(int(rg.cell[gl[3]]))
                zs.add(int(rg.rzone[gl[3]]))
        # Direct walk inside one region.
        direct = {}
        for i, gl in enumerate(goals):
            if gl and gl[3] == rs:
                got = c.walk(rs, sp, spt, gl[0], gl[1])
                if got:
                    direct[i] = (price(got[1], rg.rzone[rs]), got)
        # Goal attachment: vertex -> [(target, cost)]
        tcost = {}
        for i, gl in enumerate(goals):
            if gl:
                for v, (pts, cls) in gl[4].items():
                    tcost.setdefault(v, []).append((i, price(cls, rg.rzone[gl[3]])))
        best = {i: (direct[i][0], None) for i in direct}
        dist, prev = {}, {}
        pq = []
        gxy = np.array([gl[1][:2] for gl in goals if gl]) if any(goals) else np.zeros((0, 2))
        vxy = rg.vpt[:, :2]
        A, B, Cc = c.via_a, c.via_b, c.via_c

        def to_goal(p):
            return np.min(np.hypot(gxy[None, :, 0] - p[:, None, 0], gxy[None, :, 1] - p[:, None, 1]), axis=1)
        if self.astar and len(gxy) and len(A):
            lb = to_goal(B)                       # lower bound from each waypoint's far end to a goal
            AB = np.hypot(B[:, None, 0] - A[None, :, 0], B[:, None, 1] - A[None, :, 1])
            for _ in range(len(A)):
                nl = np.minimum(lb, np.min(AB + (Cc + lb)[None, :], axis=1))
                if np.allclose(nl, lb):
                    break
                lb = nl
            via = Cc + lb

        # ALT (landmark) bound, for a single goal: precomputed lower-bound distances to and from a few landmarks
        # (c.lm_from / c.lm_to, every edge at its cheapest price over bands and factions), the goal side folded
        # into one number per landmark, the self.alt_k landmarks that bound the start best kept.
        alt = None
        if self.astar and self.alt and len(tcost) and sum(1 for gl in goals if gl) == 1:
            tv = np.array(list(tcost), np.int64)
            tc = np.array([min(x[1] for x in tcost[v]) for v in tv])
            gF = np.min(c.lm_from[:, tv] + tc[None, :], axis=1)            # min_t d(L, t) + tc
            gT = np.max(c.lm_to[:, tv] - tc[None, :], axis=1)              # max_t d(t, L) - tc
            sv = np.array(list(satt), np.int64)
            b0 = np.maximum(gF[:, None] - c.lm_from[:, sv], c.lm_to[:, sv] - gT[:, None]).min(axis=1)
            keep = np.argsort(-b0)[:self.alt_k]
            alt = (c.lm_from[keep], c.lm_to[keep], gF[keep], gT[keep])
        hcalls = [0]

        def h(v):
            if not self.astar or not len(gxy):
                return 0.0
            hcalls[0] += 1
            p = vxy[v]
            d = float(np.min(np.hypot(*(gxy - p).T)))
            if len(A):
                d = min(d, float(np.min(np.hypot(*(A - p).T) + via)))
            if alt is not None:
                lf, lt, gf, gt = alt
                d = max(d, float(np.max(np.maximum(gf - lf[:, v], lt[:, v] - gt))))
            return d
        for v, (pts, cls) in satt.items():
            d = price(cls, rg.rzone[rs])
            if d < dist.get(v, 1e30):
                dist[v] = d
                prev[v] = None
                heapq.heappush(pq, (d + h(v), d, v))
        LV = c.lv
        M = {n: rg.levels[n]["mats"] for n in LV}
        if self.prune is not None:
            pm = c.pruned.get(self.prune)
            if pm is None:
                pm = c.pruned[self.prune] = RG.pruned(rg, self.prune)
            M = {n: pm[n] for n in LV}
        cm = M["cell"]
        # the end groups at each level: a vertex u uses level i's clique when its level-i group holds no end but
        # its level-(i+1) group does (the top level when no group above holds one); the base graph inside an end cell.
        ends = {"cell": set(cs), "zone": {rg.zone_ids[z] for z in zs if z in rg.zone_ids}}
        base_cells = cs
        gext = {}
        table_lookups = 0
        table_unpack = 0
        cS = int(rg.cell[rs])
        if self.endtab and all(gl is None or int(rg.cell[gl[3]]) != cS for gl in goals):
            # End tables, simulated: what an addon would read from a precomputed table of each vertex's price to
            # (and from) its cell's boundary vertices, worked out here by a search held inside the cell. The search
            # then starts at the start cell's boundary and ends at the goal cells' boundaries.
            base_cells = set()
            cellL = rg.levels["cell"]
            xy = N.f32(rg.vpt[:, :2])

            def in_cell(cc, extra):
                m = (rg.vcell == cc)
                m[list(extra)] = True
                return np.ascontiguousarray(m, np.uint8)

            def cell_search(st, to, w, cc, seeds):
                sv = list(seeds)
                dd = np.zeros(rg.V, np.float32)
                pr = np.zeros(rg.V, np.int32)
                n_ = c.mesh.lib.ng_search(rg.V, N.LL(st), N.I(to), N.F(w), N.F(xy), len(sv), N.I(N.i32(sv)),
                                          N.F(N.f32([seeds[v] for v in sv])), N.UB(in_cell(cc, sv)), 0, None,
                                          0.0, 0.0, 0.0, N.F(dd), N.I(pr))
                return dd, pr, n_

            def quantised(st, to, w, cc, seeds, bv, dd):
                """The boundary prices as a 1-byte table would give them: each end vertex's table entry rounded up
                to its cell's step (its largest clique price / 254), plus the end's own exact attachment price."""
                if not self.endtab_q:
                    return dd
                step = c.cell_step(band_of(rg.vzone[bv[0]]) if len(bv) else 0, f)[cc]
                out = np.full(len(bv), np.inf)
                for v, sd in seeds.items():
                    one, _, _ = cell_search(st, to, w, cc, {v: 0.0})
                    e = one[bv]
                    ok = e < 1e29
                    out[ok] = np.minimum(out[ok], sd + np.ceil(e[ok] / step - 1e-6) * step)
                dq = dd.copy()
                dq[bv] = np.where(np.isfinite(out), out, 1e30)
                return dq
            bvS = cellL["bv"][cellL["bstart"][cS]:cellL["bstart"][cS + 1]]
            dd, pr, n_ = cell_search(rg.start, rg.dst, W, cS, {v: dist[v] for v in satt})
            ddq = quantised(rg.start, rg.dst, W, cS, {v: dist[v] for v in satt}, bvS, dd)
            table_lookups += len(satt) * len(bvS)
            table_unpack += n_
            pq = []
            seeded = {}
            for b_ in bvS.tolist():
                if dd[b_] < 1e29:
                    seeded[b_] = float(ddq[b_])
            dist, prev = {}, {}
            for v in satt:
                if pr[v] < 0:
                    dist[v] = float(dd[v])
                    prev[v] = None
                if int(rg.vcell[v]) != cS:
                    # an end vertex on another cell's side (a gate shared with it): that cell is searched as base
                    base_cells.add(int(rg.vcell[v]))
            for v in satt:
                if int(rg.vcell[v]) != cS:
                    seeded.setdefault(v, float(dd[v]))
            for b_, d_ in seeded.items():
                x = b_
                while pr[x] >= 0 and x not in prev:
                    u_ = int(pr[x])
                    j = min((j for j in range(rg.start[u_], rg.start[u_ + 1]) if rg.dst[j] == x), key=lambda j: W[j])
                    prev[x] = (u_, ("e", j))
                    dist[x] = float(dd[x])
                    x = u_
                dist[b_] = d_               # the table's (rounded) price, not the exact one
                heapq.heappush(pq, (d_ + h(b_), d_, b_))
            # goal side, on the reversed graph
            ro, rstart_, rsrc = c.reverse()
            rW = N.f32(W[ro])
            for i, gl in enumerate(goals):
                if gl is None:
                    continue
                cG = int(rg.cell[gl[3]])
                bvG = cellL["bv"][cellL["bstart"][cG]:cellL["bstart"][cG + 1]]
                seeds = {}
                for v, (pts, cls) in gl[4].items():
                    seeds[v] = price(cls, rg.rzone[gl[3]])
                    if int(rg.vcell[v]) != cG:
                        base_cells.add(int(rg.vcell[v]))
                gd, gp, n_ = cell_search(rstart_, rsrc, rW, cG, seeds)
                gdq = quantised(rstart_, rsrc, rW, cG, seeds, bvG, gd)
                table_lookups += len(seeds) * len(bvG)
                table_unpack += n_
                for b_ in bvG.tolist():
                    if gd[b_] < 1e29 and (b_ not in seeds or gp[b_] >= 0):
                        tcost.setdefault(b_, []).append((i, float(gdq[b_])))
                        tail, x = [], b_
                        while gp[x] >= 0:
                            y = int(gp[x])
                            j = min((j for j in range(rg.start[x], rg.start[x + 1]) if rg.dst[j] == y),
                                    key=lambda j: W[j])
                            tail.append((x, y, ("e", j)))
                            x = y
                        gext[(i, b_)] = (tail, x)
        if "district" in M:
            ends["district"] = {int(c.cdist[x]) for x in cs}
        vcell, vzone, zid = rg.vcell, rg.vzone, c.zid
        start, dst = rg.start, rg.dst
        settled = relaxed = 0
        kind_n, kind_r = [0, 0, 0], [0, 0, 0]       # settled / relaxed at base, cell and zone level
        open_goals = sum(1 for gl in goals if gl)
        while pq:
            key, d, u = heapq.heappop(pq)
            if d > dist.get(u, 1e30):
                continue
            if best and len(best) >= open_goals and key >= max(v[0] for v in best.values()):
                break
            settled += 1
            for i, tc in tcost.get(u, ()):
                if d + tc < best.get(i, (1e30,))[0]:
                    best[i] = (d + tc, u)
            zu = int(vzone[u])
            edges = []
            lvl = -1
            if int(vcell[u]) not in base_cells:
                lvl = len(LV) - 1
                for i in range(len(LV) - 1):
                    if int(c.lab[LV[i + 1]][u]) in ends[LV[i + 1]]:
                        lvl = i
                        break
            if lvl < 0:
                for j in range(start[u], start[u + 1]):
                    edges.append((int(dst[j]), float(W[j]), ("e", j)))
            else:
                name = LV[lvl]
                L = rg.levels[name]
                gu = int(c.lab[name][u])
                bi = c.ix[name][u]
                k = int(L["cnt"][gu])
                row = M[name][(band_of(zu), f)][L["boff"][gu] + bi * k: L["boff"][gu] + (bi + 1) * k]
                bv = L["bv"][L["bstart"][gu]:L["bstart"][gu + 1]]
                for jj in np.nonzero(row > 0)[0]:
                    edges.append((int(bv[jj]), float(row[jj]), (name[0], gu)))
                lab = c.lab[name]
                for j in range(start[u], start[u + 1]):
                    if lab[dst[j]] != gu:
                        edges.append((int(dst[j]), float(W[j]), ("e", j)))
            relaxed += len(edges)
            kl = 0 if lvl < 0 else (1 if lvl < len(LV) - 1 else 2)
            kind_n[kl] += 1
            kind_r[kl] += len(edges)
            for v, wv, how in edges:
                nd = d + wv
                if nd < dist.get(v, 1e30):
                    dist[v] = nd
                    prev[v] = (u, how)
                    heapq.heappush(pq, (nd + h(v), nd, v))
        search_ms = (time.time() - t0) * 1000
        relaxed += table_lookups
        self.last_search = dict(settled=settled, relaxed=relaxed, ms=search_ms, kind_n=kind_n, kind_r=kind_r,
                                table_lookups=table_lookups,
                                hcalls=hcalls[0], alt=alt is not None)
        self.last_unpack = (0.0, 0, 0, 0)
        for i, gl in enumerate(goals):
            if gl is None:
                results[i] = dict(status="goal off the mesh")
                continue
            if i not in best:
                results[i] = dict(status="noroute", settled=settled)
                continue
            cost, endv = best[i]
            if endv is None:
                pts, cls = direct[i][1]
                hops = []
            else:
                chain = []
                v = endv
                while prev[v] is not None:
                    u, how = prev[v]
                    chain.append((u, v, how))
                    v = u
                chain = chain[::-1]
                first = v
                if (i, endv) in gext:
                    tail, endv = gext[(i, endv)]
                    chain.extend(tail)
                tu = time.time()
                if self.hunpack:
                    hops = self.unpack_h(c, chain, W, cm, band_of, f, M)
                else:
                    hops = self.unpack(c, chain, W)
                self.last_unpack = ((time.time() - tu) * 1000, self._unpack_v + table_unpack,
                                    getattr(self, "_unpack_o", 0) if self.hunpack else 0,
                                    getattr(self, "_unpack_r", 0) if self.hunpack else 0)
                pts_parts = [satt[first][0]]
                jumps = []
                cls = satt[first][1].copy()
                drops = lifts = 0
                for (u, v, j) in hops:
                    k = int(rg.ekind[j])
                    if k == 0:
                        r = int(rg.ereg[j])
                        got = c._hop.get((r, u, v))
                        if got is None:
                            pu = c.rg.vpoly[u, 0] if rg.vreg[u, 0] == r else rg.vpoly[u, 1]
                            pv = c.rg.vpoly[v, 0] if rg.vreg[v, 0] == r else rg.vpoly[v, 1]
                            got = c.walk(r, int(pu), rg.vpt[u], int(pv), rg.vpt[v])
                            c._hop[(r, u, v)] = got
                        if got is None:
                            continue
                        pts_parts.append(got[0])
                        cls += got[1]
                    elif k in (1, 2, 3, 4):
                        jumps.append((np.array(rg.vpt[u]), np.array(rg.vpt[v])))
                        pts_parts.append(np.array([rg.vpt[u], rg.vpt[v]]))
                        drops += k == 1
                        lifts += k == 2
                pts_parts.append(gl[4][endv][0])
                cls += gl[4][endv][1]
                pts = np.vstack(pts_parts)
                if self.funnel:
                    got = self.draw(c, hops, sp, spt, gl[0], gl[1], rs, gl[3], bands, prices)
                    if got is not None:
                        pts, cls, jumps = got
                results[i] = self._result(c, pts, cls, cost, hops, gl, s, settled, search_ms, drops, lifts, jumps)
                continue
            if self.funnel:
                got = self.draw(c, [], sp, spt, gl[0], gl[1], rs, gl[3], bands, prices)
                if got is not None:
                    pts, cls, _ = got
            results[i] = self._result(c, pts, cls, cost, hops, gl, s, settled, search_ms, 0, 0, [])
        return results

    def _result(self, c, pts, cls, cost, hops, gl, s, settled, ms, drops, lifts, jumps):
        keep = np.ones(len(pts), bool)
        keep[1:] = np.hypot(*(pts[1:, :2] - pts[:-1, :2]).T) > 0.01
        pts = pts[keep]
        yards = N.path_len(pts)
        swum = float(cls[c.swim_cols].sum())
        lift_s = sum(float(c.rg.efix[j]) / 7.0 for (_, _, j) in hops if c.rg.ekind[j] == 2)
        seconds = (yards + 0.5 * swum) / RUN + lift_s
        self.last_hops = hops
        return dict(status="ok", points=pts, yards=yards, swum=swum, drops=drops, lifts=lifts, cost=cost,
                    seconds=seconds, snap_from=s[2], snap_to=gl[2], settled=settled, ms=ms, jumps=jumps)

    def off_mesh(self, instance, res):
        """Yards of a result's drawn line off the kept mesh, leaving out its drop, lift, door and transition jumps."""
        c = self.continent(instance)
        pts = res["points"]
        skip = self.jump_legs(res)
        total, run = 0.0, [pts[0]]
        for k in range(1, len(pts)):
            if k - 1 in skip:
                total += N.off_mesh(c.mesh, np.array(run))
                run = [pts[k]]
            else:
                run.append(pts[k])
        return total + N.off_mesh(c.mesh, np.array(run))

    def jump_legs(self, res):
        """Indices of a result's line legs that are drop, lift, door or transition jumps (ends within 0.1 yd)."""
        pts = np.asarray(res["points"], np.float64)[:, :2]
        out = set()
        for a, b in res.get("jumps", ()):
            da = np.hypot(*(pts[:-1] - np.asarray(a, np.float64)[:2]).T)
            db = np.hypot(*(pts[1:] - np.asarray(b, np.float64)[:2]).T)
            out.update(np.nonzero((da < 0.1) & (db < 0.1))[0].tolist())
        return out

    def draw(self, c, hops, sp, spt, tp, tpt, rs, rt, bands, prices):
        """The drawn line: each stretch between jumps re-searched over the fine polygons of the regions the route
        crosses (and their neighbours, `ring` deep), priced by band, then funnelled (Detour's findStraightPath).
        (points, class yards, jumps) or None."""
        rg = c.rg
        segs, jumps = [], []
        cur_p, cur_pt, regs = int(sp), np.asarray(spt, float), {int(rs)}
        for (u, v, j) in hops:
            k = int(rg.ekind[j])
            if k == 0:
                regs.add(int(rg.ereg[j]))
            elif k == 9:
                regs.add(int(rg.vreg[u, 0]))
                regs.add(int(rg.vreg[v, 0]))
            else:
                regs.add(int(rg.vreg[u, 0]))
                segs.append((cur_p, cur_pt, int(rg.vpoly[u, 0]), np.asarray(rg.vpt[u], float), regs))
                jumps.append((np.array(rg.vpt[u]), np.array(rg.vpt[v])))
                cur_p, cur_pt, regs = int(rg.vpoly[v, 0]), np.asarray(rg.vpt[v], float), {int(rg.vreg[v, 0])}
        regs.add(int(rt))
        segs.append((cur_p, cur_pt, int(tp), np.asarray(tpt, float), regs))
        zmax = int(c.pzone.max()) + 1
        band = np.zeros(zmax, np.int64)
        for z, b in bands.items():
            if 0 <= int(z) < zmax:
                band[int(z)] = b
        parts, cls = [], np.zeros(16)
        walker = {"portal": self.portal_walk, "detour": self.detour_walk}.get(self.funnel, self.fine_walk)
        bz = band[min(int(c.pzone[segs[0][0]]), len(band) - 1)]
        for (pa, a, pb, b, regs) in segs:
            best = None
            for ring in sorted({0, self.ring}):           # the regions crossed, and with `ring` neighbours: cheaper wins
                allr = set(regs)
                for _ in range(ring):
                    allr |= {n for r in list(allr) for n in c.radj[r]}
                got = walker(c, pa, a, pb, b, allr, band, prices)
                if got is None:
                    continue
                if self.shortcut:
                    got = self.shortcut_line(c, got[0], pa, band, prices)
                got = self.repair_line(c, got, pa)
                cost = float(got[1] @ prices[bz])
                if best is None or cost < best[0]:
                    best = (cost, got)
            if best is None:
                return None
            got = best[1]
            parts.append(got[0])
            cls += got[1]
        pts = []
        for k, pp in enumerate(parts):
            pts.append(pp)
            if k < len(jumps):
                pts.append(np.array([jumps[k][0], jumps[k][1]]))
        return np.vstack(pts), cls, jumps

    def fine_walk(self, c, pa, a, pb, b, regions, band, prices):
        rg = c.rg
        if pa == pb:
            return np.array([a, b]), c_classify(c, np.array([a, b]), pa)
        reg = np.fromiter(regions, np.int64)
        o = c._rpo
        polys = np.concatenate([o[c._rpb[r]:c._rpb[r + 1]] for r in reg])
        polys = np.union1d(polys, [pa, pb])
        loc = {int(p): i for i, p in enumerate(polys.tolist())}
        st = c.start[polys]
        cnt = c.start[polys + 1] - st
        eidx = np.repeat(st - np.concatenate([[0], np.cumsum(cnt)[:-1]]), cnt) + np.arange(int(cnt.sum()))
        srcl = np.repeat(np.arange(len(polys)), cnt)
        dstg = c.to[eidx]
        pos = np.searchsorted(polys, dstg)
        pos = np.minimum(pos, len(polys) - 1)
        ok = polys[pos] == dstg
        pp = prices[band[c.pzone[polys]], c.pcls[polys]]
        w = c.w[eidx] * (pp[srcl] + pp[pos]) / 2
        srcl, dstl, w = srcl[ok], pos[ok], w[ok]
        lstart = np.zeros(len(polys) + 1, np.int64)
        np.add.at(lstart, srcl + 1, 1)
        lstart = np.cumsum(lstart)
        n = len(polys)
        dist = np.zeros(n, np.float32)
        pred = np.zeros(n, np.int32)
        ia, ib = loc[int(pa)], loc[int(pb)]
        xy = N.f32(c.g.centre[polys, :2])
        c.mesh.lib.ng_search(n, N.LL(lstart), N.I(N.i32(dstl)), N.F(N.f32(w)), N.F(xy), 1, N.I(N.i32([ia])),
                             N.F(N.f32([0.0])), None, 1, N.I(N.i32([ib])), float(b[0]), float(b[1]), self.hweight,
                             N.F(dist), N.I(pred))
        if ib != ia and pred[ib] < 0:
            return None
        seq = [ib]
        while seq[-1] != ia:
            seq.append(int(pred[seq[-1]]))
        cor = polys[np.array(seq[::-1])]
        pts, L, S = c.mesh.straight(cor, a, b)
        if pts is None:
            return None
        return pts, c_classify(c, pts, pa)

    def repair_line(self, c, got, pa):
        """A drawn line's legs that stray over 1 yd off the main ground (on the ground plane: a funnel through a
        portal Detour doesn't share edge for edge) are redrawn by Detour findPath + findStraightPath between
        their ends. (points, class yards)."""
        pts = got[0]
        bad = [k for k in range(len(pts) - 1) if N.off_ground(c.mesh, pts[k:k + 2]) > 1.0]
        if not bad:
            return got
        gi, near = c.mesh.nearest(pts, ext=(2.0, 4.0, 2.0))
        out = [pts[:1]]
        for k in range(len(pts) - 1):
            leg = None
            if k in bad and gi[k] >= 0 and gi[k + 1] >= 0:
                cor = c.mesh.corridor(gi[k], pts[k], gi[k + 1], pts[k + 1])
                if cor is not None and cor[-1] == gi[k + 1]:
                    leg, _, _ = c.mesh.straight(cor, pts[k], pts[k + 1])
            out.append(leg[1:] if leg is not None and len(leg) > 1 else pts[k + 1:k + 2])
        self.repaired += 1
        pts = np.vstack(out)
        return pts, c_classify(c, pts, pa)

    def shortcut_line(self, c, pts, pa, band, prices):
        """From each corner, the farthest later corner a ray on the mesh reaches, if the straight leg costs no more
        at the band's prices than the line it replaces. (points, class yards); every leg is a raycast that reached."""
        n = len(pts)
        if n < 3:
            return pts, c_classify(c, pts, pa)
        gi, _ = c.mesh.nearest(pts, ext=(0.3, 2.0, 0.3))
        gi[0] = pa
        gi = np.where(gi >= 0, gi, pa)

        def leg_price(src_poly, cls):
            return cls @ prices[band[min(int(c.pzone[src_poly]), len(band) - 1)]]
        g_, rr = leg_rays(c, pts, gi[:-1])
        gi[:-1] = g_
        legc = np.array([leg_price(gi[k], rr[k, 1:]) if rr[k, 0] > 0 else
                         math.dist(pts[k][:2], pts[k + 1][:2]) * prices[band[min(int(c.pzone[gi[k]]), len(band) - 1)],
                                                                         int(c._cls[gi[k]])]
                         for k in range(n - 1)])
        cum = np.concatenate([[0.0], np.cumsum(legc)])
        out, ocls, i = [pts[0]], np.zeros(16), 0
        while i < n - 1:
            js = np.arange(i + 2, min(n, i + 2 + self.window))
            j, best = i + 1, rr[i, 1:] if rr[i, 0] > 0 else None
            if len(js):
                # the ray must end on a polygon under the corner it aims at (any of them: see leg_rays)
                r, last = c.mesh.raycast_last(np.full(len(js), gi[i]), np.repeat(pts[i][None, :], len(js), 0), pts[js])
                ok = np.nonzero(r[:, 0] > 0)[0]
                for q in ok[::-1]:
                    if int(last[q]) not in corner_polys(c, pts[js[q]]):
                        continue
                    if leg_price(gi[i], r[q, 1:]) <= cum[js[q]] - cum[i] + 1e-3:
                        j, best = int(js[q]), r[q, 1:]
                        break
            if best is None:
                best = np.zeros(16)
                best[int(c._cls[gi[i]])] = math.dist(pts[i][:2], pts[j][:2])
            ocls += best
            out.append(pts[j])
            i = j
        return np.array(out), ocls

    def detour_walk(self, c, pa, a, pb, b, regions, band, prices):
        """As fine_walk, with Detour findPath's own search (each polygon reached at a portal midpoint, costs from
        there), then the funnel."""
        if pa == pb:
            return np.array([a, b]), c_classify(c, np.array([a, b]), pa)
        reg = np.fromiter(regions, np.int64)
        o = c._rpo
        polys = np.union1d(np.concatenate([o[c._rpb[r]:c._rpb[r + 1]] for r in reg]), [pa, pb])
        st = c.start[polys]
        cnt = c.start[polys + 1] - st
        eidx = np.repeat(st - np.concatenate([[0], np.cumsum(cnt)[:-1]]), cnt) + np.arange(int(cnt.sum()))
        srcl = np.repeat(np.arange(len(polys)), cnt)
        dstg = c.to[eidx]
        pos = np.minimum(np.searchsorted(polys, dstg), len(polys) - 1)
        ok = polys[pos] == dstg
        srcl, dstl, eidx = srcl[ok], pos[ok], eidx[ok]
        lstart = np.zeros(len(polys) + 1, np.int64)
        np.add.at(lstart, srcl + 1, 1)
        lstart = np.cumsum(lstart)
        pp = prices[band[c.pzone[polys]], c.pcls[polys]] * np.where(c.base.swim[polys], 1.5, 1.0)
        ia, ib = int(np.searchsorted(polys, pa)), int(np.searchsorted(polys, pb))
        path = np.zeros(len(polys), np.int32)
        work = np.zeros(2, np.int32)
        m = c.mesh.lib.ng_dsearch(len(polys), N.LL(lstart), N.I(N.i32(dstl)), N.F(np.ascontiguousarray(c.fmid[eidx])),
                                  N.F(N.f32(pp)), ia, N.F(N.f32(a[:3])), ib, N.F(N.f32(b[:3])), self.hweight,
                                  N.I(path), len(polys), N.I(work))
        self.draw_work[0] += int(work[0])
        self.draw_work[1] += int(work[1])
        self.draw_work[2] += len(polys)
        if not m:
            return None
        cor = polys[path[:m]]
        self.last_cor = cor
        pts = self.funnel_to(c, cor, pa, a, pb, b)
        if pts is None:
            return None
        return pts, c_classify(c, pts, pa)

    def funnel_to(self, c, cor, pa, a, pb, b):
        """findStraightPath along a corridor; when it stops short of b (a link in our graph that Detour's portals
        don't share, so the funnel ends at the gap), the corridor is Detour findPath's own instead."""
        pts, L, S = c.mesh.straight(cor, a, b)
        if pts is not None and math.dist(pts[-1][:2], b[:2]) < 1.0:
            return pts
        self.refunnelled += 1
        # Our corridor up to the gap, then Detour findPath on from where the funnel stopped (repeated: a long
        # findPath can come back partial too).
        out = [pts] if pts is not None else [np.array([a])]
        for _ in range(6):
            end = out[-1][-1]
            gi, near = c.mesh.nearest(np.array([end]), ext=(2.0, 4.0, 2.0))
            if gi[0] < 0:
                break
            dc = c.mesh.corridor(int(gi[0]), near[0], pb, b)
            if dc is None:
                break
            seg, L, S = c.mesh.straight(dc, near[0], b)
            if seg is None or len(seg) < 2:
                break
            out.append(seg[1:])
            if dc[-1] == pb and math.dist(seg[-1][:2], b[:2]) < 1.0:
                break
        return np.vstack(out)

    def portal_walk(self, c, pa, a, pb, b, regions, band, prices):
        """As fine_walk, but searching portal to portal (Detour's cost model: midpoint to midpoint through each
        polygon) rather than centre to centre."""
        if pa == pb:
            return np.array([a, b]), c_classify(c, np.array([a, b]), pa)
        g = c.g
        reg = np.fromiter(regions, np.int64)
        o = c._rpo
        polys = np.union1d(np.concatenate([o[c._rpb[r]:c._rpb[r + 1]] for r in reg]), [pa, pb])
        inp = np.zeros(g.P, bool)
        inp[polys] = True
        st, en = c.inc_start[polys], c.inc_start[polys + 1]
        cnt = en - st
        idx = np.repeat(st - np.concatenate([[0], np.cumsum(cnt)[:-1]]), cnt) + np.arange(int(cnt.sum()))
        owner = np.repeat(polys, cnt)
        eid = c.inc_e[idx]
        ok = inp[g.ea[eid]] & inp[g.eb[eid]]
        owner, eid = owner[ok], eid[ok]
        E = np.unique(eid)
        node = np.searchsorted(E, eid)                 # node of each (polygon, portal) incidence
        n = len(E) + 2
        S_, T_ = len(E), len(E) + 1
        mid3 = np.vstack([g.emid[E], [a[:3]], [b[:3]]])
        mid = mid3[:, :2]
        # pairs of portals of one polygon
        o2 = np.argsort(owner, kind="stable")
        owner, node = owner[o2], node[o2]
        bounds = np.flatnonzero(np.r_[True, owner[1:] != owner[:-1], True])
        src, dst, pol = [], [], []
        sizes = np.diff(bounds)
        for m in np.unique(sizes):
            grp = bounds[:-1][sizes == m]
            if m < 2:
                continue
            ii, jj = np.nonzero(~np.eye(m, dtype=bool))
            src.append((grp[:, None] + ii[None, :]).ravel())
            dst.append((grp[:, None] + jj[None, :]).ravel())
        src = np.concatenate(src) if src else np.zeros(0, np.int64)
        dst = np.concatenate(dst) if dst else np.zeros(0, np.int64)
        pol = owner[src]
        su, sv = node[src], node[dst]
        # start and goal
        sa = node[owner == pa]
        tb = node[owner == pb]
        su = np.concatenate([su, np.full(len(sa), S_), tb])
        sv = np.concatenate([sv, sa, np.full(len(tb), T_)])
        pol = np.concatenate([pol, np.full(len(sa), pa), np.full(len(tb), pb)])
        pp = prices[band[c.pzone[pol]], c.pcls[pol]]
        sw = np.where(c.base.swim[pol], N.SWIM if hasattr(N, "SWIM") else 1.5, 1.0)
        w = np.linalg.norm(mid3[su] - mid3[sv], axis=1) * pp * sw
        oo = np.argsort(su, kind="stable")
        su, sv, w, pol = su[oo], sv[oo], w[oo], pol[oo]
        start = np.zeros(n + 1, np.int64)
        np.add.at(start, su + 1, 1)
        start = np.cumsum(start)
        dist = np.zeros(n, np.float32)
        pred = np.zeros(n, np.int32)
        c.mesh.lib.ng_search(n, N.LL(start), N.I(N.i32(sv)), N.F(N.f32(w)), N.F(N.f32(mid)), 1, N.I(N.i32([S_])),
                             N.F(N.f32([0.0])), None, 1, N.I(N.i32([T_])), float(b[0]), float(b[1]), self.hweight,
                             N.F(dist), N.I(pred))
        if pred[T_] < 0:
            return None
        seq = [T_]
        while seq[-1] != S_:
            seq.append(int(pred[seq[-1]]))
        portals = E[np.array(seq[::-1][1:-1], np.int64)]
        cor = [int(pa)]
        for e in portals.tolist():
            x, y = int(g.ea[e]), int(g.eb[e])
            cor.append(y if cor[-1] == x else x)
        if cor[-1] != pb:
            return None
        pts, L, S = c.mesh.straight(cor, a, b)
        if pts is None:
            return None
        return pts, c_classify(c, pts, pa)

    def unpack_h(self, c, chain, W, cm, band_of, f, M=None):
        """Overlay hops -> base edges, each hop at a level searched over the level below within its group."""
        if M is None or len(c.lv) < 3:
            return self.unpack_h2(c, chain, W, cm, band_of, f)
        rg = c.rg
        letter = {n[0]: n for n in c.lv}
        start, dst = rg.start, rg.dst
        self._unpack_o = self._unpack_r = 0
        todo = list(chain)
        for lvl in range(len(c.lv) - 1, 0, -1):
            name, below = c.lv[lvl], c.lv[lvl - 1]
            Lb = rg.levels[below]
            labb, labn = c.lab[below], c.lab[name]
            nxt = []
            for u, v, (kind, ref) in todo:
                if kind != name[0]:
                    nxt.append((u, v, (kind, ref)))
                    continue
                dist, prev, pq = {u: 0.0}, {u: None}, [(0.0, u)]
                while pq:
                    d, x = heapq.heappop(pq)
                    if d > dist.get(x, 1e30):
                        continue
                    self._unpack_o += 1
                    if x == v:
                        break
                    gx = int(labb[x])
                    bi = c.ix[below][x]
                    k = int(Lb["cnt"][gx])
                    edges = []
                    if bi >= 0:
                        row = M[below][(band_of(rg.vzone[x]), f)][Lb["boff"][gx] + bi * k: Lb["boff"][gx] + (bi + 1) * k]
                        bv = Lb["bv"][Lb["bstart"][gx]:Lb["bstart"][gx + 1]]
                        for jj in np.nonzero(row > 0)[0]:
                            edges.append((int(bv[jj]), float(row[jj]), (below[0], gx)))
                    for j in range(start[x], start[x + 1]):
                        y = int(dst[j])
                        if labb[y] != gx and labn[y] == ref:
                            edges.append((y, float(W[j]), ("e", j)))
                    self._unpack_r += len(edges)
                    for y, wv, how in edges:
                        nd = d + wv
                        if nd < dist.get(y, 1e30):
                            dist[y] = nd
                            prev[y] = (x, how)
                            heapq.heappush(pq, (nd, y))
                if v not in prev:
                    nxt.append((u, v, (kind, ref)))
                    continue
                seq = []
                y = v
                while prev[y] is not None:
                    x, how = prev[y]
                    seq.append((x, y, how))
                    y = x
                nxt.extend(seq[::-1])
            todo = nxt
        return self.unpack(c, todo, W)

    def unpack_h2(self, c, chain, W, cm, band_of, f):
        """As unpack, hierarchically: a zone hop by a search over the zone's cell overlay (cell boundary vertices,
        their cell clique rows and the base edges between the zone's cells), each cell hop then on the base graph
        within its cell. Counts: self._unpack_v base vertices settled, self._unpack_o overlay vertices settled and
        self._unpack_r overlay edges relaxed."""
        rg = c.rg
        cellL = rg.levels["cell"]
        vcell, zid = rg.vcell, c.zid
        start, dst = rg.start, rg.dst
        self._unpack_o = self._unpack_r = 0
        cells = []
        for u, v, (kind, ref) in chain:
            if kind != "z":
                cells.append((u, v, (kind, ref)))
                continue
            dist, prev, pq = {u: 0.0}, {u: None}, [(0.0, u)]
            tx, ty = rg.vpt[v, 0], rg.vpt[v, 1]
            while pq:
                d, x = heapq.heappop(pq)
                if d > dist.get(x, 1e30):
                    continue
                self._unpack_o += 1
                if x == v:
                    break
                cx = int(vcell[x])
                bi = c.ix["cell"][x]
                k = int(cellL["cnt"][cx])
                edges = []
                if bi >= 0:
                    row = cm[(band_of(rg.vzone[x]), f)][cellL["boff"][cx] + bi * k: cellL["boff"][cx] + (bi + 1) * k]
                    bv = cellL["bv"][cellL["bstart"][cx]:cellL["bstart"][cx + 1]]
                    for jj in np.nonzero(row > 0)[0]:
                        edges.append((int(bv[jj]), float(row[jj]), ("c", cx)))
                for j in range(start[x], start[x + 1]):
                    y = int(dst[j])
                    if vcell[y] != cx and zid[y] == ref:
                        edges.append((y, float(W[j]), ("e", j)))
                self._unpack_r += len(edges)
                for y, wv, how in edges:
                    nd = d + wv
                    if nd < dist.get(y, 1e30):
                        dist[y] = nd
                        prev[y] = (x, how)
                        heapq.heappush(pq, (nd, y))
            if v not in prev:
                cells.append((u, v, (kind, ref)))           # fall back to the base search over the zone
                continue
            seq = []
            y = v
            while prev[y] is not None:
                x, how = prev[y]
                seq.append((x, y, how))
                y = x
            cells.extend(seq[::-1])
        out = self.unpack(c, cells, W)
        return out

    def unpack(self, c, chain, W):
        """Overlay hops -> base edges [(u, v, edge index)], by searches restricted to the cell or zone crossed."""
        rg = c.rg
        out = []
        self._unpack_v = 0
        for u, v, (kind, ref) in chain:
            if kind == "e":
                out.append((u, v, ref))
                continue
            name = {"c": "cell", "d": "district", "z": "zone"}[kind]
            mask = c.lab[name] == ref
            m = np.ascontiguousarray(mask, np.uint8)
            dist = np.zeros(rg.V, np.float32)
            pred = np.zeros(rg.V, np.int32)
            self._unpack_v += c.mesh.lib.ng_search(rg.V, N.LL(rg.start), N.I(rg.dst), N.F(W), N.F(N.f32(rg.vpt[:, :2])), 1,
                                 N.I(N.i32([u])), N.F(N.f32([0.0])), N.UB(m), 1, N.I(N.i32([v])), 0.0, 0.0, 0.0,
                                 N.F(dist), N.I(pred))
            seq = [v]
            while seq[-1] != u and pred[seq[-1]] >= 0:
                seq.append(int(pred[seq[-1]]))
            seq = seq[::-1]
            for a_, b_ in zip(seq, seq[1:]):
                js = range(rg.start[a_], rg.start[a_ + 1])
                j = min((j for j in js if rg.dst[j] == b_), key=lambda j: W[j])
                out.append((a_, b_, j))
        return out


if __name__ == "__main__":
    a = sys.argv[1:]
    r = Router()
    res = r.route((float(a[1]), float(a[2])), (float(a[3]), float(a[4])), int(a[0]),
                  a[5] if len(a) > 5 else "Alliance", int(a[6]) if len(a) > 6 else 30)
    print({k: v for k, v in res.items() if k != "points"})
    if res.get("points") is not None:
        print(np.round(res["points"][:, :2]).astype(int).tolist())
