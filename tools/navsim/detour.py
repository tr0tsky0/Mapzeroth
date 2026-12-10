"""Recast/Detour navmesh for a window (recast/navbridge.dll), and the queries compare.py needs.

    python tools/navsim/detour.py stv            # export the window's triangles and build cache/stv_dt/navmesh.bin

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
DEEP = 2.0
SLOPE = 50.0
# cs, ch, slope, height, climb, radius, tileSize, maxEdgeLen, maxError, minRegion, mergeRegion, detailDist, detailError
PARAMS = dict(cs=0.5, ch=0.25, slope=SLOPE, height=2.0, climb=1.0, radius=0.5, tileSize=256, maxEdgeLen=12.0,
              maxError=1.3, minRegion=8, mergeRegion=20, detailDist=3.0, detailError=0.25)


def lib():
    d = ctypes.CDLL(DLL)
    f, i, p, u = ctypes.POINTER(ctypes.c_float), ctypes.c_int, ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint)
    d.nb_build.argtypes = [f, ctypes.POINTER(ctypes.c_ubyte), i, f, ctypes.c_char_p, i]
    d.nb_build.restype = i
    d.nb_open.argtypes = [ctypes.c_char_p]
    d.nb_open.restype = p
    d.nb_close.argtypes = [p]
    d.nb_nearest.argtypes = [p, f, f, f, u]
    d.nb_nearest.restype = i
    d.nb_path.argtypes = [p, f, f, f, f, i, f]
    d.nb_path.restype = i
    d.nb_area.argtypes = [p, ctypes.c_uint]
    d.nb_area.restype = i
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


def water_triangles(T, instance, ty0, tx0):
    import quads
    q = quads.load(instance)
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


def build(name, threads=20):
    import build as fieldbuild
    from casc import Casc
    instance, wdt, ty0, ty1, tx0, tx1 = fieldbuild.WINDOWS[name]
    out = os.path.join(CACHE, name + "_dt")
    os.makedirs(out, exist_ok=True)
    t = time.time()
    c = Casc()
    T = geom.Terrain(c, wdt, ty0, ty1, tx0, tx1)
    pls = geom.placements(c, T, T.wdt, ty0, ty1, tx0, tx1)
    bbox = (geom.ORIGIN - (ty1 + 1) * geom.TILE, geom.ORIGIN - ty0 * geom.TILE,
            geom.ORIGIN - (tx1 + 1) * geom.TILE, geom.ORIGIN - tx0 * geom.TILE)
    wat = water_triangles(T, instance, ty0, tx0)
    ter, under = terrain_triangles(T, water_triangles.deep)
    mod = geom.model_triangles(c, pls, bbox)
    print("  %d terrain, %d model, %d water triangles (%.0fs)" % (len(ter), len(mod), len(wat), time.time() - t), flush=True)
    tris = np.concatenate([ter, mod, wat])
    areas = np.concatenate([np.where(walkable(ter) & ~under, AREA_GROUND, 0), np.where(walkable(mod), AREA_GROUND, 0),
                            np.full(len(wat), AREA_SWIM)]).astype(np.uint8)
    del ter, mod, wat
    rc = to_recast(tris)
    del tris
    p = np.array([PARAMS[k] for k in ("cs", "ch", "slope", "height", "climb", "radius", "tileSize", "maxEdgeLen",
                                      "maxError", "minRegion", "mergeRegion", "detailDist", "detailError")], np.float32)
    path = os.path.join(out, "navmesh.bin")
    n = lib().nb_build(fptr(rc), areas.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)), len(areas), fptr(p),
                       path.encode(), threads)
    print("  %d tiles -> %s (%.1f MB, %.0fs)" % (n, path, os.path.getsize(path) / 2 ** 20, time.time() - t))
    json.dump(dict(instance=instance, tiles=[ty0, ty1, tx0, tx1], params=PARAMS, slope=SLOPE, climb=PARAMS["climb"],
                   cs=PARAMS["cs"]), open(os.path.join(out, "meta.json"), "w"))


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
        ref = ctypes.c_uint(0)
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


if __name__ == "__main__":
    build(sys.argv[1] if len(sys.argv) > 1 else "stv")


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

    def on_main(self, p):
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


def cover(name, home):
    """cache/<name>_dt/cover.npz: for each terrain quad (4.17 yd) of the window, what the mesh has over it, as
    nb_cover gives it (0 nothing, 1 ground reached from `home`, 2 swim only, 3 only pieces not reached), with the
    quads' absolute (row, col) of [0, 0]."""
    import quads
    m = Mesh(name)
    d = m.lib
    f = ctypes.POINTER(ctypes.c_float)
    d.nb_flood.argtypes = [ctypes.c_void_p, f, f]
    d.nb_flood.restype = ctypes.c_int
    d.nb_cover.argtypes = [ctypes.c_void_p, f, ctypes.c_int, ctypes.c_float, ctypes.c_float, ctypes.c_float,
                           ctypes.POINTER(ctypes.c_ubyte)]
    p = np.array([home[1], home[2], home[0]], np.float32)
    n = d.nb_flood(m.h, fptr(p), fptr(np.array([2, 4, 2], np.float32)))
    ty0, ty1, tx0, tx1 = m.meta["tiles"]
    Q = quads.Q
    R0, C0 = ty0 * Q, tx0 * Q
    H, W = (ty1 - ty0 + 1) * Q, (tx1 - tx0 + 1) * Q
    rr, cc = np.mgrid[0:H, 0:W]
    X = quads.ORIGIN - (R0 + rr + 0.5) * quads.SP
    Y = quads.ORIGIN - (C0 + cc + 0.5) * quads.SP
    xz = np.ascontiguousarray(np.stack([Y.ravel(), X.ravel()], 1), np.float32)
    out = np.zeros(H * W, np.uint8)
    t = time.time()
    d.nb_cover(m.h, fptr(xz), H * W, quads.SP / 2, -1000.0, 2000.0, out.ctypes.data_as(ctypes.POINTER(ctypes.c_ubyte)))
    out = out.reshape(H, W)
    np.savez_compressed(os.path.join(CACHE, name + "_dt", "cover.npz"), cover=out, r0=R0, c0=C0)
    print("  %d polygons reached; quads: %s (%.0fs)" % (n, np.bincount(out.ravel(), minlength=4).tolist(), time.time() - t))
    return out, R0, C0
