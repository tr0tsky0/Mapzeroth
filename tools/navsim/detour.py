"""Recast/Detour navmesh for a window or a whole continent (recast/navbridge.dll), and the queries compare.py needs.

    python tools/navsim/detour.py stv            # build.py's window -> cache/stv_dt/navmesh.bin
    python tools/navsim/detour.py cover          # every continent's cover.npz again, from its built mesh
    python tools/navsim/detour.py world          # each continent -> cache/w<instance>_dt/navmesh.bin, and cover.npz

Build the DLL first (VS 2022 with the C++ workload; Recast cloned to WoW Addons\\tools\\recastnavigation):
    cmake -S tools/navsim/recast -B tools/navsim/recast/build -G "Visual Studio 17 2022" -A x64
    cmake --build tools/navsim/recast/build --config Release

Triangles: terrain (four per terrain quad, round its centre height, holes left out), every placed model's collision
(geom.model_triangles: yaw only), and deep water's surface (more than DEEP yd over the ground). Each is given its area
here, not by Recast: ground flatter than SLOPE degrees (either face up) is walkable, deep water's surface is swum.
Recast axes: x = world Y, y = height, z = world X.
"""
import ctypes
import json
import math
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "roads"))

import geom      # noqa: E402

CACHE = os.path.join(HERE, "cache")
DLL = os.path.join(HERE, "recast", "build", "Release", "navbridge.dll")
AREA_SWIM, AREA_GROUND = 1, 63
DEEP = 1.2                 # yd of water over the ground: swum (a player swims in water about half their height)
SLOPE = 50.0
TW = geom.TILE / 4         # a mesh tile: a quarter of a map tile, so blocks of map tiles line up with mesh tiles
ORIG = (-geom.ORIGIN, 0.0, -geom.ORIGIN)
BLOCK = 8                  # map tiles a side built at once
# cs, ch, slope, height, climb, radius, tileSize, maxEdgeLen, maxError, minRegion, mergeRegion, detailDist, detailError
PARAMS = dict(cs=TW / 256, ch=0.25, slope=SLOPE, height=2.0, climb=1.0, radius=0.5, tileSize=256, maxEdgeLen=12.0,
              maxError=1.3, minRegion=8, mergeRegion=20, detailDist=3.0, detailError=0.25)


def lib():
    d = ctypes.CDLL(DLL)
    f, i, p, u = ctypes.POINTER(ctypes.c_float), ctypes.c_int, ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint64)
    ub = ctypes.POINTER(ctypes.c_ubyte)
    d.nb_header.argtypes = [ctypes.c_char_p, f, ctypes.c_float]
    d.nb_header.restype = i
    d.nb_build.argtypes = [f, ub, i, f, f, i, i, i, i, ctypes.c_char_p, i]
    d.nb_build.restype = i
    d.nb_flood.argtypes = [p, f, i, f]
    d.nb_flood.restype = i
    d.nb_steps.argtypes = [p, i, i, ctypes.c_float, ctypes.c_float, ctypes.c_float, ctypes.POINTER(ctypes.c_short), ub, ub, i, ctypes.c_float]
    d.nb_cover.argtypes = [p, f, i, ctypes.c_float, ctypes.c_float, ctypes.c_float, ub, ctypes.POINTER(ctypes.c_short)]
    d.nb_open.argtypes = [ctypes.c_char_p]
    d.nb_open.restype = p
    d.nb_close.argtypes = [p]
    d.nb_nearest.argtypes = [p, f, f, f, u]
    d.nb_nearest.restype = i
    d.nb_path.argtypes = [p, f, f, f, f, i, f]
    d.nb_path.restype = i
    d.nb_area.argtypes = [p, ctypes.c_uint64]
    d.nb_area.restype = i
    d.nb_export.argtypes = [p, ctypes.c_char_p]
    d.nb_export.restype = i
    return d


def fptr(a):
    return a.ctypes.data_as(ctypes.POINTER(ctypes.c_float))


def terrain_triangles(T, deep):
    """World triangles (N, 3, 3) of the terrain's quads, four each round the centre, and whether each is under deep
    water (the sea bed isn't walkable: you swim over it)."""
    H, W = T.inner.shape
    r, c = np.nonzero(~T.hole & ~np.isnan(T.inner))
    X0, Y0 = T.x_top - r * geom.SP, T.y_left - c * geom.SP
    X1, Y1 = X0 - geom.SP, Y0 - geom.SP
    a = np.stack([X0, Y0, T.outer[r, c]], 1)
    b = np.stack([X0, Y1, T.outer[r, c + 1]], 1)
    d = np.stack([X1, Y1, T.outer[r + 1, c + 1]], 1)
    e = np.stack([X1, Y0, T.outer[r + 1, c]], 1)
    m = np.stack([(X0 + X1) / 2, (Y0 + Y1) / 2, T.inner[r, c]], 1)
    tris = np.concatenate([np.stack([a, b, m], 1), np.stack([b, d, m], 1), np.stack([d, e, m], 1), np.stack([e, a, m], 1)])
    under = np.tile(deep[r, c], 4)
    ok = ~np.isnan(tris).any(axis=(1, 2))
    return tris[ok], under[ok]


