"""The route corpus: a fixed set of A-to-B walking queries, and a scorer that measures how today's engine routes them.
Stage 0 of the navmesh routing spec: the baseline any new ground router has to beat.

    python tools/corpus/export_bounds.py     # once, on a machine with the game files: MapBounds.lua
    python tools/corpus/corpus.py make       # Corpus.tsv (deterministic; only rerun to change the corpus)
    python tools/corpus/corpus.py score      # results/<tag>_safest.tsv, results/<tag>_fastest.tsv, results/<tag>_summary.txt
    python tools/corpus/corpus.py score --tag baseline --only repro   # one kind of query
    (--bounds <file> uses another MapBounds.lua.)

Queries are walking only (the player's own way: walk, gates, phases), as Journey:Plan plans them with OWN_WAY, in both
route modes. Kinds:
  repro   hand-picked trouble spots, from in-game reports and the 2026-12-12 red-team review
  zone    two random open spots in one zone, 150-2500 yd apart
  cross   a random open spot to one in a neighbouring zone, 300-3000 yd apart
  dest    a random open spot to a node in the same zone (trainer, inn, flight master, town...)
Each query plays a character of the start zone's middle level, of a random faction (repros say their own).

Measured per query (results/*.tsv):
  status    ok, noroute or error (error text in `error`)
  priced    seconds the planner chose the route on (its raw steps)
  shown     seconds the steps show (after RetimeWalks)
  straight  yards start to goal, as the crow flies (-1 across continents)
  drawn     yards of the line the map draws (RoadNet:Expand of each walk)
  blocked   yards of that line over blocked cells (sampled every yard, Data/Forever/Blocked.lua)
  worstWall the longest unbroken blocked stretch on it, yards
  wet       yards of it in RoadWater
  reversals turns sharper than 135 degrees between legs of 20 yd or more (doubling back)
  via       nodes a walk passes on its way (path nodes that aren't its ends)
  borders   of those, zone-border nodes
  pace      drawn yards per shown second: over 15 (faster than any ground mount) means the time shown isn't for
            the line drawn
  hostile   yards from the line to the nearest other-faction flight master, when under 150 (else -1)
  ms        planning and drawing time in this headless Lua (WoW's is slower)
"""
import argparse
import csv
import json
import math
import os
import random
import statistics
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(REPO, "tests"))
import harness  # noqa: E402

CORPUS = os.path.join(HERE, "Corpus.tsv")
RESULTS = os.path.join(HERE, "results")
SEED = 20261212
FIELDS = ["id", "kind", "faction", "level", "fromMap", "fx", "fy", "toMap", "tx", "ty", "toNode", "note"]
MEASURES = ["status", "priced", "shown", "straight", "drawn", "blocked", "worstWall", "wet", "reversals", "via",
            "borders", "pace", "hostile", "steps", "points", "ms", "error"]

PER_ZONE = {"zone": 16, "cross": 4, "dest": 6}
CITY_FOLD = {1454: 1411, 1456: 1412, 1457: 1438, 1453: 1429, 1455: 1426, 1458: 1420}

# Trouble spots: (id, faction, level, fromMap, fx, fy, toMap, tx, ty, note). Map coordinates in percent.
REPROS = [
    ("elwynn_cross", "Alliance", 10, 1429, 30.1, 70.1, 1429, 70.2, 19.7, "drawn line wandered into Redridge, 6.5 km for a 306 s step"),
    ("darkshore_long", "Alliance", 15, 1439, 48.8, 18.9, 1439, 54.5, 59.4, "11.8 km line for 474 s shown"),
    ("wetlands_retime", "Alliance", 25, 1437, 63.4, 33.9, 1437, 41.4, 57.8, "313 s priced, 194 s shown"),
    ("steppes_retime", "Horde", 54, 1428, 25.5, 16.6, 1428, 55.5, 59.6, "856 s priced, 278 s shown; detour via Riverglades border"),
    ("wpl_border_detour", "Alliance", 55, 1422, 52.4, 27.6, 1422, 66.5, 22.0, "out and back via the EPL border"),
    ("blasted_nethergarde", "Alliance", 50, 1419, 65.5, 24.3, 1419, 16.2, 51.1, "1.7 km straight line through rock"),
    ("menethil_inland", "Alliance", 25, 1437, 9.5, 59.7, 1437, 26.6, 64.1, "703 yd straight, half on blocked ground"),
    ("mojache_west", "Horde", 45, 1444, 75.5, 44.3, 1444, 44.2, 55.4, "2.2 km straight line"),
    ("menethil_thelsamar", "Alliance", 25, 1437, 9.5, 59.7, 1432, 33.9, 50.9, "border step flip-flop"),
    ("riverglades_ridge", "Alliance", 37, 2548, 25.4, 71.6, 2548, 39.5, 75.5, "walked over a ridge (2026-12-07)"),
    ("ratchet_north_alliance", "Alliance", 20, 1413, 62.6, 37.4, 1413, 50.0, 10.0, "Safest passed 32 yd from Crossroads"),
    ("lakeshire_nethergarde", "Alliance", 45, 1433, 30.0, 45.0, 1419, 65.5, 24.3, "passed 77 yd from Stonard"),
    ("lights_hope", "Alliance", 58, 1423, 60.0, 60.0, 1423, 81.4, 58.2, "town node 190 yd inside blocked ground"),
    ("freewind_climb", "Horde", 28, 1441, 32.0, 21.0, 1441, 46.0, 50.0, "Freewind mesa: no lift modelled"),
    ("stv_coast", "Horde", 37, 1434, 32.0, 29.0, 1434, 27.5, 77.0, "long north-south run"),
    ("feathermoon_swim", "Alliance", 45, 1444, 30.8, 43.2, 1444, 36.5, 56.4, "island to mainland timed as a walk"),
]


