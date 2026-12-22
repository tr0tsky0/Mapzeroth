"""Rough ground: steep hillsides, and drops, priced up for the "Offroading" setting (trial, 2026-12-21).

A polygon is rough when the terrain round its middle (the mean over 3 x 3 quads, 12.5 yd, of quads.py's slope: how far
the surface's normal leans from straight up, so a hillside counts whichever way the path crosses it) is over
ROUGH_DEG. Ground on a model (a bridge, a building, a tunnel: over MODEL_DZ yd from the terrain) goes by its own
polygon's slope. Roads and water are never rough.

Each level multiplies a rough yard's price by ROUGH_PRICE and adds DROP_YD to every drop, on top of the bands
(routegraph.py): the most a walk goes out of its way for it is about that much. Level 0 is the ground as it was, and
its data is untouched: the regions, gates and in-region walks are the same at every level (they are the shortest walks
whatever the prices), so a level needs only its own edge prices, overlays and hub tables (roughpack.py).
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "roads"))

import detour                # noqa: E402
import graph                 # noqa: E402
import navgraph as N         # noqa: E402
import quads                 # noqa: E402

ROUGH_DEG = float(os.environ.get("NAVSIM_ROUGH_DEG", 25.0))
MODEL_DZ = 3.0
ROUGH_PRICE = (1.0, 1.4, 2.5)          # a rough yard's price at each level: any, some, little
DROP_YD = (0.0, 20.0, 80.0)            # yards added to a drop at each level
NOT_ROUGH = 15                         # a class no polygon has (swum, road and hostile to both): see edge_yards


def _box(a, r):
    A = np.pad(a.astype(np.float64), ((1, 0), (1, 0))).cumsum(0).cumsum(1)
    H, W = a.shape
    i, j = np.arange(H), np.arange(W)
    i0, i1 = np.clip(i - r, 0, H), np.clip(i + r + 1, 0, H)
    j0, j1 = np.clip(j - r, 0, W), np.clip(j + r + 1, 0, W)
    return A[i1][:, j1] - A[i0][:, j1] - A[i1][:, j0] + A[i0][:, j0]


def steepness(g, instance):
    """Degrees per polygon."""
    q = detour.quads_of(instance)
    S = q["slope"]
    ok = np.isfinite(S)
    mean = _box(np.where(ok, S, 0), 1) / np.maximum(_box(ok, 1), 1)
    r = ((quads.ORIGIN - g.centre[:, 0]) // quads.SP).astype(int) - q["q0r"]
    k = ((quads.ORIGIN - g.centre[:, 1]) // quads.SP).astype(int) - q["q0c"]
    inside = (r >= 0) & (r < S.shape[0]) & (k >= 0) & (k < S.shape[1])
    r, k = np.clip(r, 0, S.shape[0] - 1), np.clip(k, 0, S.shape[1] - 1)
    n = np.zeros((g.P, 3))
    v, vs = g.verts, g.vstart[:-1]
    for m in range(1, int(g.nverts.max()) - 1):
        h = g.nverts > m + 1
        i = vs[h]
        n[h] += np.cross(v[i + m] - v[i], v[i + m + 1] - v[i])
    own = np.degrees(np.arctan2(np.hypot(n[:, 0], n[:, 1]), np.abs(n[:, 2])))
    onland = inside & ~q["hole"][r, k] & (np.abs(g.centre[:, 2] - q["ground"][r, k]) <= MODEL_DZ)
    return np.where(onland, mean[r, k], own)


def mask(base, instance, deg=ROUGH_DEG):
    return (steepness(base.g, instance) > deg) & ~base.road & ~base.swim


def split_class(cls, rough):
    """The classes for the pass that measures rough yards alone (navbridge holds 16 classes, all in use but one)."""
    assert not (cls == NOT_ROUGH).any()
    return np.where(rough, cls, NOT_ROUGH).astype(np.uint8)


def edge_yards(rg, base, rough):
    """(E, 16): each edge's yards over rough ground, per class. The region walks measured again with every polygon that
    isn't rough in the spare class."""
    g = base.g
    mesh = N.Mesh(rg.instance, exclude=np.nonzero(~base.keep)[0])
    start, to, w, _ = base.fine_csr(False)
    cnt = np.diff(rg.rstart)
    goff = np.concatenate([[0], np.cumsum(cnt ** 2)[:-1]]).astype(np.int64)
    n = int((cnt ** 2).sum())

    def run(cls):
        mesh.set_class(cls)
        clen, ccls, bend = np.zeros(n, np.float32), np.zeros((n, 16), np.float32), np.zeros(n, np.int32)
        mesh.lib.nb_region_cliques(mesh.h, g.P, N.LL(start), N.I(to), N.F(w), N.I(rg.region), rg.R,
                                   N.I(N.i32(rg.rstart)), N.I(N.i32(rg.rpolys)), N.F(N.rc(rg.vpt[rg.rverts])),
                                   N.LL(goff), N.F(clen), N.F(ccls), N.I(bend), N.THREADS)
        return clen, ccls
    clen, ccls = run(split_class(base.cls(), rough))
    mesh.close()
    # the entries in routegraph's order: regions in turn, each one's pairs row by row, then sorted by source vertex
    e = np.nonzero(rg.ekind == 0)[0]
    row = np.repeat(np.arange(len(cnt)), cnt)                         # each region list entry's region
    pos = np.arange(len(rg.rverts)) - rg.rstart[row]                  # and its place in it
    key = row.astype(np.int64) * rg.V + rg.rverts
    o = np.argsort(key)
    place = lambda v: pos[o[np.searchsorted(key[o], rg.ereg[e].astype(np.int64) * rg.V + v)]]    # noqa: E731
    at = goff[rg.ereg[e]] + place(rg.src[e]) * cnt[rg.ereg[e]] + place(rg.dst[e])
    whole = ccls[at].sum(1)
    if not np.allclose(whole, rg.ecls[e].sum(1), atol=0.05, rtol=1e-3):
        raise SystemExit("the region walks differ from route.pkl's: rebuild it (routegraph.py build)")
    out = np.zeros((rg.E, 16), np.float32)
    out[e] = np.where(np.arange(16) == NOT_ROUGH, 0, ccls[at])
    return np.minimum(out, rg.ecls)
