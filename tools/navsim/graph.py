"""The ground graph: a continent's Detour navmesh as a polygon graph (Stage 1 of the navmesh routing spec).

    python tools/navsim/graph.py export         # every continent's mesh -> cache/w<instance>_dt/graph.bin (nb_export)
    python tools/navsim/graph.py export 0       # one continent

One vertex per navmesh polygon; one edge per shared portal (Detour's own links, tile borders included), weighted by
the yards from one polygon's centre to the portal's midpoint and on to the other's centre (3D), a swum polygon's
half costed SWIM (1.5) a yard. On top of the mesh come what it can't see (annotations.py): drops, one way down;
lifts, timed both ways; cut-outs, polygons taken out (instance grounds).

Each polygon is tagged with its zone (uiMapID: tools/grids.json's continent grid, as the corpus places spots, and
MapBounds.lua's zone boxes where the grid has nothing) and whether it lies on or within ROAD_YD of a road from
Data/Forever/Roads.lua.

Coordinates: world (x north, y west, z up), as C_Map.GetWorldPosFromMapPos gives them. Recast's are (y, z, x).
"""
import json
import math
import os
import re
import struct
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(TOOLS, "roads"))

CACHE = os.path.join(HERE, "cache")
CONTINENTS = {0: "Eastern Kingdoms", 1: "Kalimdor", 2991: "Zephras Isle"}
AREA_SWIM, AREA_GROUND = 1, 63
SWIM = 1.5              # a swum yard costs this (RoadNet.SWIM, navbridge's SWIM_COST)
ROAD_YD = 6.0           # a polygon this near a road's centre-line is "on the road"
ROAD_CELL = 2.0         # yd: the road raster's cells
INDEX_CELL = 16.0       # yd: the polygon index's cells
CITY_FOLD = {1454: 1411, 1456: 1412, 1457: 1438, 1453: 1429, 1455: 1426, 1458: 1420}   # corpus.py's
CONTINENT_MAP = {0: 1415, 1: 1414}
ZEPHRAS_MAP = 2521


def mesh_dir(instance):
    return os.path.join(CACHE, "w%d_dt" % instance)


def export(instance):
    """cache/w<instance>_dt/graph.bin from the built navmesh (detour.py world). Returns (polygons, seconds)."""
    import detour
    t = time.time()
    m = detour.Mesh("w%d" % instance)
    n = m.lib.nb_export(m.h, os.path.join(mesh_dir(instance), "graph.bin").encode())
    m.lib.nb_close(m.h)
    if n < 0:
        raise RuntimeError("nb_export failed for instance %d" % instance)
    return n, time.time() - t


# ------------------------------------------------------------------------------------------------ map tables

def map_bounds():
    """uiMapID -> (minX, minY, maxX, maxY, instance), from tools/corpus/MapBounds.lua."""
    text = open(os.path.join(TOOLS, "corpus", "MapBounds.lua"), encoding="utf-8").read()
    out = {}
    for m in re.finditer(r"\[(\d+)\] = \{ ([-\d.]+), ([-\d.]+), ([-\d.]+), ([-\d.]+), (\d+) \}", text):
        v = m.groups()
        out[int(v[0])] = (float(v[1]), float(v[2]), float(v[3]), float(v[4]), int(v[5]))
    return out


def to_world(b, mx, my):
    """Map (x, y) fractions on map box b -> world (x, y)."""
    return b[2] - my * (b[2] - b[0]), b[3] - mx * (b[3] - b[1])


def to_map(b, wx, wy):
    return (b[3] - wy) / (b[3] - b[1]), (b[2] - wx) / (b[2] - b[0])


