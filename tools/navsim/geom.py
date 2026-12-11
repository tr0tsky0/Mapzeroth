"""Collision geometry for a window of ADT tiles: terrain heights (exact, per column) and WMO / M2 triangles.

World axes as in tools/roads: x north, y west, z up, yards.
"""
import os
import struct
import sys

import numpy as np

ROADS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "roads")
sys.path.insert(0, os.path.abspath(ROADS))
from adt import Wdt, chunks, TILE   # noqa: E402

ORIGIN = 32 * TILE
CH = TILE / 16          # chunk
SP = CH / 8             # quad


# ---------------------------------------------------------------- terrain
class Terrain:
    """Outer (9x9) and inner (8x8) heights per chunk, holes per quad, over tiles rows ty0..ty1, cols tx0..tx1."""

    def __init__(self, c, wdt_id, ty0, ty1, tx0, tx1):
        self.ty0, self.tx0 = ty0, tx0
        nq_r, nq_c = (ty1 - ty0 + 1) * 128, (tx1 - tx0 + 1) * 128
        self.outer = np.full((nq_r + 1, nq_c + 1), np.nan, np.float64)
        self.inner = np.full((nq_r, nq_c), np.nan, np.float64)
        self.hole = np.ones((nq_r, nq_c), bool)
        self.wdt = Wdt(c.read_fdid(wdt_id))
        self.checked = 0
        for ty in range(ty0, ty1 + 1):
            for tx in range(tx0, tx1 + 1):
                e = self.wdt.maid.get((tx, ty))
                if not e:
                    continue
                d = c.read_fdid(e[0])
                if d:
                    self._tile(d, (ty - ty0) * 128, (tx - tx0) * 128, ty, tx)

    def _tile(self, d, r0, c0, ty, tx):
        for cid, p, s in chunks(d):
            if cid != "MCNK":
                continue
            flags, ix, iy = struct.unpack_from("<III", d, p)
            holes_lo = struct.unpack_from("<H", d, p + 0x3C)[0]
            holes_hi = d[p + 0x14:p + 0x1C]
            px, py, pz = struct.unpack_from("<3f", d, p + 0x68)
            # self-check: the chunk's corner matches the tile/chunk index
            ex, ey = ORIGIN - ty * TILE - iy * CH, ORIGIN - tx * TILE - ix * CH
            if abs(px - ex) > 0.5 or abs(py - ey) > 0.5:
                raise ValueError("chunk corner %s vs %s" % ((px, py), (ex, ey)))
            self.checked += 1
            r, k = r0 + iy * 8, c0 + ix * 8
            for sid, q, sz in chunks(d, p + 128, p + s):
                if sid == "MCVT":
                    v = np.frombuffer(d[q:q + 580], "<f4").astype(np.float64) + pz
                    self.outer[r:r + 9, k:k + 9] = np.stack([v[i * 17:i * 17 + 9] for i in range(9)])
                    self.inner[r:r + 8, k:k + 8] = np.stack([v[i * 17 + 9:i * 17 + 17] for i in range(8)])
                    break
            h = np.zeros((8, 8), bool)
            if flags & 0x10000:
                for yy in range(8):
                    b = holes_hi[yy]
                    for xx in range(8):
                        h[yy, xx] = bool(b >> xx & 1)
            else:
                for yy in range(4):
                    for xx in range(4):
                        if holes_lo >> (yy * 4 + xx) & 1:
                            h[yy * 2:yy * 2 + 2, xx * 2:xx * 2 + 2] = True
            self.hole[r:r + 8, k:k + 8] = h

    @property
    def x_top(self):
        return ORIGIN - self.ty0 * TILE

    @property
    def y_left(self):
        return ORIGIN - self.tx0 * TILE

    def sample(self, X, Y):
        """Height and walk-slope (cos of the normal's tilt) of the terrain triangle under world points; nan in holes."""
        u = (self.x_top - X) / SP          # quad rows (southward)
        v = (self.y_left - Y) / SP         # quad cols (eastward)
        r = np.floor(u).astype(np.int64)
        k = np.floor(v).astype(np.int64)
        H, W = self.inner.shape
        ok = (r >= 0) & (r < H) & (k >= 0) & (k < W)
        r, k = np.clip(r, 0, H - 1), np.clip(k, 0, W - 1)
        fu, fv = u - r, v - k                       # 0..1 in the quad
        a = self.outer[r, k]; b = self.outer[r, k + 1]
        cc = self.outer[r + 1, k]; dd = self.outer[r + 1, k + 1]
        m = self.inner[r, k]
        # four triangles round the centre: top (fu small), bottom, left (fv small), right
        du, dv = fu - 0.5, fv - 0.5
        top = (np.abs(du) >= np.abs(dv)) & (du < 0)
        bot = (np.abs(du) >= np.abs(dv)) & (du >= 0)
        left = (np.abs(du) < np.abs(dv)) & (dv < 0)
        # each triangle: centre m at (0.5,0.5) and an edge's two corners; solve plane z = m + gu*du + gv*dv
        # top edge: a (0,0), b (0,1); bottom: cc (1,0), dd (1,1); left: a (0,0), cc (1,0); right: b (0,1), dd (1,1)
        p1 = np.where(top, a, np.where(bot, cc, np.where(left, a, b)))
        p2 = np.where(top, b, np.where(bot, dd, np.where(left, cc, dd)))
        # corners' (du,dv): top (-.5,-.5),(-.5,.5); bottom (.5,-.5),(.5,.5); left (-.5,-.5),(.5,-.5); right (-.5,.5),(.5,.5)
        horiz = top | bot
        su = np.where(top, -0.5, 0.5)               # for top/bottom: both corners share du = su
        sv = np.where(left, -0.5, 0.5)              # for left/right: both share dv = sv
        # top/bottom: p1 at dv=-.5, p2 at dv=+.5 -> gv = p2-p1, gu = ((p1+p2)/2 - m)/su
        gv_h = p2 - p1
        gu_h = ((p1 + p2) / 2 - m) / su
        # left/right: p1 at du=-.5, p2 at du=+.5 -> gu = p2-p1, gv = ((p1+p2)/2 - m)/sv
        gu_v = p2 - p1
        gv_v = ((p1 + p2) / 2 - m) / sv
        gu = np.where(horiz, gu_h, gu_v)
        gv = np.where(horiz, gv_h, gv_v)
        z = m + gu * du + gv * dv
        slope = np.hypot(gu, gv) / SP               # rise per yard
        cosn = 1 / np.sqrt(1 + slope ** 2)
        bad = ~ok | self.hole[r, k] | np.isnan(z)
        z = np.where(bad, np.nan, z)
        return z, cosn