def runtime(bounds):
    lua = harness.new_runtime()
    lua.execute(harness.PRELUDE)
    with open(os.path.join(HERE, "corpus.lua"), encoding="utf-8") as f:
        lua.execute(f.read(), bounds.replace("\\", "/"))
    return lua


def zone_levels(lua):
    t = lua.eval("dofile")(os.path.join(HERE, "ZoneLevels.lua").replace("\\", "/"))
    return {int(k): (int(v[1]), int(v[2])) for k, v in t.items()}


def lua_list(lua, rows):
    return lua.table_from([lua.table_from(list(r)) for r in rows])


# ---------------------------------------------------------------------------------------------------- make

class Grid:
    """tools/grids.json: which map owns each cell of a continent map (from /mzdump grid)."""

    def __init__(self):
        with open(os.path.join(REPO, "tools", "grids.json"), encoding="utf-8") as f:
            self.grids = json.load(f)
        self.rect, self.cont = {}, {}
        for cont, g in self.grids.items():
            for m, info in g["maps"].items():
                self.rect[int(m)] = info["rect"]
                self.cont[int(m)] = cont

    def owner(self, mapID, x, y):
        """The map owning zone point (x, y) on the continent grid, or None if the zone isn't on one."""
        if mapID not in self.rect:
            return None
        l, r, t, b = self.rect[mapID]
        g = self.grids[self.cont[mapID]]
        n = g["n"]
        u, v = l + x * (r - l), t + y * (b - t)
        i, j = int(v * n), int(u * n)
        if not (0 <= i < n and 0 <= j < n):
            return 0
        m = g["rows"][i][j]
        return CITY_FOLD.get(m, m)

    def neighbours(self):
        out = {}
        for g in self.grids.values():
            rows, n = g["rows"], g["n"]
            for i in range(n):
                for j in range(n):
                    a = CITY_FOLD.get(rows[i][j], rows[i][j])
                    for di, dj in ((0, 1), (1, 0)):
                        if i + di < n and j + dj < n:
                            b = CITY_FOLD.get(rows[i + di][j + dj], rows[i + di][j + dj])
                            if a and b and a != b:
                                out.setdefault(a, set()).add(b)
                                out.setdefault(b, set()).add(a)
        return out


def open_points(lua, grid, rng, mapID, want=200, tries=1500):
    """Random open spots inside a zone: on its own cells of the continent grid (when it has one), not blocked."""
    cands = []
    for _ in range(tries):
        x, y = rng.uniform(0.03, 0.97), rng.uniform(0.03, 0.97)
        owner = grid.owner(mapID, x, y)
        if owner is None or owner == mapID:
            cands.append((x, y))
    probe = lua.eval("Corpus.Probe")(mapID, lua_list(lua, cands))
    out = []
    for i, (x, y) in enumerate(cands):
        p = probe[i + 1]
        if p and not p[4]:
            out.append((x, y, p[1], p[2], int(p[3])))
            if len(out) >= want:
                break
    return out


def pick_pair(rng, a_pts, b_pts, lo, hi, tries=400):
    for _ in range(tries):
        a, b = rng.choice(a_pts), rng.choice(b_pts)
        if a[4] == b[4] and lo <= math.hypot(a[2] - b[2], a[3] - b[3]) <= hi:
            return a, b
    return None