class Zones:
    """World point -> zone uiMapID: the continent grid's owner (tools/grids.json, cities folded into their zones as
    the corpus does), else the smallest zone box (MapBounds.lua) holding it, else 0."""

    def __init__(self, bounds=None):
        self.bounds = bounds or map_bounds()
        with open(os.path.join(TOOLS, "grids.json"), encoding="utf-8") as f:
            grids = json.load(f)
        self.grid = {}
        for cont, g in grids.items():
            rows = np.array(g["rows"], np.int32)
            fold = np.vectorize(lambda m: CITY_FOLD.get(int(m), int(m)))(rows) if rows.size else rows
            self.grid[int(cont)] = (g["n"], fold)
        self.zone_maps = {}
        for m, b in self.bounds.items():
            if m in CONTINENT_MAP.values() or m in (946, 947, 1414, 1415):
                continue
            self.zone_maps.setdefault(b[4], []).append(m)

    def tag(self, instance, wx, wy):
        """Arrays of world x, y -> int32 uiMapIDs."""
        wx, wy = np.asarray(wx, np.float64), np.asarray(wy, np.float64)
        out = np.zeros(len(wx), np.int32)
        if instance == 2991:
            out[:] = ZEPHRAS_MAP
            return out
        cont = CONTINENT_MAP[instance]
        n, rows = self.grid[cont]
        mx, my = to_map(self.bounds[cont], wx, wy)
        i, j = np.floor(my * n).astype(int), np.floor(mx * n).astype(int)
        ok = (i >= 0) & (i < n) & (j >= 0) & (j < n)
        out[ok] = rows[i[ok], j[ok]]
        rest = np.nonzero(out == 0)[0]
        if len(rest):
            maps = sorted(self.zone_maps.get(instance, ()),
                          key=lambda m: (self.bounds[m][2] - self.bounds[m][0]) * (self.bounds[m][3] - self.bounds[m][1]))
            for m in reversed(maps):        # biggest first, so the smallest box holding a point wins
                b = self.bounds[m]
                inside = (wx[rest] >= b[0]) & (wx[rest] <= b[2]) & (wy[rest] >= b[1]) & (wy[rest] <= b[3])
                out[rest[inside]] = CITY_FOLD.get(m, m)
        return out


# ------------------------------------------------------------------------------------------------ roads

def read_roads():
    """instance -> [polyline as (n, 2) world x, y], from Data/Forever/Roads.lua's RoadData."""
    text = open(os.path.join(REPO, "Data", "Forever", "Roads.lua"), encoding="utf-8").read()
    body = text[text.index("addon.RoadData"):text.index("addon.RoadWater") if "addon.RoadWater" in text else None]
    out = {}
    for m in re.finditer(r"\[(\d+)\] = \{   -- .*?\n(.*?)\n    \},", body, re.S):
        polys = []
        for line in m.group(2).splitlines():
            v = [int(t) for t in re.findall(r"-?\d+", line)]
            if len(v) >= 4:
                polys.append(np.array(v, np.float64).reshape(-1, 2))
        out[int(m.group(1))] = polys
    return out


def road_raster(polys, x0, y0, H, W, cell=ROAD_CELL, reach=ROAD_YD):
    """bool [H, W]: cells (row r: world x = x0 - (r + 0.5) * cell, col c: y = y0 - (c + 0.5) * cell) within reach of a
    road. Each segment sampled every half cell, then the samples' cells grown by reach."""
    hit = np.zeros((H, W), bool)
    for p in polys:
        a, b = p[:-1], p[1:]
        L = np.hypot(*(b - a).T)
        n = np.maximum(1, np.ceil(L / (cell / 2)).astype(int))
        k = np.repeat(np.arange(len(a)), n)
        t = (np.arange(n.sum()) - np.repeat(np.cumsum(n) - n, n)) / np.repeat(n, n)
        pts = a[k] + (b[k] - a[k]) * t[:, None]
        pts = np.vstack([pts, p[-1:]])
        r = ((x0 - pts[:, 0]) / cell).astype(int)
        c = ((y0 - pts[:, 1]) / cell).astype(int)
        ok = (r >= 0) & (r < H) & (c >= 0) & (c < W)
        hit[r[ok], c[ok]] = True
    k = int(math.ceil(reach / cell))
    out = np.zeros_like(hit)
    rr, cc = np.nonzero(hit)
    for dr in range(-k, k + 1):
        for dc in range(-k, k + 1):
            if (dr * dr + dc * dc) * cell * cell > (reach + cell / 2) ** 2:
                continue
            r2, c2 = rr + dr, cc + dc
            ok = (r2 >= 0) & (r2 < H) & (c2 >= 0) & (c2 < W)
            out[r2[ok], c2[ok]] = True
    return out


# ------------------------------------------------------------------------------------------------ the graph

