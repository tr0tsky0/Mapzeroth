"""Picture of a spot: the field's ground against our blocked map, roads and trails, and compare.py's finds.

    python tools/navsim/view.py stv <world x> <world y> [radius yd] [out.png]

1 px per field column. Ground colours (the lowest walkable top within 4 yd of the terrain, else the lowest):
grey = the field walks it (main piece), purple = a walkable piece cut off from it, dark red = nothing walkable,
blue = swum.
Our blocked cells are tinted orange over that. Roads are cyan, trails yellow; compare.py's line failures are
magenta rings and its missed-way spots green rings.
"""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import compare      # noqa: E402
import nav          # noqa: E402


def main(name, X, Y, R=400.0, out=None):
    F = compare.Lite(name)
    r0, c0 = F.cell(X + R, Y + R)
    r1, c1 = F.cell(X - R, Y - R)
    r0, c0, r1, c1 = max(0, r0), max(0, c0), min(F.H, r1), min(F.W, c1)
    h, w = r1 - r0, c1 - c0
    img = np.zeros((h, w, 3), np.uint8)
    img[:] = (90, 20, 20)
    walk = np.asarray(F.walk.reshape(F.H, F.W, nav.K)[r0:r1, c0:c1])
    lab = np.asarray(F.lab.reshape(F.H, F.W, nav.K)[r0:r1, c0:c1])
    swim = np.asarray(F.swim.reshape(F.H, F.W, nav.K)[r0:r1, c0:c1])
    top = np.asarray(F.top.reshape(F.H, F.W, nav.K)[r0:r1, c0:c1])
    first = np.argmax(walk, axis=2)
    any_ = walk.any(axis=2)
    ii, jj = np.nonzero(any_)
    k = first[ii, jj]
    main = lab[ii, jj, k] == F.main
    sw = swim[ii, jj, k]
    z = top[ii, jj, k]
    if len(z):
        lo, hi = np.percentile(z, 2), np.percentile(z, 98)
        shade = (110 + 120 * np.clip((z - lo) / max(1, hi - lo), 0, 1)).astype(np.uint8)
        img[ii[main], jj[main]] = np.stack([shade[main]] * 3, 1)
        img[ii[sw & main], jj[sw & main]] = (60, 110, 220)
        img[ii[~main], jj[~main]] = (130, 60, 170)
    # our blocked cells
    import harness
    lua = harness.new_runtime()
    lua.execute(harness.PRELUDE)
    blocked_at = lua.execute(compare.LUA_BLOCKED)
    step = 4
    for r in range(0, h, step):
        for c in range(0, w, step):
            x, y = F.world(r0 + r, c0 + c)
            if blocked_at(x, y):
                sl = img[r:r + step, c:c + step].astype(np.int32)
                img[r:r + step, c:c + step] = (sl * 0.45 + np.array([255, 140, 0]) * 0.55).astype(np.uint8)
    im = Image.fromarray(img)
    dr = ImageDraw.Draw(im)

    def px(x, y):
        return (F.y_left - y) / nav.CS - c0, (F.x_top - x) / nav.CS - r0

    path = os.path.join(compare.CACHE, name, "compare.json")
    if os.path.exists(path):
        d = json.load(open(path))
        for kind, pts in d["pieces"]:
            dr.line([px(*p) for p in pts], fill=(0, 230, 230) if kind == "road" else (240, 220, 0), width=2)
        for x, y, why, kind in d["line_bad"]:
            u, v = px(x, y)
            dr.ellipse([u - 5, v - 5, u + 5, v + 5], outline=(255, 0, 255), width=2)
        for key, r in d["results"].items():
            pts = r.get("field_pts")
            if pts and r.get("ours", -1) > 1.35 * (r.get("field") or 1e9):
                dr.line([px(*p) for p in pts], fill=(0, 200, 0), width=1)
        for nid, x, y in d["nodes"]:
            u, v = px(x, y)
            dr.rectangle([u - 3, v - 3, u + 3, v + 3], fill=(255, 255, 255))
    out = out or os.path.join(compare.CACHE, name, "view_%.0f_%.0f.png" % (X, Y))
    im.save(out)
    print(out)


if __name__ == "__main__":
    a = sys.argv[1:]
    main(a[0], float(a[1]), float(a[2]), float(a[3]) if len(a) > 3 else 400.0, a[4] if len(a) > 4 else None)
