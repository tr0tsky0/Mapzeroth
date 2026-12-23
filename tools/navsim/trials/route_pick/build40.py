"""Kalimdor with 40 yd regions, packed into tools/navsim/cache/navdata_r40 (the live navdata and route.pkl untouched)."""
import os, sys, time, json
os.environ["NAVSIM_ROUTE_TAG"] = "_r40"
R = "C:/Users/shaun/Documents/Claude/WoW Addons/Mapzeroth/Mapzeroth-Rebuild/tools/navsim"
sys.path.insert(0, R)
import routegraph as RG, pack
pack.OUT = os.path.join(R, "cache", "navdata_r40")
step = sys.argv[1]
t = time.time()
if step == "graph":
    rg = RG.RouteGraph(1, radius=40.0); rg.save()
elif step == "base":
    p = pack.Pack(1, log=lambda s: print(s, flush=True)); p.build()
    print(json.dumps(p.sizes), getattr(p, "stats_hub", None), p.out["hash"])
else:
    import roughpack
    roughpack.RoughPack(1, log=lambda s: print(s, flush=True)).build_levels()
print(step, "done", round(time.time() - t), flush=True)
