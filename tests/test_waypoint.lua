-- The waypoint a player sets on the world map is a destination: read from the client, offered first among the
-- personally relevant picks, routed to on foot from wherever it can be reached, and followed to arrival.
useTestDistances()
addon.World:Build()

local maps = {
    [1453] = { name = "Stormwind City", mapType = 3, parentMapID = 1415 },
    [1455] = { name = "Ironforge", mapType = 3, parentMapID = 1415 },
    [1415] = { name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 },
    [947] = { name = "Azeroth", mapType = 1, parentMapID = 0 },
}
local waypoint
C_Map = {
    GetMapInfo = function(id) return maps[id] end,
    GetWorldPosFromMapPos = function() return nil end,          -- no world position for a map we have no nodes on
    HasUserWaypoint = function() return waypoint ~= nil end,
    GetUserWaypoint = function() return waypoint end,
}
Enum = { UIMapType = { Continent = 2 } }
CreateVector2D = function(x, y) return { x = x, y = y, GetXY = function() return x, y end } end
C_TaxiMap = { GetTaxiNodesForMap = function() return {} end }
C_Spell = { GetSpellInfo = function(id) return { name = "Spell " .. id } end }
addon:ClearNodeNameCache()

local function pointAt(mapID, x, y)
    return { uiMapID = mapID, position = { GetXY = function() return x, y end } }
end

-- Reading it from the client.
check(addon:GetWaypoint() == nil, "no waypoint set: nothing")
waypoint = pointAt(1453, 0.40, 0.30)
local dest = addon:GetWaypoint()
check(dest and dest.mapID == 1453 and math.abs(dest.x - 0.40) < 1e-9 and math.abs(dest.y - 0.30) < 1e-9, "a waypoint on a map we cover is a destination")
check(dest.id:find("^WAYPOINT_1453_"), "named for the spot: " .. tostring(dest.id))
check(addon:GetWaypoint().id == dest.id, "and the same spot has the same id")
waypoint = pointAt(99999, 0.5, 0.5)
check(addon:GetWaypoint() == nil, "a map we can't place it on gives nothing")
waypoint = pointAt(1453, 0.40, 0.30)
local hasApi = C_Map.HasUserWaypoint
C_Map.HasUserWaypoint = nil
check(addon:GetWaypoint() == nil, "a client without waypoints gives nothing")
C_Map.HasUserWaypoint = hasApi

-- Offered first among the top picks.
local ctx = makeCtx({ class = "MAGE", faction = "Alliance" })
local entries = addon.Destinations:Build(ctx)
local without = addon.Sections:Build(entries, ctx, nil)
check(without.top[1].group ~= "waypoint" or without.top[1].action, "no waypoint, no such pick")
local sections = addon.Sections:Build(entries, ctx, dest)
local pick = sections.top[1]
check(pick.group == "waypoint" and pick.name == "Your Waypoint" and pick.dest == dest,
    "with a waypoint it is the first pick: " .. tostring(pick.name))
check(pick.nodeIDs[1] == dest.id, "and its node is the waypoint")

