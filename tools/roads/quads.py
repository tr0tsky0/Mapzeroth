"""A continent's terrain at full resolution: one value per terrain quad (~4.17 yd, 128 per tile side).

    python tools/roads/quads.py [instance]     # build (or load) the cache and print a summary

For each quad: its slope (the steepest of the four triangles the terrain draws it as, from the 9x9 outer and 8x8
inner heights of its chunk, in degrees), its ground height (mean of its four corners and centre), whether it's a
hole in the terrain (a cave or tunnel mouth, a building's floor), its area id (the chunk's, from the MCNK header),
and its liquid (MH2O): the water surface height (nan: none) and the liquid type id.

Arrays are [row, col] with row 0 the continent's northern-most quad row (world X = 32 * TILE - (q0r + row) * SP) and
col 0 its western-most (world Y = 32 * TILE - (q0c + col) * SP), like gen_steep's cells at twice the resolution.
Cached in audit_cache/quads_<instance>.npz (gitignored).
"""
import os
import struct
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from adt import Wdt, chunks, TILE     # noqa: E402
from casc import Casc                 # noqa: E402

Q = 128
SP = TILE / Q
ORIGIN = 32 * TILE
CACHE = os.path.join(HERE, "audit_cache")
CONTINENTS = [(775971, 0, "Eastern Kingdoms"), (782779, 1, "Kalimdor"), (7198644, 2991, "Zephras Isle")]
VERSION = 2


def tri_slope(z0, z1, z2, p0, p1, p2):
    """Slope in degrees of the plane through three points (x, y offsets in yd) with heights z (arrays)."""
    (x0, y0), (x1, y1), (x2, y2) = p0, p1, p2
    ax, ay, bx, by = x1 - x0, y1 - y0, x2 - x0, y2 - y0
    az, bz = z1 - z0, z2 - z0
    nx = ay * bz - az * by
    ny = az * bx - ax * bz
    nz = ax * by - ay * bx
    return np.degrees(np.arctan2(np.hypot(nx, ny), np.abs(nz)))


