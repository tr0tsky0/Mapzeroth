"""Rough ground: climbing steep hillsides, priced up for the "Offroading" setting (trial, 2026-12-21).

What counts is going up it: a steep way down is just walked or jumped, a steep way up takes finding (Shaun). A polygon
is rough when the terrain round its middle climbs over ROUGH_DEG across 12.5 yd (the plane through 3 x 3 quads of
quads.py's heights, so bumps in level ground don't count), and it keeps the way uphill. A yard walked over it counts by
the cosine between the walk and that way: whole straight up, half at 60 degrees to it, nothing along the slope or
down. Zigzagging up costs what going straight up does, plus its longer walk. Ground on a model (a bridge, a building,
a tunnel: over MODEL_DZ yd from the terrain) goes by its own polygon's plane. Roads and water are never rough.

Each level adds (ROUGH_PRICE - 1) times the off-road price to every uphill yard, on top of the bands (routegraph.py):
the most a walk goes out of its way for it is about that much. Drops cost nothing extra: how far down a walk may drop is
their own setting's choice. Level 0 is the ground as it was, and its data is untouched: the regions, gates and
in-region walks are the same at every level (they are the shortest walks whatever the prices), so a level needs only
its own edge prices, overlays and hub tables (roughpack.py).
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "roads"))

import detour                # noqa: E402
import navgraph as N         # noqa: E402
import quads                 # noqa: E402

ROUGH_DEG = float(os.environ.get("NAVSIM_ROUGH_DEG", 25.0))
MODEL_DZ = 3.0
ROUGH_PRICE = (1.0, 2.5, 6.0)          # a straight uphill yard's price at each level: any, some, little
UP = 15                                # the class yards' place for uphill yards (navbridge's nb_set_up)
HEADINGS = 255                         # ways uphill told apart: code 1..HEADINGS, 0 not rough


def gradient(g, instance):
    """(P, 2): each polygon's climb per yard towards world +x and +y."""
    q = detour.quads_of(instance)
    z = np.where(q["hole"], np.nan, q["ground"]).astype(np.float64)
    pad = np.pad(z, 1, constant_values=np.nan)
    # the least-squares plane over 3 x 3 quads: the outer rows' (columns') difference over 6 steps. Rows run south
    # (falling x), columns east (falling y).
    side = lambda a, b: pad[1 + a:pad.shape[0] - 1 + a, 1 + b:pad.shape[1] - 1 + b]    # noqa: E731
    dx = sum(side(-1, k) - side(1, k) for k in (-1, 0, 1)) / (6 * quads.SP)
    dy = sum(side(k, -1) - side(k, 1) for k in (-1, 0, 1)) / (6 * quads.SP)
    r = ((quads.ORIGIN - g.centre[:, 0]) // quads.SP).astype(int) - q["q0r"]
    k = ((quads.ORIGIN - g.centre[:, 1]) // quads.SP).astype(int) - q["q0c"]
    inside = (r >= 0) & (r < z.shape[0]) & (k >= 0) & (k < z.shape[1])
    r, k = np.clip(r, 0, z.shape[0] - 1), np.clip(k, 0, z.shape[1] - 1)
    n = np.zeros((g.P, 3))
    v, vs = g.verts, g.vstart[:-1]
    for m in range(1, int(g.nverts.max()) - 1):
        h = g.nverts > m + 1
        i = vs[h]
        n[h] += np.cross(v[i + m] - v[i], v[i + m + 1] - v[i])
    nz = np.where(np.abs(n[:, 2]) < 1e-6, 1e-6, n[:, 2])
    own = -n[:, :2] / nz[:, None]
    land = np.stack([dx[r, k], dy[r, k]], 1)
    with np.errstate(invalid="ignore"):
        onland = inside & np.isfinite(land).all(1) & (np.abs(g.centre[:, 2] - z[r, k]) <= MODEL_DZ)
    return np.where(onland[:, None], land, own)


def codes(base, instance, deg=ROUGH_DEG):
    """Per polygon: 0 not rough, else 1 + the way uphill in 255ths of a turn (0 world +x, a quarter turn +y)."""
    s = gradient(base.g, instance)
    rough = (np.hypot(s[:, 0], s[:, 1]) > np.tan(np.radians(deg))) & ~base.road & ~base.swim
    turn = np.round(np.arctan2(s[:, 1], s[:, 0]) / (2 * np.pi) * HEADINGS).astype(int) % HEADINGS
    return np.where(rough, 1 + turn, 0).astype(np.uint8)


def ways(code):
    """codes as unit vectors (world x, y), 0 0 where not rough: what nb_set_up takes."""
    a = (code.astype(np.float64) - 1) * 2 * np.pi / HEADINGS
    return np.where((code > 0)[:, None], np.stack([np.cos(a), np.sin(a)], 1), 0.0)


def edge_yards(rg, base, up):
    """(E,): each edge's uphill yards, in its own direction. The region walks measured again with the ways uphill set."""
    g = base.g
    cls = base.cls()
    assert not (cls == UP).any()
    mesh = N.Mesh(rg.instance, exclude=np.nonzero(~base.keep)[0])
    start, to, w, _ = base.fine_csr(False)
    cnt = np.diff(rg.rstart)
    goff = np.concatenate([[0], np.cumsum(cnt ** 2)[:-1]]).astype(np.int64)
    n = int((cnt ** 2).sum())
    mesh.set_class(cls)
    mesh.set_up(up)
    clen, ccls, bend = np.zeros(n, np.float32), np.zeros((n, 16), np.float32), np.zeros(n, np.int32)
    mesh.lib.nb_region_cliques(mesh.h, g.P, N.LL(start), N.I(to), N.F(w), N.I(rg.region), rg.R,
                               N.I(N.i32(rg.rstart)), N.I(N.i32(rg.rpolys)), N.F(N.rc(rg.vpt[rg.rverts])),
                               N.LL(goff), N.F(clen), N.F(ccls), N.I(bend), N.THREADS)
    mesh.close()
    # the entries in routegraph's order: regions in turn, each one's pairs row by row, then sorted by source vertex
    e = np.nonzero(rg.ekind == 0)[0]
    row = np.repeat(np.arange(len(cnt)), cnt)                         # each region list entry's region
    pos = np.arange(len(rg.rverts)) - rg.rstart[row]                  # and its place in it
    key = row.astype(np.int64) * rg.V + rg.rverts
    o = np.argsort(key)
    place = lambda v: pos[o[np.searchsorted(key[o], rg.ereg[e].astype(np.int64) * rg.V + v)]]    # noqa: E731
    at = goff[rg.ereg[e]] + place(rg.src[e]) * cnt[rg.ereg[e]] + place(rg.dst[e])
    if not np.allclose(ccls[at][:, :UP], rg.ecls[e][:, :UP], atol=0.05, rtol=1e-3):
        raise SystemExit("the region walks differ from route.pkl's: rebuild it (routegraph.py build)")
    out = np.zeros(rg.E, np.float32)
    out[e] = ccls[at, UP]
    return out
