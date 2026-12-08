-- Parts of a zone cut off from the rest by terrain: walked round by the terrain's blocked ground (RoadNet,
-- Data/Forever/Blocked.lua), not drawn as containers of their own (until 2026-12 they were Containers.lua regions).
--
-- The player at Riverglades 25.4, 71.6 was walked straight over a ridge to The Lost Scout at 39.5, 75.5 (2m35s, seen
-- in game 2026-12-07). Coldridge Valley, Dalaran, Nijel's Point, Redridge's east strip and Rut'theran Village were found
-- the same way (tools/roads/audit_detours.py, checked on the map).
--
-- Places are put into the world as the Forever client does: each map's UiMapAssignment box (tools/dump_geometry.py's
-- map_bounds, read 2026-12-07): minX, minY, maxX, maxY, continent. The shipped Geometry.lua was measured the same way.
local BOUNDS = {
    [2548] = { -9700.0, -6741.666, -6466.666, -1891.666, 0 },    -- Riverglades
    [1433] = { -10022.916, -3852.084, -8575.0, -1681.25, 0 },     -- Redridge Mountains
    [1438] = { 8437.5, -1277.083, 11831.25, 3814.583, 1 },        -- Teldrassil
    [1457] = { 9532.587, 1880.030, 10238.316, 2938.363, 1 },      -- Darnassus
    [1426] = { -7160.417, -3122.917, -3877.083, 1802.083, 0 },    -- Dun Morogh
    [1416] = { -366.667, -2016.667, 1500.0, 783.333, 0 },         -- Alterac Mountains
    [1424] = { -1733.333, -2133.333, 400.0, 1066.667, 0 },        -- Hillsbrad Foothills
    [1443] = { -2545.833, -262.5, 452.083, 4233.333, 1 },         -- Desolace
    [1444] = { -7000.0, -1508.333, -2366.667, 5441.667, 1 },      -- Feralas
}
C_Map = C_Map or {}
C_Map.GetMapInfo = C_Map.GetMapInfo or function() return nil end
C_Map.GetWorldPosFromMapPos = function(mapID, v)
    local b = BOUNDS[mapID]
    if not b then return nil end
    return b[5], CreateVector2D(b[3] - v.y * (b[3] - b[1]), b[4] - v.x * (b[4] - b[2]))
end
addon.World:Build()

local World = addon.World
local RIVERGLADES, REDRIDGE, TELDRASSIL = 2548, 1433, 1438
check(World:GetContainer("easternkingdoms.riverglades.west") == nil and World:GetContainer("kalimdor.teldrassil.ruttheran") == nil,
    "the drawn parts are gone")
check(addon.TravelGraph:ShippedGeometry(), "the shipped geometry fits the nodes")