def quads_of(instance):
    import quads
    if instance not in quads_of.cache:
        quads_of.cache[instance] = quads.load(instance)
    return quads_of.cache[instance]


quads_of.cache = {}


def water_triangles(T, instance, ty0, tx0):
    import quads
    q = quads_of(instance)
    H, W = T.inner.shape
    R0, C0 = ty0 * quads.Q - q["q0r"], tx0 * quads.Q - q["q0c"]
    w = np.full((H, W), np.nan, np.float32)
    g = np.full((H, W), np.nan, np.float32)
    rs, cs = slice(max(0, R0), min(q["water"].shape[0], R0 + H)), slice(max(0, C0), min(q["water"].shape[1], C0 + W))
    w[rs.start - R0:rs.stop - R0, cs.start - C0:cs.stop - C0] = q["water"][rs, cs]
    g[rs.start - R0:rs.stop - R0, cs.start - C0:cs.stop - C0] = q["ground"][rs, cs]
    with np.errstate(invalid="ignore"):
        deep = (w - np.where(np.isnan(T.inner), -1e9, T.inner)) > DEEP
    r, c = np.nonzero(deep)
    water_triangles.deep = deep
    X0, Y0 = T.x_top - r * geom.SP, T.y_left - c * geom.SP
    X1, Y1 = X0 - geom.SP, Y0 - geom.SP
    z = w[r, c].astype(np.float64)
    a, b = np.stack([X0, Y0, z], 1), np.stack([X0, Y1, z], 1)
    d, e = np.stack([X1, Y1, z], 1), np.stack([X1, Y0, z], 1)
    return np.concatenate([np.stack([a, b, d], 1), np.stack([d, e, a], 1)])


def walkable(tris):
    n = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    ln = np.linalg.norm(n, axis=1)
    with np.errstate(invalid="ignore", divide="ignore"):
        return (ln > 1e-9) & (np.abs(n[:, 2]) / ln >= math.cos(math.radians(SLOPE)))


def to_recast(tris):
    """World (x north, y west, z up) -> Recast (x, y up, z) = (world y, z, world x): right-handed both."""
    return np.ascontiguousarray(tris[:, :, [1, 2, 0]], dtype=np.float32)


PARAM_KEYS = ("cs", "ch", "slope", "height", "climb", "radius", "tileSize", "maxEdgeLen", "maxError", "minRegion",
              "mergeRegion", "detailDist", "detailError")


def block_triangles(c, instance, wdt, ty0, ty1, tx0, tx1, margin=1):
    """Recast triangles and their areas for map tiles ty0..ty1, tx0..tx1 (loaded with `margin` tiles round them for
    the models and ground at the edges, then cut to the block and a few yards)."""
    a0, a1, b0, b1 = max(ty0 - margin, 0), min(ty1 + margin, 63), max(tx0 - margin, 0), min(tx1 + margin, 63)
    T = geom.Terrain(c, wdt, a0, a1, b0, b1)
    pls = geom.placements(c, T, T.wdt, a0, a1, b0, b1)
    E = 12.0
    box = (geom.ORIGIN - (ty1 + 1) * geom.TILE - E, geom.ORIGIN - ty0 * geom.TILE + E,
           geom.ORIGIN - (tx1 + 1) * geom.TILE - E, geom.ORIGIN - tx0 * geom.TILE + E)
    wat = water_triangles(T, instance, a0, b0)
    ter, under = terrain_triangles(T, water_triangles.deep)
    mod = geom.model_triangles(c, pls, box, log=lambda *a: None)
    tris = np.concatenate([ter, mod, wat]) if len(mod) else np.concatenate([ter, wat])
    areas = np.concatenate([np.where(walkable(ter) & ~under, AREA_GROUND, 0),
                            np.where(walkable(mod), AREA_GROUND, 0) if len(mod) else np.zeros(0, int),
                            np.full(len(wat), AREA_SWIM)]).astype(np.uint8)
    lo, hi = tris.min(axis=1), tris.max(axis=1)
    keep = (hi[:, 0] >= box[0]) & (lo[:, 0] <= box[1]) & (hi[:, 1] >= box[2]) & (lo[:, 1] <= box[3])
    return to_recast(tris[keep]), areas[keep], (len(ter), len(mod), len(wat))


