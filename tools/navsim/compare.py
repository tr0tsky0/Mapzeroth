"""Check Mapzeroth's walking (RoadNet, Blocked.lua, roads and trails) against a window's walk field (build.py).

    python tools/navsim/compare.py stv [workers] [pairs]

Three checks, all inside the window's zone (ZONES below), written to tools/navsim/<name>_report.txt:

1. Lines: every road and trail, sampled every STEP yd, each step walked on the field (a local search, at most
   LINE_DETOUR times the step). A step with no such walk is a spot where our line runs over something the field
   can't walk: a cliff, a wall, a bridge end.
2. Node walks: every pair of nodes within MAX_PAIR yd, RoadNet's way (Fastest) against the field's.
3. Sampled walks: random pairs of ground spots, the same.

A walk is flagged when the two disagree by a lot (SHORT, LONG below). Where ours is shorter (or the field has no
way), its line is walked as in check 1 to find the spot it goes through. Where the field's is shorter (or we have
no way), the stretches of its line over our blocked ground are the spots: ground we block that the field walks.
Spots are grouped by 100 yd and listed with the number of walks through each, in the zone's map coordinates.
"""
import json
import math
import multiprocessing as mp
import os
import random
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
for p in (HERE, os.path.join(TOOLS, "roads"), TOOLS, os.path.join(REPO, "tests")):
    sys.path.insert(0, p)

import nav                   # noqa: E402

CACHE = os.path.join(HERE, "cache")
# name: (zone area ids the checks keep to, the zone's uiMap for coordinates, neighbours' uiMaps)
ZONES = {"stv": ([33], 1434, [1431])}
ZONES["stv45"] = ZONES["stv"]
# zones checked on a continent mesh only (NAVSIM_ENGINE=detour NAVSIM_MESH=w0 / w1)
ZONES.update({"elwynn": ([12], 1429, []), "westfall": ([40], 1436, []), "duskwood": ([10], 1431, []),
              "redridge": ([44], 1433, []), "lochmodan": ([38], 1432, []), "durotar": ([14], 1411, []),
              "ashenvale": ([331], 1440, [])})
STEP = 12.0          # yd between samples along a line
LINE_DETOUR = 4.0    # a step's walk may be this many times its length (plus 20 yd) before it counts as no way
MAX_PAIR = 2000.0    # yd: node pairs further apart aren't checked
SHORT = 0.85         # ours under this times the field's (and 150 yd under): ours goes through something
LONG = 1.35          # ours over this times the field's (and 250 yd over): we miss a way
GRID = 200.0         # yd: sampled spots, one per grid square of ground


class Lite:
    """nav.Field's query parts, memory-mapped from build.py's arrays."""
    def __init__(self, name):
        d = os.path.join(CACHE, name)
        meta = json.load(open(os.path.join(d, "meta.json")))
        self.meta = meta
        self.H, self.W, self.x_top, self.y_left = meta["H"], meta["W"], meta["x_top"], meta["y_left"]
        for n in ("top", "walk", "link", "lab", "swim"):
            setattr(self, n, np.load(os.path.join(d, n + ".npy"), mmap_mode="r"))
        # the main piece: the one with the most dry ground (at 45 degrees the sea is a piece of its own, bigger)
        lab = np.asarray(self.lab)
        dry = lab[np.asarray(self.walk) & ~np.asarray(self.swim)]
        self.main = int(np.bincount(dry).argmax())
        del lab, dry
        nav.CS = meta["cs"]
    cell = nav.Field.cell
    world = nav.Field.world
    astar = nav.Field.astar

    def tops(self, x, y, radius=3.0):
        """Main-piece tops round a world point: [(id, z, distance yd)]."""
        r0, c0 = self.cell(x, y)
        rad = int(math.ceil(radius / nav.CS))
        out = []
        for r in range(max(0, r0 - rad), min(self.H, r0 + rad + 1)):
            for c in range(max(0, c0 - rad), min(self.W, c0 + rad + 1)):
                col = r * self.W + c
                for k in range(nav.K):
                    if self.walk[col, k] and self.lab[col, k] == self.main:
                        out.append((col * nav.K + k, float(self.top[col, k]),
                                    math.hypot(r - r0, c - c0) * nav.CS))
        return out


