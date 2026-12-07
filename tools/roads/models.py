"""Ground that placed models (M2 doodads and WMO buildings) block, per terrain quad (~4.17 yd), for one continent.

    python tools/roads/models.py [instance]     # build (or load) the cache and print a summary

Every model placed in the continent's obj0 ADTs (MDDF / MODF, each unique id once) with its collision: an M2's
collision mesh (MD20 +0xD8), a WMO's collidable group triangles (MOPY / MPY2 flags, invisible collision-only faces
kept, MOVI / MOVX). Triangles are sampled about every SAMPLE yd in model space, then placed in the world with the
placement's yaw + 180 degrees and scale (pitch and roll left out; the +180 checked against every WMO's own MODF
extents in the navmesh prototype, 2026-12-02). A quad is blocked where a model's collision both reaches the ground
there (its lowest sample within FOOT yd of the terrain, or under it) and stands TALL yd or more above it: a wall, a
building, a big rock. An arch, a bridge deck or an overhang only reaches down at its feet, so the ground under it stays
open. Cached in audit_cache/models_<instance>.npz with the lowest and highest sample per quad (gitignored).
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
import quads                          # noqa: E402

ORIGIN = 32 * TILE
SP = quads.SP
SAMPLE = 1.5            # yd between samples on a collision triangle (in model space)
FOOT = 1.5              # yd: reaches the ground
TALL = 2.5              # yd: too tall to step or jump over
VERSION = 1
WMO_DETAIL, WMO_COLLISION, WMO_RENDER = 0x04, 0x08, 0x20


def m2_collision(d):
    base = 8 if d[:4] == b"MD21" else 0
    if d[base:base + 4] != b"MD20":
        return None
    ni, oi, nv, ov = struct.unpack_from("<IIII", d, base + 0xD8)
    if ni < 3 or nv < 3:
        return None
    idx = np.frombuffer(d, "<u2", ni - ni % 3, base + oi).reshape(-1, 3).astype(np.int64)
    v = np.frombuffer(d, "<f4", nv * 3, base + ov).reshape(-1, 3).astype(np.float64)
    if idx.max() >= nv:
        return None
    return v, idx


def wmo_collision(c, d):
    gfids, ngroups = [], 0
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
                elif sid == "MPY2":
                    mopy = np.frombuffer(gd, "<u2", sz // 2, q).reshape(-1, 2).astype(np.int64)
                    mopy[:, 1][mopy[:, 1] == 0xFFFF] = -1
                elif sid == "MOVX":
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
            keep |= mopy[:len(movi), 1] == -1
            verts.append(movt)
            tris.append(movi[keep].astype(np.int64) + off)
            off += len(movt)
    if not verts:
        return None
    return np.concatenate(verts), np.concatenate(tris)


def sample(v, idx):
    """Points about every SAMPLE yd over the triangles (model space)."""
    t = v[idx]
    a, b, c = t[:, 0], t[:, 1], t[:, 2]
    L = np.maximum(np.maximum(np.linalg.norm(b - a, axis=1), np.linalg.norm(c - a, axis=1)),
                   np.linalg.norm(c - b, axis=1))
    n_of = np.minimum((L / SAMPLE).astype(np.int64), 300)
    pts = [v]
    for n in np.unique(n_of):
        if n < 1:
            continue
        sel = n_of == n
        i, j = np.meshgrid(np.arange(n + 1), np.arange(n + 1))
        k = i + j <= n
        u, w = i[k] / n, j[k] / n
        A, B, C = a[sel], b[sel], c[sel]
        pts.append((A[:, None, :] + u[None, :, None] * (B - A)[:, None, :]
                    + w[None, :, None] * (C - A)[:, None, :]).reshape(-1, 3))
    return np.concatenate(pts).astype(np.float32)


def placements(c, wdt_id):
    """Every placed model once: (kind, fdid, (px, py, pz) ADT space, yaw, scale)."""
    w = Wdt(c.read_fdid(wdt_id))
    seen = set()
    for (_, _), e in sorted(w.maid.items()):
        if len(e) < 2 or not e[1]:
            continue
        d = c.read_fdid(e[1])
        if not d:
            continue
        for cid, p, s in chunks(d):
            if cid == "MDDF":
                for k in range(s // 36):
                    nid, uid, px, py, pz, rx, ry, rz, sc, fl = struct.unpack_from("<II6fHH", d, p + 36 * k)
                    if fl & 0x40 and ("m2", uid) not in seen:
                        seen.add(("m2", uid))
                        yield "m2", nid, (px, py, pz), ry, sc / 1024
            elif cid == "MODF":
                for k in range(s // 64):
                    nid, uid, px, py, pz, rx, ry, rz = struct.unpack_from("<II6f", d, p + 64 * k)
                    fl, _, _, sc = struct.unpack_from("<HHHH", d, p + 64 * k + 56)
                    if fl & 0x8 and ("wmo", uid) not in seen:
                        seen.add(("wmo", uid))
                        yield "wmo", nid, (px, py, pz), ry, (sc / 1024 if fl & 0x4 else 1.0)


def build(c, wdt_id, q, log=print):
    ground = q["ground"]
    H, W = ground.shape
    lo = np.full((H, W), np.inf, np.float32)
    hi = np.full((H, W), -np.inf, np.float32)
    cache, buf, nbuf, used = {}, [], 0, 0
    t0 = time.time()

    def flush():
        nonlocal buf, nbuf
        if not buf:
            return
        r = np.concatenate([b[0] for b in buf])
        k = np.concatenate([b[1] for b in buf])
        rel = np.concatenate([b[2] for b in buf])
        np.minimum.at(lo, (r, k), rel)
        np.maximum.at(hi, (r, k), rel)
        buf, nbuf = [], 0

    for n, (kind, fid, (px, py, pz), ry, sc) in enumerate(placements(c, wdt_id)):
        key = (kind, fid)
        if key not in cache:
            d = c.read_fdid(fid)
            geo = d and (m2_collision(d) if kind == "m2" else wmo_collision(c, d))
            cache[key] = sample(*geo) if geo and len(geo[1]) else None
        pts = cache[key]
        if pts is None:
            continue
        used += 1
        a = np.radians(ry + 180)
        ca, sa = np.cos(a), np.sin(a)
        X, Y, Z = ORIGIN - pz, ORIGIN - px, py
        lx, ly = pts[:, 0] * sc, pts[:, 1] * sc
        wx, wy, wz = X + lx * ca - ly * sa, Y + lx * sa + ly * ca, Z + pts[:, 2] * sc
        r = np.floor((ORIGIN - wx) / SP).astype(np.int64) - q["q0r"]
        k = np.floor((ORIGIN - wy) / SP).astype(np.int64) - q["q0c"]
        ok = (r >= 0) & (r < H) & (k >= 0) & (k < W)
        if not ok.any():
            continue
        r, k = r[ok], k[ok]
        rel = (wz[ok] - ground[r, k]).astype(np.float32)
        good = np.isfinite(rel)
        buf.append((r[good], k[good], rel[good]))
        nbuf += good.sum()
        if nbuf > 20_000_000:
            flush()
        if n % 20000 == 19999:
            log("  models: %d placements (%.0fs)" % (n + 1, time.time() - t0))
    flush()
    log("  models: %d placements used, %d models (%.0fs)" % (used, sum(v is not None for v in cache.values()),
                                                            time.time() - t0))
    return lo, hi


def load(instance, c=None, log=print):
    """(lo, hi) per quad: the lowest and highest model sample over the terrain (inf / -inf: none)."""
    path = os.path.join(quads.CACHE, "models_%d.npz" % instance)
    if os.path.exists(path):
        z = np.load(path)
        if int(z["version"]) == VERSION:
            return z["lo"], z["hi"]
    c = c or Casc()
    q = quads.load(instance, c, log)
    wdt_id = next(w for w, i, _ in quads.CONTINENTS if i == instance)
    log("models: building instance %d" % instance)
    lo, hi = build(c, wdt_id, q, log)
    np.savez_compressed(path, version=VERSION, lo=lo, hi=hi)
    return lo, hi


def blocked(lo, hi):
    with np.errstate(invalid="ignore"):
        return (lo <= FOOT) & (hi >= TALL)


def main():
    args = [int(a) for a in sys.argv[1:] if not a.startswith("--")]
    for _, inst, name in quads.CONTINENTS:
        if args and inst not in args:
            continue
        lo, hi = load(inst)
        print("%s: %d quads blocked by models" % (name, blocked(lo, hi).sum()))


if __name__ == "__main__":
    main()
