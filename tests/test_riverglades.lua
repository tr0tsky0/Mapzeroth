-- Riverglades' western highlands (the road from the Burning Steppes and Redridge crossings down to the Swamp of
-- Sorrows) are cut off from the valley by a ridge, and the way between is the pass by Twilight's Shroud. The player at
-- Riverglades 25.4, 71.6 was walked straight over the ridge to The Lost Scout at 39.5, 75.5 (2m35s, seen in game
-- 2026-12-07): both spots were in the one Riverglades container, so a walk joined them directly.
useTestDistances()
addon.World:Build()

local World = addon.World
local RIVERGLADES = 2548
local main = World:GetContainer("easternkingdoms.riverglades")
local west = World:GetContainer("easternkingdoms.riverglades.west")
check(main and west and west.parent == main, "the western highlands are a part of Riverglades of their own")

-- Which part a spot is in.
check(World:GetContainerForMap(RIVERGLADES) == main, "the map's own container is still the valley's")
check(World:GetContainerForMap(RIVERGLADES, nil, 0.254, 0.716) == west, "the player's spot is in the western highlands")
check(World:GetContainerForMap(RIVERGLADES, nil, 0.395, 0.755) == main, "The Lost Scout, over the ridge, is in the valley")
check(World:GetContainerForMap(RIVERGLADES, nil, 0.606, 0.816) == main, "Farholde Keep is in the valley")
check(World:GetContainerForMap(RIVERGLADES, nil, 0.375, 0.373) == main, "Kroldok Stronghold is in the valley")
for _, id in ipairs({ "BORDER_RIVERGLADES_TO_BURNING_STEPPES", "BORDER_RIVERGLADES_TO_REDRIDGE_MOUNTAINS",
                      "BORDER_RIVERGLADES_TO_REDRIDGE_MOUNTAINS_2", "BORDER_RIVERGLADES_TO_SWAMP_OF_SORROWS",
                      "PASS_TWILIGHTS_SHROUD_WEST" }) do
    local node = World:GetNode(id)
    check(node and World:GetNodeContainer(id) == west, id .. " is in the western highlands")
    check(World:GetContainerForMap(node.mapID, nil, node.x, node.y) == west, id .. " lies inside the drawn region")
end
for _, id in ipairs({ "BORDER_RIVERGLADES_TO_BADLANDS", "TAXI_3276", "TAXI_3203", "DOCK_POWDERFUSE", "PASS_TWILIGHTS_SHROUD" }) do
    check(World:GetNodeContainer(id) == main, id .. " is in the valley")
end

-- The pass isn't a place to go: it is named by its area, and not offered as a destination.
C_Map = C_Map or {}
C_Map.GetAreaInfo = function(id) return id == 16685 and "Twilight's Shroud" or nil end
C_Map.GetMapInfo = function(id) return id == RIVERGLADES and { name = "Riverglades", mapType = 3 } or nil end
addon:ClearNodeNameCache()
check(addon:GetNodeName("PASS_TWILIGHTS_SHROUD") == "Twilight's Shroud", "the pass takes the client's name for its area")
check(addon:NodeKindFromID("PASS_TWILIGHTS_SHROUD_WEST") == "PASS", "a pass is a kind of its own")

-- The route from the player to The Lost Scout goes by the pass, not over the ridge.
local ctx = makeCtx({ faction = "Alliance", level = 37 })
local start = { id = "YOU_2548_508_1432", mapID = RIVERGLADES, x = 0.254, y = 0.716 }
local quest = { id = "QUEST_2548_790_1510", mapID = RIVERGLADES, x = 0.395, y = 0.755 }
local function route(from, to)
    local session = addon.Journey:Build(ctx, from, { to })
    local plan = session and addon.Journey:PlanEntry(session, { nodeIDs = { to.id } })
    local via = {}
    for _, step in ipairs(plan and plan.raw or {}) do via[#via + 1] = step.method .. ":" .. step.to end
    return plan, table.concat(via, " > ")
end
local plan, via = route(start, quest)
check(plan and plan.raw[#plan.raw].to == quest.id, "a route to the quest: " .. via)
check(not (#plan.raw == 1 and plan.raw[1].from == start.id), "not one straight walk over the ridge: " .. via)
check(via:find("walk:PASS_TWILIGHTS_SHROUD_WEST > walk:PASS_TWILIGHTS_SHROUD >", 1, true),
    "through the pass by Twilight's Shroud: " .. via)
for _, step in ipairs(plan.raw) do
    check(step.method == "walk", "on foot all the way: " .. via)
end

-- In the valley, a walk to the quest is still straight there.
local valley = { id = "YOU_2548_1100_1600", mapID = RIVERGLADES, x = 0.550, y = 0.800 }
plan, via = route(valley, quest)
check(plan and #plan.raw == 1 and plan.raw[1].method == "walk" and plan.raw[1].to == quest.id,
    "from the valley the quest is one walk: " .. via)

-- And the other way, from the valley up to the road by the Redridge crossing, goes by the pass too.
local road = { id = "QUEST_2548_480_1500", mapID = RIVERGLADES, x = 0.240, y = 0.750 }
plan, via = route(valley, road)
check(plan and via:find("PASS_TWILIGHTS_SHROUD > walk:PASS_TWILIGHTS_SHROUD_WEST", 1, true),
    "from the valley into the highlands by the pass: " .. via)