# ------------------------------------------------------------------ headless addon
LUA_EXPORT = """
local x0, x1, y0, y1 = ...
local function inbox(x, y) return x >= x0 and x <= x1 and y >= y0 and y <= y1 end
local lines = {}
for _, line in ipairs(addon.RoadData[INST]) do
    local flat = {}
    for k = 1, #line - 1, 2 do flat[#flat + 1] = line[k]; flat[#flat + 1] = line[k + 1] end
    lines[#lines + 1] = { kind = "road", pts = flat }
end
local DIGIT = {}
local digits = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
for i = 1, #digits do DIGIT[digits:byte(i)] = i - 1 end
local function numbers(str)
    local nums, pos = {}, 1
    while pos <= #str do
        local v, mul = 0, 1
        while true do
            local d = DIGIT[str:byte(pos)]; pos = pos + 1
            if d >= 32 then v = v + (d - 32) * mul; mul = mul * 32 else v = v + d * mul; break end
        end
        nums[#nums + 1] = v
    end
    return nums
end
local b = addon.RoadBlocked
for _, str in ipairs(addon.RoadTrails and addon.RoadTrails[INST] or {}) do
    local n = numbers(str)
    local r, c = n[1], n[2]
    local flat = { b.origin - (r + 0.5) * b.cell, b.origin - (c + 0.5) * b.cell }
    for i = 3, #n - 1, 2 do
        local dr, dc = n[i], n[i + 1]
        r = r + (dr % 2 == 0 and dr / 2 or -(dr + 1) / 2)
        c = c + (dc % 2 == 0 and dc / 2 or -(dc + 1) / 2)
        flat[#flat + 1] = b.origin - (r + 0.5) * b.cell; flat[#flat + 1] = b.origin - (c + 0.5) * b.cell
    end
    lines[#lines + 1] = { kind = "trail", pts = flat }
end
local keep = {}
for _, l in ipairs(lines) do
    local p = l.pts
    for k = 1, #p - 1, 2 do if inbox(p[k], p[k + 1]) then keep[#keep + 1] = l; break end end
end
addon.World:Build()
local nodes = {}
addon.World:ForEachNode(function(n)
    local x, y, cont = addon.TravelGraph.WorldPosition(n)
    if x and cont == INST and inbox(x, y) then nodes[#nodes + 1] = { id = n.id, x = x, y = y, node = n } end
end)
return keep, nodes
"""

LUA_ROUTE = """
return function(ax, ay, bx, by)
    local k = addon.RoadNet.MODES.fastest
    local len, straight, pts, noWay = addon.RoadNet:Route(INST, ax, ay, bx, by, k)
    local flat = {}
    for _, q in ipairs(pts or {}) do flat[#flat + 1] = q.x; flat[#flat + 1] = q.y end
    if not len and not noWay then len = straight end
    return len or -1, flat
end
"""

LUA_BETWEEN = """
return function(a, b)
    local len, straight, pts, _, _, noWay = addon.RoadNet:Between(a, b, addon.RoadNet.MODES.fastest)
    local flat = {}
    for _, q in ipairs(pts or {}) do flat[#flat + 1] = q.x; flat[#flat + 1] = q.y end
    if not len and not noWay then len = straight or -2 end     -- -2: not measured (indoors, a city's own map)
    return len or -1, flat, noWay and 1 or 0
end
"""

LUA_BLOCKED = "return function(x, y) return addon.RoadNet:BlockedAt(INST, x, y) and 1 or 0 end"


def runtime():
    """The addon, headless. NAVSIM_BLOCKED=<path> / NAVSIM_ROADS=<path>: a Blocked.lua / Roads.lua to use instead of the
    shipped one (a trial, or the old one to compare with)."""
    import harness
    lua = harness.new_runtime()
    lua.execute(harness.PRELUDE)
    for env in ("NAVSIM_BLOCKED", "NAVSIM_ROADS"):      # NAVSIM_ROADS: a Roads.lua the same way
        alt = os.environ.get(env)
        if alt:
            lua.eval("function(src) local f = assert(loadstring(src)); f('Mapzeroth', addon); addon.RoadNet:Reset() end")(
                open(alt, encoding="utf-8").read())
    return lua


def flat_pairs(t):
    v = list(t.values()) if t is not None else []
    return list(zip(v[0::2], v[1::2]))