def build_blocks(name, instance, wdt, ty0, ty1, tx0, tx1, threads=20, log=print):
    """Builds cache/<name>_dt/navmesh.bin over map tiles ty0..ty1, tx0..tx1, BLOCK tiles a side at a time."""
    from casc import Casc
    from adt import Wdt
    out = os.path.join(CACHE, name + "_dt")
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "navmesh.bin")
    L = lib()
    L.nb_header(path.encode(), fptr(np.array(ORIG, np.float32)), TW)
    p = np.array([PARAMS[k] for k in PARAM_KEYS], np.float32)
    orig = np.array(ORIG, np.float32)
    c = Casc()
    have = set(Wdt(c.read_fdid(wdt)).maid)
    t = time.time()
    tiles = 0
    for by in range(ty0, ty1 + 1, BLOCK):
        for bx in range(tx0, tx1 + 1, BLOCK):
            ey, ex = min(by + BLOCK - 1, ty1), min(bx + BLOCK - 1, tx1)
            if not any((x, y) in have for y in range(by, ey + 1) for x in range(bx, ex + 1)):
                continue
            rc, areas, counts = block_triangles(c, instance, wdt, by, ey, bx, ex)
            n = L.nb_build(fptr(rc), areas.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)), len(areas), fptr(p),
                           fptr(orig), (63 - ex) * 4, (63 - bx) * 4 + 3, (63 - ey) * 4, (63 - by) * 4 + 3,
                           path.encode(), threads)
            tiles += max(n, 0)
            log("  block %d-%d, %d-%d: %d terrain, %d model, %d water triangles; %d mesh tiles%s (%.0fs)" % (
                by, ey, bx, ex, *counts, n, " (FAILURES)" if n < 0 else "", time.time() - t))
    log("  %d mesh tiles -> %s (%.0f MB, %.0fs)" % (tiles, path, os.path.getsize(path) / 2 ** 20, time.time() - t))
    json.dump(dict(instance=instance, tiles=[ty0, ty1, tx0, tx1], params=PARAMS, slope=SLOPE, climb=PARAMS["climb"],
                   cs=PARAMS["cs"]), open(os.path.join(out, "meta.json"), "w"))


def build(name, threads=20):
    import build as fieldbuild
    instance, wdt, ty0, ty1, tx0, tx1 = fieldbuild.WINDOWS[name]
    build_blocks(name, instance, wdt, ty0, ty1, tx0, tx1, threads)


def build_world(threads=20):
    """Every continent (quads.CONTINENTS) over its tiles' bounding box, then its cover, seeded from our nodes."""
    import quads
    from casc import Casc
    from adt import Wdt
    c = Casc()
    for wdt, instance, cname in quads.CONTINENTS:
        have = list(Wdt(c.read_fdid(wdt)).maid)
        tx = [x for x, _ in have]
        ty = [y for _, y in have]
        print(cname, flush=True)
        build_blocks("w%d" % instance, instance, wdt, min(ty), max(ty), min(tx), max(tx), threads)
        cover("w%d" % instance, seeds(instance))


