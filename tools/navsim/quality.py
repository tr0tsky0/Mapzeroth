"""Drawn-line quality against Detour (Stage 2b): the router's line length over Detour findPath's on random pairs.

    python tools/navsim/quality.py [instance] [pairs] [ring]

Pairs as navgraph.py trial draws them (kept main ground, 150-1500 yd, seed 20261212); routes in the free band
(no level, hostile ground still priced) from each polygon's centre, with its height, so both ends sit on the same
floor as Detour's. Prints the median and p95 ratio, failures, and lines more than 1 yd off the kept mesh.
"""
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import navgraph as N   # noqa: E402
import router          # noqa: E402


def run(instance=0, n=500, ring=1, funnel=True, R=None, log=print):
    R = R or router.Router(funnel=funnel, ring=ring)
    R.funnel, R.ring = funnel, ring
    c = R.continent(instance)
    pairs = N.sample_pairs(c.base, n)
    s = c.g.centre[[a for a, _ in pairs]]
    t = c.g.centre[[b for _, b in pairs]]
    ref, _ = c.mesh.paths([a for a, _ in pairs], s, [b for _, b in pairs], t, 0)
    ratios, fails, off, ms, offg, where = [], 0, [], [], [], []
    for k, (a, b) in enumerate(pairs):
        if ref[k, 2] <= 0:
            continue
        t0 = time.perf_counter()
        r = R.route(s[k, :2], t[k, :2], instance, "Alliance", None, free=True, za=s[k, 2], zb=t[k, 2])
        ms.append((time.perf_counter() - t0) * 1000)
        if r["status"] != "ok":
            fails += 1
            continue
        ratios.append(r["yards"] / max(ref[k, 0], 1e-6))
        off.append(R.off_mesh(instance, r))
        offg.append(N.off_ground(c.mesh, r["points"], skip=R.jump_legs(r)))
        if off[-1] > 1:
            where.append((int(a), int(b), round(off[-1], 1), int(len(r.get("jumps", ())))))
    out = dict(instance=instance, ring=ring, funnel=funnel, reached=len(ratios) + fails, routed=len(ratios),
               failed=fails, median=float(np.median(ratios)), p95=float(np.percentile(ratios, 95)),
               off_paths=int(sum(1 for x in off if x > 1)), off_max=float(max(off) if off else 0),
               off_ground_paths=int(sum(1 for x in offg if x > 1)), off_where=where,
               ms_median=float(np.median(ms)))
    log(out)
    return out


if __name__ == "__main__":
    a = sys.argv[1:]
    run(int(a[0]) if a else 0, int(a[1]) if len(a) > 1 else 500, int(a[2]) if len(a) > 2 else 1)
