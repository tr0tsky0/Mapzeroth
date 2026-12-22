"""Stage 2 of the navmesh routing spec: the ground a router needs, and coarse routing graphs over it.

    python tools/navsim/navgraph.py base            # every continent -> cache/w<instance>_dt/base.npz (~3 min)
    python tools/navsim/navgraph.py trial [inst]    # region graph vs corner graph on 500 random pairs -> cache/trial_<inst>.json

The base: Stage 1's polygon graph (graph.py) cut down to the ground you can reach from the continent's main ground and
leave again, annotations (drops, lifts, transitions) applied and cut-outs taken out, each polygon tagged with its zone,
road, swim and hostile-town flags (within HOSTILE_YD of a town, city or flight master of the other faction).

The trial builds both coarse graphs the spec asks for over one continent's base and scores them against Detour's own
findPath on the same random pairs (mesh only, no annotations, so Detour can walk them too):
  region   polygons grown into regions of one zone/area/road/hostile key, capped by radius; one vertex per pair of
           neighbouring regions (a gate on their widest shared portal), edges between a region's gates priced by the
           string-pulled walk through the region's own polygons.
  corner   the convex corners of the walkable ground's outline (clustered to CORNER_TOL), edges where a straight line
           between two stays on the mesh (Detour raycast), capped in length, kept only when taut at both ends.
Coordinates: world (x north, y west, z up); Detour's (Recast) are (y, z, x).
"""
import ctypes
import heapq
import json
import math
import os
import random
import sys
import time
from collections import defaultdict, deque

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(TOOLS, "roads"))

import annotations as ann   # noqa: E402
import detour               # noqa: E402
import graph                # noqa: E402

HOSTILE_YD = 120.0          # yd round a flight master of the other faction, and the least round a town
TOWN_MAX_YD = 250.0         # yd: a town's ground reaches its farthest node within this, plus TOWN_EDGE_YD
TOWN_EDGE_YD = 20.0
# Capitals by their own terrain area (the MCNK header's, walked up the AreaTable): city map key -> area id
CITY_AREA = {"stormwind": 1519, "orgrimmar": 1637, "thunder_bluff": 1638, "darnassus": 1657}
NEUTRAL_EDGE_YD = 40.0      # yd beyond a neutral town's reach its flight masters still count as in it
SHARED_TAXI_YD = 200.0      # a flight master with one of the other faction this near stands on shared, neutral ground
                            # (Thorium Point: no inn, so no town, yet both its flight masters are friendly to all)
UNDERGROUND_YD = 15.0       # Ironforge and Undercity stand under another zone's terrain: their polygons this far below it
THREADS = 20
# class codes per polygon (nb_set_class): bits
C_SWIM, C_ROAD, C_HOST_A, C_HOST_H = 1, 2, 4, 8
ROAD_REACH = float(os.environ.get("NAVSIM_ROAD_REACH", "100"))   # yd: the road preference only within this of a road
ROAD_REACH_CELL = 10.0                 # yd: the raster ROAD_REACH is measured on
KIND = {"drop": 1, "lift": 2, "door": 3, "transition": 4}


# ------------------------------------------------------------------------------------------------ the DLL

def lib():
    d = detour.lib()
    f, i = ctypes.POINTER(ctypes.c_float), ctypes.POINTER(ctypes.c_int)
    ll, ub, p = ctypes.POINTER(ctypes.c_longlong), ctypes.POINTER(ctypes.c_ubyte), ctypes.c_void_p
    c_int, c_float = ctypes.c_int, ctypes.c_float
    d.nb_index.argtypes = [p]
    d.nb_index.restype = c_int
    d.nb_exclude.argtypes = [p, i, c_int]
    d.nb_set_class.argtypes = [p, ub, c_int]
    if hasattr(d, "nb_set_up"):                       # (a DLL built before roughpack.py hasn't got it)
        d.nb_set_up.argtypes = [p, f, c_int]
    d.nb_raycast.argtypes = [p, c_int, i, f, i, f, f, c_int, c_int]
    d.nb_raycast_last.argtypes = [p, c_int, i, f, f, f, i, c_int, c_int]
    d.nb_path_batch.argtypes = [p, c_int, i, f, i, f, f, f, c_int, c_int]
    d.nb_straight.argtypes = [p, i, c_int, f, f, f, c_int, f]
    d.nb_straight.restype = c_int
    d.nb_nearest_batch.argtypes = [p, c_int, f, f, i, f, c_int]
    d.nb_onmesh.argtypes = [p, c_int, f, c_float, c_float, ub, c_int]
    d.nb_region_cliques.argtypes = [p, c_int, ll, i, f, i, c_int, i, i, f, ll, f, f, i, c_int]
    d.ng_regions.argtypes = [c_int, ll, i, ll, f, ub, c_float, i]
    d.ng_regions.restype = c_int
    d.ng_cliques.argtypes = [c_int, ll, i, f, i, c_int, i, i, ll, f, i, c_int]
    d.ng_tables.argtypes = [c_int, ll, i, f, i, c_int, i, i, i, i, ll, f, c_int]
    d.ng_search.argtypes = [c_int, ll, i, f, f, c_int, i, f, ub, c_int, i, c_float, c_float, c_float, f, i]
    d.ng_search.restype = c_int
    d.nb_corridor.argtypes = [ctypes.c_void_p, c_int, f, c_int, f, i, c_int]
    d.nb_corridor.restype = c_int
    d.ng_dsearch.argtypes = [c_int, ll, i, f, f, c_int, f, c_int, f, c_float, i, c_int, i]
    d.ng_dsearch.restype = c_int
    return d


def P_(a, t):
    return a.ctypes.data_as(ctypes.POINTER(t))


def F(a):
    return P_(a, ctypes.c_float)


def I(a):
    return P_(a, ctypes.c_int)


def LL(a):
    return P_(a, ctypes.c_longlong)


def UB(a):
    return P_(a, ctypes.c_ubyte)


def f32(a):
    return np.ascontiguousarray(a, np.float32)


def i32(a):
    return np.ascontiguousarray(a, np.int32)


def rc(xyz):
    """world (n, 3) -> Recast (n, 3) float32."""
    xyz = np.asarray(xyz, np.float64).reshape(-1, 3)
    return f32(xyz[:, [1, 2, 0]])


def world(rcxyz):
    a = np.asarray(rcxyz, np.float64).reshape(-1, 3)
    return a[:, [2, 0, 1]]


