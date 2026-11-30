"""Doodads that block walking: rocks, fences, palisades and the like, from the models placed in the game's map files.

    python tools/roads/doodads.py [instance]      # how many models and cells it finds (gen_steep.py imports it)

The terrain's heights don't see models, so a rock outcrop or a fence on flat ground read as open. This reads every
placed M2 doodad (obj0 ADT MDDF, via bridges.placements), takes its collision mesh (MD20: indices at +0xD8,
vertices at +0xE0), samples its triangles about every SAMPLE yards, and places the samples in the world with the
placement's yaw and scale (pitch and roll are left out). A quad of terrain (~4.17 yd) is blocked where the model's
collision both reaches the ground there (its lowest sample within FOOT yd of the terrain) and stands TALL yd or more
above it: an arch or an overhang only reaches down at its feet. gen_steep.py adds the blocked quads to the steep
ones before its filling, speck removal and road clearing.

Left out: models with no collision, models never TALL yd high or with a foot narrower than WIDE yd, and walked-on models by
name (SKIP: bridges, docks; most of Forever's own models have no name, so this catches few).
"""
import os
import struct
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from adt import TILE                  # noqa: E402
import bridges                        # noqa: E402

ORIGIN = 32 * TILE
SP = TILE / 128         # terrain quad, ~4.17 yd
SAMPLE = 1.5            # yd between samples on a collision triangle (at scale 1)
TALL = 2.5              # yd above the terrain that a player can't step or jump over
FOOT = 1.5              # yd: the collision reaches the ground when its lowest sample is within this of the terrain
WIDE = 4.0              # yd: a model counts only if its collision's foot (within TALL of its lowest point) is this
                        # wide on its narrower side: tree trunks (whatever their crowns), small rocks, crates and
                        # barrels are walked round within a cell; fence pieces go too
SKIP = ("bridge", "dock", "pier", "stair", "ramp", "plank")


def collision(d):
    """(name, samples Nx3 in model space) from an M2 file, or None when it has no collision mesh."""
    base = 8 if d[:4] == b"MD21" else 0
    if d[base:base + 4] != b"MD20":
        return None
    ln, ofs = struct.unpack_from("<II", d, base + 8)
    name = d[base + ofs:base + ofs + ln].rstrip(b"\0").decode("latin1")
    ni, oi, nv, ov = struct.unpack_from("<IIII", d, base + 0xD8)
    if ni < 3 or nv < 3:
        return None
    idx = np.frombuffer(d, "<u2", ni - ni % 3, base + oi).reshape(-1, 3)
    v = np.frombuffer(d, "<f4", nv * 3, base + ov).reshape(-1, 3).astype(np.float64)
    if idx.max() >= nv:
        return None
    pts = [v]
    for a, b, c in v[idx]:
        n = int(max(np.linalg.norm(b - a), np.linalg.norm(c - a), np.linalg.norm(c - b)) / SAMPLE)
        if n < 1:
            continue
        i, j = np.meshgrid(np.arange(n + 1), np.arange(n + 1))
        keep = i + j <= n
        u, w = i[keep] / n, j[keep] / n
        pts.append(a + np.outer(u, b - a) + np.outer(w, c - a))
    return name, np.concatenate(pts)


def blocked(c, wdt_id, ground, q0r, q0c):
    """Bool array like `ground` (terrain height per quad, nan where none; quad row q0r, column q0c at [0, 0]):
    the quads a doodad blocks. Also returns (models used, placements used)."""
    H, W = ground.shape
    lo = np.full((H, W), np.inf)
    hi = np.full((H, W), -np.inf)
    info, used = {}, 0
    for kind, fid, x, y, z, ry, sc in bridges.placements(c, wdt_id):
        if kind != "m2":
            continue
        if fid not in info:
            d = c.read_fdid(fid)
            m = d and collision(d)
            if m and not any(s in m[0].lower() for s in SKIP) and np.ptp(m[1][:, 2]) * 2 >= TALL:
                info[fid] = m[1]
            else:
                info[fid] = None
        pts = info[fid]
        if pts is None or np.ptp(pts[:, 2]) * sc < TALL:
            continue
        base = pts[pts[:, 2] - pts[:, 2].min() <= TALL / sc]
        if np.ptp(base[:, :2], axis=0).min() * sc < WIDE:
            continue
        used += 1
        a = np.radians(ry)
        ca, sa = np.cos(a), np.sin(a)
        u, v = pts[:, 0] * sc, pts[:, 1] * sc
        wx, wy, wz = x + u * ca - v * sa, y + u * sa + v * ca, z + pts[:, 2] * sc
        r = np.floor((ORIGIN - wx) / SP).astype(np.int64) - q0r
        k = np.floor((ORIGIN - wy) / SP).astype(np.int64) - q0c
        ok = (r >= 0) & (r < H) & (k >= 0) & (k < W)
        if not ok.any():
            continue
        r, k, wz = r[ok], k[ok], wz[ok]
        rel = wz - ground[r, k]
        np.minimum.at(lo, (r, k), rel)
        np.maximum.at(hi, (r, k), rel)
    with np.errstate(invalid="ignore"):
        out = (lo <= FOOT) & (hi >= TALL)
    return out, sum(1 for v in info.values() if v is not None), used


def main():
    from casc import Casc
    import gen_steep
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    c = Casc()
    for wdt_id, instance, name in gen_steep.CONTINENTS:
        if args and int(args[0]) != instance:
            continue
        ground, q0r, q0c = gen_steep.ground_heights(c, wdt_id)
        b, models, n = blocked(c, wdt_id, ground, q0r, q0c)
        print("%s: %d blocking models, %d placements, %d quads blocked" % (name, models, n, b.sum()))


if __name__ == "__main__":
    main()
