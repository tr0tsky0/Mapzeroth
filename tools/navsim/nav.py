"""Recast-style walkable layers from terrain + model collision, and A* over them.

Each column (CS yards square) gets solid spans from: the terrain height at its centre, and samples of every model
triangle over it. A span's top is walkable when the topmost surface there is flatter than SLOPE degrees and there is
AGENT_H clear above it. Neighbouring walkable tops link when within CLIMB of each other with AGENT_H clear over both.
"""
import heapq
import math
import time

import numpy as np

import geom

CS = 1.0            # yd per column
SAMPLE = 0.4        # yd between samples on a model triangle
GAP = 0.9           # yd: samples further apart than this up a column start a new span
SLOPE = 50.0        # degrees
AGENT_H = 2.0       # yd clear above a walkable top
CLIMB = 1.2         # yd between neighbouring tops (~50 degrees at 1 yd)
FLAG_MERGE = 1.0    # yd: see Field
K = 6               # layers kept per column (lowest first)
DEEP = 2.0          # yd of water over the ground: swum. AGENT_H: shallower, the water span would leave the bed under
                    # it too low to stand in and no surface to swim on, sealing every riverbank
SWIM_COST = 1.5     # a yard swum costs this many yards walked (RoadNet.SWIM: swimming ~4.7 yd/s against 7)
ERODE = True        # drop walkable tops with fewer than 8 links (agent radius ~1 column)
COS_SLOPE = math.cos(math.radians(SLOPE))
DIRS = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)]


def sample_triangles(tris):
    """Points (N,3) and walkable flags over every triangle, ~SAMPLE apart."""
    a, b, c = tris[:, 0], tris[:, 1], tris[:, 2]
    n = np.cross(b - a, c - a)
    ln = np.linalg.norm(n, axis=1)
    good = ln > 1e-9
    a, b, c, n, ln = a[good], b[good], c[good], n[good], ln[good]
    walk = np.abs(n[:, 2]) / ln >= COS_SLOPE
    edge = np.maximum(np.maximum(np.linalg.norm(b - a, axis=1), np.linalg.norm(c - a, axis=1)),
                      np.linalg.norm(c - b, axis=1))
    steps = np.maximum(1, np.ceil(edge / SAMPLE)).astype(np.int64)
    pts, flags = [], []
    for s in np.unique(steps):
        sel = steps == s
        i, j = np.meshgrid(np.arange(s + 1), np.arange(s + 1))
        keep = i + j <= s
        u = (i[keep] / s)[None, :, None]
        w = (j[keep] / s)[None, :, None]
        A, B, C = a[sel][:, None], b[sel][:, None], c[sel][:, None]
        p = A + u * (B - A) + w * (C - A)
        pts.append(p.reshape(-1, 3))
        flags.append(np.repeat(walk[sel], p.shape[1]))
    return np.concatenate(pts), np.concatenate(flags)


