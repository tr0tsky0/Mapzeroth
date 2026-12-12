"""Every Forever node's spot (headless addon, tests/harness.py), placed with tools/corpus/MapBounds.lua, and its owner:
a flight master's faction (addon:GetFlightOwner), a town's or city's (addon.Towns / addon.Cities), else ""."""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(REPO, "tests"))

LUA = """
local bounds = ...
addon.World:Build()
local out = {}
addon.World:ForEachNode(function(n)
    local b = n.mapID and bounds[n.mapID]
    if b and n.x and n.y then
        local owner = ""
        if n.id:match("^TAXI_") then owner = addon:GetFlightOwner(n.id) or ""
        elseif n.town and addon.Towns[n.town] then owner = addon.Towns[n.town].faction or ""
        elseif n.city and addon.Cities[n.city] then owner = addon.Cities[n.city].faction or "" end
        out[#out + 1] = string.format("%s|%d|%.5f|%.5f|%d|%.3f|%.3f|%s", n.id, n.mapID, n.x, n.y, b[5],
            b[3] - n.y * (b[3] - b[1]), b[4] - n.x * (b[4] - b[2]), owner)
    end
end)
return table.concat(out, "\\n")
"""


def load(bounds):
    """[dict(id, map, mx, my, instance, x, y, owner)] for every node with a spot."""
    import harness
    lua = harness.new_runtime()
    lua.execute(harness.PRELUDE)
    t = lua.table_from({m: lua.table_from(list(b)) for m, b in bounds.items()})
    out = []
    for row in lua.execute(LUA, t).split("\n"):
        i, m, mx, my, inst, x, y, owner = row.split("|")
        out.append(dict(id=i, map=int(m), mx=float(mx), my=float(my), instance=int(inst), x=float(x), y=float(y),
                        owner=owner))
    return sorted(out, key=lambda n: n["id"])