def liquid(d, p, s):
    """MH2O: per chunk (iy, ix) -> list of (type, rows y0.., cols x0.., heights (h+1)x(w+1) or None, max, exists hxw)."""
    out = {}
    for ci in range(256):
        ofs_inst, layers, _ = struct.unpack_from("<III", d, p + 12 * ci)
        if not layers or not ofs_inst:
            continue
        iy, ix = divmod(ci, 16)
        for li in range(layers):
            q = p + ofs_inst + 24 * li
            ltype, lvf, hmin, hmax, xo, yo, w, h, ofs_ex, ofs_v = struct.unpack_from("<HHffBBBBII", d, q)
            if not w or not h:
                continue
            if ofs_ex:
                n = w * h
                bits = np.unpackbits(np.frombuffer(d, np.uint8, (n + 7) // 8, p + ofs_ex), bitorder="little")[:n]
                exists = bits.reshape(h, w).astype(bool)
            else:
                exists = np.ones((h, w), bool)
            heights = None
            if ofs_v and lvf != 2:
                v = np.frombuffer(d, "<f4", (w + 1) * (h + 1), p + ofs_v).astype(np.float64)
                if np.all(np.isfinite(v)) and v.min() >= hmin - 2 and v.max() <= hmax + 2:
                    heights = v.reshape(h + 1, w + 1)
            out.setdefault((iy, ix), []).append((ltype, yo, xo, h, w, heights, hmax, exists))
    return out


def tile(d):
    """Per-quad arrays for one root ADT."""
    slope = np.full((Q, Q), np.nan, np.float32)
    ground = np.full((Q, Q), np.nan, np.float32)
    hole = np.zeros((Q, Q), bool)
    area = np.zeros((Q, Q), np.int32)
    water = np.full((Q, Q), np.nan, np.float32)
    wtype = np.zeros((Q, Q), np.int16)
    mh2o = None
    c = SP / 2
    for cid, p, s in chunks(d):
        if cid == "MH2O":
            mh2o = (p, s)
        if cid != "MCNK":
            continue
        flags, ix, iy = struct.unpack_from("<III", d, p)
        a = struct.unpack_from("<I", d, p + 0x34)[0]
        z = struct.unpack_from("<f", d, p + 0x68 + 8)[0]
        r, k = iy * 8, ix * 8
        area[r:r + 8, k:k + 8] = a
        if flags & 0x10000:            # high-res holes: 8 bytes, a byte per quad row, a bit per quad
            hb = np.frombuffer(d, np.uint8, 8, p + 0x14)
            hole[r:r + 8, k:k + 8] = np.unpackbits(hb[:, None], axis=1, bitorder="little").astype(bool)
        else:
            lo = struct.unpack_from("<H", d, p + 0x3C)[0]
            if lo:
                for b in range(16):
                    if lo >> b & 1:
                        hy, hx = divmod(b, 4)
                        hole[r + 2 * hy:r + 2 * hy + 2, k + 2 * hx:k + 2 * hx + 2] = True
        for sid, q, sz in chunks(d, p + 128, p + s):
            if sid == "MCVT":
                v = np.frombuffer(d[q:q + 580], "<f4").astype(np.float64) + z
                o = np.stack([v[i * 17:i * 17 + 9] for i in range(9)])
                m = np.stack([v[i * 17 + 9:i * 17 + 17] for i in range(8)])
                tl, tr, bl, br = o[:-1, :-1], o[:-1, 1:], o[1:, :-1], o[1:, 1:]
                # four triangles round the centre: (x along the row = east-west, y down the rows); yd offsets
                s1 = tri_slope(tl, tr, m, (0, 0), (SP, 0), (c, c))
                s2 = tri_slope(tr, br, m, (SP, 0), (SP, SP), (c, c))
                s3 = tri_slope(br, bl, m, (SP, SP), (0, SP), (c, c))
                s4 = tri_slope(bl, tl, m, (0, SP), (0, 0), (c, c))
                slope[r:r + 8, k:k + 8] = np.maximum(np.maximum(s1, s2), np.maximum(s3, s4))
                ground[r:r + 8, k:k + 8] = (tl + tr + bl + br + 4 * m) / 8
                break
    if mh2o:
        for (iy, ix), layers in liquid(d, *mh2o).items():
            for ltype, yo, xo, h, w, heights, hmax, exists in layers:
                if heights is not None:
                    hq = (heights[:-1, :-1] + heights[:-1, 1:] + heights[1:, :-1] + heights[1:, 1:]) / 4
                else:
                    hq = np.full((h, w), hmax)
                r, k = iy * 8 + yo, ix * 8 + xo
                blk = water[r:r + h, k:k + w]
                take = exists & ~(blk >= hq)          # the higher surface where layers overlap
                blk[take] = hq[take]
                wtype[r:r + h, k:k + w][take] = ltype
    return slope, ground, hole, area, water, wtype


def build(c, wdt_id, log=print):
    w = Wdt(c.read_fdid(wdt_id))
    tiles = [k for k, e in w.maid.items() if e[0]]
    xs, ys = [k[0] for k in tiles], [k[1] for k in tiles]
    tx0, ty0 = min(xs), min(ys)
    H, W = (max(ys) - ty0 + 1) * Q, (max(xs) - tx0 + 1) * Q
    out = dict(slope=np.full((H, W), np.nan, np.float32), ground=np.full((H, W), np.nan, np.float32),
               hole=np.zeros((H, W), bool), area=np.zeros((H, W), np.int32),
               water=np.full((H, W), np.nan, np.float32), wtype=np.zeros((H, W), np.int16))
    t0 = time.time()
    for n, (x, y) in enumerate(tiles):
        d = c.read_fdid(w.maid[(x, y)][0])
        if not d:
            continue
        r, k = (y - ty0) * Q, (x - tx0) * Q
        for name, arr in zip(("slope", "ground", "hole", "area", "water", "wtype"), tile(d)):
            out[name][r:r + Q, k:k + Q] = arr
        if n % 100 == 99:
            log("  %d / %d tiles (%.0fs)" % (n + 1, len(tiles), time.time() - t0))
    out["q0r"], out["q0c"] = ty0 * Q, tx0 * Q
    return out


def load(instance, c=None, log=print):
    """The cached arrays for one continent (a dict; q0r and q0c are ints)."""
    os.makedirs(CACHE, exist_ok=True)
    path = os.path.join(CACHE, "quads_%d.npz" % instance)
    if os.path.exists(path):
        z = np.load(path)
        if int(z["version"]) == VERSION:
            out = {k: z[k] for k in z.files}
            out["q0r"], out["q0c"] = int(out["q0r"]), int(out["q0c"])
            return out
    wdt_id = next(w for w, i, _ in CONTINENTS if i == instance)
    log("quads: building instance %d" % instance)
    out = build(c or Casc(), wdt_id, log)
    np.savez_compressed(path, version=VERSION, **out)
    return out


def main():
    args = [int(a) for a in sys.argv[1:] if not a.startswith("--")]
    for _, inst, name in CONTINENTS:
        if args and inst not in args:
            continue
        t0 = time.time()
        q = load(inst)
        sl = q["slope"]
        wet = np.isfinite(q["water"])
        depth = q["water"] - q["ground"]
        print("%s: %s quads, %.1f%% land; over 50 deg %.2f%%, holes %d, liquid %.1f%% (deep >1.5 yd %.1f%%), types %s (%.0fs)"
              % (name, sl.shape, 100 * np.isfinite(sl).mean(), 100 * (sl > 50).mean(), q["hole"].sum(),
                 100 * wet.mean(), 100 * (wet & (depth > 1.5)).mean(),
                 dict(zip(*np.unique(q["wtype"][wet], return_counts=True))), time.time() - t0))


if __name__ == "__main__":
    main()