# ---------------------------------------------------------------- placed models
def placements(c, terrain_obj, c_wdt, ty0, ty1, tx0, tx1):
    """Unique M2 / WMO placements on the window's tiles (and the ring of tiles round it, for things that overhang)."""
    seen = set()
    out = []
    w = c_wdt
    for ty in range(ty0 - 1, ty1 + 2):
        for tx in range(tx0 - 1, tx1 + 2):
            e = w.maid.get((tx, ty))
            if not e or len(e) < 2 or not e[1]:
                continue
            d = c.read_fdid(e[1])
            if not d:
                continue
            for cid, p, s in chunks(d):
                if cid == "MDDF":
                    for i in range(s // 36):
                        nid, uid, px, py, pz, rx, ry, rz, sc, fl = struct.unpack_from("<II6fHH", d, p + 36 * i)
                        if not fl & 0x40 or ("m2", uid) in seen:
                            continue
                        seen.add(("m2", uid))
                        out.append(dict(kind="m2", fid=nid, pos=(px, py, pz), rot=(rx, ry, rz), scale=sc / 1024))
                elif cid == "MODF":
                    for i in range(s // 64):
                        nid, uid, px, py, pz, rx, ry, rz = struct.unpack_from("<II6f", d, p + 64 * i)
                        ext = struct.unpack_from("<6f", d, p + 64 * i + 32)
                        fl, dset, nset, sc = struct.unpack_from("<HHHH", d, p + 64 * i + 56)
                        if not fl & 0x8 or ("wmo", uid) in seen:
                            continue
                        seen.add(("wmo", uid))
                        out.append(dict(kind="wmo", fid=nid, pos=(px, py, pz), rot=(rx, ry, rz), ext=ext,
                                        scale=(sc / 1024 if fl & 0x4 else 1.0)))
    return out


def to_world(local, pl):
    """Model space (x, y, z up) -> world (x north, y west, z), yaw-only placement plus scale.
    yaw + 180: the other three turns put WMOs a median 4.7-21 yd off their own MODF extents."""
    px, py, pz = pl["pos"]
    X, Y, Z = ORIGIN - pz, ORIGIN - px, py
    # Rz(yaw + 180) Rx(rot z) Ry(rot x): of the 48 orders and signs, the best fit both for tilted WMOs' own MODF
    # extents (median 5.3 yd vs 7.4 yaw-only) and for tilted rocks' up axis against the slope they sit on (2026-12-10).
    # Yaw-only left Deadwind Pass's tilted boulders lying flat across its road.
    a, b, g = np.radians(pl["rot"][1] + 180), np.radians(pl["rot"][2]), np.radians(pl["rot"][0])
    Rz = np.array([[np.cos(a), -np.sin(a), 0], [np.sin(a), np.cos(a), 0], [0, 0, 1]])
    Rx = np.array([[1, 0, 0], [0, np.cos(b), -np.sin(b)], [0, np.sin(b), np.cos(b)]])
    Ry = np.array([[np.cos(g), 0, np.sin(g)], [0, 1, 0], [-np.sin(g), 0, np.cos(g)]])
    l = (local * pl["scale"]) @ (Rz @ Rx @ Ry).T
    return l + np.array([X, Y, Z])


def m2_collision(d):
    base = 8 if d[:4] == b"MD21" else 0
    if d[base:base + 4] != b"MD20":
        return None
    ni, oi, nv, ov = struct.unpack_from("<IIII", d, base + 0xD8)
    if ni < 3 or nv < 3:
        return None
    idx = np.frombuffer(d, "<u2", ni - ni % 3, base + oi).reshape(-1, 3)
    v = np.frombuffer(d, "<f4", nv * 3, base + ov).reshape(-1, 3).astype(np.float64)
    if idx.max() >= nv:
        return None
    return v, idx


WMO_DETAIL, WMO_COLLISION, WMO_RENDER = 0x04, 0x08, 0x20


def wmo_collision(c, d):
    """All collidable triangles of a WMO root's groups, in model space: (verts, idx), and the group fdids used."""
    gfids = []
    ngroups = 0
    for cid, p, s in chunks(d):
        if cid == "MOHD":
            ngroups = struct.unpack_from("<I", d, p + 4)[0]
        elif cid == "GFID":
            gfids = list(struct.unpack_from("<%dI" % (s // 4), d, p))
    verts, tris, off = [], [], 0
    for g in gfids[:ngroups]:
        gd = c.read_fdid(g) if g else None
        if not gd:
            continue
        for cid, p, s in chunks(gd):
            if cid != "MOGP":
                continue
            mopy = movi = movt = None
            for sid, q, sz in chunks(gd, p + 68, p + s):
                if sid == "MOPY":
                    mopy = np.frombuffer(gd, np.uint8, sz, q).reshape(-1, 2).astype(np.int64)
                    mopy[:, 1][mopy[:, 1] == 0xFF] = -1
                elif sid == "MPY2":                  # newer groups: u16 flags, u16 material (0xFFFF: none)
                    mopy = np.frombuffer(gd, "<u2", sz // 2, q).reshape(-1, 2).astype(np.int64)
                    mopy[:, 1][mopy[:, 1] == 0xFFFF] = -1
                elif sid == "MOVX":                  # 32-bit indices
                    movi = np.frombuffer(gd, "<u4", sz // 4, q).reshape(-1, 3)
                elif sid == "MOVI":
                    movi = np.frombuffer(gd, "<u2", sz // 2, q).reshape(-1, 3)
                elif sid == "MOVT":
                    movt = np.frombuffer(gd, "<f4", sz // 4, q).reshape(-1, 3).astype(np.float64)
            if mopy is None or movi is None or movt is None:
                continue
            fl = mopy[:len(movi), 0]
            render = (fl & WMO_RENDER) != 0
            keep = ((fl & WMO_COLLISION) != 0) | (render & ((fl & WMO_DETAIL) == 0))
            keep |= mopy[:len(movi), 1] == -1           # no material: an invisible collision-only face
            verts.append(movt)
            tris.append(movi[keep].astype(np.int64) + off)
            off += len(movt)
    if not verts:
        return None
    return np.concatenate(verts), np.concatenate(tris)


def model_triangles(c, pls, bbox, log=print):
    """World triangles (N, 3, 3) of every placed model touching bbox (xmin, xmax, ymin, ymax)."""
    cache = {}
    out = []
    stats = dict(m2=0, wmo=0, tris=0, tilted=0)
    for pl in pls:
        key = (pl["kind"], pl["fid"])
        if key not in cache:
            d = c.read_fdid(pl["fid"])
            if d is None:
                cache[key] = None
            elif pl["kind"] == "m2":
                cache[key] = m2_collision(d)
            else:
                cache[key] = wmo_collision(c, d)
        geo = cache[key]
        if geo is None:
            continue
        v, idx = geo
        if len(idx) == 0:
            continue
        w = to_world(v, pl)
        if w[:, 0].max() < bbox[0] or w[:, 0].min() > bbox[1] or w[:, 1].max() < bbox[2] or w[:, 1].min() > bbox[3]:
            continue
        if abs(pl["rot"][0]) > 1 or abs(pl["rot"][2]) > 1:
            stats["tilted"] += 1
        stats[pl["kind"]] += 1
        if pl["kind"] == "wmo":
            # self-check against the placement's own world extents (ADT space: x->Y, y->Z, z->X)
            e = pl["ext"]
            lo = np.array([ORIGIN - e[5], ORIGIN - e[3], e[1]])
            hi = np.array([ORIGIN - e[2], ORIGIN - e[0], e[4]])
            got_lo, got_hi = w.min(0), w.max(0)
            err = max(np.abs(got_lo - lo).max(), np.abs(got_hi - hi).max())
            pl["ext_err"] = err
        out.append(w[idx])
        stats["tris"] += len(idx)
    log("  models: %(m2)d M2, %(wmo)d WMO, %(tris)d triangles, %(tilted)d tilted (pitch and roll applied)" % stats)
    return np.concatenate(out) if out else np.zeros((0, 3, 3))
