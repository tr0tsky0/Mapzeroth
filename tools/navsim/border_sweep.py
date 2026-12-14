"""Zone crossings checked against the navmesh: every pair in Data/Forever/Borders.lua walked side to side with the
ground router's data (navdata/, tools/navsim/pack.py), and those whose sides are more than 3x their straight distance
apart by walking (or off the walkable ground) flagged, with where the walk between them crosses the zone line on the
mesh (its zone tags are the client's area ids), in each zone's map coordinates, ready for tools/border_checklist.md.

    python tools/navsim/border_sweep.py          # the sides where the pack put them (a border point off the walkable
                                                 # ground is moved onto the nearest: pack.py hubs)
    RAW=1 python tools/navsim/border_sweep.py    # the sides as Borders.lua has them (a crossing just moved, before the
                                                 # repack)

Found 2026-12-14: Winterspring / Mount Hyjal (the Hyjal side on a ledge 6.8 km of walking away), Ashenvale / Azshara
(62 yd apart over a cliff, 2.1 km walked) and Badlands / Riverglades (one side off the ground, the other on Badlands').
"""
import os, sys, pathlib, re, math
ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests")); sys.path.insert(0, str(ROOT / "tools" / "corpus")); sys.path.insert(0, str(ROOT / "tools" / "navsim"))
import navground as H, corpus
clua = corpus.runtime(os.path.join(str(ROOT), "tools", "corpus", "MapBounds.lua"))
nav = corpus.NavgraphScorer(clua)
B = clua.eval("dofile")(str(ROOT / "tools/corpus/MapBounds.lua").replace("\\", "/"))
def tomap(m, wx, wy):
    b = B[m]
    return 100 * (b[4] - wy) / (b[4] - b[2]), 100 * (b[3] - wx) / (b[3] - b[1])
src = open(ROOT / "Data/Forever/Borders.lua", encoding="utf-8").read()
pairs = re.findall(r'from = "(BORDER_\w+)", to = "(BORDER_\w+)", method = "walk"', src)
for inst in (0, 1):
    lua, addon, mb, _ = H.runtime([inst], "Alliance", keep_both=False)
    NG = addon.NavGround
    c = NG.continents[inst]
    opts = lua.table_from({"level": 60, "mode": "fastest", "faction": "Alliance"})
    seen = set()
    for a, b in pairs:
        if (b, a) in seen: continue
        seen.add((a, b))
        na = clua.eval("addon.World:GetNode('%s')" % a); nb = clua.eval("addon.World:GetNode('%s')" % b)
        if not na or not nb: continue
        pa = nav.world(na.mapID, na.x, na.y); pb = nav.world(nb.mapID, nb.x, nb.y)
        if pa is None or pb is None or pa[2] != inst: continue
        ax, ay = (pa[0], pa[1]) if os.environ.get("RAW") else NG.HubSpot(c, lua.table_from({"id": a}), pa[0], pa[1])
        bx, by = (pb[0], pb[1]) if os.environ.get("RAW") else NG.HubSpot(c, lua.table_from({"id": b}), pb[0], pb[1])
        straight = math.hypot(ax - bx, ay - by)
        r = NG.Route(NG, inst, lua.table_from([ax, ay]), lua.table_from([bx, by]), opts)
        walk = r["yards"] if r["status"] == "ok" else None
        bad = walk is None or walk > 3 * max(straight, 50)
        line = "%d %-44s %-44s straight %5.0f walk %s" % (inst, a, b, straight, "%.0f" % walk if walk else r["status"])
        if not bad:
            continue
        print("FLAG", line, flush=True)
        if walk is None: continue
        pts = [(float(p[1]), float(p[2]), float(p[3] or 0)) for p in r["points"].values()]
        zs = [NG.ZoneAt(NG, c, x, y, z) for x, y, z in pts]
        # densify: find index where zone goes from A's map to B's
        k = None
        for i in range(1, len(pts)):
            if zs[i - 1] == na.mapID and zs[i] == nb.mapID:
                k = i
        if k is None:
            print("   no direct crossing; zones along:", [z for i, z in enumerate(zs) if i == 0 or z != zs[i-1]])
            continue
        # subdivide segment k-1..k to find the crossing
        (x0, y0, z0), (x1, y1, z1) = pts[k - 1], pts[k]
        n = max(2, int(math.hypot(x1 - x0, y1 - y0) / 2))
        cross = None
        for j in range(1, n + 1):
            t = j / n
            if NG.ZoneAt(NG, c, x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, z0 + (z1 - z0) * t) == nb.mapID:
                cross = j; break
        def at(t): return x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
        # 10 yd either side along the line
        L = math.hypot(x1 - x0, y1 - y0)
        tc = cross / n
        ta, tb = max(0, tc - 10 / L), min(1, tc + 10 / L) if L else (0, 1)
        wa, wb = at(ta), at(tb)
        ma, mb_ = tomap(na.mapID, *wa), tomap(nb.mapID, *wb)
        print("   crossing: %s %.2f, %.2f | %s %.2f, %.2f" % (na.mapID, ma[0], ma[1], nb.mapID, mb_[0], mb_[1]))