class Field:
    def __init__(self, terrain, tris, water=None, log=print):
        """water: (X, Y) arrays -> the liquid surface height there (nan: none). Where it stands more than DEEP over
        the ground, the surface itself is a walkable top flagged swim (self.swim): a swimmer crosses deep water at
        the top whatever the bed below does, and climbs out where the bank is within CLIMB of it."""
        t0 = time.time()
        self.T = terrain
        self.x_top, self.y_left = terrain.x_top, terrain.y_left
        H = int(terrain.inner.shape[0] * geom.SP / CS)
        W = int(terrain.inner.shape[1] * geom.SP / CS)
        self.H, self.W = H, W
        ii, jj = np.meshgrid(np.arange(H), np.arange(W), indexing="ij")
        X = self.x_top - (ii + 0.5) * CS
        Y = self.y_left - (jj + 0.5) * CS
        tz, tcos = terrain.sample(X.ravel(), Y.ravel())
        has = ~np.isnan(tz)
        col_t = np.nonzero(has)[0]
        z_t = tz[has]
        f_t = tcos[has] >= COS_SLOPE
        log("  terrain: %dx%d columns, %d with ground (%.0fs)" % (H, W, has.sum(), time.time() - t0))
        col_m, z_m, f_m = [], [], []
        for i in range(0, len(tris), 20000):        # in batches: a window's samples run to ~100M points
            P, Fl = sample_triangles(tris[i:i + 20000])
            r = np.floor((self.x_top - P[:, 0]) / CS).astype(np.int64)
            k = np.floor((self.y_left - P[:, 1]) / CS).astype(np.int64)
            ok = (r >= 0) & (r < H) & (k >= 0) & (k < W)
            col_m.append(r[ok] * W + k[ok]); z_m.append(P[ok, 2].astype(np.float32)); f_m.append(Fl[ok])
        col_m = np.concatenate(col_m) if col_m else np.zeros(0, np.int64)
        z_m = np.concatenate(z_m) if z_m else np.zeros(0, np.float32)
        f_m = np.concatenate(f_m) if f_m else np.zeros(0, bool)
        log("  models: %d samples in the window (%.0fs)" % (len(col_m), time.time() - t0))
        deep = np.zeros(H * W, bool)
        wsurf = np.full(H * W, np.nan, np.float32)
        if water is not None:
            wz = water(X.ravel(), Y.ravel())
            deep = ~np.isnan(wz) & (np.isnan(tz) | (wz - tz > DEEP))
            wsurf[deep] = wz[deep]
            log("  water: %d columns deeper than %.1f yd" % (deep.sum(), DEEP))
        del X, Y, ii, jj
        col_w = np.nonzero(deep)[0]
        col = np.concatenate([col_t, col_m, col_w])
        z = np.concatenate([z_t.astype(np.float32), z_m, wsurf[col_w]])
        f = np.concatenate([f_t, f_m, np.ones(len(col_w), bool)])
        del col_m, z_m, f_m, col_w
        o = np.lexsort((z, col))
        col, z, f = col[o], z[o], f[o]
        new = np.ones(len(col), bool)
        new[1:] = (col[1:] != col[:-1]) | (z[1:] - z[:-1] > GAP)
        sid = np.cumsum(new) - 1
        starts = np.nonzero(new)[0]
        ends = np.append(starts[1:], len(col)) - 1
        s_col, s_bot, s_top = col[starts], z[starts], z[ends]
        # Recast's merge rule: the top is walkable when a walkable surface lies within FLAG_MERGE of it (a wall's
        # foot sharing a column with the floor it stands on doesn't hide the floor)
        wz = np.maximum.reduceat(np.where(f, z, -np.inf), starts)
        s_walk = wz >= s_top - FLAG_MERGE
        # layer index within column
        first = np.ones(len(s_col), bool)
        first[1:] = s_col[1:] != s_col[:-1]
        grp = np.cumsum(first) - 1
        layer = np.arange(len(s_col)) - np.nonzero(first)[0][grp]
        nxt_bot = np.full(len(s_col), np.inf)
        same = ~first[1:]
        nxt_bot[:-1][same] = s_bot[1:][same]
        log("  %d spans, max %d per column (%.0fs)" % (len(s_col), layer.max() + 1, time.time() - t0))
        keep = layer < K
        self.top = np.full((H * W, K), np.nan, np.float32)
        self.ceil = np.full((H * W, K), np.nan, np.float32)
        self.walk = np.zeros((H * W, K), bool)
        c_, l_ = s_col[keep], layer[keep]
        self.top[c_, l_] = s_top[keep]
        self.ceil[c_, l_] = nxt_bot[keep]
        self.walk[c_, l_] = s_walk[keep] & (nxt_bot[keep] - s_top[keep] >= AGENT_H)
        del col, z, f, o, new, sid, starts, ends, s_col, s_bot, s_top, wz, s_walk, first, grp, layer, nxt_bot, keep
        self._links(log, t0)
        self.swim = self.walk & deep[:, None] & (np.abs(self.top - wsurf[:, None]) < 0.01)
        log("  %d swim tops" % self.swim.sum())

    def _shift(self, a, dr, dc, fill):
        H, W = self.H, self.W
        a = a.reshape(H, W, K)
        out = np.full_like(a, fill)
        rs = slice(max(0, -dr), H - max(0, dr))
        rd = slice(max(0, dr), H - max(0, -dr))
        cs = slice(max(0, -dc), W - max(0, dc))
        cd = slice(max(0, dc), W - max(0, -dc))
        out[rs, cs] = a[rd, cd]           # out[r] = a[r + dr]
        return out.reshape(H * W, K)

    def _links(self, log, t0):
        """link[d][col, k] = layer in the neighbour column in direction d, or -1."""
        self.link = np.full((8, self.H * self.W, K), -1, np.int8)
        for d, (dr, dc) in enumerate(DIRS):
            nt = self._shift(self.top, dr, dc, np.nan)
            nc = self._shift(self.ceil, dr, dc, np.nan)
            nw = self._shift(self.walk, dr, dc, False)
            best = np.full((self.H * self.W, K), np.inf, np.float32)
            for kb in range(K):
                dz = np.abs(self.top - nt[:, kb:kb + 1])
                clear = np.minimum(self.ceil, nc[:, kb:kb + 1]) - np.maximum(self.top, nt[:, kb:kb + 1])
                ok = self.walk & nw[:, kb:kb + 1] & (dz <= CLIMB) & (clear >= AGENT_H) & (dz < best)
                self.link[d][ok] = kb
                best[ok] = dz[ok]
        deg = (self.link >= 0).sum(0)
        edge = self.walk & (deg < 8)
        if ERODE:
            self.walk &= ~edge             # erode one column (agent radius)
        for d, (dr, dc) in enumerate(DIRS):
            nw = self._shift(self.walk, dr, dc, False)
            l = self.link[d]
            tgt = np.take_along_axis(nw, np.clip(l, 0, K - 1).astype(np.int64), 1)
            l[~(self.walk & (l >= 0) & tgt)] = -1
        log("  links done: %d walkable tops (%.0fs)" % (self.walk.sum(), time.time() - t0))

    # ------------------------------------------------------------ queries
    def cell(self, X, Y):
        return int((self.x_top - X) // CS), int((self.y_left - Y) // CS)

    def world(self, r, c):
        return self.x_top - (r + 0.5) * CS, self.y_left - (c + 0.5) * CS

    def snap(self, X, Y, Z=None, radius=15):
        """Nearest walkable top to a world point (closest in z to Z when given, else the highest)."""
        r0, c0 = self.cell(X, Y)
        best = None
        for rad in range(radius + 1):
            for r in range(r0 - rad, r0 + rad + 1):
                for c in range(c0 - rad, c0 + rad + 1):
                    if max(abs(r - r0), abs(c - c0)) != rad or not (0 <= r < self.H and 0 <= c < self.W):
                        continue
                    col = r * self.W + c
                    for k in range(K):
                        if self.walk[col, k]:
                            score = (abs(self.top[col, k] - Z) if Z is not None else -self.top[col, k])
                            if best is None or score < best[0]:
                                best = (score, col * K + k)
            if best is not None and Z is None:
                return best[1]
        return best and best[1]

    def astar(self, a, b, limit=8_000_000, max_cost=None):
        """Cheapest way between two tops (col * K + layer), a swum yard costing SWIM_COST: (points, expanded).
        Gives up (None) past `limit` expansions or once every open top costs more than max_cost."""
        W = self.W
        link = self.link
        swim = self.swim
        steps = [(dr * W + dc, math.hypot(dr, dc) * CS) for dr, dc in DIRS]
        br, bc = divmod(b // K, W)
        g = {a: 0.0}
        prev = {}
        ar, ac = divmod(a // K, W)
        heap = [(math.hypot(ar - br, ac - bc) * CS, a)]
        done = set()
        n = 0
        while heap:
            f, u = heapq.heappop(heap)
            if u in done:
                continue
            if u == b:
                break
            if max_cost is not None and f > max_cost:
                return None, n
            done.add(u)
            n += 1
            if n > limit:
                return None, n
            col, k = divmod(u, K)
            gu = g[u]
            for d in range(8):
                kb = int(link[d, col, k])
                if kb < 0:
                    continue
                vc = col + steps[d][0]
                v = vc * K + kb
                nd = gu + steps[d][1] * (SWIM_COST if swim[vc, kb] else 1.0)
                if nd < g.get(v, 1e18):
                    g[v] = nd
                    prev[v] = u
                    vr, vc = divmod(v // K, W)
                    heapq.heappush(heap, (nd + math.hypot(vr - br, vc - bc) * CS, v))
        if b not in g:
            return None, n
        path = [b]
        while path[-1] != a:
            path.append(prev[path[-1]])
        path.reverse()
        pts = []
        for v in path:
            col, k = divmod(v, K)
            r, c = divmod(col, W)
            x, y = self.world(r, c)
            pts.append((x, y, float(self.top[col, k]), bool(self.swim[col, k])))
        return pts, n


def length(pts):
    return sum(math.dist(p[:2], q[:2]) for p, q in zip(pts, pts[1:]))


def _line_ok(F, p, q, k0):
    """Walk the straight line p -> q column by column (from layer k0 at p), following links: the layer at q, or -1."""
    (r0, c0), (r1, c1) = p, q
    n = max(abs(r1 - r0), abs(c1 - c0))
    if n == 0:
        return k0
    W = F.W
    r, c, k = r0, c0, k0
    for i in range(1, n + 1):
        nr = r0 + round((r1 - r0) * i / n)
        nc = c0 + round((c1 - c0) * i / n)
        dr, dc = nr - r, nc - c
        if (dr, dc) == (0, 0):
            continue
        d = DIRS.index((dr, dc))
        kb = int(F.link[d, r * W + c, k])
        if kb < 0:
            return -1
        r, c, k = nr, nc, kb
    return k


def smooth(F, pts):
    """String-pull a grid path: keep a point only where a straight line can't reach further."""
    cells = [(int((F.x_top - x) // CS), int((F.y_left - y) // CS)) for x, y, *_ in pts]
    layer = []
    for (r, c), (_, _, z, *_) in zip(cells, pts):
        col = r * F.W + c
        layer.append(int(np.nanargmin(np.abs(F.top[col] - z))))
    out = [0]
    i = 0
    while i < len(cells) - 1:
        lo, hi = i + 1, min(len(cells) - 1, i + 400)
        best = lo
        # furthest j reachable in a straight line (scan back from hi in steps, then refine)
        j = hi
        while j > lo:
            if _line_ok(F, cells[i], cells[j], layer[i]) >= 0:
                best = j
                break
            j -= 5
        while best + 1 <= hi and _line_ok(F, cells[i], cells[best + 1], layer[i]) >= 0:
            best += 1
        out.append(best)
        i = best
    return [pts[k] for k in out]
