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
        for name in ("cell", "zone"):
            L = rg.levels[name]
            idx = np.full(rg.V, -1, np.int64)
            for c in range(L["n"]):
                b0, b1 = L["bstart"][c], L["bstart"][c + 1]
                idx[L["bv"][b0:b1]] = np.arange(b1 - b0)
            self.ix[name] = idx
        self.zid = np.array([rg.zone_ids[z] for z in rg.vzone], np.int64)
        self.swim_cols = [c for c in range(16) if c & N.C_SWIM]
        self.price_cache = {}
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

    def polys_of(self, r):
        if r not in self._rp:
            self._rp[r] = set(self._rpo[self._rpb[r]:self._rpb[r + 1]].tolist())
        return self._rp[r]

    def snap(self, x, y, z=None):
        for r in SNAP:
            p = self.res.poly(x, y, z, r=r)
            if p is not None:
                poly, d, h = p
                return poly, np.array([x, y, h]) if d < 0.05 else self.on_poly(poly, x, y), d
        return None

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
        polys = [pa] + list(self.mesh.nearest(pts[1:], ext=(0.3, 2.0, 0.3))[0])
        cls = np.zeros(16)
        if len(pts) > 1:
            gi, _ = self.mesh.nearest(pts[:-1], ext=(0.3, 2.0, 0.3))
            gi = np.where(gi >= 0, gi, pa)
            rr = self.mesh.raycast(gi, pts[:-1], np.full(len(pts) - 1, -1), pts[1:])
            for k in range(len(pts) - 1):
                if rr[k, 0] > 0:
                    cls += rr[k, 1:]
                else:       # the ray stops short on a leg the funnel drew: count it by its start polygon
                    c = int(self.base.cls()[gi[k]]) if not hasattr(self, "_cls") else int(self._cls[gi[k]])
                    cls[c] += math.dist(pts[k], pts[k + 1])
        return pts, cls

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