local ctx = makeCtx({ faction = "Alliance", level = 37 })
local function route(from, to)
    local session = addon.Journey:Build(ctx, from, { to })
    local plan = session and addon.Journey:PlanEntry(session, { nodeIDs = { to.id } })
    local via = {}
    for _, step in ipairs(plan and plan.raw or {}) do via[#via + 1] = step.method .. ":" .. step.to end
    return plan, table.concat(via, " > ")
end
local function straight(plan, from)
    return plan and #plan.raw == 1 and plan.raw[1].from == from.id
end

-- The straight line from the player to The Lost Scout crosses the ridge: the walk there goes round it.
local start = { id = "YOU_2548_508_1432", mapID = RIVERGLADES, x = 0.254, y = 0.716 }
local quest = { id = "QUEST_2548_790_1510", mapID = RIVERGLADES, x = 0.395, y = 0.755 }
local ax, ay, ac = addon.TravelGraph.WorldPosition(start)
local bx, by = addon.TravelGraph.WorldPosition(quest)
check(addon.RoadNet:Crosses(ac, ax, ay, bx, by), "the straight line crosses the ridge")
local plan, via = route(start, quest)
check(plan and plan.raw[#plan.raw].to == quest.id, "a route to the quest: " .. via)
for _, step in ipairs(plan and plan.raw or {}) do
    check(step.method == "walk", "on foot all the way: " .. via)
end
local yards = addon.TravelGraph.SpotWalkYards(start, quest, addon.TravelGraph.DistanceProvider(start, quest))
check(yards and yards > 1.4 * addon.TravelGraph.DistanceProvider(start, quest), "the walk round is well over the straight line: "
    .. tostring(yards))

-- In the valley, a walk to the quest is still straight there.
local valley = { id = "YOU_2548_1100_1600", mapID = RIVERGLADES, x = 0.550, y = 0.800 }
plan, via = route(valley, quest)
check(straight(plan, valley) and plan.raw[1].method == "walk", "from the valley the quest is one walk: " .. via)

-- From Rut'theran's shore to Dolanaar: no walk up the tree, so up by the portal to Darnassus.
local shore = { id = "YOU_1438_1120_1860", mapID = TELDRASSIL, x = 0.560, y = 0.930 }
local dolanaar = { id = "QUEST_1438_1112_1196", mapID = TELDRASSIL, x = 0.556, y = 0.598 }
check(addon.TravelGraph.SpotWalkYards(shore, dolanaar, addon.TravelGraph.DistanceProvider(shore, dolanaar)) == nil,
    "no way on foot up to Dolanaar")
plan, via = route(shore, dolanaar)
check(plan and via:find("PORTAL_RUTTHERAN_DARNASSUS", 1, true), "up by the portal: " .. via)

-- From the road down Redridge's east side, Lakeshire's inn isn't a straight walk over the mountains.
local strip = { id = "YOU_1433_1740_900", mapID = REDRIDGE, x = 0.870, y = 0.450 }
local inn = { id = "QUEST_1433_536_890", mapID = REDRIDGE, x = 0.268, y = 0.445 }
plan, via = route(strip, inn)
check(plan and not straight(plan, strip), "out of the strip another way: " .. via)

-- Coldridge Valley's way out is its tunnel: the terrain shows no way through the mountain, and the tunnel is a deck
-- (tools/roads/decks.py: a walkable model surface under the terrain), one of the trails. The walk goes through it, at
-- world -6137, 79 to -6062, 46 (until 2026-12-08 two hand-placed pass nodes and an edge of their own).
local DUN_MOROGH, ALTERAC, DESOLACE, HILLSBRAD = 1426, 1416, 1443, 1424
local anvilmar = { id = "YOU_1426_570_1340", mapID = DUN_MOROGH, x = 0.285, y = 0.670 }
local kharanos = { id = "QUEST_1426_940_960", mapID = DUN_MOROGH, x = 0.470, y = 0.480 }
plan, via = route(anvilmar, kharanos)
check(plan and plan.raw[#plan.raw].to == kharanos.id, "Anvilmar to Kharanos: " .. via)
local _, _, points = addon.RoadNet:Between(anvilmar, kharanos)
local inTunnel = false
for _, p in ipairs(points or {}) do
    if math.sqrt((p.x + 6100) ^ 2 + (p.y - 60) ^ 2) < 40 then inTunnel = true end
end
check(inTunnel, "the walk goes through the tunnel")

-- Out of Dalaran's walls, and up to Nijel's Point: a route each, not over the wall or the cliff.
local inside = { id = "YOU_1416_300_1400", mapID = ALTERAC, x = 0.150, y = 0.700 }
plan, via = route(inside, { id = "QUEST_1416_800_1400", mapID = ALTERAC, x = 0.400, y = 0.700 })
check(plan and plan.raw[#plan.raw].to == "QUEST_1416_800_1400", "Dalaran out to the hills: " .. via)
-- From Southshore up to Dalaran: across the zone line below the city (Alterac 25.2, 92.4), not round by the one
-- crossing far to the east and back past the Ruins of Alterac (seen in game 2026-12-08).
plan, via = route({ id = "YOU_1424_988_1042", mapID = HILLSBRAD, x = 0.494, y = 0.521 },
    { id = "QUEST_1416_340_1500", mapID = ALTERAC, x = 0.170, y = 0.750 })
check(plan and via:find("BORDER_HILLSBRAD_FOOTHILLS_TO_ALTERAC_MOUNTAINS_2", 1, true), "Southshore up to Dalaran from below: " .. via)
local below = { id = "YOU_1443_1100_1100", mapID = DESOLACE, x = 0.550, y = 0.550 }
plan, via = route(below, { id = "QUEST_1443_1320_140", mapID = DESOLACE, x = 0.660, y = 0.070 })
check(plan and plan.raw[#plan.raw].to == "QUEST_1443_1320_140", "Desolace up to Nijel's Point: " .. via)

-- Feathermoon Stronghold is on an island: from the mainland, without its flight point, the way over is the ferry from
-- the Forgotten Coast. Both piers were once placed out at sea, with no walk to either, and there was no route at all
-- (seen in game 2026-12-08).
do
    local FERALAS = 1444
    local fctx = makeCtx({ faction = "Alliance", level = 45, flights = function(id) return id ~= "TAXI_41" end })
    local session = addon.Journey:Build(fctx, { id = "YOU_1444_1000_900", mapID = FERALAS, x = 0.500, y = 0.450 },
        { { id = "QUEST_1444_620_900", mapID = FERALAS, x = 0.310, y = 0.450 } })
    local p = session and addon.Journey:PlanEntry(session, { nodeIDs = { "QUEST_1444_620_900" } })
    local steps = {}
    for _, step in ipairs(p and p.raw or {}) do steps[#steps + 1] = step.method .. ":" .. step.to end
    local v = table.concat(steps, " > ")
    check(p and p.raw[#p.raw].to == "QUEST_1444_620_900" and v:find("ship:DOCK_FEATHERMOON", 1, true),
        "the mainland to Feathermoon by the ferry: " .. v)
end

-- A spot blocked ground leaves no way out of (Rut'theran's dock, a pier over deep water): it still walks to its nearest
-- node, so a route starts.
local dock = World:GetNode("DOCK_RUTTHERAN")
local onPier = { id = "YOU_1438_pier", mapID = TELDRASSIL, x = dock.x, y = dock.y + 0.002 }
plan, via = route(onPier, dolanaar)
check(plan and plan.raw[#plan.raw].to == dolanaar.id and via:find("PORTAL_RUTTHERAN_DARNASSUS", 1, true),
    "from the pier: a route, by the portal: " .. via)

-- A re-plan (every quest update) searches round blocked ground for only a few of the spot's nodes, nearest first, and
-- each search only nearby: searching them all was a noticeable hitch (Elwynn, 53 road searches, 2026-12-08).
do
    local R = addon.RoadNet
    local real, searches = R.Between, 0
    R.Between = function(self, a, b, k, near)
        searches = searches + 1
        check(near == true or not (a.id and a.id:find("^YOU_")), "a spot's walk is a near search")
        return real(self, a, b, k, near)
    end
    local from = { id = "YOU_2548_reroute", mapID = RIVERGLADES, x = 0.256, y = 0.716 }
    local container = World:GetContainerForMap(RIVERGLADES, nil, from.x, from.y)
    local graph = { adjacency = {} }
    addon.TravelGraph:AddStart(graph, ctx, from)
    R.Between = real
    check(searches <= addon.TravelGraph.ROUND_TRIES and searches < #container.nodes,
        ("at most %d searches from the spot, of %d nodes: %d"):format(addon.TravelGraph.ROUND_TRIES, #container.nodes, searches))
    check(graph.adjacency[from.id] and #graph.adjacency[from.id] > 0, "and it still walks somewhere")
end
