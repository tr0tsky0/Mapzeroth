-- A waypoint's walks to the nodes near it (TravelGraph spotWalks): searched round blocked ground nearest first, a few
-- at a time. A quest east of Splintertree Post (Ashenvale 62, 57) had no route at all for an Alliance player: the three
-- nearest nodes were all Splintertree's, a town they have no way on from (seen in game 2026-12-11).
C_TaxiMap = C_TaxiMap or { GetTaxiNodesForMap = function() return {} end }
local BOUNDS = {    -- UiMapAssignment boxes (tools/dump_geometry.py map_bounds): minX, minY, maxX, maxY, continent
    [1440] = { 829.1666, -4066.6665, 4672.9165, 1699.9999, 1 },    -- Ashenvale
    [1453] = { -9154.17, -14.584, -7995.83, 1722.92, 0 },          -- Stormwind City
}
C_Map = C_Map or {}
C_Map.GetMapInfo = C_Map.GetMapInfo or function() return nil end
C_Map.GetWorldPosFromMapPos = function(mapID, v)
    local b = BOUNDS[mapID]
    if not b then return nil end
    return b[5], CreateVector2D(b[3] - v.y * (b[3] - b[1]), b[4] - v.x * (b[4] - b[2]))
end
addon.World:Build()

local ctx = makeCtx({ faction = "Alliance", level = 60 })
local to = { id = "QUEST_1440_620_570", mapID = 1440, x = 0.62, y = 0.57 }
local session = addon.Journey:Build(ctx, { id = "YOU_1453", mapID = 1453, x = 0.618, y = 0.706 }, { to })
local plan = session and addon.Journey:PlanEntry(session, { nodeIDs = { to.id } })
local via = {}
for _, s in ipairs(plan and plan.raw or {}) do via[#via + 1] = s.method .. ":" .. s.to end
check(plan and plan.raw[#plan.raw].to == to.id, "Stormwind to east of Splintertree: " .. table.concat(via, " > "))
