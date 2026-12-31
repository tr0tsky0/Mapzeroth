"""Writes a game's Geometry.lua (the shipped walk/gate/fly geometry, TravelGraph.lua) headless, with no trip into the
game. Run it after any change to nodes or containers, and for Forever after anything that changes walking: roads
(gen_roads.py), blocked ground and trails (roads/gen_blocked.py), drops (roads/gen_drops.py) or RoadNet.lua. Walks are
priced both ways (a drop goes down only), so this takes about twice as long as it did before drops.

    python tools/dump_geometry.py            # Forever: Data/Forever/Geometry.lua, about 12 minutes, one process per container; reads
                                             # D:\\World of Warcraft (product wowf) for the map table
    python tools/dump_geometry.py --modern   # Retail: Data/Modern/Geometry.lua, from tools/modern_source (no client)

How: the addon is loaded headless (tests/harness.py) and TravelGraph:BuildFreshGeometry prices every walk (along the
roads, where the game has them), as the old in-game dump did. The one thing the client used to give it is where each
map lies in the world (C_Map.GetWorldPosFromMapPos); here that comes from the client's own UiMapAssignment table:
Forever's read from the local game files, Retail's from the wago.tools export in tools/modern_source (the same one the
--modern tests measure with). Checked against in-game dumps: Forever (2026-11-18) every walk the same, bar a few
near-ties a fraction of a yard apart that tip a road choice by up to 2%; Retail (2026-12-07) see the commit that added
--modern.

Output: ids sorted, each pair once, one decimal, and each map's median road / straight-line ratio (5 walks or more)
as its mapFactor (Forever only: Retail has no roads).
"""
import os
import struct
import sys
import time
from concurrent.futures import ProcessPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(REPO, "tests"))
sys.path.insert(0, os.path.join(HERE, "roads"))
import harness                  # noqa: E402
import wdc5                     # noqa: E402
from casc import Casc           # noqa: E402

GAMES = {
    False: ("Forever", os.path.join(REPO, "Data", "Forever", "Geometry.lua")),
    True: ("Modern", os.path.join(REPO, "Data", "Modern", "Geometry.lua")),
}
UI_MAP_ASSIGNMENT = 1957219     # DBFilesClient/UiMapAssignment.db2


def map_bounds():
    """uiMapID -> (minX, minY, maxX, maxY, instance): the first assignment of each map, as the Forever client places it."""
    out = {}
    for r in wdc5.read(Casc().read_fdid(UI_MAP_ASSIGNMENT)):
        if r["parent"] not in out:
            f = struct.unpack("<6f", r["vals"][2])
            out[r["parent"]] = (f[0], f[1], f[3], f[4], r["vals"][6])
    return out