class Router:
    def __init__(self, bounds=None, astar=True):
        import nodes as nodes_mod
        self.astar = astar
        self.bounds = bounds or graph.map_bounds()
        self.nodes = nodes_mod.load(self.bounds)
        self.levels = RG.zone_levels()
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
            return {z: 0 for z in zones}
        return {z: RG.band_for(level, self.levels.get(z)) for z in zones}

    def _prices(self, c, faction, bands):
        key = (faction, tuple(sorted(bands.items())))
        if key not in c.price_cache:
            c.price_cache.clear()
            f = RG.FACTIONS.index(faction)
            W = c.rg.weights(bands, faction)
            prices = np.array([RG.class_price(b, faction) for b in range(len(RG.BANDS))])
            c.price_cache[key] = (f, W, prices)
        return c.price_cache[key]

    def route(self, a, b, instance, faction, level, free=False, za=None, zb=None):
        out = self.one_to_many(a, [b], instance, faction, level, free, za, [zb])
        return out[0]

    def one_to_many(self, a, targets, instance, faction, level, free=False, za=None, zts=None):
        """[result per target]: dict(status, points (world xyz), yards, swum, drops, lifts, cost, seconds, snap
        distances, settled)."""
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

        def h(v):
            if not self.astar or not len(gxy):
                return 0.0
            p = vxy[v]
            d = float(np.min(np.hypot(*(gxy - p).T)))
            if len(A):
                d = min(d, float(np.min(np.hypot(*(A - p).T) + via)))
            return d
        for v, (pts, cls) in satt.items():
            d = price(cls, rg.rzone[rs])
            if d < dist.get(v, 1e30):
                dist[v] = d
                prev[v] = None
                heapq.heappush(pq, (d + h(v), d, v))
        cellL, zoneL = rg.levels["cell"], rg.levels["zone"]
        cm, zm = cellL["mats"], zoneL["mats"]
        vcell, vzone, zid = rg.vcell, rg.vzone, c.zid
        start, dst = rg.start, rg.dst
        settled = relaxed = 0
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
            cu, zu = int(vcell[u]), int(vzone[u])
            edges = []
            if cu in cs:
                for j in range(start[u], start[u + 1]):
                    edges.append((int(dst[j]), float(W[j]), ("e", j)))
            elif zu in zs:
                bi = c.ix["cell"][u]
                k = int(cellL["cnt"][cu])
                row = cm[(band_of(zu), f)][cellL["boff"][cu] + bi * k: cellL["boff"][cu] + (bi + 1) * k]
                bv = cellL["bv"][cellL["bstart"][cu]:cellL["bstart"][cu + 1]]
                for jj in np.nonzero(row > 0)[0]:
                    edges.append((int(bv[jj]), float(row[jj]), ("c", cu)))
                for j in range(start[u], start[u + 1]):
                    if vcell[dst[j]] != cu:
                        edges.append((int(dst[j]), float(W[j]), ("e", j)))
            else:
                zi = int(zid[u])
                bi = c.ix["zone"][u]
                k = int(zoneL["cnt"][zi])
                row = zm[(band_of(zu), f)][zoneL["boff"][zi] + bi * k: zoneL["boff"][zi] + (bi + 1) * k]
                bv = zoneL["bv"][zoneL["bstart"][zi]:zoneL["bstart"][zi + 1]]
                for jj in np.nonzero(row > 0)[0]:
                    edges.append((int(bv[jj]), float(row[jj]), ("z", zi)))
                for j in range(start[u], start[u + 1]):
                    if vzone[dst[j]] != zu:
                        edges.append((int(dst[j]), float(W[j]), ("e", j)))
            relaxed += len(edges)
            for v, wv, how in edges:
                nd = d + wv
                if nd < dist.get(v, 1e30):
                    dist[v] = nd
                    prev[v] = (u, how)
                    heapq.heappush(pq, (nd + h(v), nd, v))
        search_ms = (time.time() - t0) * 1000
        self.last_search = dict(settled=settled, relaxed=relaxed, ms=search_ms)
        self.last_unpack = (0.0, 0)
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
                tu = time.time()
                hops = self.unpack(c, chain, W)
                self.last_unpack = ((time.time() - tu) * 1000, self._unpack_v)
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
                results[i] = self._result(c, pts, cls, cost, hops, gl, s, settled, search_ms, drops, lifts, jumps)
                continue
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
        return dict(status="ok", points=pts, yards=yards, swum=swum, drops=drops, lifts=lifts, cost=cost,
                    seconds=seconds, snap_from=s[2], snap_to=gl[2], settled=settled, ms=ms, jumps=jumps)

    def off_mesh(self, instance, res):
        """Yards of a result's drawn line off the kept mesh, leaving out its drop, lift, door and transition jumps."""
        c = self.continent(instance)
        pts = res["points"]
        jumps = {(round(float(a[0]), 2), round(float(a[1]), 2), round(float(b[0]), 2), round(float(b[1]), 2))
                 for a, b in res.get("jumps", ())}
        total, run = 0.0, [pts[0]]
        for k in range(1, len(pts)):
            a, b = pts[k - 1], pts[k]
            if (round(float(a[0]), 2), round(float(a[1]), 2), round(float(b[0]), 2), round(float(b[1]), 2)) in jumps:
                total += N.off_mesh(c.mesh, np.array(run))
                run = [b]
            else:
                run.append(b)
        return total + N.off_mesh(c.mesh, np.array(run))

    def unpack(self, c, chain, W):
        """Overlay hops -> base edges [(u, v, edge index)], by searches restricted to the cell or zone crossed."""
        rg = c.rg
        out = []
        self._unpack_v = 0
        for u, v, (kind, ref) in chain:
            if kind == "e":
                out.append((u, v, ref))
                continue
            mask = (rg.vcell == ref) if kind == "c" else (c.zid == ref)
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
