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


TOWNS_LUA = """
local bounds = ...
addon.World:Build()
local out = {}
local function place(m, x, y)
    local b = m and bounds[m]
    if not (b and x and y) then return nil end
    return b[5], b[3] - y * (b[3] - b[1]), b[4] - x * (b[4] - b[2])
end
for kind, T in pairs({ town = addon.Towns, city = addon.Cities }) do
    for key, t in pairs(T) do
        local inst, wx, wy = place(t.mapID, t.x, t.y)
        if inst then
            out[#out + 1] = string.format("T|%s|%s|%s|%d|%.3f|%.3f", kind, key, t.faction or "", inst, wx, wy)
        end
    end
end
addon.World:ForEachNode(function(n)
    local key = n.town or n.city
    if key then
        local inst, wx, wy = place(n.mapID, n.x, n.y)
        if inst then out[#out + 1] = string.format("P|%s|%s|%d|%.3f|%.3f", n.city and "city" or "town", key, inst, wx, wy) end
    end
end)
return table.concat(out, "\\n")
"""


def towns(bounds):
    """{(kind, key): dict(kind, key, faction, instance, x, y, pois=[(x, y), ...])} for addon.Towns and addon.Cities,
    with the spots of the nodes that name them (town = / city =)."""
    import harness
    lua = harness.new_runtime()
    lua.execute(harness.PRELUDE)
    t = lua.table_from({m: lua.table_from(list(b)) for m, b in bounds.items()})
    out, pois = {}, []
    for row in lua.execute(TOWNS_LUA, t).split("\n"):
        f = row.split("|")
        if f[0] == "T":
            out[(f[1], f[2])] = dict(kind=f[1], key=f[2], faction=f[3], instance=int(f[4]), x=float(f[5]),
                                     y=float(f[6]), pois=[])
        else:
            pois.append(((f[1], f[2]), int(f[3]), float(f[4]), float(f[5])))
    for k, inst, x, y in pois:
        if k in out and out[k]["instance"] == inst:
            out[k]["pois"].append((x, y))
    return out
