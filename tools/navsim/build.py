"""Build a window's walk field (nav.Field) from Forever's game files into memory-mappable arrays.

    python tools/navsim/build.py stv            # a named window (WINDOWS below), ~5 min, ~10 GB of memory at peak
    python tools/navsim/build.py stv 45         # the same at 45 degrees (climb to match) -> cache/stv45

Writes cache/<name>/{top,walk,link,lab,swim}.npy and meta.json (gitignored). lab numbers the connected pieces of
walkable tops; meta's "main" is the biggest.
"""
import json
import math
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "roads"))

import geom                  # noqa: E402
import nav                   # noqa: E402
import quads                 # noqa: E402
from casc import Casc        # noqa: E402

CACHE = os.path.join(HERE, "cache")

# name: (instance, WDT FileDataID, tile rows ty0..ty1, tile cols tx0..tx1)
WINDOWS = {
    "stv": (0, 775971, 52, 59, 29, 35),     # Stranglethorn Vale, and Duskwood's southern edge
}


def water_lookup(instance):
    q = quads.load(instance)
    surf, r0, c0 = q["water"], q["q0r"], q["q0c"]

    def at(X, Y):
        r = np.floor((quads.ORIGIN - X) / quads.SP).astype(np.int64) - r0
        c = np.floor((quads.ORIGIN - Y) / quads.SP).astype(np.int64) - c0
        ok = (r >= 0) & (r < surf.shape[0]) & (c >= 0) & (c < surf.shape[1])
        out = np.full(len(X), np.nan, np.float32)
        out[ok] = surf[r[ok], c[ok]]
        return out
    return at


def label(F):
    H, W, K = F.H, F.W, nav.K
    lab = np.zeros((H * W, K), np.int32)
    steps = [dr * W + dc for dr, dc in nav.DIRS]
    link, cur, sizes = F.link, 0, {}
    for c0, k0 in zip(*[a.tolist() for a in np.nonzero(F.walk)]):
        if lab[c0, k0]:
            continue
        cur += 1
        q = [(c0, k0)]
        lab[c0, k0] = cur
        n = 0
        while q:
            cc, k = q.pop()
            n += 1
            for d in range(8):
                kb = int(link[d, cc, k])
                if kb >= 0 and not lab[cc + steps[d], kb]:
                    lab[cc + steps[d], kb] = cur
                    q.append((cc + steps[d], kb))
        sizes[cur] = n
    return lab, sizes


def main(name, slope=None):
    """slope: degrees, instead of nav.SLOPE; the cache is then <name><slope> (stv45)."""
    instance, wdt, ty0, ty1, tx0, tx1 = WINDOWS[name]
    out = os.path.join(CACHE, name + ("%d" % slope if slope else ""))
    if slope:
        nav.SLOPE = float(slope)
        nav.COS_SLOPE = math.cos(math.radians(slope))
        nav.CLIMB = math.tan(math.radians(slope)) * nav.CS
    t = time.time()
    c = Casc()
    T = geom.Terrain(c, wdt, ty0, ty1, tx0, tx1)
    pls = geom.placements(c, T, T.wdt, ty0, ty1, tx0, tx1)
    bbox = (geom.ORIGIN - (ty1 + 1) * geom.TILE, geom.ORIGIN - ty0 * geom.TILE,
            geom.ORIGIN - (tx1 + 1) * geom.TILE, geom.ORIGIN - tx0 * geom.TILE)
    F = nav.Field(T, geom.model_triangles(c, pls, bbox), water=water_lookup(instance))
    del F.ceil
    lab, sizes = label(F)
    print("  %d pieces (%.0fs)" % (len(sizes), time.time() - t))
    os.makedirs(out, exist_ok=True)
    for n, a in (("top", F.top), ("walk", F.walk), ("link", F.link), ("lab", lab), ("swim", F.swim)):
        np.save(os.path.join(out, n + ".npy"), a)
    json.dump(dict(H=F.H, W=F.W, x_top=F.x_top, y_left=F.y_left, main=max(sizes, key=sizes.get), cs=nav.CS,
                   instance=instance, tiles=[ty0, ty1, tx0, tx1], climb=nav.CLIMB, slope=nav.SLOPE),
              open(os.path.join(out, "meta.json"), "w"))
    print("total %.0fs" % (time.time() - t))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "stv", int(sys.argv[2]) if len(sys.argv) > 2 else None)