# ------------------------------------------------------------------ field walks (workers)
DETOUR = os.environ.get("NAVSIM_ENGINE") == "detour"
HOME = {"stv": (-11313.0, -370.0, 66.0)}     # a spot on each window's main ground: Detour walks must reach it


def make_field(name):
    """The window's field: build.py's numpy field, or with NAVSIM_ENGINE=detour the Detour navmesh (detour.py)."""
    if not DETOUR:
        return Lite(name)
    import detour
    import quads
    mesh = os.environ.get("NAVSIM_MESH", name)          # NAVSIM_MESH=w0: a continent mesh
    F = detour.DtField(mesh, None)
    q = quads.load(F.meta["instance"])

    def ground(x, y):
        r, c = int((quads.ORIGIN - x) // quads.SP) - q["q0r"], int((quads.ORIGIN - y) // quads.SP) - q["q0c"]
        if 0 <= r < q["ground"].shape[0] and 0 <= c < q["ground"].shape[1]:
            return float(q["ground"][r, c])
        return float("nan")
    F.ground = ground
    cov = os.path.join(detour.CACHE, mesh + "_dt", "cover.npz")
    if os.path.exists(cov) and mesh not in HOME:      # main ground: the mesh's cover (reached from our nodes)
        z = np.load(cov)
        F.cover, F.cover_r0, F.cover_c0 = z["cover"], int(z["r0"]), int(z["c0"])
    else:
        base = name[:-2] if name.endswith("45") else name
        F.home = F.snap(*HOME[base])[:3]
    return F


def init(name):
    init.F = make_field(name)


def snap_chain(F, pts):
    """Each point's top: the first the one nearest the ground (lowest within 3 yd of the lowest), then the one
    nearest the previous top's height. None where no main-piece top is within 3 yd."""
    out, prev = [], None
    for x, y in pts:
        t = F.tops(x, y)
        if not t:
            out.append(None)
            continue
        if prev is None:
            low = min(z for _, z, _ in t)
            best = min((v for v in t if v[1] <= low + 3), key=lambda v: v[2])
        else:
            best = min(t, key=lambda v: abs(v[1] - prev) + v[2] * 0.2)
        prev = best[1]
        out.append(best)
    return out


def walk_line(F, pts):
    """Sample a polyline every STEP yd and walk each step on the field: [(x, y, reason)] of failed steps."""
    samp = []
    for (ax, ay), (bx, by) in zip(pts, pts[1:]):
        d = math.hypot(bx - ax, by - ay)
        n = max(1, int(d // STEP))
        for i in range(n):
            samp.append((ax + (bx - ax) * i / n, ay + (by - ay) * i / n))
    samp.append(pts[-1])
    tops = snap_chain(F, samp)
    bad = []
    for i in range(len(samp) - 1):
        a, b = tops[i], tops[i + 1]
        mx, my = (samp[i][0] + samp[i + 1][0]) / 2, (samp[i][1] + samp[i + 1][1]) / 2
        if a is None or b is None:
            bad.append((mx, my, "off"))
            continue
        d = math.dist(samp[i], samp[i + 1])
        path, _ = F.astar(a[0], b[0], limit=60000, max_cost=LINE_DETOUR * d + 20)
        if path is None:
            bad.append((mx, my, "dz %+.0f" % (b[1] - a[1])))
    return bad


def job_line(args):
    i, pts = args
    if DETOUR:
        return i, init.F.walk_line(pts, STEP, LINE_DETOUR)
    return i, walk_line(init.F, pts)


def field_walk(F, a, b):
    """(length yd, swum yd, smoothed points) of the field's cheapest way between two snapped spots, or None."""
    best = None
    for ta in a:
        for tb in b:
            path, _ = F.astar(ta[0], tb[0], limit=6_000_000)
            if not path:
                continue
            swum = sum(math.dist(p[:2], q[:2]) for p, q in zip(path, path[1:]) if q[3])
            sm = nav.smooth(F, path)
            L = nav.length(sm) + ta[2] + tb[2]
            cost = L + (nav.SWIM_COST - 1) * swum
            if best is None or cost < best[0]:
                best = (cost, L, swum, sm)
    return best


def floors(F, x, y):
    """Up to 3 floors near a spot with no height (a node): the nearest top of each 3-yd band within 6 yd of the
    nearest band, searched to 20 yd."""
    t = F.tops(x, y, 20)
    bands = {}
    for v in t:
        band = int(v[1] // 3)
        if band not in bands or v[2] < bands[band][2]:
            bands[band] = v
    if not bands:
        return []
    near = min(v[2] for v in bands.values())
    return sorted((v for v in bands.values() if v[2] <= near + 6), key=lambda v: v[2])[:3]


def job_pair(args):
    key, a, b, ours, ours_pts = args
    F = init.F
    fl = F.floors if DETOUR else (lambda x, y: floors(F, x, y))
    fa = [a[2]] if len(a) > 2 else fl(*a[:2])
    fb = [b[2]] if len(b) > 2 else fl(*b[:2])
    if not fa or not fb:
        return key, dict(field=None, why="no floor")
    if DETOUR:
        w = F.walk(fa, fb)
        w = None if w is None else (None,) + tuple(w)
    else:
        w = field_walk(F, fa, fb)
    res = dict(ours=ours, field=None if w is None else w[1], swum=None if w is None else w[2])
    if w is not None:
        res["field_pts"] = [(round(p[0], 1), round(p[1], 1)) for p in w[3]]
    # Ours shorter than the field allows (or the field has no way): walk our line to find the spot.
    if ours > 0 and (w is None or (ours < SHORT * w[1] and w[1] - ours > 150)):
        line = [a[:2]] + list(ours_pts) + [b[:2]]
        res["ours_bad"] = F.walk_line(line, STEP, LINE_DETOUR) if DETOUR else walk_line(F, line)
    return key, res


# ------------------------------------------------------------------ main
def main(name, workers, npairs):
    import harness
    import dump_geometry
    import quads
    import audit_detours
    t0 = time.time()
    F = make_field(name)
    ty0, ty1, tx0, tx1 = F.meta["tiles"]
    T = 1600 / 3
    O = 32 * T
    box = (O - (ty1 + 1) * T, O - ty0 * T, O - (tx1 + 1) * T, O - tx0 * T)
    areas, ui, neighbours = ZONES[name]
    bounds = dump_geometry.map_bounds()

    def mapxy(x, y):
        for m in [ui] + neighbours:
            b = bounds[m]
            mx, my = (b[3] - y) / (b[3] - b[1]) * 100, (b[2] - x) / (b[2] - b[0]) * 100
            if 0 <= mx <= 100 and 0 <= my <= 100:
                return m, mx, my
        return None, 0, 0

    # the zone's ground, by quad
    q = quads.load(F.meta["instance"])
    z_of = audit_detours.zone_of_area()
    ids = np.unique(q["area"])
    zone_ids = [int(i) for i in ids if z_of.get(int(i), int(i)) in areas]
    inzone_q = np.isin(q["area"], zone_ids)

    def quad(x, y):
        return int((quads.ORIGIN - x) // quads.SP) - q["q0r"], int((quads.ORIGIN - y) // quads.SP) - q["q0c"]

    def in_zone(x, y):
        r, c = quad(x, y)
        return 0 <= r < inzone_q.shape[0] and 0 <= c < inzone_q.shape[1] and bool(inzone_q[r, c])

    lua = runtime()
    # place nodes as dump_geometry does: the game's own map table
    setup = dump_geometry.LUA.split("addon.World:Build()")[0]
    lua.execute(setup, lua.table_from({m: lua.table_from([lua.table_from(list(r)) for r in rows])
                                       for m, rows in dump_geometry.whole_map(bounds).items()}))
    lua.execute("INST = %d" % F.meta["instance"])     # the continent: every snippet below reads it
    lines, nodes = lua.execute(LUA_EXPORT, *box)
    route = lua.execute(LUA_ROUTE)
    between = lua.execute(LUA_BETWEEN)
    blocked_at = lua.execute(LUA_BLOCKED)
    lines = [(l["kind"], flat_pairs(l["pts"])) for l in lines.values()]
    nodes = [dict(id=n["id"], x=n["x"], y=n["y"], node=n["node"]) for n in nodes.values()]
    nodes = [n for n in nodes if in_zone(n["x"], n["y"])]
    print("%d lines, %d nodes in the zone (%.0fs)" % (len(lines), len(nodes), time.time() - t0), flush=True)

    # 1. lines: the stretches of each inside the zone
    pieces = []
    for kind, pts in lines:
        cur = []
        for p in pts:
            if in_zone(*p):
                cur.append(p)
            elif cur:
                if len(cur) > 1:
                    pieces.append((kind, cur))
                cur = []
        if len(cur) > 1:
            pieces.append((kind, cur))

    # 2. node pairs
    jobs = []
    for i, a in enumerate(nodes):
        for b in nodes[i + 1:]:
            if math.hypot(a["x"] - b["x"], a["y"] - b["y"]) <= MAX_PAIR:
                L, pts, noway = between(a["node"], b["node"])
                if L == -2:
                    continue
                jobs.append(("node %s|%s" % (a["id"], b["id"]), (a["x"], a["y"]), (b["x"], b["y"]), L,
                             flat_pairs(pts)))
    print("%d node pairs (%.0fs)" % (len(jobs), time.time() - t0), flush=True)

    # 3. sampled ground spots: one per GRID square, a main-piece top on the ground (not swum, not a roof), open on ours
    rng = random.Random(1)
    spots = []
    for gx in np.arange(box[0] + GRID / 2, box[1], GRID):
        for gy in np.arange(box[2] + GRID / 2, box[3], GRID):
            for _ in range(6):
                x, y = gx + rng.uniform(-GRID / 3, GRID / 3), gy + rng.uniform(-GRID / 3, GRID / 3)
                if not in_zone(x, y) or blocked_at(x, y):     # a spot open on our map too: our walks start there
                    continue
                r, c = quad(x, y)
                ground = q["ground"][r, c]
                if DETOUR:
                    sn = F.snap(x, y, float(ground), (1.5, 4.0, 1.5))
                    if sn and not sn[3] and F.on_main(sn):
                        spots.append((x, y, sn))
                        break
                    continue
                t = [v for v in F.tops(x, y, 1.5) if abs(v[1] - ground) < 4]
                t = [v for v in t if not F.swim[v[0] // nav.K, v[0] % nav.K]]
                if t:
                    spots.append((x, y, min(t, key=lambda v: v[2])))
                    break
    pairs = [(a, b) for i, a in enumerate(spots) for b in spots[i + 1:] if 300 <= math.dist(a[:2], b[:2]) <= 1500]
    rng.shuffle(pairs)
    for a, b in pairs[:npairs]:
        L, pts = route(a[0], a[1], b[0], b[1])
        jobs.append(("spot %.0f,%.0f|%.0f,%.0f" % (a[0], a[1], b[0], b[1]), a, b, L, flat_pairs(pts)))
    print("%d spots, %d sampled pairs (%.0fs)" % (len(spots), min(npairs, len(pairs)), time.time() - t0), flush=True)

    results, line_bad = {}, []
    with mp.Pool(workers, initializer=init, initargs=(name,)) as pool:
        for i, bad in pool.imap_unordered(job_line, list(enumerate(p for _, p in pieces)), chunksize=4):
            line_bad += [(x, y, why, pieces[i][0]) for x, y, why in bad]
        print("lines walked: %d failed steps (%.0fs)" % (len(line_bad), time.time() - t0), flush=True)
        for n, (key, res) in enumerate(pool.imap_unordered(job_pair, jobs, chunksize=2)):
            results[key] = res
            if (n + 1) % 100 == 0:
                print("  %d/%d walks (%.0fs)" % (n + 1, len(jobs), time.time() - t0), flush=True)

    # flag and find spots
    through, missed = {}, {}
    flagged = []

    def add(d, x, y, key, note=""):
        g = (round(x / 100) * 100, round(y / 100) * 100)
        e = d.setdefault(g, dict(keys=set(), pts=[], notes=set()))
        e["keys"].add(key)
        e["pts"].append((x, y))
        if note:
            e["notes"].add(note)

    for key, r in results.items():
        ours, fl = r.get("ours", -1), r.get("field")
        kind = None
        if ours is None or fl is None and ours is not None and ours < 0:
            continue
        if fl is None and ours > 0:
            kind = "field: no way"
        elif ours < 0 and fl is not None:
            kind = "ours: no way"
        elif fl is not None and ours > 0 and ours < SHORT * fl and fl - ours > 150:
            kind = "ours shorter"
        elif fl is not None and ours > LONG * fl and ours - fl > 250:
            kind = "ours longer"
        if not kind:
            continue
        flagged.append((key, kind, ours, fl, r.get("swum")))
        if kind in ("field: no way", "ours shorter"):
            for x, y, why in r.get("ours_bad", []):
                add(through, x, y, key, why)
        else:
            pts = r.get("field_pts") or []
            for (ax, ay), (bx, by) in zip(pts, pts[1:]):
                n = max(1, int(math.hypot(bx - ax, by - ay) // 8))
                for i in range(n):
                    x, y = ax + (bx - ax) * i / n, ay + (by - ay) * i / n
                    if blocked_at(x, y):
                        add(missed, x, y, key)

    def fmt(x, y):
        m, mx, my = mapxy(x, y)
        return "%s %.1f,%.1f (world %.0f,%.0f)" % ({1434: "STV", 1431: "Duskwood"}.get(m, m), mx, my, x, y)

    out = []
    w = out.append
    stats = {}
    for _, kind, *_ in flagged:
        stats[kind] = stats.get(kind, 0) + 1
    w(("Detour navmesh, " if DETOUR else "") + "navsim %s: slope %.0f deg, climb %.1f yd, %.1f yd columns; Fastest routes" % (
        name, F.meta["slope"], F.meta["climb"], F.meta["cs"]))
    w("%d lines (%d stretches in the zone), %d node pairs, %d sampled pairs; flagged: %s" % (
        len(lines), len(pieces), sum(1 for k in results if k.startswith("node")),
        sum(1 for k in results if k.startswith("spot")), stats))
    w("")
    w("== 1. Our lines over ground the field can't walk (grouped by 100 yd; steps that failed) ==")
    groups = {}
    for x, y, why, kind in line_bad:
        g = (round(x / 100) * 100, round(y / 100) * 100)
        groups.setdefault(g, []).append((x, y, why, kind))
    for g, v in sorted(groups.items(), key=lambda kv: -len(kv[1])):
        x, y = np.mean([p[0] for p in v]), np.mean([p[1] for p in v])
        w("%3d  %s  %s  %s" % (len(v), fmt(x, y), sorted({p[3] for p in v}), sorted({p[2] for p in v})[:4]))
    w("")
    w("== 2. Our walks going through something (ours shorter, or the field has no way): spots on our line ==")
    for g, e in sorted(through.items(), key=lambda kv: -len(kv[1]["keys"])):
        x, y = np.mean([p[0] for p in e["pts"]]), np.mean([p[1] for p in e["pts"]])
        w("%3d walks  %s  %s" % (len(e["keys"]), fmt(x, y), sorted(e["notes"])[:3]))
    w("")
    w("== 3. Ways we miss (ours longer, or we have no way): blocked ground the field walks across ==")
    for g, e in sorted(missed.items(), key=lambda kv: -len(kv[1]["keys"])):
        x, y = np.mean([p[0] for p in e["pts"]]), np.mean([p[1] for p in e["pts"]])
        w("%3d walks  %s" % (len(e["keys"]), fmt(x, y)))
    w("")
    w("== Flagged walks ==")
    for key, kind, ours, fl, swum in sorted(flagged, key=lambda f: f[1]):
        _, ends = key.split(" ", 1)
        w("%-14s %-60s ours %7s  field %7s  swum %s" % (kind, ends, "%.0f" % ours if ours > 0 else "-",
                                                        "%.0f" % fl if fl else "-", "%.0f" % swum if swum else "0"))
    path = os.path.join(HERE, "%s_report.txt" % (name + os.environ.get("NAVSIM_TAG", "")))
    open(path, "w", newline="\n", encoding="utf-8").write("\n".join(out) + "\n")
    os.makedirs(os.path.join(CACHE, name), exist_ok=True)
    json.dump(dict(results=results, line_bad=line_bad, pieces=pieces, nodes=[(n["id"], n["x"], n["y"]) for n in nodes]),
              open(os.path.join(CACHE, name, "compare%s.json" % os.environ.get("NAVSIM_TAG", "")), "w"))
    print("wrote %s (%.0fs)" % (path, time.time() - t0))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "stv",
         int(sys.argv[2]) if len(sys.argv) > 2 else 20,
         int(sys.argv[3]) if len(sys.argv) > 3 else 600)