class Graph:
    """One continent's polygon graph, read from graph.bin."""

    def __init__(self, instance):
        t = time.time()
        self.instance = instance
        with open(os.path.join(mesh_dir(instance), "graph.bin"), "rb") as f:
            raw = f.read()
        magic, version, P, V, K = struct.unpack_from("<5i", raw, 0)
        if magic != struct.unpack("<i", b"XGBN")[0] or version != 1:
            raise RuntimeError("not a graph.bin (version 1)")
        o = 20

        def take(dtype, n):
            nonlocal o
            a = np.frombuffer(raw, dtype, n, o)
            o += a.nbytes
            return a
        self.P, self.V, self.K = P, V, K
        self.vstart = take(np.int32, P + 1)
        rv = take(np.float32, V * 3).reshape(V, 3)
        self.verts = np.ascontiguousarray(rv[:, [2, 0, 1]])        # world x, y, z
        self.area = take(np.uint8, P)
        self.lstart = take(np.int32, P + 1)
        self.nb = take(np.int32, K)
        self.ledge = take(np.uint8, K)
        self.bmin = take(np.uint8, K)
        self.bmax = take(np.uint8, K)
        self.nverts = np.diff(self.vstart)
        self.swim = self.area == AREA_SWIM
        # Centres: the mean of each polygon's vertices.
        pid = np.repeat(np.arange(P), self.nverts)
        self.centre = np.zeros((P, 3))
        np.add.at(self.centre, pid, self.verts)
        self.centre /= np.maximum(self.nverts, 1)[:, None]
        self.lo = np.full((P, 2), np.inf)
        self.hi = np.full((P, 2), -np.inf)
        np.minimum.at(self.lo, pid, self.verts[:, :2])
        np.maximum.at(self.hi, pid, self.verts[:, :2])
        self._portals()
        self.load_time = time.time() - t

    def _portals(self):
        """Undirected edges (a < b), their portal midpoints and weights. Each link's portal is its stretch of its
        polygon's edge (bmin..bmax of 255 over a tile border); a pair linked both ways keeps the first's."""
        src = np.repeat(np.arange(self.P), np.diff(self.lstart))
        e = self.ledge.astype(np.int64)
        n = self.nverts[src]
        va = self.verts[self.vstart[src] + e]
        vb = self.verts[self.vstart[src] + (e + 1) % n]
        s0, s1 = self.bmin / 255.0, self.bmax / 255.0
        whole = (self.bmin == 0) & (self.bmax == 255)
        s0 = np.where(whole, 0.0, s0)
        s1 = np.where(whole, 1.0, s1)
        mid = va + (vb - va) * ((s0 + s1) / 2)[:, None]
        width = np.hypot(*(vb - va)[:, :2].T) * np.abs(s1 - s0)
        dst = self.nb.astype(np.int64)
        a, b = np.minimum(src, dst), np.maximum(src, dst)
        key = a * self.P + b
        # Links one way only (the other polygon doesn't link back) are dropped: Detour's findPath can't take them
        # back, so a walk over one can't be funnelled from the far side (Stage 2c: corpus cross_1451_03 drew a
        # 1,141 yd straight leg across one in Un'Goro). Drops and lifts that really go one way are annotations.
        fwd = src * self.P + dst
        back = dst * self.P + src
        fs = np.sort(fwd)
        pos = np.searchsorted(fs, back)
        pos = np.minimum(pos, len(fs) - 1)
        both = fs[pos] == back if len(fs) else np.zeros(0, bool)
        self.one_sided = int((~both).sum())
        src, dst, a, b, key, mid, width = src[both], dst[both], a[both], b[both], key[both], mid[both], width[both]
        u, first = np.unique(key, return_index=True)
        self.ea, self.eb = a[first], b[first]
        self.emid, self.ewidth = mid[first], width[first]
        fa = np.where(self.swim[self.ea], SWIM, 1.0)
        fb = np.where(self.swim[self.eb], SWIM, 1.0)
        da = np.linalg.norm(self.centre[self.ea] - self.emid, axis=1)
        db = np.linalg.norm(self.emid - self.centre[self.eb], axis=1)
        self.ew = da * fa + db * fb
        self.E = len(self.ea)

    def csr(self, keep=None):
        """Adjacency both ways (CSR: self.adj_start, self.adj_to, self.adj_w) over the portal edges (keep: a mask)."""
        a, b, w = self.ea, self.eb, self.ew
        if keep is not None:
            a, b, w = a[keep], b[keep], w[keep]
        src = np.concatenate([a, b])
        dst = np.concatenate([b, a])
        ww = np.concatenate([w, w])
        order = np.argsort(src, kind="stable")
        self.adj_to, self.adj_w = dst[order], ww[order]
        self.adj_start = np.zeros(self.P + 1, np.int64)
        np.add.at(self.adj_start, src + 1, 1)
        self.adj_start = np.cumsum(self.adj_start)

    def astar(self, s, t, limit=2_000_000):
        """Cheapest way from polygon s to t over the portal edges (csr() first): (yards, [polygons]) or None.
        Yards are the graph's own (centre to portal midpoint to centre), a few percent over a straightened path."""
        import heapq
        C = self.centre
        tx, ty, tz = C[t]
        start, to, wt = self.adj_start, self.adj_to, self.adj_w

        def h(i):
            return math.sqrt((C[i, 0] - tx) ** 2 + (C[i, 1] - ty) ** 2 + (C[i, 2] - tz) ** 2)
        best = {s: 0.0}
        prev = {s: -1}
        pq = [(h(s), 0.0, s)]
        done = set()
        while pq:
            f, g, u = heapq.heappop(pq)
            if u == t:
                path = [u]
                while prev[path[-1]] >= 0:
                    path.append(prev[path[-1]])
                return g, path[::-1]
            if u in done:
                continue
            done.add(u)
            if len(done) > limit:
                return None
            for k in range(start[u], start[u + 1]):
                v = int(to[k])
                ng = g + float(wt[k])
                if ng < best.get(v, 1e18):
                    best[v] = ng
                    prev[v] = u
                    heapq.heappush(pq, (ng + h(v), ng, v))
        return None

    # ------------------------------------------------------------------ geometry

    def unique_vertices(self):
        q = np.round(self.verts * 100).astype(np.int64)
        return len(np.unique(q, axis=0))

    def build_index(self):
        """Polygon index: each polygon under every INDEX_CELL cell its 2D box touches."""
        c0 = np.floor(self.lo / INDEX_CELL).astype(np.int64)
        c1 = np.floor(self.hi / INDEX_CELL).astype(np.int64)
        self.ix0 = c0.min(axis=0)
        span = c1 - c0 + 1
        cnt = span[:, 0] * span[:, 1]
        pid = np.repeat(np.arange(self.P), cnt)
        off = np.arange(cnt.sum()) - np.repeat(np.cumsum(cnt) - cnt, cnt)
        sy = np.repeat(span[:, 1], cnt)
        cx = np.repeat(c0[:, 0], cnt) + off // sy
        cy = np.repeat(c0[:, 1], cnt) + off % sy
        self.iw = int(c1[:, 1].max() - self.ix0[1] + 2)
        key = (cx - self.ix0[0]) * self.iw + (cy - self.ix0[1])
        order = np.argsort(key, kind="stable")
        self.ikey, self.ipoly = key[order], pid[order]

    def near(self, x, y, r):
        """Polygons whose 2D box comes within r of (x, y)."""
        cx0, cx1 = int(math.floor((x - r) / INDEX_CELL)), int(math.floor((x + r) / INDEX_CELL))
        cy0, cy1 = int(math.floor((y - r) / INDEX_CELL)), int(math.floor((y + r) / INDEX_CELL))
        out = []
        for cx in range(cx0, cx1 + 1):
            k0 = (cx - self.ix0[0]) * self.iw + (cy0 - self.ix0[1])
            k1 = (cx - self.ix0[0]) * self.iw + (cy1 - self.ix0[1])
            i0, i1 = np.searchsorted(self.ikey, [k0, k1 + 1])
            out.append(self.ipoly[i0:i1])
        if not out:
            return np.zeros(0, np.int64)
        c = np.unique(np.concatenate(out))
        ok = (self.lo[c, 0] - r <= x) & (self.hi[c, 0] + r >= x) & (self.lo[c, 1] - r <= y) & (self.hi[c, 1] + r >= y)
        return c[ok]

    def poly(self, i):
        return self.verts[self.vstart[i]:self.vstart[i + 1]]

    def dist2d(self, i, x, y):
        """2D distance from (x, y) to polygon i (0 inside), and the height of the polygon nearest there."""
        v = self.poly(i)
        n = len(v)
        p = np.array([x, y])
        a, b = v[:, :2], np.roll(v[:, :2], -1, axis=0)
        cross = (b[:, 0] - a[:, 0]) * (p[1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (p[0] - a[:, 0])
        if (cross >= 0).all() or (cross <= 0).all():
            # Inside (convex): height from the fan triangle holding it.
            for k in range(1, n - 1):
                t = self._bary(v[0], v[k], v[k + 1], p)
                if t is not None:
                    return 0.0, t
            return 0.0, float(v[:, 2].mean())
        ab = b - a
        t = np.clip(((p - a) * ab).sum(1) / np.maximum((ab * ab).sum(1), 1e-12), 0, 1)
        q = a + ab * t[:, None]
        d = np.hypot(*(q - p).T)
        k = int(d.argmin())
        z = v[k, 2] + (np.roll(v[:, 2], -1)[k] - v[k, 2]) * t[k]
        return float(d[k]), float(z)

    @staticmethod
    def _bary(a, b, c, p):
        v0, v1, v2 = b[:2] - a[:2], c[:2] - a[:2], p - a[:2]
        den = v0[0] * v1[1] - v1[0] * v0[1]
        if abs(den) < 1e-12:
            return None
        u = (v2[0] * v1[1] - v1[0] * v2[1]) / den
        w = (v0[0] * v2[1] - v2[0] * v0[1]) / den
        if u < -1e-6 or w < -1e-6 or u + w > 1 + 1e-6:
            return None
        return float(a[2] + u * (b[2] - a[2]) + w * (c[2] - a[2]))

    def snap(self, x, y, z=None, r=5.0, dz=None):
        """Polygons within r (2D) of (x, y): [(2D distance, |height - z|, polygon)], best first (nearest, then the
        floor nearest z). dz: only polygons whose height there is within dz of z."""
        out = []
        for i in self.near(x, y, r):
            d, h = self.dist2d(int(i), x, y)
            if d > r:
                continue
            hz = abs(h - z) if z is not None else 0.0
            if dz is not None and hz > dz:
                continue
            out.append((d, hz, int(i)))
        out.sort(key=lambda t: (round(t[0], 1), t[1]))
        return out

    # ------------------------------------------------------------------ tags

    def tag_zones(self, zones):
        self.zone = zones.tag(self.instance, self.centre[:, 0], self.centre[:, 1])

    def tag_roads(self, polys):
        """on_road[i]: polygon i's centre, a vertex or an edge's midpoint within ROAD_YD of a road."""
        lo, hi = self.verts[:, :2].min(0), self.verts[:, :2].max(0)
        x0, y0 = hi[0] + 10, hi[1] + 10
        H, W = int((x0 - lo[0] + 10) / ROAD_CELL) + 1, int((y0 - lo[1] + 10) / ROAD_CELL) + 1
        R = road_raster(polys, x0, y0, H, W)
        pid = np.repeat(np.arange(self.P), self.nverts)
        nxt = np.arange(self.V) + 1
        nxt[self.vstart[1:] - 1] = self.vstart[:-1]
        mids = (self.verts[:, :2] + self.verts[nxt, :2]) / 2

        def hit(pts):
            r = ((x0 - pts[:, 0]) / ROAD_CELL).astype(int)
            c = ((y0 - pts[:, 1]) / ROAD_CELL).astype(int)
            ok = (r >= 0) & (r < H) & (c >= 0) & (c < W)
            out = np.zeros(len(pts), bool)
            out[ok] = R[r[ok], c[ok]]
            return out
        on = hit(self.centre[:, :2])
        v = np.zeros(self.P, bool)
        np.logical_or.at(v, pid, hit(self.verts[:, :2]) | hit(mids))
        self.on_road = on | v
        self.road_cells = int(R.sum())


# ------------------------------------------------------------------------------------------------ components

def components(n, a, b):
    """Connected components of an undirected graph (n vertices, edges a-b): label per vertex (the smallest vertex
    index in its component). Hooking and pointer jumping in numpy (no scipy here)."""
    lab = np.arange(n, dtype=np.int64)
    a, b = np.asarray(a, np.int64), np.asarray(b, np.int64)
    while True:
        la, lb = lab[a], lab[b]
        lo = np.minimum(la, lb)
        new = lab.copy()
        np.minimum.at(new, la, lo)
        np.minimum.at(new, lb, lo)
        while True:                        # pointer jumping to the roots
            nxt = new[new]
            if (nxt == new).all():
                break
            new = nxt
        if (new == lab).all():
            return lab
        lab = new


if __name__ == "__main__":
    if sys.argv[1:2] == ["export"]:
        which = [int(a) for a in sys.argv[2:]] or list(CONTINENTS)
        for inst in which:
            n, s = export(inst)
            p = os.path.join(mesh_dir(inst), "graph.bin")
            print("%s: %d polygons -> %s (%.1f MB, %.1fs)" % (CONTINENTS[inst], n, p, os.path.getsize(p) / 2 ** 20, s))
    else:
        print(__doc__)