def make(args):
    lua = runtime(args.bounds)
    levels = zone_levels(lua)
    grid = Grid()
    rng = random.Random(SEED)
    bounded = {int(z[1]) for z in lua.eval("Corpus.Zones")().values()}
    zones = sorted(z for z in levels if z in bounded)
    neighbours = grid.neighbours()
    rows = []

    for (qid, faction, level, fm, fx, fy, tm, tx, ty, note) in REPROS:
        rows.append(dict(id="repro_" + qid, kind="repro", faction=faction, level=level, fromMap=fm, fx=round(fx / 100, 4),
                         fy=round(fy / 100, 4), toMap=tm, tx=round(tx / 100, 4), ty=round(ty / 100, 4), toNode="", note=note))

    points = {z: open_points(lua, grid, rng, z) for z in zones}
    for z in zones:
        pts = points[z]
        lo, hi = levels[z]
        level = (lo + hi) // 2
        if len(pts) < 2:
            print("skipped zone %d: %d open points" % (z, len(pts)))
            continue

        def add(kind, n, a, tm, b, node="", note=""):
            rows.append(dict(id="%s_%d_%02d" % (kind, z, n), kind=kind, faction=rng.choice(["Alliance", "Horde"]),
                             level=level, fromMap=z, fx=round(a[0], 4), fy=round(a[1], 4), toMap=tm,
                             tx=round(b[0], 4), ty=round(b[1], 4), toNode=node, note=note))

        for n in range(PER_ZONE["zone"]):
            pair = pick_pair(rng, pts, pts, 150, 2500)
            if pair:
                add("zone", n, pair[0], z, pair[1])
        near = sorted(m for m in neighbours.get(z, ()) if m in points and len(points[m]) > 0)
        for n in range(PER_ZONE["cross"] if near else 0):
            m = rng.choice(near)
            pair = pick_pair(rng, pts, points[m], 300, 3000)
            if pair:
                add("cross", n, pair[0], m, pair[1])
        dests = [d for d in lua.eval("Corpus.Destinations")(z).values()]
        dests = [(d[1], float(d[2]), float(d[3])) for d in dests]
        for n in range(PER_ZONE["dest"] if dests else 0):
            for _ in range(100):
                node = rng.choice(dests)
                a = rng.choice(pts)
                probe = lua.eval("Corpus.Probe")(z, lua_list(lua, [(node[1], node[2])]))[1]
                if probe and int(probe[3]) == a[4] and 150 <= math.hypot(probe[1] - a[2], probe[2] - a[3]) <= 3000:
                    add("dest", n, a, z, (node[1], node[2]), node=node[0])
                    break

    with open(CORPUS, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, FIELDS, delimiter="\t", lineterminator="\n")
        w.writeheader()
        w.writerows(rows)
    kinds = {}
    for r in rows:
        kinds[r["kind"]] = kinds.get(r["kind"], 0) + 1
    print("wrote %s: %d queries %s over %d zones" % (os.path.relpath(CORPUS, REPO), len(rows), kinds, len(zones)))


# ---------------------------------------------------------------------------------------------------- score

def read_corpus(only=None):
    with open(CORPUS, encoding="utf-8") as f:
        rows = list(csv.DictReader(f, delimiter="\t"))
    return [r for r in rows if not only or r["kind"] in only.split(",")]


def fmt(v):
    if isinstance(v, float):
        return "%.1f" % v if v != math.inf else "inf"
    return "" if v is None else str(v)


def pct(values, p):
    if not values:
        return float("nan")
    values = sorted(values)
    k = (len(values) - 1) * p
    f = math.floor(k)
    return values[f] + (values[min(f + 1, len(values) - 1)] - values[f]) * (k - f)