class Mesh:
    """A continent's navmesh with the Stage 2 queries (global polygon indices)."""

    def __init__(self, instance, exclude=None):
        self.lib = lib()
        self.m = detour.Mesh("w%d" % instance)
        self.m.lib = self.lib
        self.h = self.m.h
        self.P = self.lib.nb_index(self.h)
        if exclude is not None and len(exclude):
            ex = i32(exclude)
            self.lib.nb_exclude(self.h, I(ex), len(ex))

    def set_class(self, cls):
        c = np.ascontiguousarray(cls, np.uint8)
        self.lib.nb_set_class(self.h, UB(c), len(c))

    def set_up(self, up):
        """The way uphill (world x, y; unit vectors, 0 where not rough) per polygon: class 15 then counts uphill yards."""
        u = f32(np.asarray(up)[:, [1, 0]])
        self.lib.nb_set_up(self.h, F(u), len(u))

    def raycast(self, sp, s, ep, e, max_path=1024):
        n = len(sp)
        out = np.zeros((n, 17), np.float32)
        if n:
            self.lib.nb_raycast(self.h, n, I(i32(sp)), F(rc(s)), I(i32(ep)), F(rc(e)), F(out), THREADS, max_path)
        return out

    def raycast_last(self, sp, s, e, max_path=1024):
        """As raycast with no end polygon, plus each ray's last polygon (-1 when it failed)."""
        n = len(sp)
        out = np.zeros((n, 17), np.float32)
        last = np.full(n, -1, np.int32)
        if n:
            self.lib.nb_raycast_last(self.h, n, I(i32(sp)), F(rc(s)), F(rc(e)), F(out), I(last), THREADS, max_path)
        return out, last

    def paths(self, sp, s, ep, e, max_pts=0):
        n = len(sp)
        out = np.zeros((n, 4), np.float32)
        pts = np.zeros((n, max(max_pts, 1), 3), np.float32) if max_pts else None
        self.lib.nb_path_batch(self.h, n, I(i32(sp)), F(rc(s)), I(i32(ep)), F(rc(e)), F(out),
                               F(pts) if pts is not None else None, max_pts, THREADS)
        return out, pts

    def straight(self, corridor, s, e, max_pts=4096):
        cor = i32(corridor)
        out = np.zeros((max_pts, 3), np.float32)
        st = np.zeros(2, np.float32)
        m = self.lib.nb_straight(self.h, I(cor), len(cor), F(rc(s)), F(rc(e)), F(out), max_pts, F(st))
        return (world(out[:m]), float(st[0]), float(st[1])) if m else (None, 0.0, 0.0)

    def corridor(self, sp, s, ep, e, max_n=16384):
        """Detour findPath's polygon corridor (global indices), or None."""
        out = np.zeros(max_n, np.int32)
        m = self.lib.nb_corridor(self.h, int(sp), F(rc(np.asarray([s], float))), int(ep),
                                 F(rc(np.asarray([e], float))), I(out), max_n)
        return out[:m] if m else None

    def nearest(self, xyz, ext=(1.0, 3.0, 1.0)):
        n = len(xyz)
        gi = np.zeros(n, np.int32)
        pt = np.zeros((n, 3), np.float32)
        self.lib.nb_nearest_batch(self.h, n, F(rc(xyz)), F(f32(ext)), I(gi), F(pt), THREADS)
        return gi, world(pt)

    def onmesh(self, xyz, half=0.5, dy=40.0):
        out = np.zeros(len(xyz), np.uint8)
        if len(xyz):
            self.lib.nb_onmesh(self.h, len(xyz), F(rc(xyz)), half, dy, UB(out), THREADS)
        return out.astype(bool)

    def close(self):
        self.lib.nb_close(self.h)


# ------------------------------------------------------------------------------------------------ the base

def base_path(instance):
    return os.path.join(graph.mesh_dir(instance), "base.npz")


def town_radius(t):
    """A town's ground: its farthest node within TOWN_MAX_YD of its spot (stray far ones left out), plus an edge;
    never under HOSTILE_YD."""
    d = [np.hypot(x - t["x"], y - t["y"]) for x, y in t["pois"]]
    d = [v for v in d if v <= TOWN_MAX_YD]
    return max(HOSTILE_YD, (max(d) + TOWN_EDGE_YD) if d else 0.0)


def hostile_masks(g, all_nodes, towns, instance, area, ground_z):
    """(hostile to Alliance, hostile to Horde) per polygon, and a report. The other faction's ground:
    - capitals: Stormwind, Orgrimmar, Thunder Bluff and Darnassus by their terrain area; Ironforge and Undercity, under
      another zone's terrain, by their polygons UNDERGROUND_YD below it within the city's reach (Undercity's ruins above
      are walkable for both); other cities (Dalaran) as towns;
    - towns: within the town's reach (town_radius);
    - flight masters elsewhere: within HOSTILE_YD.
    Nothing in a neutral town (both factions', or none's) is anyone's enemy ground: their flight masters there aren't."""
    import audit_detours as ad
    top = ad.zone_of_area()
    tarea = np.array([top.get(int(a), int(a)) for a in area], np.int64)
    cx, cy, cz = g.centre[:, 0], g.centre[:, 1], g.centre[:, 2]
    masks = {"Alliance": np.zeros(g.P, bool), "Horde": np.zeros(g.P, bool)}
    report = []
    here = [t for t in towns.values() if t["instance"] == instance]
    # (a neutral town's flight masters can stand a little outside its nodes: Gadgetzan's and Everlook's 120-130 yd)
    neutral = [(t["x"], t["y"], town_radius(t) + NEUTRAL_EDGE_YD) for t in here if t["faction"] not in ("Alliance", "Horde")]
    for t in here:
        if t["faction"] not in ("Alliance", "Horde"):
            continue
        other = "Horde" if t["faction"] == "Alliance" else "Alliance"
        if t["kind"] == "city" and t["key"] in CITY_AREA:
            m = tarea == CITY_AREA[t["key"]]
            how = "area %d" % CITY_AREA[t["key"]]
        elif t["kind"] == "city" and t["key"] in ("ironforge", "undercity"):
            r = max(np.hypot(x - t["x"], y - t["y"]) for x, y in t["pois"]) + TOWN_EDGE_YD
            m = (np.hypot(cx - t["x"], cy - t["y"]) <= r) & (cz < ground_z - UNDERGROUND_YD)
            how = "underground within %.0f yd" % r
        else:
            r = town_radius(t)
            m = np.hypot(cx - t["x"], cy - t["y"]) <= r
            how = "%.0f yd" % r
        masks[other] |= m
        report.append("%s %s (%s): %s, %d polygons" % (t["kind"], t["key"], t["faction"], how, int(m.sum())))
    for n in all_nodes:
        if n["instance"] != instance or n["owner"] not in ("Alliance", "Horde") or not n["id"].startswith("TAXI_"):
            continue
        hood = [r for x, y, r in neutral if np.hypot(n["x"] - x, n["y"] - y) <= r]
        if hood:
            report.append("%s (%s) in a neutral town: not hostile" % (n["id"], n["owner"]))
            continue
        pair = [m["id"] for m in all_nodes if m["instance"] == instance and m["id"].startswith("TAXI_")
                and m["owner"] in ("Alliance", "Horde") and m["owner"] != n["owner"]
                and np.hypot(n["x"] - m["x"], n["y"] - m["y"]) <= SHARED_TAXI_YD]
        if pair:
            report.append("%s (%s) beside %s: shared ground, not hostile" % (n["id"], n["owner"], ", ".join(pair)))
            continue
        other = "Horde" if n["owner"] == "Alliance" else "Alliance"
        masks[other] |= np.hypot(cx - n["x"], cy - n["y"]) <= HOSTILE_YD
    return masks["Alliance"], masks["Horde"], report


