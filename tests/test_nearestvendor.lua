-- Nearest Vendor with the ground router on, on the Eastern Kingdoms' data (skipped without it): by the bank in Ironforge
-- (30.0, 62.7) it went to the innkeeper 120 yd off, not up the stairs to the armory's repairers (Shaun, 2026-12-31). A
-- search over a few small rooms came out up to 3x the walk's drawn line, which its time now is (NavGround.LINED).

local NG = addon.NavGround
local BOUNDS = dofile(ADDON_ROOT .. "/tools/corpus/MapBounds.lua")
local realC_Map = C_Map
C_Map = setmetatable({}, { __index = realC_Map })
C_Map.GetWorldPosFromMapPos = function(mapID, v)
    local b = BOUNDS[mapID]
    if not b then return nil end
    return b[5], CreateVector2D(b[3] - v.y * (b[3] - b[1]), b[4] - v.x * (b[4] - b[2]))
end
C_Map.GetMapPosFromWorldPos = function(continent, v, mapID)
    local b = BOUNDS[mapID]
    if not b or b[5] ~= continent then return nil end
    return mapID, CreateVector2D((b[4] - v.y) / (b[4] - b[2]), (b[3] - v.x) / (b[3] - b[1]))
end
C_Map.GetMapInfo = C_Map.GetMapInfo or function() return nil end
C_TaxiMap = C_TaxiMap or { GetTaxiNodesForMap = function() return {} end }
addon.World:Build()

if not (loadNavData("EasternKingdoms")) then
    skip("no continent data (tools/navsim/pack.py)")
    return
end


NG:Reset()
NG:ResetJobs()
NG.noLoad, NG.faction, NG.sync = true, "Alliance", true
addon.Options:Set("groundRouter", true)
NG:Continent(0)
addon.GetNodeName = function(_, id) return "Place " .. id end
addon.GetZoneName = function(_, mapID) return "Zone " .. tostring(mapID) end
addon.GetCityName = function(_, key) return "City " .. key end
addon.GetTownName = function(_, key) return "Town " .. key end
addon.GetTrainerTypeName = function(_, token) return token end
addon.GetSkillName = function(_, id) return "Skill " .. id end

local ctx = makeCtx({ faction = "Alliance", level = 40, race = "Dwarf", class = "WARRIOR" })
local vendors
for _, section in ipairs(addon.Sections:Build(addon.Destinations:Build(ctx), ctx)) do
    for _, child in ipairs(section.children or {}) do
        for _, item in ipairs(child.items) do if item.key == "vendor" then vendors = item.nodeIDs end end
    end
end
check(vendors, "a Vendor pick")

-- Where Shaun stood, and 17 yd back, where a plain vendor is nearer still.
for _, spot in ipairs({ { 0.300, 0.627, "REPAIR_5106" }, { 0.280, 0.640, "VENDOR_5109" } }) do
    local start = { id = "YOU_TEST" .. spot[1], mapID = 1455, x = spot[1], y = spot[2] }
    addon.Journey:Build(ctx, start)                                     -- asks; answered at once (NG.sync)
    local t = os.clock()
    NG:ResetJobs()
    local session = addon.Journey:Build(ctx, start)
    if os.getenv("VERBOSE_MS") then print("build ms", (os.clock() - t) * 1000) end
    local id, seconds = addon.Journey:Nearest(session, vendors)
    check(id == spot[3], ("from %.1f, %.1f: %s, not %s"):format(spot[1] * 100, spot[2] * 100, spot[3], id))
    check(seconds < 12, "at most 70 yd of walking: " .. seconds)
end