def seeds(instance):
    """Our nodes' spots on a continent (x, y, ground height): the main ground is what's walkable from them."""
    sys.path.insert(0, os.path.join(HERE, ".."))
    sys.path.insert(0, os.path.join(HERE, "..", "..", "tests"))
    import dump_geometry
    import quads
    q = quads_of(instance)
    out = []
    for x, y in dump_geometry.node_points().get(instance, ()):
        r, k = int((quads.ORIGIN - x) // quads.SP) - q["q0r"], int((quads.ORIGIN - y) // quads.SP) - q["q0c"]
        if 0 <= r < q["ground"].shape[0] and 0 <= k < q["ground"].shape[1] and q["ground"][r, k] == q["ground"][r, k]:
            out.append((x, y, float(q["ground"][r, k])))
    return out


class Mesh:
    """A built navmesh, open for queries. Points are world (x, y, z)."""
    def __init__(self, name):
        d = os.path.join(CACHE, name + "_dt")
        self.meta = json.load(open(os.path.join(d, "meta.json")))
        self.lib = lib()
        self.h = self.lib.nb_open(os.path.join(d, "navmesh.bin").encode())
        if not self.h:
            raise RuntimeError("can't open the navmesh in " + d)
        self.out = np.zeros(2048 * 3, np.float32)
        self.stats = np.zeros(3, np.float32)

    def nearest(self, x, y, z, ext=(3.0, 6.0, 3.0)):
        p = np.array([y, z, x], np.float32)
        e = np.array([ext[0], ext[1], ext[2]], np.float32)
        o = np.zeros(3, np.float32)
        ref = ctypes.c_uint64(0)
        if not self.lib.nb_nearest(self.h, fptr(p), fptr(e), fptr(o), ctypes.byref(ref)):
            return None
        return float(o[2]), float(o[0]), float(o[1]), self.lib.nb_area(self.h, ref.value) == AREA_SWIM

    def path(self, a, b, ext=(3.0, 6.0, 3.0)):
        """(length, swum, [(x, y, z)], reached end) or None."""
        s = np.array([a[1], a[2], a[0]], np.float32)
        e = np.array([b[1], b[2], b[0]], np.float32)
        x = np.array(ext, np.float32)
        m = self.lib.nb_path(self.h, fptr(s), fptr(e), fptr(x), fptr(self.out), 2048, fptr(self.stats))
        if not m:
            return None
        o = self.out[:m * 3].reshape(m, 3)
        return float(self.stats[0]), float(self.stats[1]), [(float(v[2]), float(v[0]), float(v[1])) for v in o], \
            bool(self.stats[2])


class DtField:
    """compare.py's field queries on a Detour navmesh. Spots are (x, y, z); nodes have no height, so a node's floors
    are the mesh points nearest it at a few heights round the ground."""
    STEP_EXT = (3.0, 4.0, 3.0)

    def __init__(self, name, ground):
        self.mesh = Mesh(name)
        self.meta = self.mesh.meta
        self.ground = ground            # (x, y) -> terrain height, or nan
        self.home = None                # a spot on the main piece: walks that can't reach it are cut off

    def snap(self, x, y, z, ext=STEP_EXT):
        r = self.mesh.nearest(x, y, z, ext)
        if r is None or math.hypot(r[0] - x, r[1] - y) > 3:
            return None
        return r

    cover = None

    def on_main(self, p):
        if self.cover is not None:
            import quads
            r = int((quads.ORIGIN - p[0]) // quads.SP) - self.cover_r0
            c = int((quads.ORIGIN - p[1]) // quads.SP) - self.cover_c0
            return 0 <= r < self.cover.shape[0] and 0 <= c < self.cover.shape[1] and self.cover[r, c] in (1, 2)
        r = self.mesh.path(self.home, p[:3], ext=(1, 2, 1))
        return r is not None and r[3]

    def walk_line(self, pts, step, detour):
        """[(x, y, reason)] of a polyline's failed steps: no mesh within 3 yd, or no walk within detour x the step."""
        samp = []
        for (ax, ay), (bx, by) in zip(pts, pts[1:]):
            n = max(1, int(math.hypot(bx - ax, by - ay) // step))
            samp += [(ax + (bx - ax) * i / n, ay + (by - ay) * i / n) for i in range(n)]
        samp.append(pts[-1])
        snapped, prev = [], None
        for x, y in samp:
            s = None if prev is None else self.snap(x, y, prev, (3.0, 6.0, 3.0))
            if s is None:       # first point, or the ground fell away: the mesh nearest the terrain
                g = self.ground(x, y)
                s = None if g != g else self.snap(x, y, g, (3.0, 10.0, 3.0))
            if s is not None:
                prev = s[2]
            snapped.append(s)
        bad = []
        for i in range(len(samp) - 1):
            a, b = snapped[i], snapped[i + 1]
            mx, my = (samp[i][0] + samp[i + 1][0]) / 2, (samp[i][1] + samp[i + 1][1]) / 2
            if a is None or b is None:
                bad.append((mx, my, "off"))
                continue
            d = math.dist(samp[i], samp[i + 1])
            r = self.mesh.path(a[:3], b[:3], ext=(0.5, 1.0, 0.5))
            if r is None or not r[3] or r[0] > detour * d + 20:
                bad.append((mx, my, "dz %+.0f" % (b[2] - a[2])))
        return bad

    def floors(self, x, y):
        g = self.ground(x, y)
        if g != g:
            g = 0.0
        out = []
        for dz in (0, 6, 12, -6):
            s = self.mesh.nearest(x, y, g + dz, (6.0, 3.0, 6.0))
            if s and not s[3] and all(abs(s[2] - o[2]) > 2 for o in out) and math.hypot(s[0] - x, s[1] - y) < 20:
                out.append(s)
        return out[:3]

    def walk(self, fa, fb):
        """(length, swum, points) of the cheapest walk between any of fa and any of fb (reaching the end), or None."""
        best = None
        for a in fa:
            for b in fb:
                r = self.mesh.path(a[:3], b[:3], ext=(0.5, 1.0, 0.5))
                if r is None or not r[3]:
                    continue
                L = r[0]
                cost = L + 0.5 * r[1]
                if best is None or cost < best[0]:
                    best = (cost, L, r[1], [(p[0], p[1]) for p in r[2]])
        return None if best is None else best[1:]


STEP_RISE = 3.0        # yd: quads' ground closer in height than this isn't step-tested (nb_steps)


def mark_steps(m, cover, hts, R0, C0, threads=20):
    """Mark open quads a step on the mesh can't cross as 4 (blocked), in place (nb_steps); returns how many. A quad's
    cover only says some reached ground touches it, so a cliff's top and its foot left neighbouring quads open, and
    canyon edges came out as patches a route slipped between (Durotar, Redridge, 2026-12-11). An earlier try compared
    the quads' heights instead and changed nothing."""
    import quads
    H, W = cover.shape
    out = np.zeros((H, W), np.uint8)
    ch = np.ascontiguousarray(hts[..., 0])
    m.lib.nb_steps(m.h, H, W, quads.ORIGIN - (C0 + 0.5) * quads.SP, quads.ORIGIN - (R0 + 0.5) * quads.SP, quads.SP,
                   ch.ctypes.data_as(ctypes.POINTER(ctypes.c_short)), cover.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)),
                   out.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)), threads, STEP_RISE)
    hit = out.astype(bool) & np.isin(cover, (1, 2))
    cover[hit] = 4
    return int(hit.sum())


def cover(name, seeds, ext=(4.0, 30.0, 4.0)):
    """cache/<name>_dt/cover.npz: for each terrain quad (4.17 yd) of the mesh's map tiles, what the mesh has over it,
    as nb_cover gives it (0 nothing, 1 ground reached from one of `seeds` (world x, y, z), 2 swim only, 3 only pieces
    not reached, 4 open but a step on the mesh can't cross it: mark_steps), with the quads' absolute (row, col) of [0, 0]."""
    import quads
    m = Mesh(name)
    d = m.lib
    sd = np.ascontiguousarray([(y, z, x) for x, y, z in seeds], np.float32).reshape(-1, 3)
    n = d.nb_flood(m.h, fptr(sd), len(sd), fptr(np.array(ext, np.float32)))
    ty0, ty1, tx0, tx1 = m.meta["tiles"]
    Q = quads.Q
    R0, C0 = ty0 * Q, tx0 * Q
    H, W = (ty1 - ty0 + 1) * Q, (tx1 - tx0 + 1) * Q
    out = np.zeros((H, W), np.uint8)
    hts = np.empty((H, W, 4), np.int16)
    t = time.time()
    Y = quads.ORIGIN - (C0 + np.arange(W) + 0.5) * quads.SP
    for r0 in range(0, H, 512):
        rr = np.arange(r0, min(r0 + 512, H))
        X = quads.ORIGIN - (R0 + rr + 0.5) * quads.SP
        xz = np.ascontiguousarray(np.stack(np.broadcast_arrays(Y[None, :], X[:, None]), -1).reshape(-1, 2), np.float32)
        o = np.zeros(len(xz), np.uint8)
        hh = np.empty((len(xz), 4), np.int16)
        d.nb_cover(m.h, fptr(xz), len(xz), quads.SP / 2, -2000.0, 4000.0, o.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)),
                   hh.ctypes.data_as(ctypes.POINTER(ctypes.c_short)))
        out[rr] = o.reshape(len(rr), W)
        hts[rr] = hh.reshape(len(rr), W, 4)
    cliffs = mark_steps(m, out, hts, R0, C0)
    del hts
    np.savez_compressed(os.path.join(CACHE, name + "_dt", "cover.npz"), cover=out, r0=R0, c0=C0)
    print("  %d seeds, %d polygons reached; quads: %s, %d of them blocked by step tests (%.0fs)" % (
        len(sd), n, np.bincount(out.ravel(), minlength=5).tolist(), cliffs, time.time() - t), flush=True)
    return out, R0, C0


if __name__ == "__main__":
    a = sys.argv[1] if len(sys.argv) > 1 else "stv"
    if a == "world":
        build_world()
    elif a == "cover":                          # the continents' cover again, from the meshes already built
        import quads
        for _, instance, cname in quads.CONTINENTS:
            print(cname, flush=True)
            cover("w%d" % instance, seeds(instance))
    else:
        build(a)