-- Routing to it: on foot from the same map; from another the graph still reaches it.
local start = { id = "YOU_way", mapID = 1453, x = 0.60, y = 0.60 }
local session = addon.Journey:Build(ctx, start, { dest })
check(session, "a session builds with the waypoint as an extra destination")
local plan = addon.Journey:PlanEntry(session, pick)
local last = plan and plan.steps[#plan.steps]
check(plan and last and last.method == "walk" and last.nodeID == dest.id, "there is a walk to it")
check(last.name == "Your waypoint" and last.text == "Walk to Your waypoint", "named for the player: " .. tostring(last and last.text))
check(plan.cost > 0, "and it takes time: " .. tostring(plan.cost))
local far = addon.Journey:Build(ctx, { id = "YOU_far", mapID = 1455, x = 0.5, y = 0.5 }, { dest })
local farPlan = far and addon.Journey:PlanEntry(far, pick)
check(farPlan and farPlan.steps[#farPlan.steps].nodeID == dest.id and farPlan.cost > plan.cost, "from another city it takes longer and still gets there")
check(addon.Journey:PlanEntry(addon.Journey:Build(ctx, start), pick) == nil, "without the extra destination in the graph there is no way there")

-- Like the other picks, it has no time in the list.
addon.Sections:Price(sections, session)
check(pick.eta == nil, "not priced in the list")

-- Replanning after a mis-clicked flight keeps the waypoint reachable.
local realPlayerStart = addon.GetPlayerStart
addon.GetPlayerStart = function() return start end
addon.GetPlayerContext = function() return ctx end
local again = addon.Journey:PlanFromHere(pick)
check(again and again.steps[#again.steps].nodeID == dest.id, "planning again from here to a waypoint works")

-- Following it: arriving within the walking radius ends the trip.
local N = addon.Navigation
N:Start(pick, plan)
local m = N:Update({ mapID = 1453, x = 0.60, y = 0.60, now = 0 })
check(m.kind == "walk" and m.distance and m.distance > 100, "on the way: a distance to it: " .. tostring(m.distance))
m = N:Update({ mapID = 1453, x = dest.x + 0.001, y = dest.y, now = 5 })
check(m.finished, "arriving at the waypoint ends the trip")
check(m.dest == dest, "and the finished trip says where it went (so the navigator can clear the waypoint)")
N:Stop()

-- The quest the game's arrow points to: its map pin, else a world quest's spot, else the game's next waypoint.
C_SuperTrack = { GetSuperTrackedQuestID = function() return 0 end }
check(addon:GetQuestTarget() == nil, "no quest followed: nothing")
local pins = {}
C_SuperTrack.GetSuperTrackedQuestID = function() return 123 end
C_QuestLog = {
    GetQuestsOnMap = function(mapID) return pins[mapID] end,
    GetTitleForQuestID = function() return "The Defias" end,
    GetNextWaypoint = function() return nil end,
}
GetQuestUiMapID = function() return 1453 end
C_Map.GetBestMapForUnit = function() return 1455 end
check(addon:GetQuestTarget() == nil, "a quest with no spot anywhere: nothing")
C_QuestLog.GetNextWaypoint = function() return 1455, 0.2, 0.2 end
local q = addon:GetQuestTarget()
check(q and q.mapID == 1455 and q.id:find("^QUEST_1455_"), "no pin: the game's next waypoint for it")
pins[1453] = { { questID = 999, x = 0.1, y = 0.1 }, { questID = 123, x = 0.45, y = 0.35 } }
q = addon:GetQuestTarget()
check(q and q.mapID == 1453 and math.abs(q.x - 0.45) < 1e-9 and q.questID == 123 and q.title == "The Defias",
    "its map pin when it has one: " .. tostring(q and q.id))
C_TaskQuest = { GetQuestZoneID = function() return 1455 end, GetQuestLocation = function() return 0.7, 0.7 end }
q = addon:GetQuestTarget()
check(q and q.mapID == 1455 and math.abs(q.x - 0.7) < 1e-9, "a world quest's own spot first")
C_TaskQuest = nil
pins[1453][1].x, pins[1453][1].y = 0.15, 0.15
local other = addon:GetQuestTarget(999)
check(other and other.questID == 999 and math.abs(other.x - 0.15) < 1e-9,
    "any quest by its id, not just the one followed (the tracker's route arrow)")
check(addon:GetQuestTarget(0) == nil, "quest 0 is none")
-- A pin given on Dun Morogh's map over Ironforge goes on Ironforge's map: on Dun Morogh's it is outside the walls,
-- and the route went out by the gate and back in to it (seen in game, Sully Balloo's Letter, 2026-11-29).
local realAt, realToWorld, realFromWorld = C_Map.GetMapInfoAtPosition, C_Map.GetWorldPosFromMapPos, C_Map.GetMapPosFromWorldPos
C_Map.GetMapInfoAtPosition = function(mapID, x, y)
    if mapID == 1426 and x > 0.5 and x < 0.6 and y > 0.3 and y < 0.4 then return { mapID = 1455 } end
end
C_Map.GetWorldPosFromMapPos = function(mapID, v) return 0, { mapID = mapID, x = v.x, y = v.y } end
C_Map.GetMapPosFromWorldPos = function(continent, world, mapID)
    if world.mapID == 1426 and mapID == 1455 then
        return 0, { GetXY = function() return (world.x - 0.5) * 10, (world.y - 0.3) * 10 end }
    end
end
pins[1426] = { { questID = 777, x = 0.57, y = 0.35 }, { questID = 778, x = 0.47, y = 0.52 } }
GetQuestUiMapID = function() return 1426 end
local inCity = addon:GetQuestTarget(777)
check(inCity and inCity.mapID == 1455 and math.abs(inCity.x - 0.7) < 1e-9 and math.abs(inCity.y - 0.5) < 1e-9,
    "a pin on the zone's map inside a walled city is placed on the city's map: " .. tostring(inCity and inCity.id))
local outside = addon:GetQuestTarget(778)
check(outside and outside.mapID == 1426, "one outside the city stays on the zone's map")
C_Map.GetMapInfoAtPosition, C_Map.GetWorldPosFromMapPos, C_Map.GetMapPosFromWorldPos = realAt, realToWorld, realFromWorld

-- A pin given on one zone's map over its neighbour goes on the neighbour's map. A King's Tribute is an Alterac
-- Mountains quest with its spot in Hillsbrad Fields, given on Alterac's map; placed there it was walked to only from
-- Alterac's nodes, so from just south of Tarren Mill the route went up to the Hillsbrad/Alterac crossing and back
-- down past the player (3m34s, seen in game 2026-12-07). Each map is a square on the continent's (origin, size): the
-- two line up at the crossing (Hillsbrad 55.2, 14.1 is Alterac 53.2, 76.6), and the zone line runs along y 0.3282.
do
    local rects = { [1415] = { 0, 0, 1 }, [1424] = { 0.40, 0.30, 0.20 }, [1416] = { 0.5104 - 0.532 * 0.12, 0.3282 - 0.766 * 0.12, 0.12 } }
    maps[1424] = { name = "Hillsbrad Foothills", mapType = 3, parentMapID = 1415 }
    maps[1416] = { name = "Alterac Mountains", mapType = 3, parentMapID = 1415 }
    local vec = function(x, y) return { GetXY = function() return x, y end } end
    C_Map.GetWorldPosFromMapPos = function(mapID, v)
        local r = rects[mapID]
        if r then return 0, vec(r[1] + v.x * r[3], r[2] + v.y * r[3]) end
    end
    C_Map.GetMapPosFromWorldPos = function(continent, world, mapID)
        local r, x, y = rects[mapID], world:GetXY()
        if r then return 0, vec((x - r[1]) / r[3], (y - r[2]) / r[3]) end
    end
    C_Map.GetMapInfoAtPosition = function(mapID, x, y)
        if mapID == 1415 then return { mapID = y < 0.3282 and 1416 or 1424 } end
    end
    -- Hillsbrad Fields (Hillsbrad 45.0, 25.0) as Alterac's map has it.
    local _, world = C_Map.GetWorldPosFromMapPos(1424, { x = 0.45, y = 0.25 })
    local _, onAlterac = C_Map.GetMapPosFromWorldPos(0, world, 1416)
    local ax, ay = onAlterac:GetXY()
    pins[1416] = { { questID = 686, x = ax, y = ay }, { questID = 687, x = 0.40, y = 0.50 } }
    GetQuestUiMapID = function() return 1416 end
    local tribute = addon:GetQuestTarget(686)
    check(tribute and tribute.mapID == 1424 and math.abs(tribute.x - 0.45) < 1e-9 and math.abs(tribute.y - 0.25) < 1e-9,
        "a pin on Alterac's map over Hillsbrad Fields is placed on Hillsbrad's map: " .. tostring(tribute and tribute.id))
    local inAlterac = addon:GetQuestTarget(687)
    check(inAlterac and inAlterac.mapID == 1416, "one in Alterac itself stays on Alterac's map")
    local waypointOn = addon:PlaceAt(1416, ax, ay, "WAYPOINT")
    check(waypointOn and waypointOn.mapID == 1424, "a waypoint or TomTom point there goes on Hillsbrad's map too")

    -- The route from where the player stood (Hillsbrad 61.1, 28.9): straight there, not by the crossing. Planned to
    -- the spot left on Alterac's map, it is the detour seen in game.
    local function route(target)
        local from = { id = "YOU_hillsbrad", mapID = 1424, x = 0.611, y = 0.289 }
        local session = addon.Journey:Build(ctx, from, { target })
        local plan = session and addon.Journey:PlanEntry(session, { nodeIDs = { target.id } })
        local via = {}
        for _, step in ipairs(plan and plan.raw or {}) do via[#via + 1] = step.to end
        return plan, table.concat(via, " > ")
    end
    local plan, via = route(tribute)
    check(plan and #plan.raw == 1 and plan.raw[1].method == "walk" and plan.raw[1].to == tribute.id,
        "walked straight to the quest: " .. via)
    local _, detour = route({ id = "QUEST_ALTERAC_686", mapID = 1416, x = ax, y = ay })
    check(detour:find("BORDER_HILLSBRAD_FOOTHILLS_TO_ALTERAC_MOUNTAINS", 1, true),
        "left on Alterac's map it went by the crossing (the bug): " .. detour)
    maps[1424], maps[1416], pins[1416] = nil, nil, nil
end
C_Map.GetMapInfoAtPosition, C_Map.GetWorldPosFromMapPos, C_Map.GetMapPosFromWorldPos = realAt, realToWorld, realFromWorld

-- The player standing in Hillsbrad where Alterac's map reaches over it stays on Hillsbrad's map. The zone map's
-- GetMapInfoAtPosition answers with any map drawn over the spot, a neighbouring zone too, and the walled-city rule
-- took that for a city: at Hillsbrad 48.0, 35.4 the player went on Alterac's map, and the route to Bartolo's Yeti Fur
-- Cloak at Southshore walked up to the Alterac/Hillsbrad crossing and back down (3m43s, seen in game 2026-12-07).
-- Each map's world box is the Forever client's own (UiMapAssignment).
do
    local boxes = {   -- minX, minY, maxX, maxY: map x runs across world Y, map y across world X
        [1424] = { -1733.333, -2133.333, 400.0, 1066.667 },
        [1416] = { -366.667, -2016.667, 1500.0, 783.333 },
    }
    maps[1424] = { name = "Hillsbrad Foothills", mapType = 3, parentMapID = 1415 }
    maps[1416] = { name = "Alterac Mountains", mapType = 3, parentMapID = 1415 }
    local vec = function(x, y) return { GetXY = function() return x, y end } end
    local function onMap(mapID, wx, wy)
        local b = boxes[mapID]
        return (b[4] - wy) / (b[4] - b[2]), (b[3] - wx) / (b[3] - b[1])
    end
    C_Map.GetWorldPosFromMapPos = function(mapID, v)
        local b = boxes[mapID]
        if b then return 0, vec(b[3] - v.y * (b[3] - b[1]), b[4] - v.x * (b[4] - b[2])) end
    end
    C_Map.GetMapPosFromWorldPos = function(continent, world, mapID)
        if boxes[mapID] then return 0, vec(onMap(mapID, world:GetXY())) end
    end
    C_Map.GetMapInfoAtPosition = function(mapID, x, y)   -- as the client hit-tests a zone map: Alterac's map is over this part
        if mapID ~= 1424 then return nil end
        local _, world = C_Map.GetWorldPosFromMapPos(1424, { x = x, y = y })
        local ax, ay = onMap(1416, world:GetXY())
        if ax >= 0 and ax <= 1 and ay >= 0 and ay <= 1 then return { mapID = 1416 } end
        return { mapID = 1424 }
    end
    local realBest, realPos = C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition
    C_Map.GetBestMapForUnit = function() return 1424 end
    C_Map.GetPlayerMapPosition = function() return vec(0.480, 0.354) end
    local over = C_Map.GetMapInfoAtPosition(1424, 0.480, 0.354)
    check(over and over.mapID == 1416, "the stub has Alterac's map over the spot, as the client does")

    local start = realPlayerStart(addon)
    check(start and start.mapID == 1424 and math.abs(start.x - 0.480) < 1e-9 and math.abs(start.y - 0.354) < 1e-9,
        "the player in Hillsbrad under Alterac's map stays on Hillsbrad's map: " .. tostring(start and start.id))
    local southshore = addon:PlaceAt(1424, 0.505, 0.585, "QUEST")
    local session = addon.Journey:Build(ctx, start, { southshore })
    local plan = session and addon.Journey:PlanEntry(session, { nodeIDs = { southshore.id } })
    local via = {}
    for _, step in ipairs(plan and plan.raw or {}) do via[#via + 1] = step.to end
    check(plan and #plan.raw == 1 and plan.raw[1].method == "walk" and plan.raw[1].to == southshore.id,
        "walked straight down to Southshore, not by the crossing: " .. table.concat(via, " > "))

    -- A city is still found: Ironforge's map shares Dun Morogh's container (covered above with its own stubs).
    C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition = realBest, realPos
    maps[1424], maps[1416] = nil, nil
end
C_Map.GetMapInfoAtPosition, C_Map.GetWorldPosFromMapPos, C_Map.GetMapPosFromWorldPos = realAt, realToWorld, realFromWorld
GetQuestUiMapID = function() return 1453 end
q = addon:GetQuestTarget()
local withQuest = addon.Sections:Build(entries, ctx, dest, nil, q)
check(withQuest.top[1].key == "waypoint" and withQuest.top[2].key == "quest" and withQuest.top[2].dest == q
    and withQuest.top[2].name == "Quest: The Defias", "the quest is the pick after the waypoint: " .. tostring(withQuest.top[2].name))
check(addon:GetNodeName(q.id) == "Your quest", "its spot is named for the player")
C_SuperTrack, C_QuestLog, GetQuestUiMapID, C_Map.GetBestMapForUnit = nil, nil, nil, nil

-- Where flying is allowed a waypoint can be flown to from nodes in range, not only walked to: so a
-- route can end "fly to your waypoint" (Forever has no flying, so its waypoints stay walk-only, above).
local flyPath = addon.World:GetNodeContainer("TAXI_2").path
addon.Containers[flyPath] = { fly = true }
addon.World:Build()
local flySession = addon.Journey:Build(ctx, start, { dest })
local flyEdge
for _, e in ipairs(flySession.graph.adjacency["TAXI_2"] or {}) do
    if e.to == dest.id and e.method == "fly" then flyEdge = e end
end
check(flyEdge and flyEdge.cost > 0, "a flyable zone gets a fly edge to the waypoint from a node in range")
local flyPlan = addon.Journey:PlanEntry(flySession, pick)
check(flyPlan and flyPlan.steps[#flyPlan.steps].nodeID == dest.id, "and the waypoint is still reachable")
addon.Containers[flyPath] = nil
addon.World:Build()
