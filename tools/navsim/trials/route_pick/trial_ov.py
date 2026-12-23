"""Offline trial (Kalimdor): gates every SPACING yd along region borders, and picking among close candidates by drawn price.
python trial.py <out.json> <spacing (0: today's one gate)> <radius> <npairs> [overlays]"""
import sys, os, json, math, time, heapq
R = "C:/Users/shaun/Documents/Claude/WoW Addons/Mapzeroth/Mapzeroth-Rebuild/tools/navsim"
sys.path.insert(0, R)
import numpy as np
import types
out, SP, RAD, NP = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), int(sys.argv[4])
OV = sys.argv[5:] == ['overlays']
SH, NS = (0, 1) if OV or len(sys.argv) < 7 else (int(sys.argv[5]), int(sys.argv[6]))
src = open(R + "/routegraph.py", encoding="utf-8").read()
old = "        sel = o[first]\n"
assert src.count(old) == 1
src = src.replace(old, "        sel = pick_gates(o, first, mid, wid)\n")
rgm = types.ModuleType("routegraph"); rgm.__file__ = R + "/routegraph.py"
def pick_gates(o, first, mid, wid):
    if SP <= 0:
        return o[first]
    st = np.flatnonzero(np.r_[first, True]); keep = []
    for a, b in zip(st[:-1], st[1:]):
        got = []
        for i in o[a:b]:                       # widest first
            p = mid[i]
            if all((p[0]-q[0])**2 + (p[1]-q[1])**2 + (p[2]-q[2])**2 >= SP*SP for q in got):
                got.append(p); keep.append(i)
    return np.array(keep)
rgm.pick_gates = pick_gates
sys.modules["routegraph"] = rgm
exec(compile(src, "routegraph.py", "exec"), rgm.__dict__)
import graph, navgraph as N, router
RG = rgm
if not OV:
    def noov(self, log):
        self.levels = {}; self.zone_ids = {z: i for i, z in enumerate(sorted(set(self.vzone.tolist())))}
    RG.RouteGraph.overlays = noov
t = time.time()
rg = RG.RouteGraph(1, radius=RAD)
res = dict(spacing=SP, radius=RAD, build=time.time()-t, V=rg.V, E=rg.E, R=rg.R, C=rg.C)
print("built", res, flush=True)
if OV:
    s = rg.sizes()
    res["sizes"] = {k: v for k, v in s.items() if "corridors" not in k}
    res["cell_bnd"], res["zone_bnd"] = int(rg.cell_bnd.sum()), int(rg.zone_bnd.sum())
    res["max_cell_b"], res["max_zone_b"] = int(rg.levels["cell"]["cnt"].max()), int(rg.levels["zone"]["cnt"].max())
    # pruned entries of the free / roads configurations (what a query scans), tol 2% as shipped
    json.dump(res, open(out, "w"), indent=1)
    import random
    RG.load = lambda inst: rg
    t = time.time(); pr = RG.prune_levels(rg, 0.02); print("pruned", time.time()-t, flush=True)
    RG.pruned = lambda rg_, tol=1e-4: pr
    res["pruned_entries"] = {n: int(sum((pr[n][(b, 0)] > 0).sum() for b in (8, 11))) for n in pr}
    def table_max(self, band, f, memo={}):
        if (band, f) not in memo:
            mx = np.zeros(self.rg.C)
            for rev in (False, True):
                o, toff, vc, k, _, _ = self.cell_tables(band, f, rev)
                for cc in range(self.rg.C):
                    b = o[toff[cc]:toff[cc]+vc[cc]*k[cc]]; b = b[b >= 0]
                    if len(b): mx[cc] = max(mx[cc], float(b.max()))
                res["endtable_entries"] = int((vc*k).sum())
            memo[(band, f)] = mx
        return memo[(band, f)]
    router.Continent.table_max = table_max
    router.Continent.landmarks = lambda self: None
    Q = router.Router(); Q.drop_tier = 2; c = Q.continent(1)
    W2 = lambda x, y: (1612.5 - y*67.5625, 2622.917 - x*101.33333)
    P = [(c.g.centre[a], c.g.centre[b]) for a, b in N.sample_pairs(c.base, 40, 150.0, 2500.0, 7)]
    S = []; t = time.time()
    for a, b in P:
        Q.draw_work = [0, 0, 0]
        r = Q.route(a[:2], b[:2], 1, "Alliance", None, free=True, za=a[2], zb=b[2])
        if r["status"] == "ok":
            L = Q.last_search; S.append((L["settled"], L["relaxed"], L["table_lookups"], Q.draw_work[0], Q.draw_work[1]))
    A = np.array(S)
    for n, col in zip(("settled", "relaxed", "lookups", "drawsettled", "drawrelaxed"), A.T):
        res[n] = [float(np.median(col)), float(np.percentile(col, 95)), float(col.mean())]
    print("queries", time.time()-t)
    json.dump(res, open(out, "w"), indent=1); print(json.dumps(res, indent=1)); sys.exit()
