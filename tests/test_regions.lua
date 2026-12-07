-- Parts of a zone cut off from the rest by terrain: a spot inside one walks only among its nodes and leaves by its
-- way out.
--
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

-- Redridge's east strip (the road from the second Riverglades crossing to the Swamp of Sorrows) and Rut'theran Village
-- under Teldrassil are cut off the same way, and drawn as regions too. A spot there, and a node the generated data put
-- in the zone (their skinning and fishing trainers), is in the cut-off part.
local REDRIDGE, TELDRASSIL = 1433, 1438
local east = World:GetContainer("easternkingdoms.redridge_mountains.east")
local rut = World:GetContainer("kalimdor.teldrassil.ruttheran")
check(World:GetContainerForMap(REDRIDGE, nil, 0.870, 0.450) == east, "the road down Redridge's east side is in the strip")
check(World:GetContainerForMap(REDRIDGE, nil, 0.664, 0.143) == east, "so is the road below the Riverglades crossing")
check(World:GetContainerForMap(REDRIDGE, nil, 0.268, 0.445) ~= east, "Lakeshire isn't")
check(World:GetContainerForMap(REDRIDGE, nil, 0.750, 0.490) ~= east, "nor the Tower of Ilgalar")
check(World:GetNodeContainer("TRAINER_SKINNING_6295") == east, "Redridge's skinning trainer, on the road to the Swamp, is in the strip")
check(World:GetContainerForMap(TELDRASSIL, nil, 0.560, 0.930) == rut, "Rut'theran's shore is Rut'theran")
check(World:GetContainerForMap(TELDRASSIL, nil, 0.556, 0.598) ~= rut, "Dolanaar isn't")
check(World:GetNodeContainer("TRAINER_FISHING_3607") == rut, "the fishing trainer in Rut'theran is in Rut'theran")
check(World:GetContainerForMap(REDRIDGE) ~= east and World:GetContainerForMap(TELDRASSIL) ~= rut,
    "neither is its map's own container")

-- From the road in the strip, Lakeshire's inn isn't a straight walk over the mountains.
local strip = { id = "YOU_1433_1740_900", mapID = REDRIDGE, x = 0.870, y = 0.450 }
local inn = { id = "QUEST_1433_536_890", mapID = REDRIDGE, x = 0.268, y = 0.445 }
plan, via = route(strip, inn)
check(plan and not (#plan.raw == 1 and plan.raw[1].from == strip.id), "out of the strip by a crossing: " .. via)
check(via:find("BORDER_REDRIDGE_MOUNTAINS_TO_", 1, true), "by one of the strip's crossings: " .. via)

-- From Rut'theran's shore to Dolanaar: up by the portal to Darnassus, not a walk up the tree.
local shore = { id = "YOU_1438_1120_1860", mapID = TELDRASSIL, x = 0.560, y = 0.930 }
local dolanaar = { id = "QUEST_1438_1112_1196", mapID = TELDRASSIL, x = 0.556, y = 0.598 }
plan, via = route(shore, dolanaar)
check(plan and via:find("PORTAL_RUTTHERAN_DARNASSUS", 1, true), "up by the portal: " .. via)

-- Coldridge Valley, Dalaran and Nijel's Point, found by tools/roads/audit_detours.py and checked on the map
-- (2026-12-07): each is a region whose nodes walk out only by its one way.
local DUN_MOROGH, ALTERAC, DESOLACE = 1426, 1416, 1443
local cold = World:GetContainer("easternkingdoms.dun_morogh.coldridge")
local dal = World:GetContainer("easternkingdoms.alterac_mountains.dalaran")
local nijel = World:GetContainer("kalimdor.desolace.nijels_point")
check(cold and dal and nijel, "the three parts exist")
for _, id in ipairs({ "TRAINER_WARRIOR_912", "TRAINER_MAGE_944", "PASS_COLDRIDGE_PASS_VALLEY" }) do
    check(World:GetNodeContainer(id) == cold, id .. " is in Coldridge Valley")
end
check(World:GetNodeContainer("PASS_COLDRIDGE_PASS") ~= cold, "the tunnel's far end is in Dun Morogh's main valley")
for _, id in ipairs({ "CITY_DALARAN", "DOCK_DALARAN", "PORTAL_DALARAN_STORMWIND", "INN_C1416_183_666",
                      "TRAINER_MAGE_C1416_177_695", "STABLE_C1416_198_702", "INSTANCE_CITY_OF_DALARAN", "PASS_DALARAN_GATE_INSIDE" }) do
    check(World:GetNodeContainer(id) == dal, id .. " is inside Dalaran's walls")
end
for _, id in ipairs({ "PASS_DALARAN_GATE", "BORDER_ALTERAC_MOUNTAINS_TO_HILLSBRAD_FOOTHILLS" }) do
    check(World:GetNodeContainer(id) ~= dal, id .. " is outside Dalaran's walls")
end
for _, id in ipairs({ "TAXI_37", "INN_11103", "STABLE_11104", "TOWN_NIJELS_POINT", "PASS_NIJELS_POINT_INSIDE" }) do
    check(World:GetNodeContainer(id) == nijel, id .. " is in Nijel's Point")
end
check(World:GetNodeContainer("PASS_NIJELS_POINT") ~= nijel, "the foot of the ramp is in Desolace")

local function through(from, to, pass, what)
    local p, v = route(from, to)
    check(p and p.raw[#p.raw].to == to.id, what .. ": a route: " .. v)
    check(p and v:find(pass, 1, true), what .. ": by " .. pass .. ": " .. v)
end
through({ id = "YOU_1426_570_1340", mapID = DUN_MOROGH, x = 0.285, y = 0.670 },
    { id = "QUEST_1426_940_960", mapID = DUN_MOROGH, x = 0.470, y = 0.480 }, "PASS_COLDRIDGE_PASS", "Anvilmar to Kharanos")
through({ id = "YOU_1416_300_1400", mapID = ALTERAC, x = 0.150, y = 0.700 },
    { id = "QUEST_1416_800_1400", mapID = ALTERAC, x = 0.400, y = 0.700 }, "PASS_DALARAN_GATE", "Dalaran out to the hills")
through({ id = "YOU_1443_1100_1100", mapID = DESOLACE, x = 0.550, y = 0.550 },
    { id = "QUEST_1443_1320_140", mapID = DESOLACE, x = 0.660, y = 0.070 }, "PASS_NIJELS_POINT", "Desolace up to Nijel's Point")