def modern_map_bounds():
    """uiMapID -> [(uiMinX, uiMinY, uiMaxX, uiMaxY, minX, minY, maxX, maxY, instance), ...] for Retail, from
    tools/modern_source's UiMapAssignment export: every assignment of each map, smallest part of the map first. The
    client places a spot by the assignment covering it, not always the whole-map one: Blackrock Mountain on the
    Eastern Kingdoms map (13) is an inset with its own world box, and only that one gave the in-game dump's numbers."""
    import csv
    out = {}
    with harness.UIMAP_ASSIGNMENT.open(encoding="utf-8") as f:
        for row in csv.DictReader(f):
            ui = tuple(float(row[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1"))
            region = tuple(float(row[k]) for k in ("Region_0", "Region_1", "Region_3", "Region_4"))
            out.setdefault(int(row["UiMapID"]), []).append((int(row["OrderIndex"]),) + ui + region + (int(row["MapID"]),))
    for rows in out.values():
        rows.sort(key=lambda r: ((r[3] - r[1]) * (r[4] - r[2]), r[0]))
    return {m: [r[1:] for r in rows] for m, rows in out.items()}


def whole_map(bounds):
    """map_bounds' one box per map, as a single assignment covering the whole map (modern_map_bounds' shape)."""
    return {m: [(0, 0, 1, 1) + b] for m, b in bounds.items()}


LUA = r"""
local bounds, only = ...
C_Map = C_Map or {}
-- The first (smallest) assignment of the map covering the spot places it: map x runs across world Y, map y across X.
C_Map.GetWorldPosFromMapPos = function(mapID, v)
    for _, b in ipairs(bounds[mapID] or {}) do
        if v.x >= b[1] and v.x <= b[3] and v.y >= b[2] and v.y <= b[4] then
            local u, w = (v.x - b[1]) / (b[3] - b[1]), (v.y - b[2]) / (b[4] - b[2])
            return b[9], CreateVector2D(b[7] - w * (b[7] - b[5]), b[8] - u * (b[8] - b[6]))
        end
    end
    return nil
end
C_Map.GetMapInfo = C_Map.GetMapInfo or function() return nil end
C_TaxiMap = C_TaxiMap or { GetTaxiNodesForMap = function() return {} end }
addon.World:Build()
local nodeCount = 0
addon.World:ForEachNode(function() nodeCount = nodeCount + 1 end)
-- One container's walks (its nodes only: the walking pass never joins two), or with none given the flights and gates.
if only ~= nil then
    local each = addon.World.ForEachContainer
    addon.World.ForEachContainer = function(self, fn)
        each(self, function(container) if container.path == only then fn(container) end end)
    end
end
local ratios = {}
local geometry = addon.TravelGraph:BuildFreshGeometry({ roads = true, ratios = ratios })
-- Flattened for Python: { from, to, dtf, kind, fast, ... } and { mapID, ratio, ... }. dtf -1: no way (Safest);
-- fast -1: no way (Fastest), -2: the same as dtf.
local edges, r = {}, {}
for from, list in pairs(geometry) do
    for _, e in ipairs(list) do
        if (e[3] == "walk") ~= (only ~= "") then e = { from, 0, "skip" } end   -- another part writes it
        local fast = e[4]
        if fast == nil then fast = -2 elseif fast == false then fast = -1 end
        edges[#edges + 1] = from; edges[#edges + 1] = e[1]; edges[#edges + 1] = e[2] or -1; edges[#edges + 1] = e[3]
        edges[#edges + 1] = fast
    end
end
for mapID, list in pairs(ratios) do
    for _, v in ipairs(list) do r[#r + 1] = mapID; r[#r + 1] = v end
end
return nodeCount, edges, r
"""


def num(x):
    t = "%.1f" % x
    return t[:-2] if t.endswith(".0") else t


def median(values):
    values = sorted(values)
    n = len(values)
    return values[(n - 1) // 2] if n % 2 == 1 else (values[n // 2 - 1] + values[n // 2]) / 2


def write(game, out, node_count, edges, ratios):
    ids = sorted({e[0] for e in edges} | {e[1] for e in edges})
    index = {i: n + 1 for n, i in enumerate(ids)}
    by_low = {"walk": {}, "gate": {}, "fly": {}, "walkFast": {}, "walkBack": {}, "walkBackFast": {}}
    # Walks may differ by direction (drops go down only): each pair's low-to-high way is its row, and the high-to-low
    # way goes in walkBack / walkBackFast where it differs. A pair with only one way linked (out of an inn: the
    # other isn't an edge) is the same both ways, as before.
    walks = {}
    seen = set()
    for a, b, dtf, kind, fast in edges:
        i, j = index[a], index[b]
        lo, hi = min(i, j), max(i, j)
        if kind == "walk":
            walks.setdefault((lo, hi), {})[i < j] = (dtf, fast)
        elif (kind, lo, hi) not in seen and kind in by_low:
            seen.add((kind, lo, hi))
            by_low[kind].setdefault(lo, []).append((hi, dtf))
    for (lo, hi), ways in walks.items():
        up = ways.get(True) or ways[False]
        down = ways.get(False, up)
        by_low["walk"].setdefault(lo, []).append((hi, up[0]))
        if up[1] != -2:
            by_low["walkFast"].setdefault(lo, []).append((hi, up[1]))
        if down != up:
            by_low["walkBack"].setdefault(lo, []).append((hi, down[0]))
            if down[1] != -2:
                by_low["walkBackFast"].setdefault(lo, []).append((hi, down[1]))
    lines = [
        "-- Geometry.lua (%s) -- GENERATED by tools/dump_geometry.py, do not hand-edit." % game,
        "-- Static travel geometry (walk/gate/fly edges), packed: see TravelGraph.lua's own comment for the",
        "-- format and why this is shipped instead of computed live. Regenerate before every version",
        "-- pushed to CurseForge that touches node or container data -- a stale dump is caught (the",
        "-- node count or an id below doesn't match) and ignored, not served wrong, but the caching",
        "-- benefit this file exists for is then lost until it's regenerated.",
        "",
        "local addonName, addon = ...",
        "",
        "addon.GeometryPacked = {",
        "    nodeCount = %d," % node_count,
        "    ids = {",
    ]
    for i in range(0, len(ids), 4):
        lines.append("        " + ", ".join('"%s"' % x for x in ids[i:i + 4]) + ",")
    lines.append("    },")
    pairs = 0
    for kind in ("walk", "gate", "fly", "walkFast", "walkBack", "walkBackFast"):
        rows = []
        for i in range(1, len(ids) + 1):
            parts = ["%d,%s" % (hi, num(d)) for hi, d in sorted(by_low[kind].get(i, []), key=lambda p: p[0])]
            if kind in ("walk", "gate", "fly"):
                pairs += len(parts)
            if parts:
                rows.append("        { %d, %s }," % (i, ", ".join(parts)))
        if rows:
            lines += ["    %s = {" % kind] + rows + ["    },"]
    factors = {m: int(median(v) * 100 + 0.5) / 100 for m, v in ratios.items() if len(v) >= 5}
    if factors:
        maps = sorted(factors)
        lines.append("    mapFactors = {")
        for i in range(0, len(maps), 6):
            lines.append("        " + ", ".join("[%d] = %.2f" % (m, factors[m]) for m in maps[i:i + 6]) + ",")
        lines.append("    },")
    lines.append("}")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    return len(ids), pairs, len(factors)


NODE_POINTS = """
local bounds = ...
addon.World:Build()
local out = {}
addon.World:ForEachNode(function(n)
  local b = n.mapID and bounds[n.mapID]
  if b and n.x and n.y then
    out[#out + 1] = b[5]; out[#out + 1] = b[3] - n.y * (b[3] - b[1]); out[#out + 1] = b[4] - n.x * (b[4] - b[2])
  end
end)
return out
"""


def node_points():
    """{instance: [(world x, world y), ...]}: every Forever node's spot, placed with the game's own map table."""
    lua = harness.new_runtime()
    lua.execute(harness.PRELUDE)
    bounds = lua.table_from({m: lua.table_from(list(b)) for m, b in map_bounds().items()})
    flat = list(lua.execute(NODE_POINTS, bounds).values())
    out = {}
    for k in range(0, len(flat), 3):
        out.setdefault(int(flat[k]), []).append((flat[k + 1], flat[k + 2]))
    return out


CONTAINERS = """
addon.World:Build()
local out = {}
addon.World:ForEachContainer(function(c) out[#out + 1] = { c.path, #c.nodes } end)
return out
"""


def part(job):
    """One container's walks, or for the path "" the flights and gates: (node count, edges, ratios)."""
    modern, path, maps = job
    lua = harness.new_runtime(modern=modern)
    bounds = lua.table_from({m: lua.table_from([lua.table_from(list(r)) for r in rows]) for m, rows in maps.items()})
    node_count, flat, flat_ratios = lua.execute(LUA, bounds, path)
    flat, flat_ratios = list(flat.values()), list(flat_ratios.values())
    edges = [tuple(flat[k:k + 5]) for k in range(0, len(flat), 5)]
    return node_count, [e for e in edges if e[3] != "skip"], flat_ratios


def main():
    modern = sys.argv[1:] == ["--modern"]
    if sys.argv[1:] and not modern:
        raise SystemExit("usage: python tools/dump_geometry.py [--modern]")
    game, out = GAMES[modern]
    t0 = time.time()
    bounds = modern_map_bounds() if modern else whole_map(map_bounds())
    lua = harness.new_runtime(modern=modern)
    containers = [(c[1], c[2]) for c in lua.execute(CONTAINERS).values()]
    # the biggest first, so none is left running alone at the end
    paths = [""] + [path for path, n in sorted(containers, key=lambda c: -c[1]) if n > 1]
    edges, ratios = [], {}
    with ProcessPoolExecutor(max(1, (os.cpu_count() or 2) // 2)) as pool:
        for node_count, some, flat_ratios in pool.map(part, [(modern, path, bounds) for path in paths]):
            edges += some
            for k in range(0, len(flat_ratios), 2):
                ratios.setdefault(int(flat_ratios[k]), []).append(flat_ratios[k + 1])
    nodes, pairs, maps = write(game, out, node_count, edges, ratios)
    print("wrote %s: %d nodes, %d node pairs, %d map factors (%.0fs)"
          % (os.path.relpath(out, REPO), nodes, pairs, maps, time.time() - t0))


if __name__ == "__main__":
    main()