def build_base(instance, zones, roads, all_nodes, towns, log=print):
    import stage1
    t0 = time.time()
    g = graph.Graph(instance)
    g.build_index()
    g.tag_zones(zones)
    g.tag_roads(roads.get(instance, []))
    ground, q = stage1.ground_fn(instance)
    area = stage1.terrain_area(g, q)
    here = {n["id"]: n for n in all_nodes if n["instance"] == instance}
    cut, cut_rows = ann.cut_mask(g, instance, area, here)
    res = ann.Resolver(g, here, ground, cut)
    keep_e = ~cut[g.ea] & ~cut[g.eb]
    lab = graph.components(g.P, g.ea[keep_e], g.eb[keep_e])
    u, cnt = np.unique(lab[~cut], return_counts=True)
    main_lab = u[np.argmax(cnt)]
    res.set_main((lab == main_lab) & ~cut, np.isin(lab, u[cnt >= ann.BIG]) & ~cut)
    extra, missed = ann.extra_edges(g, res, instance, log)
    adj = stage1.condensed(lab, extra)
    fwd = stage1.reach_from(main_lab, adj)
    back = defaultdict(set)
    for a, bs in adj.items():
        for b in bs:
            back[b].add(a)
    both = fwd & stage1.reach_from(main_lab, back)
    keep = np.isin(lab, np.array(sorted(both), np.int64)) & ~cut
    ex = [e for e in extra if keep[e[0]] and keep[e[1]]]
    import quads
    gr = ((quads.ORIGIN - g.centre[:, 0]) // quads.SP).astype(int) - q["q0r"]
    gk = ((quads.ORIGIN - g.centre[:, 1]) // quads.SP).astype(int) - q["q0c"]
    inside = (gr >= 0) & (gr < q["ground"].shape[0]) & (gk >= 0) & (gk < q["ground"].shape[1])
    gz = np.full(g.P, np.nan)
    gz[inside] = q["ground"][gr[inside], gk[inside]]
    hA, hH, host_report = hostile_masks(g, all_nodes, towns, instance, area, np.nan_to_num(gz, nan=-1e9))
    with open(os.path.join(graph.CACHE, "hostile_%d.txt" % instance), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(host_report) + "\n")
    np.savez_compressed(
        base_path(instance), keep=keep, zone=g.zone, road=g.on_road, swim=g.swim, hostA=hA, hostH=hH, lab=lab,
        cut=cut, xa=np.array([e[0] for e in ex], np.int64), xb=np.array([e[1] for e in ex], np.int64),
        xw=np.array([e[2] for e in ex], np.float64), xk=np.array([KIND[e[3]] for e in ex], np.int8),
        xname=np.array([e[4] for e in ex]), missed=np.array([json.dumps(m) for m in missed]))
    log("  base: %d of %d polygons kept (%d pieces), %d annotation edges kept of %d; %d hostile-to-Alliance, "
        "%d hostile-to-Horde polygons (%.0fs)" % (keep.sum(), g.P, len(both), len(ex), len(extra), (hA & keep).sum(),
                                                 (hH & keep).sum(), time.time() - t0))
    return dict(kept=int(keep.sum()), P=g.P, pieces=len(both), extra=len(ex), extra_all=len(extra),
                missed=missed, cut=cut_rows, hostA=int((hA & keep).sum()), hostH=int((hH & keep).sum()))


class Base:
    """A continent's kept ground: graph.Graph plus base.npz's masks and annotation edges."""

    def __init__(self, instance, g=None):
        self.instance = instance
        self.g = g or graph.Graph(instance)
        d = np.load(base_path(instance))
        for k in ("keep", "zone", "road", "swim", "hostA", "hostH", "lab", "cut", "xa", "xb", "xw", "xk"):
            setattr(self, k, d[k])
        self.xname = list(d["xname"])
        self.missed = [json.loads(m) for m in d["missed"]]
        g = self.g
        self.kept_edge = self.keep[g.ea] & self.keep[g.eb]

    def far_from_road(self):
        """Polygons with no corner or centre within about ROAD_REACH yd of a road polygon (a square of that half-width,
        on a ROAD_REACH_CELL raster): there the road preference has nothing to pull toward, so they're priced as road
        is, plain distance in every band. Roads attract only where they're near (Shaun, 2026-12-13: a roadless zone
        such as Mount Hyjal was priced at three times its distance for a low-level character, and the line followed
        the few road patches it has)."""
        if getattr(self, "_far", None) is not None:
            return self._far
        g = self.g
        cell = ROAD_REACH_CELL
        reach = int(math.ceil(ROAD_REACH / cell))
        lo = g.verts[:, :2].min(0) - (reach + 2) * cell
        hi = g.verts[:, :2].max(0) + (reach + 2) * cell
        H, W = int((hi[0] - lo[0]) / cell) + 1, int((hi[1] - lo[1]) / cell) + 1
        road = np.zeros((H, W), bool)
        pid = np.repeat(np.arange(g.P), g.nverts)
        rv = self.road[pid] & self.keep[pid]
        pts = np.concatenate([g.verts[rv, :2], g.centre[self.road & self.keep, :2]])
        road[((pts[:, 0] - lo[0]) / cell).astype(int), ((pts[:, 1] - lo[1]) / cell).astype(int)] = True
        # near: any road cell within `reach` cells either way (a square window, by summed-area table)
        S = np.zeros((H + 1, W + 1), np.int64)
        S[1:, 1:] = road.cumsum(0).cumsum(1)
        r = np.arange(H)
        k = np.arange(W)
        r0, r1 = np.clip(r - reach, 0, H), np.clip(r + reach + 1, 0, H)
        k0, k1 = np.clip(k - reach, 0, W), np.clip(k + reach + 1, 0, W)
        near = (S[r1][:, k1] - S[r0][:, k1] - S[r1][:, k0] + S[r0][:, k0]) > 0
        vi = ((g.verts[:, 0] - lo[0]) / cell).astype(int), ((g.verts[:, 1] - lo[1]) / cell).astype(int)
        ci = ((g.centre[:, 0] - lo[0]) / cell).astype(int), ((g.centre[:, 1] - lo[1]) / cell).astype(int)
        anynear = near[ci]
        np.logical_or.at(anynear, pid, near[vi])
        self._far = ~anynear
        return self._far

    def cls(self):
        c = np.zeros(self.g.P, np.uint8)
        c[self.swim] |= C_SWIM
        c[self.road] |= C_ROAD
        if ROAD_REACH:
            c[self.far_from_road() & ~self.road] |= C_ROAD
        c[self.hostA] |= C_HOST_A
        c[self.hostH] |= C_HOST_H
        return c

    def fine_csr(self, annotations=False):
        """Directed CSR over kept polygons: (start int64[P + 1], to int32, w float32, kind int8 (0 mesh))."""
        g = self.g
        k = self.kept_edge
        a, b, w = g.ea[k], g.eb[k], g.ew[k]
        src = np.concatenate([a, b])
        dst = np.concatenate([b, a])
        ww = np.concatenate([w, w])
        kind = np.zeros(len(src), np.int8)
        if annotations and len(self.xa):
            src = np.concatenate([src, self.xa])
            dst = np.concatenate([dst, self.xb])
            ww = np.concatenate([ww, self.xw])
            kind = np.concatenate([kind, self.xk])
        o = np.argsort(src, kind="stable")
        start = np.zeros(g.P + 1, np.int64)
        np.add.at(start, src + 1, 1)
        return np.cumsum(start), i32(dst[o]), f32(ww[o]), kind[o]


def main_base():
    import nodes as nodes_mod
    bounds = graph.map_bounds()
    zones = graph.Zones(bounds)
    roads = graph.read_roads()
    all_nodes = nodes_mod.load(bounds)
    towns = nodes_mod.towns(bounds)
    out = {}
    for inst, cname in graph.CONTINENTS.items():
        if len(sys.argv) > 2 and int(sys.argv[2]) != inst:
            continue
        print(cname, flush=True)
        out[inst] = build_base(inst, zones, roads, all_nodes, towns)
    with open(os.path.join(graph.CACHE, "base_summary.json"), "w") as f:
        json.dump({str(k): v for k, v in out.items()}, f, indent=1)


# ------------------------------------------------------------------------------------------------ helpers

def restricted_path(start, to, w, allowed, s, t):
    """Polygon path s -> t over the CSR, through polygons in `allowed` (a set) only, by Dijkstra on centre weights."""
    dist = {s: 0.0}
    prev = {s: -1}
    pq = [(0.0, s)]
    while pq:
        d, u = heapq.heappop(pq)
        if u == t:
            break
        if d > dist[u]:
            continue
        for j in range(start[u], start[u + 1]):
            v = int(to[j])
            if v not in allowed:
                continue
            nd = d + float(w[j])
            if nd < dist.get(v, 1e30):
                dist[v] = nd
                prev[v] = u
                heapq.heappush(pq, (nd, v))
    if t not in prev:
        return None
    out = [t]
    while prev[out[-1]] >= 0:
        out.append(prev[out[-1]])
    return out[::-1]


def path_len(pts):
    p = np.asarray(pts)
    return float(np.hypot(*(p[1:, :2] - p[:-1, :2]).T).sum()) if len(p) > 1 else 0.0


# ------------------------------------------------------------------------------------------------ (a) regions

class RegionGraph:
    """Regions of one key, capped by radius; gates on region-pair portals; cliques by string-pulled walks."""

    def __init__(self, base, mesh, radius, annotations=False, key="full", log=print):
        t0 = time.time()
        self.base, self.mesh, self.radius = base, mesh, radius
        g = base.g
        self.start, self.to, self.w, self.kind = base.fine_csr(annotations)
        if key is None or key == "full":
            key = (base.zone.astype(np.int64) * 16 + base.swim * 1 + base.road * 2 + base.hostA * 4 + base.hostH * 8)
        elif key == "zone":
            key = base.zone.astype(np.int64)
        self.key = np.ascontiguousarray(key, np.int64)
        region = np.zeros(g.P, np.int32)
        skip = np.ascontiguousarray(~base.keep, np.uint8)
        self.R = mesh.lib.ng_regions(g.P, LL(self.start), I(self.to), LL(self.key), F(f32(g.centre)), UB(skip),
                                     radius, I(region))
        self.region = region
        # Gates: one per neighbouring region pair, on their widest shared portal.
        k = base.kept_edge
        ea, eb, mid, wid = g.ea[k], g.eb[k], g.emid[k], g.ewidth[k]
        ra, rb = region[ea], region[eb]
        cross = ra != rb
        ea, eb, mid, wid, ra, rb = ea[cross], eb[cross], mid[cross], wid[cross], ra[cross], rb[cross]
        lo, hi = np.minimum(ra, rb), np.maximum(ra, rb)
        pair = lo.astype(np.int64) * self.R + hi
        o = np.lexsort((-wid, pair))
        first = np.ones(len(o), bool)
        first[1:] = pair[o][1:] != pair[o][:-1]
        sel = o[first]
        self.G = len(sel)
        self.gpt = mid[sel]                                   # world xyz
        ga, gb = ea[sel], eb[sel]
        self.gpoly = np.stack([ga, gb], 1)                     # polygon on each side
        self.greg = np.stack([region[ga], region[gb]], 1)
        # Per region: its gates (and which side).
        rr = np.concatenate([self.greg[:, 0], self.greg[:, 1]])
        gg = np.concatenate([np.arange(self.G), np.arange(self.G)])
        side = np.concatenate([np.zeros(self.G, int), np.ones(self.G, int)])
        o = np.lexsort((gg, rr))
        self.rgates = gg[o]
        self.rside = side[o]
        self.rstart = np.zeros(self.R + 1, np.int64)
        np.add.at(self.rstart, rr + 1, 1)
        self.rstart = np.cumsum(self.rstart)
        # Cliques.
        cnt = np.diff(self.rstart)
        goff = np.concatenate([[0], np.cumsum(cnt.astype(np.int64) ** 2)[:-1]]).astype(np.int64)
        n = int((cnt.astype(np.int64) ** 2).sum())
        self.clen = np.zeros(n, np.float32)
        self.ccls = np.zeros((n, 16), np.float32)
        self.cbend = np.zeros(n, np.int32)
        gpoly_r = i32(self.gpoly[self.rgates, self.rside])
        gpt_r = rc(self.gpt[self.rgates])
        mesh.lib.nb_region_cliques(mesh.h, g.P, LL(self.start), I(self.to), F(self.w), I(region), self.R,
                                   I(i32(self.rstart)), I(gpoly_r), F(gpt_r), LL(goff), F(self.clen), F(self.ccls),
                                   I(self.cbend), THREADS)
        self.goff = goff
        self.cnt = cnt
        self.cswim = self.ccls[:, [c for c in range(16) if c & C_SWIM]].sum(1)
        self.build_coarse()
        self.time = time.time() - t0
        self.keyname = key if isinstance(key, str) else "custom"
        log("  regions r=%.0f: %d regions, %d gates, %d clique entries, %d coarse edges (%.0fs)" % (
            radius, self.R, self.G, n, len(self.cto), self.time))

    def build_coarse(self, cost=None):
        """Coarse CSR over gates: within each region, gate to gate at the clique's price (length, swim 1.5x)."""
        src, dst, w = [], [], []
        for r in range(self.R):
            a0, a1 = self.rstart[r], self.rstart[r + 1]
            G = a1 - a0
            if G < 2:
                continue
            gs = self.rgates[a0:a1]
            L = self.clen[self.goff[r]:self.goff[r] + G * G].reshape(G, G)
            S = self.cswim[self.goff[r]:self.goff[r] + G * G].reshape(G, G)
            ii, jj = np.nonzero((L > 0) | ((L == 0) & ~np.eye(G, dtype=bool)))
            ok = L[ii, jj] >= 0
            ii, jj = ii[ok], jj[ok]
            src.append(gs[ii])
            dst.append(gs[jj])
            w.append(L[ii, jj] + 0.5 * S[ii, jj])
        src = np.concatenate(src)
        dst = np.concatenate(dst)
        w = np.concatenate(w)
        o = np.argsort(src, kind="stable")
        st = np.zeros(self.G + 1, np.int64)
        np.add.at(st, src + 1, 1)
        self.cstart, self.cto, self.cw = np.cumsum(st), i32(dst[o]), f32(w[o])
        self.gxy = f32(self.gpt[:, :2])

    def region_polys(self, r):
        return set(np.nonzero(self.region == r)[0].tolist()) if not hasattr(self, "_rp") else self._rp[r]

    def index_polys(self):
        o = np.argsort(self.region, kind="stable")
        rs = self.region[o]
        b = np.searchsorted(rs, np.arange(self.R + 1))
        self._rp = {}
        self._rpo, self._rpb = o, b

    def polys_of(self, r):
        if r not in self._rp:
            self._rp[r] = set(self._rpo[self._rpb[r]:self._rpb[r + 1]].tolist())
        return self._rp[r]

    def gate_poly_in(self, gate, r):
        return int(self.gpoly[gate, 0] if self.greg[gate, 0] == r else self.gpoly[gate, 1])

    def in_region(self, r, poly, pt, gate, reverse=False):
        """(cost, length, corridor) from a point on `poly` to gate (reverse: gate to point) through region r."""
        gp = self.gate_poly_in(gate, r)
        allowed = self.polys_of(r)
        cor = restricted_path(self.start, self.to, self.w, allowed, poly, gp) if not reverse else \
            restricted_path(self.start, self.to, self.w, allowed, gp, poly)
        if cor is None:
            return None
        a, b = (pt, self.gpt[gate]) if not reverse else (self.gpt[gate], pt)
        pts, L, S = self.mesh.straight(cor, a, b)
        if pts is None:
            return None
        return L + 0.5 * S, L, cor

    def route(self, sp, s, tp, t):
        """(cost, drawn length full-corridor funnel, piecewise length, points) or None."""
        if not hasattr(self, "_rp"):
            self.index_polys()
        rs, rt = int(self.region[sp]), int(self.region[tp])
        best = None
        if rs == rt:
            cor = restricted_path(self.start, self.to, self.w, self.polys_of(rs), sp, tp)
            if cor is not None:
                pts, L, S = self.mesh.straight(cor, s, t)
                if pts is not None:
                    best = (L + 0.5 * S, L, L, pts, None)
        src, sd, sinfo = [], [], {}
        for k in range(self.rstart[rs], self.rstart[rs + 1]):
            gt = int(self.rgates[k])
            r_ = self.in_region(rs, sp, s, gt)
            if r_:
                src.append(gt)
                sd.append(r_[0])
                sinfo[gt] = r_
        tinfo = {}
        for k in range(self.rstart[rt], self.rstart[rt + 1]):
            gt = int(self.rgates[k])
            r_ = self.in_region(rt, tp, t, gt, reverse=True)
            if r_:
                tinfo[gt] = r_
        if src and tinfo:
            dist = np.zeros(self.G, np.float32)
            pred = np.zeros(self.G, np.int32)
            tg = i32(list(tinfo))
            self.mesh.lib.ng_search(self.G, LL(self.cstart), I(self.cto), F(self.cw), F(self.gxy), len(src),
                                    I(i32(src)), F(f32(sd)), None, len(tg), I(tg), float(t[0]), float(t[1]), 1.0,
                                    F(dist), I(pred))
            end = min(tinfo, key=lambda gt: dist[gt] + tinfo[gt][0])
            total = float(dist[end] + tinfo[end][0])
            if total < 1e29 and (best is None or total < best[0]):
                chain = [end]
                while pred[chain[-1]] >= 0:
                    chain.append(int(pred[chain[-1]]))
                chain = chain[::-1]
                best = (total, None, None, None, chain, sinfo, tinfo, rs, rt)
        if best is None:
            return None
        if best[4] is None:
            return best[:4]
        total, _, _, _, chain, sinfo, tinfo, rs, rt = best
        # Corridor: start's part, each hop through the region the two gates share, the goal's part.
        cor = list(sinfo[chain[0]][2])
        piece = sinfo[chain[0]][1]
        for g1, g2 in zip(chain, chain[1:]):
            r = set(self.greg[g1].tolist()) & set(self.greg[g2].tolist())
            r = min(r, key=lambda rr: self.clique(rr, g1, g2)[0] if self.clique(rr, g1, g2)[0] >= 0 else 1e30)
            a, b = self.gate_poly_in(g1, r), self.gate_poly_in(g2, r)
            sub = restricted_path(self.start, self.to, self.w, self.polys_of(r), a, b)
            if sub is None:
                return None
            if cor and cor[-1] == sub[0]:
                sub = sub[1:]
            cor += sub
            piece += self.clique(r, g1, g2)[0]
        tail = tinfo[chain[-1]][2]
        if cor and tail and cor[-1] == tail[0]:
            tail = tail[1:]
        cor += tail
        piece += tinfo[chain[-1]][1]
        pts, L, S = self.mesh.straight(cor, s, t)
        if pts is None:
            return None
        return total, L, piece, pts

    def clique(self, r, g1, g2):
        a0, a1 = self.rstart[r], self.rstart[r + 1]
        gs = list(self.rgates[a0:a1])
        i, j = gs.index(g1), gs.index(g2)
        G = a1 - a0
        o = self.goff[r] + i * G + j
        return float(self.clen[o]), float(self.cswim[o])

    def sizes(self):
        """Packed bytes, every field 32 bits: the coarse graph; plus what drawing needs, two ways."""
        g = self.base.g
        coarse = self.G * (3 * 4 + 2 * 4) + int(self.cnt.sum()) * 4 + int((self.cnt.astype(np.int64) ** 2).sum()) * 4
        bends = int(np.maximum(self.cbend, 0).sum())
        piecewise = bends * 12 + int((self.cnt.astype(np.int64) ** 2).sum()) * 4      # corners + an offset each
        keep = self.base.keep
        kp = int(keep.sum())
        corners = int(g.nverts[keep].sum())
        fine = kp * 4 * 4 + corners * 4 + int(corners / 2.05) * 12 + int(self.base.kept_edge.sum()) * 8
        n = int((self.cnt.astype(np.int64) ** 2).sum())
        # Packed tighter: gate x, y, z and its two regions at 16+16+16+24+24 bits (10 B); per region its gate list
        # (3 B a gate, 18-bit index); per clique entry five 16-bit decayard lengths (all, road, swim, hostile to each
        # faction); bends at 6 B a corner (16-bit x, y, z offsets) plus a 2-byte count per entry.
        tight = self.G * 10 + int(self.cnt.sum()) * 3 + n * 10
        tight_piece = bends * 6 + n * 2
        return dict(coarse=coarse, piecewise=piecewise, fine=fine, bends=bends, straight_share=float(
            (self.cbend == 0).mean()), tight=tight, tight_piecewise=tight_piece)


# ------------------------------------------------------------------------------------------------ (b) corners

class CornerGraph:
    """Convex corners of the kept ground's outline, joined where the mesh walks straight between them."""

    def __init__(self, base, mesh, tol=3.0, cap=120.0, nudge=0.4, log=print):
        t0 = time.time()
        self.base, self.mesh = base, mesh
        g = base.g
        keep = base.keep
        # Boundary edges: a kept polygon's edge with no link to a kept polygon.
        src = np.repeat(np.arange(g.P), np.diff(g.lstart))
        linked = keep[g.nb] & keep[src]
        has = np.zeros(int(g.vstart[-1]), bool)
        has[g.vstart[src[linked]] + g.ledge[linked].astype(np.int64)] = True
        pid = np.repeat(np.arange(g.P), g.nverts)
        vi = np.arange(g.V)
        nxt = vi + 1
        nxt[g.vstart[1:] - 1] = g.vstart[:-1]
        bnd = keep[pid] & ~has
        a_i, b_i = vi[bnd], nxt[bnd]
        poly = pid[bnd]
        q = np.round(g.verts * 20).astype(np.int64)
        key = (q[:, 0] + 2 ** 20) * 2 ** 42 + (q[:, 1] + 2 ** 20) * 2 ** 21 + (q[:, 2] + 2 ** 20)
        ka, kb = key[a_i], key[b_i]
        # Winding: in world (x, y), is a polygon's interior on the left of its edges?
        v0 = g.verts[g.vstart[:-1]]
        v1 = g.verts[g.vstart[:-1] + 1]
        v2 = g.verts[g.vstart[:-1] + 2]
        cr = (v1[:, 0] - v0[:, 0]) * (v2[:, 1] - v0[:, 1]) - (v1[:, 1] - v0[:, 1]) * (v2[:, 0] - v0[:, 0])
        left = np.median(np.sign(cr[keep]))
        # Each boundary vertex: its incoming edge (ends there) and outgoing (starts there), matched by key.
        A = g.verts[a_i]
        B = g.verts[b_i]
        o_in = np.argsort(kb, kind="stable")
        o_out = np.argsort(ka, kind="stable")
        kin, kout = kb[o_in], ka[o_out]
        u_in, first_in = np.unique(kin, return_index=True)
        pos = np.searchsorted(kout, u_in)
        pos = np.minimum(pos, len(kout) - 1)
        ok = kout[pos] == u_in
        ei = o_in[first_in[ok]]          # an edge ending at the vertex
        eo = o_out[pos[ok]]              # an edge starting there
        V = B[ei]                        # the vertex
        din = B[ei] - A[ei]
        dout = B[eo] - A[eo]
        turn = left * (din[:, 0] * dout[:, 1] - din[:, 1] * dout[:, 0])
        nin = np.hypot(din[:, 0], din[:, 1]) + 1e-9
        nout = np.hypot(dout[:, 0], dout[:, 1]) + 1e-9
        sin = turn / (nin * nout)
        # Walkable ground on the left: a right turn (sin < 0) is a corner jutting into the ground (an obstacle's corner).
        corner = sin < -math.sin(math.radians(12))
        V, din, dout, P0, sinv = V[corner], din[corner], dout[corner], poly[ei[corner]], sin[corner]
        prevp, nextp = A[ei[corner]], B[eo[corner]]
        # Cluster: strongest turns first, others within tol (2D, and 3 yd of height) dropped.
        order = np.argsort(sinv)
        cell = np.floor(V[:, :2] / tol).astype(np.int64)
        grid = defaultdict(list)
        kept = []
        for i in order:
            cx, cy = cell[i]
            near = False
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    for j in grid.get((cx + dx, cy + dy), ()):
                        if abs(V[j, 2] - V[i, 2]) < 3 and math.hypot(V[j, 0] - V[i, 0], V[j, 1] - V[i, 1]) < tol:
                            near = True
                            break
                    if near:
                        break
                if near:
                    break
            if not near:
                grid[(cx, cy)].append(i)
                kept.append(i)
        kept = np.array(sorted(kept))
        V, din, dout, prevp, nextp = V[kept], din[kept], dout[kept], prevp[kept], nextp[kept]
        # Nudge each corner `nudge` yd into the ground (along the bisector, away from the obstacle), onto a polygon.
        ni = din[:, :2] / np.hypot(din[:, 0], din[:, 1])[:, None]
        no = dout[:, :2] / np.hypot(dout[:, 0], dout[:, 1])[:, None]
        bis = ni - no                    # away from the obstacle (either winding)
        nb_ = np.hypot(bis[:, 0], bis[:, 1])[:, None] + 1e-9
        bis = bis / nb_
        pt = V.copy()
        pt[:, :2] += nudge * bis
        gi, snapped = mesh.nearest(pt, ext=(0.6, 2.0, 0.6))
        good = (gi >= 0)
        good[good] &= keep[gi[good]]
        self.pt = snapped[good]
        self.poly = gi[good]
        self.prev = prevp[good][:, :2]
        self.next = nextp[good][:, :2]
        self.N = len(self.pt)
        log("  corners tol=%.0f: %d boundary edges, %d turning corners, %d after clustering, %d on the mesh (%.0fs)" % (
            tol, len(a_i), int(corner.sum()), len(kept), self.N, time.time() - t0))
        self.cap, self.tol = cap, tol
        self.edges(log)
        self.time = time.time() - t0

    def taut(self, i, others):
        """Is the line from corner i to each of `others` (index array) tangent at i (both its outline neighbours on
        one side of it)?"""
        p = self.pt[i, :2]
        d = self.pt[others, :2] - p
        a = self.prev[i] - p
        b = self.next[i] - p
        sa = d[:, 0] * a[1] - d[:, 1] * a[0]
        sb = d[:, 0] * b[1] - d[:, 1] * b[0]
        return sa * sb >= 0

    def edges(self, log):
        t0 = time.time()
        cap = self.cap
        cell = np.floor(self.pt[:, :2] / cap).astype(np.int64)
        buckets = defaultdict(list)
        for i, (cx, cy) in enumerate(cell):
            buckets[(cx, cy)].append(i)
        buckets = {k: np.array(v) for k, v in buckets.items()}
        cand_a, cand_b = [], []
        for i in range(self.N):
            cx, cy = cell[i]
            near = np.concatenate([buckets.get((cx + dx, cy + dy), np.zeros(0, int)) for dx in (-1, 0, 1)
                                   for dy in (-1, 0, 1)])
            near = near[near > i]
            if not len(near):
                continue
            d = np.hypot(*(self.pt[near, :2] - self.pt[i, :2]).T)
            near = near[(d <= cap) & (d > 0.5)]
            if not len(near):
                continue
            near = near[self.taut(i, near)]
            if not len(near):
                continue
            # taut at the other end too
            p = self.pt[near, :2]
            d = self.pt[i, :2] - p
            a = self.prev[near] - p
            b = self.next[near] - p
            ok = (d[:, 0] * a[:, 1] - d[:, 1] * a[:, 0]) * (d[:, 0] * b[:, 1] - d[:, 1] * b[:, 0]) >= 0
            near = near[ok]
            cand_a.append(np.full(len(near), i))
            cand_b.append(near)
        ca = np.concatenate(cand_a) if cand_a else np.zeros(0, int)
        cb = np.concatenate(cand_b) if cand_b else np.zeros(0, int)
        t1 = time.time()
        res = np.zeros((0, 17), np.float32)
        out = []
        for k in range(0, len(ca), 2_000_000):
            a, b = ca[k:k + 2_000_000], cb[k:k + 2_000_000]
            out.append(self.mesh.raycast(self.poly[a], self.pt[a], self.poly[b], self.pt[b]))
        res = np.concatenate(out) if out else res
        hit = res[:, 0] > 0
        self.ea, self.eb, self.ecls = ca[hit], cb[hit], res[hit, 1:]
        self.cands = len(ca)
        log("  corner edges cap=%.0f: %d taut candidates, %d on the mesh (%.0fs pairs, %.0fs raycasts)" % (
            cap, len(ca), int(hit.sum()), t1 - t0, time.time() - t1))
        self.build_csr()

    def build_csr(self):
        L = self.ecls.sum(1)
        swim = self.ecls[:, [c for c in range(16) if c & C_SWIM]].sum(1)
        w = L + 0.5 * swim
        src = np.concatenate([self.ea, self.eb])
        dst = np.concatenate([self.eb, self.ea])
        ww = np.concatenate([w, w])
        o = np.argsort(src, kind="stable")
        st = np.zeros(self.N + 1, np.int64)
        np.add.at(st, src + 1, 1)
        self.cstart, self.cto, self.cw = np.cumsum(st), i32(dst[o]), f32(ww[o])
        self.xy = f32(self.pt[:, :2])
        self.grid = defaultdict(list)
        for i, (x, y) in enumerate(self.pt[:, :2]):
            self.grid[(int(x // self.cap), int(y // self.cap))].append(i)

    def visible(self, poly, p, reverse=False):
        """Corners within cap a straight line from point p (on poly) reaches: (indices, costs)."""
        cx, cy = int(p[0] // self.cap), int(p[1] // self.cap)
        near = np.array([j for dx in (-1, 0, 1) for dy in (-1, 0, 1) for j in self.grid.get((cx + dx, cy + dy), ())],
                        np.int64)
        if not len(near):
            return near, np.zeros(0)
        d = np.hypot(*(self.pt[near, :2] - np.asarray(p[:2])).T)
        near = near[d <= self.cap]
        n = len(near)
        if not reverse:
            r = self.mesh.raycast(np.full(n, poly), np.tile(p, (n, 1)), self.poly[near], self.pt[near])
        else:
            r = self.mesh.raycast(self.poly[near], self.pt[near], np.full(n, poly), np.tile(p, (n, 1)))
        ok = r[:, 0] > 0
        L = r[ok, 1:].sum(1)
        S = r[ok][:, 1:][:, [c for c in range(16) if c & C_SWIM]].sum(1)
        return near[ok], L + 0.5 * S

    def route(self, sp, s, tp, t):
        direct = self.mesh.raycast([sp], [s], [tp], [t])[0]
        best = None
        if direct[0] > 0:
            L = direct[1:].sum()
            best = (L + 0.5 * direct[1:][[c for c in range(16) if c & C_SWIM]].sum(), L, L, np.array([s, t]))
        si, sc = self.visible(sp, s)
        ti, tc = self.visible(tp, t, reverse=True)
        if len(si) and len(ti):
            dist = np.zeros(self.N, np.float32)
            pred = np.zeros(self.N, np.int32)
            self.mesh.lib.ng_search(self.N, LL(self.cstart), I(self.cto), F(self.cw), F(self.xy), len(si),
                                    I(i32(si)), F(f32(sc)), None, len(ti), I(i32(ti)), float(t[0]), float(t[1]), 1.0,
                                    F(dist), I(pred))
            tot = dist[ti] + tc
            k = int(np.argmin(tot))
            if tot[k] < 1e29 and (best is None or tot[k] < best[0]):
                chain = [int(ti[k])]
                while pred[chain[-1]] >= 0:
                    chain.append(int(pred[chain[-1]]))
                pts = np.vstack([s, self.pt[chain[::-1]], t])
                L = path_len(pts)
                best = (float(tot[k]), L, L, pts)
        return best

    def sizes(self):
        coarse = self.N * (3 * 4 + 4) + len(self.ea) * 2 * 4 + len(self.ea) * 4   # corners; edges (a, b, weight)
        return dict(coarse=coarse, piecewise=0, fine=0, bends=0, straight_share=1.0)


# ------------------------------------------------------------------------------------------------ the trial

def sample_pairs(base, n=500, lo=150.0, hi=1500.0, seed=20261212):
    """n random pairs of kept polygons on the main mesh piece (mesh links only), lo..hi yd apart (2D)."""
    rng = random.Random(seed)
    g = base.g
    lab = base.lab
    main = np.bincount(lab[base.keep]).argmax()
    cand = np.nonzero(base.keep & (lab == main) & ~base.swim)[0]
    out = []
    while len(out) < n:
        a, b = int(cand[rng.randrange(len(cand))]), int(cand[rng.randrange(len(cand))])
        d = math.hypot(*(g.centre[a, :2] - g.centre[b, :2]))
        if lo <= d <= hi:
            out.append((a, b))
    return out


def trial(instance, log=print):
    g = graph.Graph(instance)
    base = Base(instance, g)
    mesh = Mesh(instance, exclude=np.nonzero(~base.keep)[0])
    mesh.set_class(base.cls())
    pairs = sample_pairs(base)
    s = g.centre[[a for a, _ in pairs]]
    t = g.centre[[b for _, b in pairs]]
    t0 = time.time()
    ref, _ = mesh.paths([a for a, _ in pairs], s, [b for _, b in pairs], t)
    log("  Detour findPath on %d pairs: %d reached (%.1fs)" % (len(pairs), int((ref[:, 2] > 0).sum()), time.time() - t0))
    results = {}
    builders = [("region full r=20", lambda: RegionGraph(base, mesh, 20.0, log=log)),
                ("region zone r=30", lambda: RegionGraph(base, mesh, 30.0, key="zone", log=log)),
                ("region zone r=45", lambda: RegionGraph(base, mesh, 45.0, key="zone", log=log)),
                ("region zone r=60", lambda: RegionGraph(base, mesh, 60.0, key="zone", log=log)),
                ("corner tol=3 cap=120", lambda: CornerGraph(base, mesh, 3.0, 120.0, log=log)),
                ("corner tol=3 cap=60", lambda: CornerGraph(base, mesh, 3.0, 60.0, log=log))]
    if len(sys.argv) > 3:
        builders = [b for b in builders if b[0].startswith(sys.argv[3])]
    for name, make in builders:
        G = make()
        rows = []
        t1 = time.time()
        for k, (a, b) in enumerate(pairs):
            if ref[k, 2] <= 0:
                continue
            q0 = time.time()
            r = G.route(a, s[k], b, t[k])
            ms = (time.time() - q0) * 1000
            if r is None:
                rows.append(dict(k=k, ok=0, ref=float(ref[k, 0]), ms=ms))
                continue
            off = off_mesh(mesh, r[3]) if r[3] is not None else 0.0
            rows.append(dict(k=k, ok=1, ref=float(ref[k, 0]), drawn=r[1], piece=r[2], off=off, ms=ms))
        okr = [x for x in rows if x["ok"]]
        rat = np.array([x["drawn"] / max(x["ref"], 1) for x in okr])
        prat = np.array([x["piece"] / max(x["ref"], 1) for x in okr])
        sz = G.sizes()
        summary = dict(name=name, built_s=G.time, routed=len(okr), failed=len(rows) - len(okr),
                       ratio_median=float(np.median(rat)), ratio_p95=float(np.percentile(rat, 95)),
                       piece_median=float(np.median(prat)), piece_p95=float(np.percentile(prat, 95)),
                       off_paths=int(sum(1 for x in okr if x["off"] > 1.0)), off_max=float(max(x["off"] for x in okr)),
                       ms_median=float(np.median([x["ms"] for x in rows])), sizes=sz,
                       vertices=int(getattr(G, "G", getattr(G, "N", 0))),
                       edges=int(len(G.cto)), query_s=time.time() - t1)
        if hasattr(G, "R"):
            summary["regions"] = G.R
        if hasattr(G, "cands"):
            summary["candidates"] = G.cands
        log("  %s: %s" % (name, json.dumps(summary)))
        results[name] = dict(summary=summary, rows=rows)
        del G
    with open(os.path.join(graph.CACHE, "trial_%d.json" % instance), "w") as f:
        json.dump(dict(pairs=len(pairs), reached=int((ref[:, 2] > 0).sum()),
                       results={k: v["summary"] for k, v in results.items()},
                       rows={k: v["rows"] for k, v in results.items()}), f)
    mesh.close()


def off_ground(mesh, xy, step=1.0, half=1.0, skip=()):
    """Yards of a 2D polyline (world x, y) more than `half` yd (ground plane) from any polygon of the mesh, at any
    height: the like-for-like measure for lines with no heights (the addon's). Legs whose index is in `skip` (jumps:
    lifts, portals, drops) count none."""
    xy = np.asarray(xy, np.float64)[:, :2]
    if len(xy) < 2:
        return 0.0
    samp, seg = [], []
    for k in range(len(xy) - 1):
        if k in skip:
            continue
        a, b = xy[k], xy[k + 1]
        L = math.hypot(b[0] - a[0], b[1] - a[1])
        if L < 0.01:
            continue
        n = max(1, int(L / step))
        tt = (np.arange(n) + 0.5) / n
        samp.append(a + (b - a) * tt[:, None])
        seg.append(np.full(n, L / n))
    if not samp:
        return 0.0
    S = np.vstack(samp)
    S3 = np.column_stack([S, np.zeros(len(S))])
    W = np.concatenate(seg)
    miss = ~mesh.onmesh(S3, half, 5000.0)
    return float(W[miss].sum())


def off_mesh(mesh, pts, step=1.0):
    """Yards of a polyline (world xyz) off the mesh. A leg the mesh walks straight (raycast from the polygon under its
    start reaches its end) counts none; the rest is sampled every `step` yd: a sample with no polygon within 0.5 yd
    (2D) and 40 yd of height of the leg's line there counts as off (a leg's straight line is no guide to the ground's
    height over a hill)."""
    pts = np.asarray(pts, np.float64)
    if len(pts) < 2:
        return 0.0
    gi, _ = mesh.nearest(pts, ext=(0.5, 3.0, 0.5))
    a_, b_ = pts[:-1], pts[1:]
    ok = (gi[:-1] >= 0) & (gi[1:] >= 0)
    r = np.zeros((len(a_), 17), np.float32)
    idx = np.nonzero(ok)[0]
    if len(idx):
        r[idx] = mesh.raycast(gi[:-1][idx], a_[idx], np.full(len(idx), -1), b_[idx])
    bad = [k for k in range(len(a_)) if not (r[k, 0] > 0 or
                                            math.hypot(b_[k, 0] - a_[k, 0], b_[k, 1] - a_[k, 1]) < 0.05)]
    samp, seg = [], []
    for k in bad:
        a, b = a_[k], b_[k]
        L = math.hypot(b[0] - a[0], b[1] - a[1])
        n = max(1, int(L / step))
        tt = (np.arange(n) + 0.5) / n
        samp.append(a + (b - a) * tt[:, None])
        seg.append(np.full(n, L / n))
    if not samp:
        return 0.0
    S = np.vstack(samp)
    W = np.concatenate(seg)
    miss = ~mesh.onmesh(S, 0.5, 40.0)
    return float(W[miss].sum())


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "base":
        main_base()
    elif cmd == "trial":
        trial(int(sys.argv[2]) if len(sys.argv) > 2 else 0)
    else:
        print(__doc__)
