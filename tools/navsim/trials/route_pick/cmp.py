"""NavGround.lua itself on one data set: python cmp.py <navdata dir> <out.json> -> memory, times and routes."""
import sys, json, math, time, pathlib, statistics as st
R = "C:/Users/shaun/Documents/Claude/WoW Addons/Mapzeroth/Mapzeroth-Rebuild"
sys.path.insert(0, R + "/tests")
import navground as T
T.NAVDATA = pathlib.Path(sys.argv[1])
lua, addon, mb, _ = T.runtime([1], "Alliance", keep_both=False)
NG = addon.NavGround
gc = lua.eval("collectgarbage")
f = T.NAVDATA / "Mapzeroth-Dev_NavKalimdorRough1"
for l in next(f.glob("*.toc")).read_text().splitlines():
    l = l.strip()
    if l and l[0] != "#":
        lua.eval("loadstring")((f / l).read_bytes(), "@" + l)(f.name, lua.eval("{}"))
W = lambda p: (1612.5 - p[1]*67.5625, 2622.917 - p[0]*101.33333)
sliced = lua.globals().NAV_SLICED
def run(a, b, mode, rough):
    o = lua.table_from({"level": 51 if mode != "safest" else 20, "mode": mode, "faction": "Alliance", "rough": rough, "drops": lua.table_from({"tier": 2})})
    t = time.perf_counter()
    r, smax, n, first = sliced(NG, 1, lua.table_from(a), lua.table_from(b), o)
    s = NG.lastStats
    d = dict(status=r["status"], ms=(time.perf_counter()-t)*1000*7, frames=int(n), slice=smax*7)
    if s: d.update(settled=s["settled"], search=(s["searchMs"] or 0)*7, draw=(s["drawMs"] or 0)*7)
    if r["status"] == "ok": d.update(yards=r["yards"], cost=r["cost"], pts=[p[:2] for p in T.lua_points(r)])
    return d
pairs = json.load(open("pairs.json"))
out = dict(mb=mb, rows=[])
print("rough loaded", bool(NG.LoadRough(NG, NG.Continent(NG, 1), 1)))
gc("collect"); out["mb_rough"] = gc("count")/1024
for a, b in pairs:
    out["rows"].append({m+str(r): run(a, b, m, r) for m, r in (("fastest", 1), ("safest", 1))})
rfd = {}
for x, y in [(46.0, 70+i/2) for i in range(0, 17)] + [(45.8, 74.6), (46.0, 74.6), (46.2, 74.6)]:
    rfd["%s,%s" % (x, y)] = run(W((x, y)), W((49.1, 93.2)), "fastest", 1)
out["rfd"] = rfd
gc("collect"); out["mb_end"] = gc("count")/1024
json.dump(out, open(sys.argv[2], "w"))