RG.load = lambda inst: rg
router.Continent.landmarks = lambda self: None
Q = router.Router(); c = Q.continent(1)
W2 = lambda x, y: (1612.5 - y*67.5625, 2622.917 - x*101.33333)
pairs = []
g = c.g
for a, b in N.sample_pairs(c.base, NP, 150.0, 2500.0, 7):
    pairs.append((a, np.array(g.centre[a], float), b, np.array(g.centre[b], float)))
nr = len(pairs)
for a in [(46.0, y/2) for y in range(140, 157, 2)] + [(45.4, 76), (46.4, 74.6)]:
    sa, sb = c.snap(*W2(*a), None), c.snap(*W2(49.1, 93.2), None)
    pairs.append((sa[0], sa[1], sb[0], sb[1]))
ro, rst, rsrc = c.reverse()
esrc = np.repeat(np.arange(rg.V), np.diff(rg.start))
xy = N.f32(rg.vpt[:, :2])
def sssp(st, to, w, seeds):
    d = np.zeros(rg.V, np.float32); p = np.zeros(rg.V, np.int32)
    c.mesh.lib.ng_search(rg.V, N.LL(st), N.I(to), N.F(w), N.F(xy), len(seeds), N.I(N.i32(list(seeds))),
                         N.F(N.f32(list(seeds.values()))), None, 0, None, 0., 0., 0., N.F(d), N.I(p))
    return d, p
def edge(u, v, w):
    j = np.arange(rg.start[u], rg.start[u+1]); j = j[rg.dst[j] == v]
    return int(j[np.argmin(w[j])])
def chain(pf, pb, via, w):
    f = [via]
    while pf[f[-1]] >= 0: f.append(int(pf[f[-1]]))
    f = f[::-1]
    while pb[f[-1]] >= 0: f.append(int(pb[f[-1]]))
    return f
prices = {f: np.array([RG.class_price(b, "Alliance") for b in range(RG.NCFG)]) for f in (0,)}[0]
def drawn(seq, w, sp, spt, tp, tpt, cfg):
    hops = [(u, v, edge(u, v, w)) for u, v in zip(seq, seq[1:])]
    fix = sum(float(rg.efix[j]) for _, _, j in hops if 1 <= rg.ekind[j] <= 4)
    got = Q.draw(c, hops, sp, spt, tp, tpt, int(rg.region[sp]), int(rg.region[tp]), {z: cfg for z in rg.zone_ids}, prices)
    if got is None: return None
    pts, cls, _ = got
    return float(cls @ prices[cfg]) + fix, N.path_len(pts)
rows = []
t0 = time.time()
for k, (sp, spt, tp, tpt) in enumerate(pairs):
    if k % NS != SH: continue
    row = {"k": k, "straight": math.dist(spt[:2], tpt[:2])}
    if rg.region[sp] == rg.region[tp]:
        rows.append(row); continue
    _, sa = c.attach(int(sp), spt); _, ta = c.attach(int(tp), tpt, reverse=True)
    for name, cfg in (("free", 8), ("roads", 11)):
        w = np.ascontiguousarray(rg.W[cfg, 0])
        t1 = time.perf_counter()
        df, pf = sssp(rg.start, rg.dst, w, {v: float(x[1] @ prices[cfg]) for v, x in sa.items()})
        db, pb = sssp(rst, rsrc, N.f32(w[ro]), {v: float(x[1] @ prices[cfg]) for v, x in ta.items()})
        tot = df + db
        best = float(tot.min())
        if best > 1e6: continue
        od = np.argsort(tot, kind="stable")
        cands, sets, via = [], [], []
        for v in od[:4000]:
            if tot[v] > best*1.25 or len(cands) >= 3: break
            if any(int(rg.vreg[v, 0]) in q for q in sets): continue
            seq = chain(pf, pb, int(v), w)
            if len(set(seq)) != len(seq): continue
            s = {int(x) for v_ in seq for x in rg.vreg[v_] if x >= 0}
            wl = {(u, x): float(math.dist(rg.vpt[u][:2], rg.vpt[x][:2])) for u, x in zip(seq, seq[1:])}
            L = sum(wl.values()) or 1
            if any(sum(l for (u, x), l in wl.items() if rg.vreg[u, 0] in q and rg.vreg[x, 0] in q) > 0.7*L for q in sets): continue
            cands.append(seq); sets.append(s); via.append(float(tot[v]))
        o = {"coarse": best, "cand": []}
        for seq, tv in zip(cands, via):
            r = drawn(seq, w, sp, spt, tp, tpt, cfg)
            o["cand"].append([tv, r[0] if r else None, r[1] if r else None])
        row[name] = o
    if k < nr and "free" in row:
        ref, _ = c.mesh.paths([sp], spt[None], [tp], tpt[None], 0)
        row["detour"] = float(ref[0, 0])
    rows.append(row)
    if k % 20 == 0:
        print(k, round(time.time()-t0), flush=True); json.dump(dict(res, rows=rows), open(out, "w"))
res["rows"] = rows; res["nr"] = nr
json.dump(res, open(out, "w")); print("done", round(time.time()-t0))