def summarise(mode, rows, results):
    out = []
    total = len(rows)
    by = {}
    for q, r in zip(rows, results):
        by.setdefault(q["kind"], []).append((q, r))
    out.append("== %s: %d queries" % (mode, total))
    for kind in ["all"] + sorted(by):
        pairs = list(zip(rows, results)) if kind == "all" else by[kind]
        ok = [(q, r) for q, r in pairs if r["status"] == "ok"]
        err = sum(1 for _, r in pairs if r["status"] == "error")
        noroute = sum(1 for _, r in pairs if r["status"] == "noroute")
        walled = [r for _, r in ok if r["blocked"] > 20]
        long_walls = [r for _, r in ok if r["worstWall"] > 20]
        ratio = [r["drawn"] / r["straight"] for _, r in ok if r["straight"] > 50 and r["drawn"] > 0]
        fast = [r for _, r in ok if r["shown"] > 0 and r["drawn"] / r["shown"] > 15]
        mismatch = [abs(r["shown"] - r["priced"]) / r["priced"] for _, r in ok if r["priced"] > 30]
        rev = [r for _, r in ok if r["reversals"] > 0]
        bord = [r for _, r in ok if r["borders"] > 0 and r.get("sameZone")]
        hostile = [r for _, r in ok if r["hostile"] >= 0]
        ms = [r["ms"] for _, r in pairs]
        out.append("  %-6s n=%-4d ok=%-4d noroute=%-3d error=%-3d" % (kind, len(pairs), len(ok), noroute, err))
        if ok:
            out.append("         over 20 yd of blocked ground on the line: %d (%.0f%%); an unbroken wall over 20 yd: %d"
                       % (len(walled), 100 * len(walled) / len(ok), len(long_walls)))
            out.append("         drawn / straight: median %.2f, p90 %.2f, max %.1f; over 2x: %d"
                       % (pct(ratio, .5), pct(ratio, .9), max(ratio) if ratio else float("nan"),
                          sum(1 for x in ratio if x > 2)))
            out.append("         shown vs priced time off by over 20%%: %d; line drawn faster than 15 yd/s of shown time: %d"
                       % (sum(1 for x in mismatch if x > .2), len(fast)))
            out.append("         doubling back: %d; same-zone walks via a border node: %d; near a hostile flight master: %d"
                       % (len(rev), len(bord), len(hostile)))
        out.append("         time: median %.0f ms, p95 %.0f ms, max %.0f ms" % (pct(ms, .5), pct(ms, .95), max(ms)))
    return out


def score(args):
    rows = read_corpus(args.only)
    lua = runtime(args.bounds)
    scorer = lua.eval("Corpus.Score")
    os.makedirs(RESULTS, exist_ok=True)
    summary = ["Route corpus results '%s', %s, %d queries" % (args.tag, time.strftime("%Y-%m-%d %H:%M"), len(rows)), ""]
    for mode in ("safest", "fastest"):
        results = []
        t0 = time.time()
        for i, q in enumerate(rows):
            query = lua.table_from(dict(faction=q["faction"], level=int(q["level"]), fromMap=int(q["fromMap"]),
                                        fx=float(q["fx"]), fy=float(q["fy"]), toMap=int(q["toMap"]),
                                        tx=float(q["tx"]), ty=float(q["ty"]), toNode=q["toNode"]))
            r = dict(scorer(query, mode).items())
            for k in MEASURES:
                r.setdefault(k, None)
            r["sameZone"] = q["fromMap"] == q["toMap"]
            if r["status"] == "ok":
                r["pace"] = r["drawn"] / r["shown"] if r["shown"] else -1
            results.append(r)
            if args.progress and (i + 1) % 100 == 0:
                print("  %s %d/%d (%.0fs)" % (mode, i + 1, len(rows), time.time() - t0), flush=True)
        path = os.path.join(RESULTS, "%s_%s.tsv" % (args.tag, mode))
        with open(path, "w", encoding="utf-8", newline="") as f:
            w = csv.writer(f, delimiter="\t", lineterminator="\n")
            w.writerow(["id", "kind"] + MEASURES)
            for q, r in zip(rows, results):
                w.writerow([q["id"], q["kind"]] + [fmt(r[k]) for k in MEASURES])
        summary += summarise(mode, rows, results) + [""]
        print("scored %s: %d queries (%.0fs) -> %s" % (mode, len(rows), time.time() - t0, os.path.relpath(path, REPO)))
    path = os.path.join(RESULTS, "%s_summary.txt" % args.tag)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(summary) + "\n")
    print("\n".join(summary))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("command", choices=["make", "score"])
    p.add_argument("--bounds", default=os.path.join(HERE, "MapBounds.lua"))
    p.add_argument("--tag", default="baseline")
    p.add_argument("--only", help="comma-separated kinds to score (repro, zone, cross, dest)")
    p.add_argument("--progress", action="store_true")
    args = p.parse_args()
    if not os.path.isfile(args.bounds):
        raise SystemExit("no %s: run tools/corpus/export_bounds.py first (needs the game files)" % args.bounds)
    (make if args.command == "make" else score)(args)


if __name__ == "__main__":
    main()
