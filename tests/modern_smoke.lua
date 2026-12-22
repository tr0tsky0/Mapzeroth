-- A structural smoke test for Modern's data (Data/Modern, hand-maintained since 2026-10-16; first converted from
-- the 1.x addon's): not a real coverage suite, just "does the data load into the real engine without falling over,
-- and does grouping/routing/naming look sane."
--   python tests/harness.py --modern modern_smoke
-- The shipped Geometry.lua, as loaded: a test below clears it to exercise the live pass.
local SHIPPED_GEOMETRY, SHIPPED_META, SHIPPED_PACKED = addon.Geometry, addon.GeometryMeta, addon.GeometryPacked

useTestDistances()
addon.World:Build()

-- A flight master is TAXI_<TaxiNodes id>, so it gets a free, properly-localized name from the client, the same as
-- Forever's, instead of showing its raw id. Ironforge's is TAXI_6.
local ironforgeFlight = addon.World:GetNode("TAXI_6")
check(ironforgeFlight, "Ironforge's flight master carried its real taxi id through the rename")
local maps = {
    [87] = { name = "Elwynn Forest", mapType = 3, parentMapID = 13 },
    [13] = { name = "Eastern Kingdoms", mapType = 2, parentMapID = 946 },
    [946] = { name = "Azeroth", mapType = 1, parentMapID = 0 },
}
C_Map = { GetMapInfo = function(id) return maps[id] end }
Enum = { UIMapType = { Continent = 2 } }
C_TaxiMap = { GetTaxiNodesForMap = function(id)
    if id == 13 then return { { nodeID = 6, name = "Ironforge, Dun Morogh" } } end
    return {}
end }
check(addon:GetNodeName("TAXI_6") == "Ironforge Flight Master",
    "a renamed flight master resolves to the client's own name (place without its zone), not its raw id: " .. addon:GetNodeName("TAXI_6"))

-- Same idea for a dungeon entrance: INSTANCE_<NAME> with its journalInstanceID (The Stonecore's is 67).
check(addon.World:GetNode("INSTANCE_THE_STONECORE"), "The Stonecore carried its real journal instance id through the rename")
EJ_GetInstanceInfo = function(id) if id == 67 then return "The Stonecore" end end
check(addon:GetNodeName("INSTANCE_THE_STONECORE") == "The Stonecore",
    "a renamed dungeon entrance resolves via the Dungeon Journal, not its raw id: " .. addon:GetNodeName("INSTANCE_THE_STONECORE"))

local total, containers = 0, {}
addon.World:ForEachNode(function(node)
    total = total + 1
    local c = addon.World:GetNodeContainer(node.id)
    check(c, "every node resolves to a container: " .. node.id)
    containers[c.path] = (containers[c.path] or 0) + 1
end)
local stables = #addon.Nodes.Stables
check(total == 1857 + stables, "every node made it into the tree (1341 places + 24 city centres + 492 inns, a town is its inn; + "
    .. stables .. " stables): " .. total)
check(#addon.World:GetDuplicateNodeIDs() == 0, "no id collided going into the flat node table: "
    .. table.concat(addon.World:GetDuplicateNodeIDs(), ", "))

-- Stormwind (map 84) is a real one to eyeball: several outdoor nodes plus its own interior
-- container (the several portal rooms grouped together: one interior container per map).
check(containers["ek_overworld.map84"] and containers["ek_overworld.map84"] > 1,
    "Stormwind's outdoor container holds more than one node")
check(containers["ek_overworld.map84.interior"] == 16, "and its interior container holds the 16 portal-floor nodes: "
    .. tostring(containers["ek_overworld.map84.interior"]))
check(containers["ek_overworld.map84.mage_tower"] == 2, "and the Mage Tower stairwell its door and the Honor Hold Mage: "
    .. tostring(containers["ek_overworld.map84.mage_tower"]))

-- A phase-tagged pair (Darkshore) landed in two different containers, not one -- the whole
-- point of the _art<N> suffix (see the script's docstring): nothing should claim they're
-- walkably joined.
local darkshorePresent = addon.World:GetNodeContainer("DARKSHORE_ZIDORMI_PRESENT")
local darkshorePast = addon.World:GetNodeContainer("DARKSHORE_ZIDORMI_PAST")
check(darkshorePresent and darkshorePast and darkshorePresent.path ~= darkshorePast.path,
    "Darkshore's two phase-states are different containers: " .. tostring(darkshorePresent and darkshorePresent.path)
    .. " vs " .. tostring(darkshorePast and darkshorePast.path))

-- The fly/indoor container flags this pass wrote (Data/Modern/Containers.lua) actually
-- resolve where expected.
check(addon.World:GetFlag(addon.World:GetContainer("quelthalas.map110"), "fly") == false,
    "Silvermoon City is marked no-fly")
check(addon.World:GetFlag(addon.World:GetContainer("ek_overworld.map84.interior"), "indoor") == true,
    "Stormwind's interior is marked indoor")
check(addon.World:GetFlag(addon.World:GetContainer("ek_overworld.map15"), "fly") ~= false,
    "an ordinary outdoor zone is not marked no-fly")

-- With no Edges data yet, the graph builder shouldn't error -- and geometry alone already
-- gives real ground-walk connectivity within a shared container (no authored edges needed
-- for two nodes on the same map to imply a walk between them).
local ctx = makeCtx({ faction = "Alliance" })
local graph = addon.TravelGraph:Build(ctx)
check(graph and graph.adjacency, "the graph builds with no edges data at all")
local stormwindNeighbors = graph.adjacency["STORMWIND_MAGE_TOWER_ENTRANCE"]
check(stormwindNeighbors and #stormwindNeighbors > 0,
    "a Stormwind outdoor node walks to at least one other Stormwind outdoor node, from geometry alone")

-- A real portal route: cost 0 + the loading tax, per the edge-conversion cost rules.
local toBoralus = addon.Pathfinder:FindPath(graph, "PORTAL_STORMWIND_BORALUS", "BORALUS")
check(toBoralus and #toBoralus.steps == 1 and toBoralus.steps[1].method == "portal",
    "a converted portal edge actually routes")
check(math.abs(toBoralus.cost - ctx.loadingScreenTax) < 0.01,
    "cost 0 plus the loading tax, nothing extra: " .. tostring(toBoralus and toBoralus.cost))

-- The Timeways: Silvermoon's portal in, and the Mythic+ season's one-way portals out to each dungeon
-- (Data/Modern/Edges.lua), walking on from where each lands to the entrance.
check(addon.World:GetFlag(addon.World:GetContainer("timeways.map2266"), "fly") == false, "the Timeways is no-fly")
for _, dungeon in ipairs({ "KINGS_REST", "RUBY_LIFE_POOLS", "TEMPLE_OF_SETHRALISS" }) do
    local trip = addon.Pathfinder:FindPath(graph, "PORTAL_SILVERMOON_TIMEWAYS", "INSTANCE_" .. dungeon)
    local through = trip and #trip.steps >= 2 and trip.steps[1].to == "PORTAL_TIMEWAYS_SILVERMOON"
    local out = false
    for _, step in ipairs(trip and trip.steps or {}) do
        if step.from == "PORTAL_TIMEWAYS_" .. dungeon and step.to == "TIMEWAYS_ARRIVAL_" .. dungeon then out = true end
    end
    check(through and out, "Silvermoon -> the Timeways -> " .. dungeon .. ": "
        .. (trip and tostring(#trip.steps) .. " steps, first to " .. trip.steps[1].to or "no route"))
end
local fromDornogal = addon.Pathfinder:FindPath(graph, "PORTAL_DORNOGAL_TIMEWAYS", "PORTAL_TIMEWAYS_KINGS_REST")
check(fromDornogal and fromDornogal.steps[1].method == "portal" and fromDornogal.steps[1].to == "PORTAL_TIMEWAYS_SILVERMOON",
    "Dornogal's portal still goes to the Timeways")
local toDornogal = addon.Pathfinder:FindPath(graph, "PORTAL_TIMEWAYS_SILVERMOON", "PORTAL_DORNOGAL_TIMEWAYS")
check(not toDornogal or toDornogal.steps[1].to ~= "PORTAL_DORNOGAL_TIMEWAYS", "but not back")
local back = addon.Pathfinder:FindPath(graph, "TIMEWAYS_ARRIVAL_KINGS_REST", "PORTAL_TIMEWAYS_KINGS_REST")
check(not back or back.steps[1].method ~= "portal" or back.steps[1].to ~= "PORTAL_TIMEWAYS_KINGS_REST",
    "the season's portals are one way")

-- Run-speed forms (Data/Modern/Movement.lua): indoors, where nobody mounts, a form and its talents set the pace.
do
    local indoor, outdoor = "ek_overworld.map2393.interior", "ek_overworld.map2393"
    local function speed(spells, talents, container)
        return addon:GetGroundSpeed(container, makeCtx({ spells = spells, talents = talents }))
    end
    check(math.abs(speed({}, {}, indoor) - addon.WALK_SPEED) < 1e-9, "on foot indoors: base speed")
    local wolf, icon = speed({ 2645 }, { [382215] = 2, [260878] = 1 }, indoor)
    check(math.abs(wolf - addon.WALK_SPEED * 1.66) < 1e-9 and icon and icon.spellID == 2645,
        "Ghost Wolf with both ranks of Winds of Al'Akir and Spirit Wolf: +66%: " .. wolf)
    check(math.abs(speed({ 2645 }, {}, indoor) - addon.WALK_SPEED * 1.3) < 1e-9, "Ghost Wolf alone: +30%")
    check(math.abs(speed({ 768 }, { [131768] = 1 }, indoor) - addon.WALK_SPEED * 1.45) < 1e-9,
        "Cat Form with Feline Swiftness: +45%")
    check(math.abs(speed({ 2645 }, { [382215] = 2, [260878] = 1 }, outdoor) - addon.WALK_SPEED * 2) < 1e-9,
        "outdoors the mount is still faster")
    check(math.abs(speed({ 5118, 186257, 783 }, {}, indoor) - addon.WALK_SPEED) < 1e-9,
        "Cheetah and Travel Form add nothing on Modern")
end

-- The Vaults of Atal'Utek: the Windcallers are a network of their own, leaving from the Amani Foothold Windcaller, not
-- from the zone's flight master a few steps away (TAXI_3288). Flying in and on to a Windcaller stop means landing,
-- walking over, and taking the Windcaller.
do
    local trip = addon.Pathfinder:FindPath(graph, "TAXI_3168", "FLIGHT_THE_UNDERBELLY")
    local fromFlightMaster, viaWindcaller = false, false
    for _, step in ipairs(trip and trip.steps or {}) do
        if step.from == "TAXI_3288" and step.method == "taxi" and step.to:find("^FLIGHT_") then fromFlightMaster = true end
        if step.from == "AMANI_FOOTHOLD_FLIGHT_2" and step.method == "taxi" then viaWindcaller = true end
    end
    check(trip and viaWindcaller and not fromFlightMaster,
        "into the Vaults by flight master, then on by the Windcallers: " .. (trip and methods(trip) or "no route"))
end

-- The two new requirement checkers this pass needed (EdgeRequirements.lua): holiday and
-- anyQuest, exercised directly rather than only through a route.
local noHoliday = makeCtx({})
local inHoliday = makeCtx({ holidays = { love_is_in_the_air = true } })
check(not addon:MeetsRequirements({ holiday = "love_is_in_the_air" }, noHoliday), "holiday gate closed by default")
check(addon:MeetsRequirements({ holiday = "love_is_in_the_air" }, inHoliday), "and open when ctx says it's live")
-- Winter Veil's sleigh (Ironforge -> the Greench daily in Hillsbrad): only while the Feast is on, and only for its
-- own faction's helper. Its time is the 30 s ride plus one loading screen.
do
    local function sleighTrip(faction, on, from)
        local c = makeCtx({ faction = faction, holidays = { feast_of_winters_veil = on } })
        local trip = addon.Pathfinder:FindPath(addon.TravelGraph:Build(c), from, "WINTER_VEIL_SLEIGH_HILLSBRAD")
        return trip, c
    end
    local trip, c = sleighTrip("Alliance", true, "WINTER_VEIL_SLEIGH_IRONFORGE")
    check(trip and #trip.steps == 1 and trip.steps[1].method == "sleigh", "the sleigh rides straight to Hillsbrad in the Feast")
    check(trip and math.abs(trip.cost - (30 + c.loadingScreenTax)) < 0.01,
        "30 s plus one loading screen: " .. tostring(trip and trip.cost))
    local off = sleighTrip("Alliance", false, "WINTER_VEIL_SLEIGH_IRONFORGE")
    check(not off or off.steps[1].method ~= "sleigh", "no sleigh once the Feast is over")
    local horde = sleighTrip("Horde", true, "WINTER_VEIL_SLEIGH_IRONFORGE")
    check(not horde or horde.steps[1].method ~= "sleigh", "the Horde doesn't ride Ironforge's sleigh")
    local org = sleighTrip("Horde", true, "WINTER_VEIL_SLEIGH_ORGRIMMAR")
    check(org and org.steps[1].method == "sleigh", "Orgrimmar's helper flies the Horde there")
    check(addon:GetNodeName("WINTER_VEIL_SLEIGH_IRONFORGE") == "Father Winter's Helper", "the helper is named")
end
local neitherQuest = makeCtx({})
local oneQuest = makeCtx({ quests = { [47098] = true } })
check(not addon:MeetsRequirements({ anyQuest = { 50769, 47098 } }, neitherQuest), "anyQuest: neither done, closed")
check(addon:MeetsRequirements({ anyQuest = { 50769, 47098 } }, oneQuest), "anyQuest: either one is enough")

-- The old `mapArtID` gate is not a requirement any more: the generator turns it into the edge's `inPhase`.
do
    local gated = 0
    for _, edge in ipairs(addon.Edges) do
        check(not (edge.requirements and edge.requirements.mapArtID), "no edge keeps a mapArtID requirement")
        if edge.inPhase then gated = gated + 1 end
    end
    check(gated == 21, "21 edges are gated on a phase (18 from the old data, Azuremyst's portal to present Darkshore, Orgrimmar's portal to Undercity on each side of Tirisfal): " .. gated)
end

-- Abilities (Data/Modern/Abilities.lua): a real Mage teleport seeds the
-- search from anywhere, exactly like Forever's own Moonglade teleport does.
local mage = makeCtx({ faction = "Alliance", class = "MAGE", spells = { 3561 } })
local mageGraph = addon.TravelGraph:Build(mage)
local viaTeleport = addon.Pathfinder:FindPath(mageGraph, "IRONFORGE", "STORMWIND_PORTAL_ROOM_LOWER")
check(viaTeleport and viaTeleport.steps[1].method == "teleport",
    "a Mage teleports to Stormwind from anywhere: " .. tostring(viaTeleport and viaTeleport.steps[1].method))
local noSpellGraph = addon.TravelGraph:Build(makeCtx({ faction = "Alliance", class = "MAGE" }))
local noTeleport = addon.Pathfinder:FindPath(noSpellGraph, "IRONFORGE", "STORMWIND_PORTAL_ROOM_LOWER")
check(not noTeleport or noTeleport.steps[1].method ~= "teleport", "without the spell, no teleport")

-- A dungeon-teleport toy (an Item, itemID-gated, fixed destination) that only made it into
-- the data because its old destination got renamed to a real INSTANCE_<id> first.
check(addon.World:GetNode("INSTANCE_THE_STONECORE"), "The Stonecore (from the earlier instance-rename pass) still exists")
local karazhanSeal = makeCtx({ faction = "Alliance", items = { 142469 } })
local viaItem = addon.Pathfinder:FindPath(addon.TravelGraph:Build(karazhanSeal), "IRONFORGE", "KARAZHAN")
check(viaItem and viaItem.steps[1].method == "teleport",
    "an Item ability (Violet Seal of the Grand Magus) routes to a fixed destination too")

print(string.format("modern_smoke: %d nodes, %d distinct containers", total, (function()
    local n = 0
    for _ in pairs(containers) do n = n + 1 end
    return n
end)()))

-- Captured in game: the Lycaneum's portal room is an interior, reached on foot from
-- its outside entrance, not by a 2 s hop from the dungeon entrance next door.
check(addon.World:GetNode("LYCANEUM_ENTRANCE"), "the Lycaneum entrance is in the tree")
check(addon.World:GetFlag(addon.World:GetContainer("ek_overworld.map2649"), "indoor") == true, "the Lycaneum is marked indoor")
local lycGraph = addon.TravelGraph:Build(makeCtx({ faction = "Alliance" }))
local flyIntoLycaneum, walkOut = false, false
for from, list in pairs(lycGraph.adjacency) do
    for _, e in ipairs(list) do
        if e.method == "fly" and (from == "PORTAL_MAGISTERS_SILVERMOON" or e.to == "PORTAL_MAGISTERS_SILVERMOON") then flyIntoLycaneum = true end
        if from == "LYCANEUM_ENTRANCE" and e.to == "PORTAL_MAGISTERS_SILVERMOON" and e.method == "walk" and e.cost > 0 then walkOut = true end
    end
end
check(not flyIntoLycaneum, "nothing flies to or from the Lycaneum's portal room (an interior: no 2 s hop into it)")
check(walkOut, "the way in is a walk from its outside door, costed from distance")

-- A toy is owned through the toy box, not the bags (the old data's type = "toy", carried through as
-- toy = true): Personal Key to the Arcantina is one, and the bag-count check never saw it.
local withKey = addon.TravelGraph:Build(makeCtx({ faction = "Alliance", toys = { 253629 } }))
local keyRoute = addon.Pathfinder:FindPath(withKey, "IRONFORGE", "ARCANTINA_ENTRANCE")
check(keyRoute and keyRoute.steps[1].method == "teleport" and keyRoute.steps[1].source.itemID == 253629,
    "a character who owns the toy can use it from anywhere: " .. tostring(keyRoute and keyRoute.steps[1].method))
-- (An unlearned toy still in the bags is an ordinary usable item, so the bag count still counts too.)

-- The live geometry pass (used whenever the shipped Geometry.lua is stale) must still link a continent with
-- hundreds of flyable nodes: it once skipped any continent over a cap, so a stale file left Silvermoon with no
-- way to fly to Eversong or Zul'Aman ("no route" to Windrunner Spire, Den of Nalorakk, Maisara Caverns).
addon.Geometry, addon.GeometryMeta, addon.GeometryPacked = nil, nil, nil
addon.World:Build()
local live = addon.TravelGraph:Build(makeCtx({ faction = "Alliance" }))
local function flies(from, to)
    for _, e in ipairs(live.adjacency[from] or {}) do
        if e.to == to and e.method == "fly" then return true end
    end
    return false
end
check(flies("PORTAL_SILVERMOON_ARCANTINA", "INSTANCE_WINDRUNNER_SPIRE") or flies("PORTAL_SILVERMOON_ARCANTINA", "PORTAL_EVERSONG_HARANDAR"),
    "the live pass gives Eastern Kingdoms its fly edges, however many flyable nodes it has")

-- Oribos: the flight master is on the Ring, a floor (map) of its own, reached by the pad on the main floor. The old
-- data's one "walk" between the two maps couldn't be measured and was dropped; the pad route replaces it, so the
-- flights out of Oribos (to Maldraxxus, Bastion, Ardenweald, Revendreth) are reachable.
addon.World:Build()
useTestDistances()
local oribos = addon.TravelGraph:Build(makeCtx({ faction = "Alliance" }))
local direct, padCost = false, nil
for _, e in ipairs(oribos.adjacency["ORIBOS"] or {}) do
    if e.to == "TAXI_2395" then direct = true end
end
for _, e in ipairs(oribos.adjacency["ORIBOS_TRANSFERENCE_PAD"] or {}) do
    if e.to == "ORIBOS_TRANSFERENCE_RING" and e.method == "portal" then padCost = e.cost end
end
check(not direct, "no one-hop walk from the Oribos entrance to the flight master any more")
check(padCost == 3, "the pad is a short hop with no loading screen: " .. tostring(padCost))
local plaguefall = addon.Pathfinder:FindPath(oribos, "ORIBOS", "INSTANCE_PLAGUEFALL")
local viaPad = false
for _, step in ipairs(plaguefall and plaguefall.steps or {}) do
    if step.to == "ORIBOS_TRANSFERENCE_RING" then viaPad = true end
end
check(plaguefall and viaPad, "Plaguefall from Oribos goes up by the pad, then the flight master")

-- No route because of a flight we can't be sure the player has found: the panel says which, not just "no route".
local unsure = makeCtx({ faction = "Alliance" })
setFlights(unsure, function() return nil end)
local session = addon.Journey:Build(unsure, { id = "ORIBOS", mapID = 1670, x = 0.203, y = 0.503 })
local plan, why = addon.Journey:Plan(session, "INSTANCE_CASTLE_NATHRIA")
check(plan == nil and why and why.nodeID and not why.known, "no route, with the flight in the way named: " .. tostring(why and why.nodeID))
check(addon.Journey:HintText(why):find("flight"), "and a sentence for it: " .. tostring(addon.Journey:HintText(why)))
setFlights(unsure, function(id) if id == "TAXI_2514" then return false end return true end)
session = addon.Journey:Build(unsure, { id = "ORIBOS", mapID = 1670, x = 0.203, y = 0.503 })
local _, known = addon.Journey:Plan(session, "INSTANCE_CASTLE_NATHRIA")
check(known and known.known and known.nodeID == "TAXI_2514", "a flight a window said isn't found is named as such")

-- "Assume flight points are found" (ctx.flightUsable): a flight point no window has said anything about is used, and
-- the route says so; one a window reported as not found never is.
local assuming = makeCtx({ faction = "Alliance" })
setFlights(assuming, function(id) if id == "TAXI_2519" then return false end return nil end, true)
local start = { id = "ORIBOS", mapID = 1670, x = 0.203, y = 0.503 }
local assumedPlan = addon.Journey:Plan(addon.Journey:Build(assuming, start), "INSTANCE_CASTLE_NATHRIA")
check(assumedPlan and assumedPlan.assumed and #assumedPlan.assumed >= 1, "an unconfirmed flight is used, and the plan says which")
check(addon.Journey:AssumedText(assumedPlan):find("flight master"), "with a line telling the player how to confirm it")
local blocked = addon.Journey:Plan(addon.Journey:Build(assuming, start), "INSTANCE_SPIRES_OF_ASCENSION")      -- Spires of Ascension: only via TAXI_2519
check(blocked == nil, "but a flight a window said isn't found is never taken, however the setting reads")

-- A waypoint on Stormwind's map (the Trade District) is out in the open, not among the portal rooms: a map's
-- container prefers an outdoor one, though the portal rooms outnumber the streets. Teleport in, walk out of the
-- Mage Tower, fly to the waypoint -- not one "walk to the waypoint" from the portal room. Real distances here: the test
-- ones put every other map a flat 3000 yards away, so the start could fly straight to the waypoint across the sea.
useRetailDistances()
addon.World:Build()
local streets = addon.World:GetContainerForMap(84)
check(streets and not addon.World:GetFlag(streets, "indoor"), "Stormwind's map is the outdoor city: " .. tostring(streets and streets.path))
local waypoint = { id = "WAYPOINT_TEST", mapID = 84, x = 0.58, y = 0.70 }
local mageCtx = makeCtx({ faction = "Alliance", class = "MAGE", spells = { 3561 } })
local theramore = addon.World:GetNode("TAXI_32")    -- across the sea: no flying there, so the teleport it is
local from = { id = "START_THERAMORE", mapID = theramore.mapID, x = theramore.x, y = theramore.y }
local session = addon.Journey:Build(mageCtx, from, { waypoint })
local trip = addon.Journey:Plan(session, "WAYPOINT_TEST")
local kinds = {}
for _, step in ipairs(trip and trip.steps or {}) do kinds[#kinds + 1] = step.method end
check(trip and kinds[#kinds] == "fly", "the last leg to a waypoint in Stormwind is a flight: " .. table.concat(kinds, ","))
check(trip and #kinds >= 3 and kinds[1] == "teleport" and kinds[2] == "walk", "teleport, walk out of the tower, then fly: " .. table.concat(kinds, ","))
useTestDistances()

-- Bizmo's Brawlpub (where the Pugilist's ring lands you) is on a map of its own inside the Deeprun Tram's: walk to the
-- door, through to the tram (no loading screen), along to the stairs, up to Stormwind (one loading screen), then fly.
-- Nothing flies out of the interiors, and the ring's destination is where you actually land.
addon.World:Build()
local landing = addon.World:GetNode("BIZMOS_BRAWLPUB")
check(landing and landing.mapID == 500 and addon.World:GetFlag(addon.World:GetNodeContainer("BIZMOS_BRAWLPUB"), "indoor") == true,
    "Bizmo's Brawlpub is an indoor map of its own")
local brawlCtx = makeCtx({ faction = "Alliance" })
local brawlGraph = addon.TravelGraph:Build(brawlCtx)
local flyOutOfInterior = false
for _, id in ipairs({ "BIZMOS_BRAWLPUB", "TRAM_BIZMOS_TO", "TRAM_TO_BIZMOS", "DEEPRUN_TRAM_TO_STORMWIND" }) do
    for _, e in ipairs(brawlGraph.adjacency[id] or {}) do
        if e.method == "fly" then flyOutOfInterior = true end
    end
end
check(not flyOutOfInterior, "nothing flies out of the tram or the brawlpub")
local brawlStart = { id = "START_BRAWLPUB", mapID = landing.mapID, x = landing.x, y = landing.y }
local brawlTrip = addon.Journey:Plan(addon.Journey:Build(brawlCtx, brawlStart, { { id = "WAYPOINT_SW", mapID = 84, x = 0.58, y = 0.70 } }), "WAYPOINT_SW")
local brawlKinds = {}
for _, step in ipairs(brawlTrip and brawlTrip.steps or {}) do brawlKinds[#brawlKinds + 1] = step.method end
check(brawlTrip and brawlKinds[#brawlKinds] == "fly" and brawlKinds[1] == "walk", "out through the tram, then a flight: " .. table.concat(brawlKinds, ","))
-- Exactly one loading screen on the way (the tram to Stormwind; Bizmo's to the tram has none): the same trip priced
-- with the loading screens free is one tax cheaper.
local freeCtx = makeCtx({ faction = "Alliance", loadingScreenTax = 0 })
local freeTrip = addon.Journey:Plan(addon.Journey:Build(freeCtx, brawlStart, { { id = "WAYPOINT_SW", mapID = 84, x = 0.58, y = 0.70 } }), "WAYPOINT_SW")
check(math.abs((brawlTrip.cost - freeTrip.cost) - brawlCtx.loadingScreenTax) < 1e-6,
    "one loading screen on the way out: " .. tostring(brawlTrip.cost - freeTrip.cost))

-- A portal we have no name for is named for where it leads (the client's name for the map beyond), so the walk
-- to it reads "Walk to Orgrimmar Portal", not the name of the map it stands in; a room of several portals isn't.
maps[85] = { name = "Orgrimmar", mapType = 3, parentMapID = 12 }
maps[2393] = { name = "Silvermoon City", mapType = 3, parentMapID = 13 }
addon:ClearNodeNameCache()
check(addon:GetNodeName("PORTAL_SILVERMOON_ORGRIMMAR") == "Orgrimmar Portal",
    "a one-way-out portal is named for its destination: " .. addon:GetNodeName("PORTAL_SILVERMOON_ORGRIMMAR"))
check(addon:HasNodeName("PORTAL_SILVERMOON_ORGRIMMAR") == false, "though that isn't a name of its own, so the portal step still reads 'Take the portal to ...'")
check(addon:GetNodeName("SILVERMOON_PORTAL_ROOM") == "Silvermoon City", "a portal room with no single destination keeps its map's name: " .. addon:GetNodeName("SILVERMOON_PORTAL_ROOM"))

-- The way to a portal names the portal, not the map you're already in: the portal room's door has no name of its
-- own, and Bel'ameth (named by its area) is a hub of several portals, so neither stands in for the portal.
maps[84] = { name = "Stormwind City", mapType = 3, parentMapID = 13 }
maps[198] = { name = "Mount Hyjal", mapType = 3, parentMapID = 12 }
maps[2239] = { name = "Amirdrassil", mapType = 3, parentMapID = 2274 }
local getAreaInfo = C_Map.GetAreaInfo
C_Map.GetAreaInfo = function(area) if area == 15115 then return "Bel'ameth" end end
addon:ClearNodeNameCache()
local function texts(faction, from, to)
    local trip = addon.Journey:Plan(addon.Journey:Build(makeCtx({ faction = faction, level = 80 }),
        { id = "START_PORTALS", mapID = from[1], x = from[2], y = from[3] },
        { { id = "WAYPOINT_PORTALS", mapID = to[1], x = to[2], y = to[3] } }), "WAYPOINT_PORTALS")
    local list = {}
    for _, step in ipairs(trip and trip.steps or {}) do list[#list + 1] = step.text end
    return table.concat(list, " / ")
end
local toStormwind = texts("Alliance", { 2393, 0.45, 0.60 }, { 84, 0.60, 0.70 })
-- Modern counts every character mounted outdoors (Data/Modern/Movement.lua), so the way to the portal is ridden.
check(toStormwind:find("^Go to Stormwind City Portal / Ride to Stormwind City Portal / Take the portal to Stormwind City"),
    "Silvermoon to the Stormwind portal: " .. toStormwind)
local toHyjal = texts("Alliance", { 2239, 0.50, 0.60 }, { 198, 0.60, 0.30 })
check(toHyjal:find("Go to Mount Hyjal Portal / Take the portal to Mount Hyjal", 1, true), "Bel'ameth to the Hyjal portal: " .. toHyjal)
local fromHyjal = texts("Alliance", { 84, 0.60, 0.70 }, { 2239, 0.50, 0.60 })
check(fromHyjal:find("Use Portal to Bel'ameth", 1, true) and not fromHyjal:find("Use Bel'ameth", 1, true),
    "a portal out of Hyjal reads by the game's name for it, not 'Use Bel'ameth': " .. fromHyjal)
check(not fromHyjal:find("Amirdrassil Portal", 1, true), "the way to it names Bel'ameth too, not its map: " .. fromHyjal)
-- Arriving where a portal on stands (old Silvermoon's arrival is its portal to Orgrimmar) names the map, not that portal.
maps[110] = { name = "Silvermoon City", mapType = 3, parentMapID = 13 }
maps[18] = { name = "Tirisfal Glades", mapType = 3, parentMapID = 13 }
-- Dazar'alor's portal room is the Great Seal (map 1163), in through its door: each portal is its own spot in it.
-- Measured as the client does (map 1163 is a map of its own, so the test distances can't place it).
do
    maps[88] = { name = "Thunder Bluff", mapType = 3, parentMapID = 12 }
    addon:ClearNodeNameCache()
    useRetailDistances()
    local session = addon.Journey:Build(makeCtx({ faction = "Horde", level = 80 }),
        { id = "START_DAZARALOR_SEAL", mapID = 1165, x = 0.4990, y = 0.4300 })
    local plan = addon.Journey:Plan(session, "THUNDER_BLUFF")
    useTestDistances()
    local seen, viaPortal = {}, false
    for _, step in ipairs(plan and plan.steps or {}) do
        seen[#seen + 1] = step.method .. ":" .. tostring(step.fromID) .. ">" .. tostring(step.nodeID)
        if step.method == "portal" and step.fromID == "PORTAL_DAZARALOR_THUNDER_BLUFF" then
            viaPortal = true
            check(step.clickPortal, "a portal with a game name is one you click (the navigator says so), not walk into")
        end
    end
    check(viaPortal, "Dazar'alor to Thunder Bluff uses the Great Seal's Thunder Bluff portal: " .. table.concat(seen, ", "))
end
-- Its game name is told from the new Silvermoon's by the client's expansion name ("Silvermoon (Burning Crusade)").
EXPANSION_NAME1 = "The Burning Crusade"
local toOldSilvermoon = texts("Horde", { 85, 0.5478, 0.9032 }, { 110, 0.55, 0.30 })   -- at Orgrimmar's portal to it
check(toOldSilvermoon:find("Use Portal to Silvermoon City (The Burning Crusade)", 1, true)
      and not toOldSilvermoon:find("Orgrimmar Portal", 1, true),
    "the portal to old Silvermoon names Silvermoon and its expansion, not the portal back: " .. toOldSilvermoon)
EXPANSION_NAME1 = nil
-- A portal whose edge gives the game's name for it is called that, on the way to it and when used: the Earthshrine's
-- portal to Highbank is "Portal to Twilight Highlands" in the game, not "Highbank" (a player looked for that, 2026-10-23).
maps[1275] = { name = "Twilight Highlands", mapType = 3, parentMapID = 13 }
local toHighbank = texts("Alliance", { 84, 0.6800, 0.3000 }, { 241, 0.7950, 0.7790 })
check(toHighbank:find("Go to Portal to Twilight Highlands / Use Portal to Twilight Highlands", 1, true)
      and not toHighbank:find("portal to Highbank", 1, true), "the Earthshrine's Twilight Highlands portal: " .. toHighbank)
-- Stormwind's portal to Darkshore is "Portal to Darnassus" in the game, whichever side of Darkshore you're on (Shaun,
-- 2026-12-21).
do
    local n = 0
    for _, edge in ipairs(addon.Edges) do
        if edge.from == "PORTAL_STORMWIND_DARNASSUS" and edge.method == "portal" then
            n = n + 1
            check(edge.portal and edge.portal.map == 89, "Stormwind's Darnassus portal to " .. edge.to .. " has its game name")
        end
    end
    check(n == 2, "one for each side of Darkshore: " .. n)
    local was = maps[89]
    maps[89] = { name = "Darnassus", mapType = 3, parentMapID = 12 }
    addon:ClearNodeNameCache()
    local toDarkshore = texts("Alliance", { 84, 0.2400, 0.5600 }, { 62, 0.4600, 0.1880 })
    check(toDarkshore:find("Use Portal to Darnassus", 1, true) and not toDarkshore:find("ortal to Darkshore", 1, true),
        "the Stormwind portal to Darkshore: " .. toDarkshore)
    maps[89] = was
    addon:ClearNodeNameCache()
end
C_Map.GetAreaInfo = getAreaInfo
addon:ClearNodeNameCache()

-- Silvermoon's portal room (Stormwind, Orgrimmar and where their portals arrive) is an interior with one door: in the
-- open you can fly up to the door, not into the room.
addon.World:Build()
local room = addon.World:GetNodeContainer("PORTAL_SILVERMOON_ORGRIMMAR")
check(room and addon.World:GetFlag(room, "indoor") == true, "the portal room is indoor")
check(addon.World:GetNodeContainer("SILVERMOON_PORTAL_ROOM").path == room.path
    and addon.World:GetNodeContainer("SILVERMOON_PORTAL_ROOM_EXIT").path == room.path, "with its arrival point and inner door")
check(not addon.World:GetFlag(addon.World:GetNodeContainer("PORTAL_SILVERMOON_HARANDAR"), "indoor"), "the street's other portals stay outside")
local roomGraph = addon.TravelGraph:Build(makeCtx({ faction = "Horde" }))
local flyIntoRoom = false
for from, list in pairs(roomGraph.adjacency) do
    for _, e in ipairs(list) do
        if e.method == "fly" and (addon.World:GetNodeContainer(e.to) == room or addon.World:GetNodeContainer(from) == room) then flyIntoRoom = true end
    end
end
check(not flyIntoRoom, "nothing flies into or out of the portal room")

-- Stormwind's Mage Tower: the portal floor and the street door are joined by one timed walk (the doorway's teleport and
-- the stairwell, which a straight line can't measure), never straight to the stairwell by the door.
local towerGraph = addon.TravelGraph:Build(makeCtx({ faction = "Alliance" }))
local floorToDoor = false
for _, e in ipairs(towerGraph.adjacency["STORMWIND_PORTAL_ROOM_LOWER"] or {}) do
    if e.to == "STORMWIND_MAGE_TOWER_EXIT" or e.to == "STORMWIND_DARK_PORTAL_BL_NPC" then floorToDoor = true end
end
check(not floorToDoor, "no straight walk from the portal floor to the stairwell")
local out = addon.Pathfinder:FindPath(towerGraph, "STORMWIND_PORTAL_ROOM_LOWER", "STORMWIND_MAGE_TOWER_ENTRANCE")
local through = {}
for _, s in ipairs(out and out.steps or {}) do through[s.to] = true end
check(out and #out.steps == 1 and through["STORMWIND_MAGE_TOWER_ENTRANCE"],
    "out of the tower is one walk to the street door: " .. tostring(out and #out.steps))
local streetStart = { id = "START_SILVERMOON", mapID = 2393, x = 0.60, y = 0.75 }
local toRoom = addon.Journey:Plan(addon.Journey:Build(makeCtx({ faction = "Horde" }), streetStart), "PORTAL_SILVERMOON_ORGRIMMAR")
local roomKinds = {}
for _, step in ipairs(toRoom and toRoom.steps or {}) do roomKinds[#roomKinds + 1] = step.method end
check(toRoom and roomKinds[#roomKinds] == "walk", "the last stretch to the portal is on foot, through the door: " .. table.concat(roomKinds, ","))

-- Where the player starts, in the open where flying is allowed: mount up and fly to an outdoor node in range (the mount
-- takes MOUNT_SECONDS), but only for a flight of at least MIN_FLY_SECONDS; a nearer node is a walk.
local sw = addon.World:GetNode("STORMWIND_MAGE_TOWER_ENTRANCE")
local openStart = { id = "START_OPEN", mapID = sw.mapID, x = sw.x, y = sw.y }
local openGraph = addon.TravelGraph:Build(makeCtx({ faction = "Alliance" }))
addon.TravelGraph:AddStart(openGraph, makeCtx({ faction = "Alliance" }), openStart)
local flyTo, walkTo = {}, {}
for _, e in ipairs(openGraph.adjacency["START_OPEN"]) do
    if e.method == "fly" then flyTo[e.to] = e.cost else walkTo[e.to] = e.cost end
end
check(walkTo["STORMWIND_MAGE_TOWER_ENTRANCE"] and not flyTo["STORMWIND_MAGE_TOWER_ENTRANCE"], "standing at a node, it is a walk: no flight of a second or so")
local far = addon.World:GetNode("TAXI_2")
local farDistance = addon.TravelGraph.DistanceProvider(openStart, far)
check(farDistance / addon.FLY_SPEED >= addon.MIN_FLY_SECONDS and flyTo["TAXI_2"] ~= nil, "a node worth flying to is offered as a flight")
check(math.abs(flyTo["TAXI_2"] - (addon.MOUNT_SECONDS + farDistance / addon.FLY_SPEED)) < 1e-9, "priced at the mount plus the flight: " .. tostring(flyTo["TAXI_2"]))
check(addon.World:GetContainerForMap(2393) and not addon.World:GetFlag(addon.World:GetContainerForMap(2393), "indoor"), "a position on Silvermoon's map is out on the street")

-- Brawl'gar Arena (the Horde ring's destination) is an interior map of its own off Orgrimmar's street: the ring lands
-- you where you arrive, and the way out is one door to the street (a loading screen), then a flight.
addon.World:Build()
local arena = addon.World:GetNode("BRAWLGAR_ARENA")
check(arena and arena.mapID == 503 and addon.World:GetFlag(addon.World:GetNodeContainer("BRAWLGAR_ARENA"), "indoor") == true,
    "Brawl'gar Arena is an indoor map of its own")
local hordeCtx = makeCtx({ faction = "Horde" })
local arenaGraph = addon.TravelGraph:Build(hordeCtx)
local arenaFly = false
for _, id in ipairs({ "BRAWLGAR_ARENA", "BRAWLGAR_TO_ORGRIMMAR" }) do
    for _, e in ipairs(arenaGraph.adjacency[id] or {}) do
        if e.method == "fly" then arenaFly = true end
    end
end
check(not arenaFly, "nothing flies out of the arena")
local arenaStart = { id = "START_ARENA", mapID = arena.mapID, x = arena.x, y = arena.y }
local arenaTrip = addon.Journey:Plan(addon.Journey:Build(hordeCtx, arenaStart, { { id = "WAYPOINT_ORG", mapID = 85, x = 0.5, y = 0.6 } }), "WAYPOINT_ORG")
local arenaKinds = {}
for _, step in ipairs(arenaTrip and arenaTrip.steps or {}) do arenaKinds[#arenaKinds + 1] = step.method end
check(arenaTrip and arenaKinds[1] == "walk" and arenaKinds[#arenaKinds] == "fly", "walk out of the arena, then fly: " .. table.concat(arenaKinds, ","))

-- Speeds: a Modern character is taken to ride a ground mount outdoors (+100%: 14 yards a second) and to walk indoors
-- (7); flying is +750% (skyriding), 59.5 yards a second.
addon.World:Build()
local speedCtx = makeCtx({})
check(addon.WALK_SPEED == 7 and math.abs(addon.FLY_SPEED - 59.5) < 1e-9, "flying is 59.5 yards a second: " .. tostring(addon.FLY_SPEED))
check(math.abs(addon:GetGroundSpeed(addon.World:GetContainerForMap(84), speedCtx) - 14) < 1e-9, "mounted on the street: 14 yards a second")
check(math.abs(addon:GetGroundSpeed(addon.World:GetNodeContainer("SILVERMOON_PORTAL_ROOM"), speedCtx) - 7) < 1e-9, "on foot indoors: 7")

-- Phases (finding 3): Zidormi's zones are phase groups; the search follows the side the player is on.
do
    local World, PF = addon.World, addon.Pathfinder
    local function phaseOf(id) return World:GetPhase(World:GetNodeContainer(id)) end
    local g, s = phaseOf("DARKSHORE_ZIDORMI_PAST")
    check(g == "darkshore" and s == 67, "Zidormi's past Darkshore is darkshore side 67: " .. tostring(g) .. " " .. tostring(s))
    g, s = phaseOf("TAXI_27")
    check(g == "darkshore" and s == 67, "Rut'theran (Teldrassil) is on Darkshore's past side")
    check(phaseOf("TIRISFAL_ZIDORMI_PAST") == "tirisfal" and phaseOf("TIRISFAL_ZIDORMI_PRESENT") == "tirisfal",
        "past and present Tirisfal (two maps) are one group")
    local groups = 0
    for _ in pairs(World:GetPhaseGroups()) do groups = groups + 1 end
    check(groups == 7, "seven phase groups, one per Zidormi: " .. groups)

    -- The live side: one map's art decides it; past and present Vale each always show their own art, so unknown
    -- (without quest flags to read).
    local arts = { [62] = 1176, [17] = 628, [18] = 19, [390] = 402, [1530] = 1342 }
    local live = World:LivePhases(function(id) return arts[id] end)
    check(live.darkshore == 1176 and live.blasted_lands == 628, "Darkshore and Blasted Lands read as present")
    check(live.tirisfal == 19, "Tirisfal by map 18's art: the past")
    check(live.vale == nil and live.uldum == nil, "a group the client can't tell apart stays unknown")

    -- Routes, as an Alliance player standing in Stormwind.
    local start = { id = "YOU_phase", mapID = 84, x = 0.50, y = 0.60 }
    local function route(art, goal)
        local ctx = makeCtx({ faction = "Alliance", mapArt = art })
        local session = addon.Journey:Build(ctx, start)
        return PF:FindPath(session.graph, start.id, goal, session.graph.phase), session.graph.phase
    end
    local function uses(r, method)
        for _, step in ipairs(r and r.steps or {}) do if step.method == method then return true end end
        return false
    end
    local function takes(r, from, to)
        for _, step in ipairs(r and r.steps or {}) do if step.from == from and step.to == to then return true end end
        return false
    end
    local past, phase = route({ [62] = 67 }, "DARNASSUS")
    check(phase.darkshore == 67, "the session starts on Darkshore's past side")
    check(past and not uses(past, "phaseswitch"), "Darnassus with Darkshore in the past: no Zidormi needed")
    local present = route({ [62] = 1176 }, "DARNASSUS")
    check(present and uses(present, "phaseswitch"), "Darnassus with Darkshore in the present: through Zidormi")
    check(not takes(present, "PORTAL_STORMWIND_DARNASSUS", "PORTAL_RUTTHERAN_EXODAR"),
        "and not by the Rut'theran portal, which only exists in the past")
    local unknown = route({}, "DARNASSUS")
    check(unknown and not uses(unknown, "phaseswitch"), "an unknown phase is open: no switch needed")

    -- inPhase on an edge whose ends aren't phased: the Stormwind portal to the Dark Portal goes to Outland in the past.
    local pastBL = route({ [17] = 18 }, "DARK_PORTAL_OUTLANDS")
    check(takes(pastBL, "STORMWIND_DARK_PORTAL_BL_NPC", "DARK_PORTAL_OUTLANDS"), "past Blasted Lands: the portal goes to Outland")
    local presentBL = route({ [17] = 628 }, "DARK_PORTAL_OUTLANDS")
    check(not takes(presentBL, "STORMWIND_DARK_PORTAL_BL_NPC", "DARK_PORTAL_OUTLANDS"), "present Blasted Lands: it doesn't")

    -- One switch per route at most: two Zidormi conversations would be a second phase state for the whole graph.
    local twice = false
    for _, r in ipairs({ past, present, unknown, pastBL, presentBL }) do
        local n = 0
        for _, step in ipairs(r and r.steps or {}) do if step.method == "phaseswitch" then n = n + 1 end end
        if n > 1 then twice = true end
    end
    check(not twice, "no route talks to Zidormi twice")

    -- The fly pass never joins two sides of one group, and does reach phased nodes. Checked on the geometry the
    -- client computes; the shipped Geometry.lua still has none into phased nodes until it is re-dumped.
    local function sidesJoined(graph)
        local bad, reach = {}, 0
        for from, steps in pairs(graph.adjacency) do
            for _, step in ipairs(steps) do
                if step.method == "fly" then
                    local ga, sa = phaseOf(from)
                    local gb, sb = phaseOf(step.to)
                    if gb then reach = reach + 1 end
                    if ga and ga == gb and sa ~= sb then bad[#bad + 1] = from .. " -> " .. step.to end
                end
            end
        end
        return bad, reach
    end
    local shipped, shippedMeta, shippedPacked = addon.Geometry, addon.GeometryMeta, addon.GeometryPacked
    addon.Geometry, addon.GeometryMeta, addon.GeometryPacked = nil, nil, nil
    World:Build()
    local bad, reach = sidesJoined(addon.TravelGraph:Build(makeCtx({ faction = "Alliance" })))
    check(#bad == 0, "no fly step joins two sides of a phase group: " .. tostring(bad[1]))
    check(reach > 0, "the computed fly mesh reaches phased nodes")
    addon.Geometry, addon.GeometryMeta, addon.GeometryPacked = shipped, shippedMeta, shippedPacked
    World:Build()
end

-- Zidormi's hidden past flags (2026-10-19): where map art can't tell, the flag does; Uldum and Silithus are one setting;
-- Arathi has three times; holiday stops are on the past side.
do
    local World, PF = addon.World, addon.Pathfinder
    local function phaseOf(id) return World:GetPhase(World:GetNodeContainer(id)) end
    local function live(arts, quests)
        local done = quests or {}
        return World:LivePhases(function(id) return (arts or {})[id] end, function(q) return done[q] or false end)
    end
    local function has(...)
        local set = {}
        for _, q in ipairs({ ... }) do set[q] = true end
        return set
    end

    -- The Vale: each map always shows its own art, so the flag decides. Tirisfal likewise when map 18 gives no answer.
    local both = { [2070] = 1136, [390] = 402, [1530] = 1342 }
    check(live(both).tirisfal == 19 and live(both).vale == 402, "no Zidormi unlocked: held in the past")
    check(live(both, has(50769)).tirisfal == 1136 and live(both, has(47098)).tirisfal == 1136,
        "Tirisfal unlocked (either quest), no flag: the present")
    check(live(both, has(50769, 52758)).tirisfal == 19, "Tirisfal's flag 52758: the past")
    check(live(both, has(58506)).vale == 1342 and live(both, has(58506, 59024)).vale == 402,
        "the Vale: unlocked is the present, 59024 the past")
    -- Map 18's art follows Tirisfal's time and wins over the flag: Teleport: Undercity lands in the present but leaves
    -- 52758 set.
    check(live({ [18] = 1136, [2070] = 1136 }, has(50769, 52758)).tirisfal == 1136, "map 18 says present: present, flag or not")
    check(live({ [18] = 19, [2070] = 1136 }, has(50769)).tirisfal == 19, "map 18 says past: past, flag or not")

    -- Uldum and Silithus: one group, read by Silithus's map 81 (art first, then 50659).
    local g, s = phaseOf("ULDUM_ZIDORMI_PAST")
    check(g == "silithus" and s == 86, "past Uldum is Silithus's past side: " .. tostring(g) .. " " .. tostring(s))
    g, s = phaseOf("ULDUM_ZIDORMI_PRESENT")
    check(g == "silithus" and s == 962, "present Uldum is Silithus's present side")
    check(World:GetPhaseGroups().uldum == nil, "no Uldum group of its own")
    check(live({ [81] = 962 }, has(50659)).silithus == 962, "Silithus's art decides over the flag")
    check(live({ [81] = 86 }).silithus == 86, "Silithus's art: the past")
    check(live({}, has(50659)).silithus == 86 and live({}).silithus == 962, "no art: 50659 is the past, else the present")

    -- Arathi: the Fourth War by map 14's art, before the war by 52781, else the present.
    check(phaseOf("ARATHI_ZIDORMI_BEFORE") == "arathi" and select(2, phaseOf("ARATHI_ZIDORMI_WAR")) == 1137
        and select(2, phaseOf("ARATHI_ZIDORMI_PRESENT")) == 2372, "Arathi's three Zidormi are three sides of one group")
    check(phaseOf("TAXI_17") == nil and phaseOf("TAXI_16") == nil, "Hammerfall and Refuge Pointe are on no side")
    check(live({ [14] = 1137 }, has(52781)).arathi == 1137, "art 1137 on map 14: the Fourth War")
    check(live({ [14] = 15 }, has(52781)).arathi == 15, "art 15 and 52781: before the war")
    check(live({ [14] = 15 }).arathi == 2372, "art 15 and no flag: the present")

    -- Every Zidormi switch is one search state change: Uldum's Zidormi switches Silithus's.
    local start = { id = "YOU_flags", mapID = 84, x = 0.50, y = 0.60 }
    local function route(art, quests, goal, extras)
        local ctx = makeCtx({ faction = "Horde", mapArt = art, quests = quests })
        local session = addon.Journey:Build(ctx, start, extras)
        return PF:FindPath(session.graph, start.id, goal, session.graph.phase), session
    end
    local function switches(r)
        local n = 0
        for _, step in ipairs(r and r.steps or {}) do if step.method == "phaseswitch" then n = n + 1 end end
        return n
    end
    check(switches(route({ [81] = 86 }, nil, "ULDUM_ZIDORMI_PAST")) == 0, "Silithus in the past: past Uldum without Zidormi")
    check(switches(route({ [81] = 962 }, nil, "ULDUM_ZIDORMI_PAST")) == 1, "Silithus in the present: past Uldum through Zidormi")
    check(switches(route({ [14] = 1137 }, nil, "ARATHI_ZIDORMI_BEFORE")) == 1, "from the Fourth War, before the war is one switch")
    check(switches(route({ [14] = 15 }, has(84717), "ARATHI_ZIDORMI_WAR")) == 1, "from the present, the Fourth War is one switch")
    check(route({ [14] = 1137 }, nil, "ARATHI_ZIDORMI_PRESENT") == nil, "without the Stromgarde reclamation (84717), no present")
    check(switches(route({ [14] = 1137 }, has(84717), "ARATHI_ZIDORMI_PRESENT")) == 1, "with it, the present is one switch")
    check(route({ [14] = 15 }, has(84717), "ARATHI_ZIDORMI_BEFORE") == nil,
        "the present to before the war is two switches (through the war), more than a route takes")

    -- Holiday stops are on the past side: Hammerfall's bucket from the Fourth War goes through Zidormi; the same spot as
    -- a plain waypoint doesn't, nor the bucket from before the war.
    local function stop(id, mapID, x, y, past) return { id = id, mapID = mapID, x = x, y = y, leave = true, past = past } end
    local bucket = stop("STOP_HAMMERFALL", 14, 0.69, 0.333, true)
    check(switches(route({ [14] = 1137 }, nil, bucket.id, { bucket })) == 1, "Hammerfall's bucket from the Fourth War: via Zidormi")
    check(switches(route({ [14] = 15 }, has(52781), bucket.id, { bucket })) == 0, "Hammerfall's bucket before the war: straight there")
    local waypoint = stop("WAYPOINT_HAMMERFALL", 14, 0.69, 0.333, nil)
    check(switches(route({ [14] = 1137 }, nil, waypoint.id, { waypoint })) == 0, "a waypoint there follows the player's time")
    local dreadmaul = stop("STOP_DREADMAUL", 17, 0.405, 0.113, true)
    check(switches(route({ [17] = 628 }, nil, dreadmaul.id, { dreadmaul })) == 1, "Dreadmaul Hold's bucket from present Blasted Lands: via Zidormi")
    -- Two stops on one past map: the leg between them starts in the past, so no second Zidormi.
    local vir, ram = stop("STOP_VIRSAR", 249, 0.266, 0.072, true), stop("STOP_RAMKAHEN", 249, 0.547, 0.33, true)
    local _, session = route({ [81] = 962 }, nil, vir.id, { vir, ram })
    local leg = PF:FindPath(session.graph, vir.id, ram.id, session.graph.phase)
    check(leg and switches(leg) == 0, "Oasis of Vir'sar to Ramkahen: no Zidormi between them")
    check(switches(PF:FindPath(session.graph, start.id, ram.id, session.graph.phase)) == 1, "but into the first one, yes")
    local holiday = addon.MultiRoute:Entry("Hallow's End", { { mapID = 14, x = 0.69, y = 0.333 } }, true)
    local tour = addon.MultiRoute:Entry("Mine", { { mapID = 14, x = 0.69, y = 0.333 } })
    check(holiday.stops[1] and holiday.stops[1].place.past and tour.stops[1] and not tour.stops[1].place.past,
        "a holiday route's stops are marked for the past, a player's own tour's aren't")
end

-- Undercity (2026-10-19), as Forever's: walled, in through the gate to the ruins and down an elevator, never flown
-- across its wall or past the elevators (flying works in the city below); and only in the past, so a waypoint there
-- from present Tirisfal goes through Zidormi.
do
    local World, PF = addon.World, addon.Pathfinder
    check(World:GetPhase(World:GetNodeContainer("UNDERCITY_ELEVATOR_TOP_1")) == "tirisfal"
        and World:GetPhase(World:GetNodeContainer("ENTRANCE_UNDERCITY_OUTER")) == "tirisfal", "Undercity and its gate are in past Tirisfal")
    local function route(art, start)   -- Tirisfal's Zidormi unlocked (50769)
        local tradeQuarter = { id = "WAYPOINT_UNDERCITY", mapID = 90, x = 0.677, y = 0.375, leave = true }
        local session = addon.Journey:Build(makeCtx({ faction = "Alliance", mapArt = art, quests = { [50769] = true } }), start, { tradeQuarter })
        return PF:FindPath(session.graph, start.id, tradeQuarter.id, session.graph.phase), session
    end
    local function describe(r)
        local out = {}
        for _, step in ipairs(r and r.steps or {}) do out[#out + 1] = step.method .. ">" .. tostring(step.to) end
        return table.concat(out, ",")
    end
    local function walledIn(r)
        -- In by the gate and an elevator, or by the sewer (2026-10-20, quicker from most of Tirisfal).
        local gate, lift, sewer, cheat
        local function inside(id) local node = World:GetNode(id) return id == "WAYPOINT_UNDERCITY" or (node ~= nil and node.mapID == 90) end
        local function ruins(id) local c = World:GetNodeContainer(id) return c and c.path == "ek_overworld.map90.ruins" end
        for _, step in ipairs(r and r.steps or {}) do
            if step.to == "ENTRANCE_UNDERCITY_INNER" then gate = true end
            if gate and tostring(step.from):find("^UNDERCITY_ELEVATOR_TOP_") and tostring(step.to):find("^UNDERCITY_ELEVATOR_BOTTOM_") then lift = true end
            if step.from == "UNDERCITY_SEWER_OUTER" and step.to == "UNDERCITY_SEWER_INNER" then sewer = true end
            if step.method == "fly" and (inside(step.from) ~= inside(step.to) or ruins(step.from) or ruins(step.to)) then cheat = true end
        end
        return ((gate and lift) or sewer) and not cheat
    end
    local past = route({ [18] = 19 }, { id = "YOU_brill", mapID = 18, x = 0.60, y = 0.52 })
    check(walledIn(past), "past Tirisfal to the Trade Quarter: the gate and an elevator, or the sewer: " .. describe(past))
    local function switched(r)
        for _, step in ipairs(r and r.steps or {}) do if step.method == "phaseswitch" then return true end end
        return false
    end
    local present, session = route({ [18] = 1136, [2070] = 1136 }, { id = "YOU_ruins", mapID = 2070, x = 0.60, y = 0.52 })
    check(switched(present) and walledIn(present), "present Tirisfal to the Trade Quarter: Zidormi first: " .. describe(present))
    -- A leg on from there (a tour's next stop) starts in the past, where the waypoint is.
    local out = PF:FindPath(session.graph, "WAYPOINT_UNDERCITY", "ENTRANCE_UNDERCITY_OUTER", session.graph.phase)
    check(out and not switched(out), "out of Undercity from the waypoint: no Zidormi: " .. describe(out))
end

-- Ironforge (2026-10-19): walled too, in and out through its gate, never flown across its wall; flying inside works.
do
    local World, PF = addon.World, addon.Pathfinder
    local function describe(r)
        local out = {}
        for _, step in ipairs(r and r.steps or {}) do out[#out + 1] = step.method .. ">" .. tostring(step.to) end
        return table.concat(out, ",")
    end
    local function throughGate(r)
        local gate, over
        local function inside(id) local node = World:GetNode(id) return id == "WAYPOINT_FORGE" or (node ~= nil and node.mapID == 87) end
        for _, step in ipairs(r and r.steps or {}) do
            if (step.from == "ENTRANCE_IRONFORGE_OUTER" and step.to == "ENTRANCE_IRONFORGE_INNER")
                or (step.from == "ENTRANCE_IRONFORGE_INNER" and step.to == "ENTRANCE_IRONFORGE_OUTER") then gate = true end
            if step.method == "fly" and inside(step.from) ~= inside(step.to) then over = true end
        end
        return gate and not over
    end
    local start = { id = "YOU_kharanos", mapID = 27, x = 0.54, y = 0.52 }
    local forge = { id = "WAYPOINT_FORGE", mapID = 87, x = 0.56, y = 0.48, leave = true }
    local session = addon.Journey:Build(makeCtx({ faction = "Alliance" }), start, { forge })
    local into = PF:FindPath(session.graph, start.id, forge.id, session.graph.phase)
    check(throughGate(into), "Kharanos to the Great Forge: in through the gate: " .. describe(into))
    local out = PF:FindPath(session.graph, "IRONFORGE", "TAXI_619", session.graph.phase)
    check(throughGate(out), "the Hall of Mysteries to Kharanos: out through the gate: " .. describe(out))
    local across = PF:FindPath(session.graph, "IRONFORGE", forge.id, session.graph.phase)
    local flew = false
    for _, step in ipairs(across and across.steps or {}) do if step.method == "fly" then flew = true end end
    check(flew, "the Hall of Mysteries to the Great Forge: flown, inside the city: " .. describe(across))
end

-- Finding 4a: a second build reuses the materialised geometry, and a route over it is the one the first build
-- gave (the flight hint builds a second graph for every click).
do
    local TG = addon.TravelGraph
    local plan = makeCtx({ faction = "Alliance" })
    local function portalRoomToIronforge(graph)
        local r = addon.Pathfinder:FindPath(graph, "STORMWIND_PORTAL_ROOM_LOWER", "IRONFORGE")
        check(r, "Stormwind's portal room reaches Ironforge")
        local out = {}
        for _, step in ipairs(r.steps) do out[#out + 1] = step.method .. ">" .. tostring(step.to) end
        return r.cost, table.concat(out, ",")
    end
    local first = TG:Build(plan)
    local costBefore, stepsBefore = portalRoomToIronforge(first)
    local materialised = TG.materialiseCount
    local second = TG:Build(plan)
    check(TG.materialiseCount == materialised, "the second build materialised nothing")
    local costAfter, stepsAfter = portalRoomToIronforge(second)
    check(costBefore == costAfter and stepsBefore == stepsAfter,
        "Stormwind portal room -> Ironforge is identical on the second build: " .. stepsBefore .. " vs " .. stepsAfter)
end

-- Finding 8: each flavour's classes, holidays and perks come from its own Data/<flavour>/Game.lua.
do
    local count = 0
    for _ in pairs(addon.CLASS_TOKENS) do count = count + 1 end
    check(count == 13 and addon.CLASS_TOKENS.EVOKER and addon.CLASS_TOKENS.DEATHKNIGHT, "Modern has its 13 classes")
    check(addon.HOLIDAYS and addon.HOLIDAYS.darkmoon_faire, "Modern knows the Darkmoon Faire")
    check(addon.FREQUENT_FLIER == nil, "Modern has no Frequent Flier perk")
    check(addon:GetFlightSpeedMultiplier(makeCtx({})) == 1, "and so no flight speed bonus")
end

-- Finding 7: Modern declares the expansion page and a flat mount bonus with no riding data.
check(addon.PICKER_LAYOUT == "expansions" and addon.CURRENT_EXPANSION, "Modern declares the expansion page")
check(addon.RidingSkills == nil and addon.DEFAULT_MOUNT_BONUS == 1.0, "Modern has a flat mount bonus, no riding data")

-- Finding 6: Modern's cities are Forever's shape. Each has a centre node in an outdoor container of its own map (Darnassus's
-- on Darkshore's past side), is routed to by that centre (no entrances: Modern flies), and can be reached.
do
    local World = addon.World
    for key, city in pairs(addon.Cities) do
        local centre = World:GetNode("CITY_" .. key:upper())
        check(centre and centre.kind == "settlement" and centre.city == key and centre.mapID == city.mapID,
            "city " .. key .. " has its centre node")
        check(not World:GetFlag(World:GetNodeContainer(centre.id), "indoor"), "and it is outdoors: " .. key)
    end
    check(World:GetPhase(World:GetNodeContainer("CITY_DARNASSUS")) == "darkshore", "Darnassus's centre is on Darkshore's past side")
    local ctx = makeCtx({ faction = "Alliance" })
    local session = addon.Journey:Build(ctx, { id = "YOU_city", mapID = 84, x = 0.5, y = 0.6 })
    local costs = addon.Pathfinder:FindCosts(session.graph, "YOU_city", session.graph.phase, {})
    for _, key in ipairs({ "ironforge", "exodar", "dalaran_broken_isles", "valdrakken", "dornogal", "boralus", "oribos" }) do
        check(costs["CITY_" .. key:upper()], "an Alliance player in Stormwind can reach " .. key)
    end
end

-- Nodes with an `area` are named by the client, like Forever's.
do
    local node = addon.World:GetNode("ZARALEK_CAVERN_MOLE")
    check(node and node.area == 14655, "the Zaralek Cavern mole machine spot is Obsidian Rest's area")
    local realAreaInfo = C_Map.GetAreaInfo
    C_Map.GetAreaInfo = function(id) if id == 14655 then return "Obsidian Rest" end end
    addon:ClearNodeNameCache()
    check(addon:GetNodeName("ZARALEK_CAVERN_MOLE") == "Obsidian Rest", "and named by it: " .. addon:GetNodeName("ZARALEK_CAVERN_MOLE"))
    C_Map.GetAreaInfo = realAreaInfo
    addon:ClearNodeNameCache()
end

-- Spots inside a city (where a teleport lands, a portal room) are tagged with it, as Forever's city POIs are, and
-- offered through the city instead of listed again. Silvermoon's inn is an inn: the hearthstone can go there.
do
    local World = addon.World
    check(World:GetNode("STORMWIND_PORTAL_ROOM_LOWER").city == "stormwind" and World:GetNode("BORALUS").city == "boralus",
        "spots inside a city carry its key")
    check(World:GetNode("SHRINE_OF_TWO_MOONS").city == "shrine_of_two_moons" and World:GetNode("TAXI_2544").city == nil,
        "a city on a zone's map takes only its own nodes, not the rest of the Vale")
    local listed = {}
    for _, entry in ipairs(addon.Destinations:Build(makeCtx({ faction = "Alliance" }))) do listed[entry.nodeID] = true end
    check(not listed.STORMWIND_PORTAL_ROOM_LOWER and not listed.BORALUS, "and they aren't listed on their own")
    local inn = World:GetNode("SILVERMOON_INN")
    check(inn.kind == "inn" and inn.city == "silvermoon", "Silvermoon's inn is an inn of the city")
    local realGetMapInfo = C_Map.GetMapInfo
    C_Map.GetMapInfo = function(id) if id == 2393 then return { name = "Silvermoon City" } end return realGetMapInfo(id) end
    addon:ClearNodeNameCache()
    local bound = addon:FindHearthNode({ name = "Silvermoon City" })
    check(bound and World:GetNode(bound).kind == "inn" and World:GetNode(bound).city == "silvermoon",
        "a hearthstone bound in Silvermoon goes to one of its inns: " .. tostring(bound))
    C_Map.GetMapInfo = realGetMapInfo
    addon:ClearNodeNameCache()

    -- Towns and their inns (tools/gen_modern_pois.py, Data/Modern/Pois.lua).
    local Towns = addon.Towns
    check(Towns.goldshire and Towns.goldshire.expansion == 1 and Towns.goldshire.faction == "Alliance",
        "Goldshire is a Classic Alliance town (Cataclysm remade it, but Classic had it)")
    check(Towns.lor_danel and Towns.lor_danel.expansion == 4, "Lor'danel is Cataclysm's: it replaced Auberdine")
    check(Towns.the_crossroads and Towns.the_crossroads.faction == "Horde",
        "the Crossroads is Horde's, though a visiting innkeeper serves both")
    check(addon:FindHearthNode({ mapID = 37, x = 0.437, y = 0.661 }) == "INN_295", "a bind in Goldshire goes to its inn")
    check(World:GetNode("INN_62996_390").city == "shrine_of_two_moons" and World:GetNode("INN_64149_390").city == "shrine_of_seven_stars",
        "each shrine's inn is its own, though the two share the Vale's map")
    check(World:GetNode("INN_58691").city == nil, "and an inn elsewhere in the Vale is neither's")
    local unnamed = 0
    World:ForEachNode(function(node)
        if node.kind == "inn" and node.town then check(Towns[node.town], "an inn's town exists: " .. node.town) end
        if node.kind == "inn" and not node.town and not node.city then unnamed = unnamed + 1 end
    end)
    check(unnamed < 20, "most inns belong to a town or a city: " .. unnamed .. " don't")

    -- In the picker: each town once, at its own node; a place's several inns are one destination, the nearest.
    local realTaxiNodes = C_TaxiMap.GetTaxiNodesForMap
    C_TaxiMap.GetTaxiNodesForMap = function()
        return { { nodeID = 582, name = "Goldshire, Elwynn" }, { nodeID = 2915, name = "Bel'ameth, Amirdrassil" } }
    end
    local realMapInfo = C_Map.GetMapInfo
    C_Map.GetMapInfo = function(id) if id == 84 then return { name = "Stormwind City" } end return realMapInfo(id) end
    addon:ClearNodeNameCache()
    local entries = addon.Destinations:Build(makeCtx({ faction = "Alliance" }))
    C_TaxiMap.GetTaxiNodesForMap, C_Map.GetMapInfo = realTaxiNodes, realMapInfo
    addon:ClearNodeNameCache()
    local town = addon.Destinations:Find(entries, "INN_295", "place")
    check(town and town.kind == "town" and town.expansion == 1 and town.name == "Goldshire",
        "Goldshire is listed as a Classic town, named by its flight master, arrived at by its inn: " .. tostring(town and town.name))
    local innListed = false
    for _, entry in ipairs(entries) do if entry.group ~= "place" and entry.nodeID == "INN_295" then innListed = true end end
    check(not innListed, "and its inn isn't listed a second time as \"Goldshire Inn\"")
    local bel = addon.Destinations:Find(entries, "INN_214888", "place") or addon.Destinations:Find(entries, "INN_206947", "place")
    check(bel and #bel.nodeIDs == 2, "a town with two inns arrives at whichever is nearer (Bel'ameth)")
    local stormwindInns, innEntries = 0, 0
    World:ForEachNode(function(node) if node.kind == "inn" and node.city == "stormwind" then stormwindInns = stormwindInns + 1 end end)
    for _, entry in ipairs(entries) do
        if entry.kind == "inn" and World:GetNode(entry.nodeID).city == "stormwind" then
            innEntries = innEntries + 1
            check(#entry.nodeIDs == stormwindInns, "the one Stormwind inn entry reaches every Stormwind inn: " .. #entry.nodeIDs)
        end
    end
    check(stormwindInns > 1 and innEntries == 1, "Stormwind's " .. stormwindInns .. " inns are one entry: " .. innEntries)

    -- An inn is where a trip arrives, never a stop on the way: the geometry only leads into one (TravelGraph's
    -- isLeaf), and the one the hearthstone lands at gets every way out, per character.
    local plain = addon.TravelGraph:Build(makeCtx({ faction = "Alliance" }))
    check(#(plain.adjacency.INN_295 or {}) == 0, "nothing leads out of an inn the hearthstone doesn't land at")
    local into = 0
    for _, edge in ipairs(plain.adjacency.TAXI_582 or {}) do if edge.to == "INN_295" then into = into + 1 end end
    check(into == 1, "Goldshire's flight master walks into its inn")
    local hearthGraph = addon.TravelGraph:Build(makeCtx({ faction = "Alliance", items = { 6948 }, hearthNode = "INN_295" }))
    local flies = 0
    for _, edge in ipairs(hearthGraph.adjacency.INN_295 or {}) do if edge.method == "fly" then flies = flies + 1 end end
    check(flies > 0, "the inn the hearthstone lands at flies on to anywhere in range: " .. flies)

    -- The shipped geometry round-trips with inns in it. tools/dump_geometry.py (packed the
    -- same way here) keeps each pair once, whichever way its edge runs; the loader mirrors it, except out of an inn.
    do
        local fresh = addon.TravelGraph:BuildFreshGeometry()
        local ids, index, noted = {}, {}, {}
        local function note(id) if not noted[id] then noted[id] = true; ids[#ids + 1] = id end end
        for id, list in pairs(fresh) do note(id); for _, e in ipairs(list) do note(e[1]) end end
        table.sort(ids)
        for i, id in ipairs(ids) do index[id] = i end
        local packed, pairSeen = { ids = ids }, {}
        World:ForEachNode(function() packed.nodeCount = (packed.nodeCount or 0) + 1 end)
        local rows = { walk = {}, gate = {}, fly = {} }
        for id, list in pairs(fresh) do
            for _, e in ipairs(list) do
                local lo, hi = math.min(index[id], index[e[1]]), math.max(index[id], index[e[1]])
                local key = e[3] .. "|" .. lo .. "|" .. hi
                if not pairSeen[key] then
                    pairSeen[key] = true
                    rows[e[3]][lo] = rows[e[3]][lo] or { lo }
                    table.insert(rows[e[3]][lo], hi); table.insert(rows[e[3]][lo], e[2])
                end
            end
        end
        for kind, byLow in pairs(rows) do
            packed[kind] = {}
            for _, row in pairs(byLow) do table.insert(packed[kind], row) end
        end
        local saved = addon.GeometryPacked
        addon.GeometryPacked = packed
        local loaded = addon.TravelGraph:ShippedGeometry()
        addon.GeometryPacked = saved
        local function edgeSet(geo)
            local set, n = {}, 0
            for from, list in pairs(geo) do for _, e in ipairs(list) do set[from .. ">" .. e[1] .. ":" .. e[3]] = true; n = n + 1 end end
            return set, n
        end
        local a, na = edgeSet(fresh)
        local b, nb = edgeSet(loaded or {})
        local same = loaded and na == nb
        for k in pairs(a) do if not b[k] then same = false end end
        check(same, "packing and loading the geometry gives back the same edges, inns arrive-only: " .. na .. " vs " .. nb)
    end

    -- No inn of ours where they bound: the hearthstone lands on the bound spot, and the trip goes on from there.
    local highmountain
    World:ForEachNode(function(node)
        if not highmountain and node.mapID == 650 and node.kind ~= "inn" then highmountain = node.id end
    end)
    local spot = { id = addon.HEARTH_PLACE_ID, mapID = 650, x = 0.40, y = 0.50, name = "Somewhere in Highmountain", nocache = true }
    local spotCtx = makeCtx({ faction = "Alliance", items = { 6948 }, hearthPlace = spot })
    local spotGraph = addon.TravelGraph:Build(spotCtx)
    local seeded = false
    for _, ability in ipairs(spotGraph.anywhere) do if ability.to == spot.id then seeded = true end end
    check(seeded and #(spotGraph.adjacency[spot.id] or {}) > 0, "the hearthstone lands on the bound spot, and the trip can leave it")
    local trip = addon.Pathfinder:FindPath(spotGraph, "TAXI_2", highmountain)
    check(trip and trip.steps[1].method == "hearthstone" and trip.steps[1].to == spot.id,
        "Stormwind to Highmountain hearths to the bound spot first: " .. (trip and methods(trip) or "no route"))

    -- A Vulpera's camp works the same way: Return to Camp (a teleport) lands on it, the trip leaves from it, and
    -- without the spell, on cooldown, or with no camp made it isn't offered.
    local camp = { id = addon.CAMP_PLACE_ID, mapID = 650, x = 0.40, y = 0.50, nocache = true }
    local campCtx = makeCtx({ faction = "Horde", spells = { 312372 }, campPlace = camp })
    local campTrip = addon.Pathfinder:FindPath(addon.TravelGraph:Build(campCtx), "TAXI_2", highmountain)
    check(campTrip and campTrip.steps[1].method == "teleport" and campTrip.steps[1].to == camp.id,
        "Stormwind to Highmountain returns to camp first: " .. (campTrip and methods(campTrip) or "no route"))
    check(math.abs(campTrip.steps[1].cost - (10 + campCtx.loadingScreenTax)) < 1e-6,
        "Return to Camp costs its cast plus a loading screen: " .. campTrip.steps[1].cost)
    local function camps(ctx)
        local n = 0
        for _, entry in ipairs(addon:GetKnownTeleports(ctx)) do if entry.to == camp.id then n = n + 1 end end
        return n
    end
    check(camps(makeCtx({ faction = "Horde", campPlace = camp })) == 0, "no Return to Camp without the spell")
    check(camps(makeCtx({ faction = "Horde", spells = { 312372 } })) == 0, "nor without a camp")
    check(camps(makeCtx({ faction = "Horde", spells = { 312372 }, campPlace = camp, cooldowns = { [312372] = 600 } })) == 0,
        "nor on cooldown")
    check(addon:IsMakeCamp(312370) and not addon:IsMakeCamp(312372), "Make Camp is what sets the camp")
end

-- The Burning Crusade Quel'Thalas (maps 94, 95, 110) is a region of its own beside Midnight's, entered by portal: EPL's
-- to the old Ghostlands (both ways), the Ruins of Lordaeron's to the old Silvermoon (both ways), Orgrimmar's. Its flight
-- masters are their own nodes, not Midnight's under the same id.
do
    local World = addon.World
    check(World:GetNode("TAXI_82").mapID == 110 and World:GetNode("TAXI_3131").mapID == 2393,
        "old Silvermoon's flight master is 82; Midnight's is its own node")
    check(World:GetNode("TAXI_625").mapID == 94 and World:GetNode("TAXI_3133").mapID == 2395, "old and new Fairbreeze are two nodes")
    check(World:GetNode("TAXI_631").mapID == 94, "Falconwing Square is in old Eversong")
    local function reaches(start, goal)
        -- Tirisfal's Zidormi unlocked and no past flag: present Tirisfal, where the Ruins are (without the unlock a
        -- character is held in the past)
        local session = addon.Journey:Build(makeCtx({ faction = "Horde", quests = { [50769] = true } }), start)
        return addon.Pathfinder:FindPath(session.graph, start.id, goal, session.graph.phase)
    end
    local fromEPL = reaches({ id = "YOU_epl", mapID = 23, x = 0.54, y = 0.10 }, "TAXI_83")
    local byPortal = false
    for _, step in ipairs(fromEPL and fromEPL.steps or {}) do
        if step.from == "PORTAL_EPL_GHOSTLANDS" and step.to == "PORTAL_GHOSTLANDS_EPL" then byPortal = true end
    end
    check(byPortal, "from EPL, old Tranquillien is through the Quel'Lithien Lodge portal")
    -- Old Silvermoon's portal back lands by present Zidormi from either time (2026-10-20), like every way into Tirisfal.
    local start = { id = "YOU_bcsm2", mapID = 110, x = 0.51, y = 0.17 }
    local session = addon.Journey:Build(makeCtx({ faction = "Horde" }), start)
    local function direct(phase, goal)
        local r = addon.Pathfinder:FindPath(session.graph, start.id, goal, phase)
        for _, step in ipairs(r and r.steps or {}) do
            if step.from == "PORTAL_BC_SILVERMOON_TIRISFAL" and step.to == goal then return true end
        end
        return false
    end
    check(direct({ tirisfal = 1136 }, "TIRISFAL_ZIDORMI_PRESENT") and direct({ tirisfal = 19 }, "TIRISFAL_ZIDORMI_PRESENT"),
        "old Silvermoon's portal lands by present Zidormi from either time")
    -- The Tirisfal portals are the Horde's: an Alliance character goes in by EPL's portal and walks (the old zones are
    -- no-fly, joined by border pairs and old Silvermoon's gate).
    local ali = addon.Journey:Build(makeCtx({ faction = "Alliance" }), { id = "YOU_ali", mapID = 2393, x = 0.5, y = 0.6 })
    local r = addon.Pathfinder:FindPath(ali.graph, "YOU_ali", "SILVERMOON", ali.graph.phase)
    local tirisfal = false
    for _, step in ipairs(r and r.steps or {}) do
        if step.to == "PORTAL_BC_SILVERMOON_TIRISFAL" or step.from == "PORTAL_BC_SILVERMOON_TIRISFAL" then tirisfal = true end
    end
    local walks = false
    for _, step in ipairs(r and r.steps or {}) do
        if step.to == "BORDER_SILVERMOON_EVERSONG_BC" then walks = true end
    end
    check(r and not tirisfal and walks, "an Alliance character walks into the old Silvermoon by its gate, never by Tirisfal")
end

-- Midnight's Silvermoon has two flight masters: the Sanctum of Light (3131) for both, the Royal Exchange (3132) Horde
-- only, said by the node's own faction (no one-faction flight goes into it to say so).
do
    check(addon.World:GetNode("TAXI_3131") and addon:GetFlightOwner("TAXI_3131") == nil, "the Sanctum of Light is for both factions")
    check(addon:GetFlightOwner("TAXI_3132") == "Horde", "the Royal Exchange is the Horde's")
    local realMap = C_Map.GetMapInfo
    C_Map.GetMapInfo = function(id) if id == 2393 then return { name = "Silvermoon City" } end return realMap(id) end
    local function listed(faction)
        for _, entry in ipairs(addon.Destinations:Build(makeCtx({ faction = faction }))) do
            if entry.nodeID == "TAXI_3132" then return true end
        end
        return false
    end
    C_TaxiMap = C_TaxiMap or { GetTaxiNodesForMap = function() return {} end }
    addon:ClearNodeNameCache()
    check(listed("Horde") and not listed("Alliance"), "a Horde character is offered the Royal Exchange, an Alliance one isn't")
    C_Map.GetMapInfo = realMap
    addon:ClearNodeNameCache()
end

-- Zen Pilgrimage lands on the Peak of Serenity in Kun-Lai until The Dawning Light (40236), then in the class hall.
do
    local function lands(quests)
        local to = {}
        for _, entry in ipairs(addon:GetKnownTeleports(makeCtx({ class = "MONK", spells = { 126892 }, quests = quests }))) do
            if entry.ability.spellID == 126892 then to[#to + 1] = entry.to end
        end
        return table.concat(to, ",")
    end
    check(lands({}) == "PEAK_OF_SERENITY", "Zen Pilgrimage before The Dawning Light: Kun-Lai (" .. lands({}) .. ")")
    check(lands({ [40236] = true }) == "ZEN_PILGRIMAGE_TEMPLE", "Zen Pilgrimage after The Dawning Light: the class hall")
end

-- The Peak's city portals are only in its past: a monk standing on the peak reaches them through Zidormi, nobody else.
do
    local start = { id = "YOU_peak", mapID = 379, x = 0.487, y = 0.432 }
    local function route(class)
        local session = addon.Journey:Build(makeCtx({ faction = "Horde", class = class }), start)
        local r = addon.Pathfinder:FindPath(session.graph, start.id, "PORTAL_PEAK_OF_SERENITY_ORGRIMMAR", session.graph.phase)
        local methods = {}
        for _, step in ipairs(r and r.steps or {}) do methods[#methods + 1] = step.method end
        return r, table.concat(methods, ",")
    end
    local monk, how = route("MONK")
    check(monk and how:find("phaseswitch"), "a monk on the peak reaches its Orgrimmar portal through Zidormi: " .. how)
    check(not route("WARRIOR"), "a warrior can't reach the past peak")

    -- Zen Pilgrimage (before The Dawning Light) lands in the past: straight to the portals, and still out to Kun-Lai.
    local far = { id = "YOU_far", mapID = 85, x = 0.5, y = 0.5 }
    local session = addon.Journey:Build(makeCtx({ faction = "Horde", class = "MONK", spells = { 126892 } }), far)
    local r = addon.Pathfinder:FindPath(session.graph, far.id, "PORTAL_PEAK_OF_SERENITY_ORGRIMMAR", session.graph.phase)
    local zidormi = false
    for _, step in ipairs(r and r.steps or {}) do if step.method == "phaseswitch" then zidormi = true end end
    check(r and r.steps[1].method == "teleport" and not zidormi, "Zen Pilgrimage lands by the past portals, no Zidormi")
    r = addon.Pathfinder:FindPath(session.graph, "PEAK_OF_SERENITY", "TAXI_1018", session.graph.phase)
    check(r, "from the past peak a monk can still fly on into Kun-Lai")
end

-- Midnight split the mage's Silvermoon teleport: 32272 (Burning Crusade) still goes to the old Silvermoon, 1259190 to
-- Midnight's.
do
    local function landing(spellID)
        for _, t in ipairs(addon.Abilities.Teleports) do if t.spellID == spellID then return t.to end end
    end
    check(landing(32272) == "SILVERMOON" and addon.World:GetNode("SILVERMOON").mapID == 110, "32272 lands in the old Silvermoon")
    check(landing(1259190) == "SILVERMOON_PORTAL_ROOM" and addon.World:GetNode("SILVERMOON_PORTAL_ROOM").mapID == 2393,
        "1259190 in Midnight's, in its portal room")
    local start = { id = "YOU_mage", mapID = 84, x = 0.5, y = 0.6 }
    local session = addon.Journey:Build(makeCtx({ faction = "Horde", class = "MAGE", spells = { 1259190 } }), start)
    local r = addon.Pathfinder:FindPath(session.graph, start.id, "SILVERMOON_PORTAL_ROOM", session.graph.phase)
    check(r and r.steps[1].method == "teleport", "a mage who knows it teleports to Midnight's Silvermoon")
end

-- The shipped Geometry.lua (written by tools/dump_geometry.py --modern): while its node count matches, it is the one in
-- use, and its fly edges must never join two sides of a phase group. A stale one is ignored by the engine (it computes
-- the geometry live), so that is a notice to re-dump, not a failure.
do
    local World = addon.World
    World:Build()
    addon.Geometry, addon.GeometryMeta, addon.GeometryPacked = SHIPPED_GEOMETRY, SHIPPED_META, SHIPPED_PACKED
    local SHIPPED = addon.TravelGraph:ShippedGeometry()
    addon.Geometry, addon.GeometryMeta, addon.GeometryPacked = nil, nil, nil
    if not SHIPPED then
        print("NOTICE: Data/Modern/Geometry.lua is stale (its node count or an id doesn't match what loaded): re-run python tools/dump_geometry.py --modern")
    else
        local function phaseOf(id) return World:GetPhase(World:GetNodeContainer(id)) end
        local across, reach = 0, 0
        for from, list in pairs(SHIPPED) do
            for _, e in ipairs(list) do
                if e[3] == "fly" then
                    local ga, sa = phaseOf(from)
                    local gb, sb = phaseOf(e[1])
                    if gb then reach = reach + 1 end
                    if ga and ga == gb and sa ~= sb then across = across + 1 end
                end
            end
        end
        check(across == 0 and reach > 0, "shipped fly edges keep phase sides apart and reach phased places: " .. across .. ", " .. reach)
        -- Inns, as loaded from it: nothing leads out of one, and something walks into nearly every one.
        local inns, reached, leaving = 0, {}, 0
        World:ForEachNode(function(node) if node.kind == "inn" then inns = inns + 1 end end)
        for from, list in pairs(SHIPPED) do
            if World:GetNode(from).kind == "inn" then leaving = leaving + #list end
            for _, e in ipairs(list) do if World:GetNode(e[1]).kind == "inn" then reached[e[1]] = true end end
        end
        local reachedCount = 0
        for _ in pairs(reached) do reachedCount = reachedCount + 1 end
        check(leaving == 0 and reachedCount >= inns - 10,
            "shipped geometry leads into " .. reachedCount .. " of " .. inns .. " inns and out of none: " .. leaving)
    end
end

-- Retail's .toc (Mapzeroth-Dev_Mainline.toc) loads Modern's data and none of Forever's.
check(addon.RULESET == "modern", "the smoke test plays a retail client")
check(addon.RidingSkills == nil and addon.Nodes.Pois == nil and addon.Nodes.EasternKingdoms == nil, "none of Forever's data is loaded")

-- Gnomeregan (captured in game 2026-10-09): the Alliance goes in through New Tinkertown's tunnel and the elevator down to
-- the entrance underground; the Horde through the teleporter at Grom'gol (the guards at the tunnel are the Alliance's).
do
    -- (Each faction is offered its own entrance: the picker leaves the other out, Destinations.lua.)
    local function trip(faction, from)
        local ctx = makeCtx({ faction = faction, level = 80 })
        local graph = addon.TravelGraph:Build(ctx)
        local result = addon.Pathfinder:FindPath(graph, from, faction == "Alliance" and "INSTANCE_GNOMEREGAN" or "INSTANCE_GNOMEREGAN_HORDE")
        local through = {}
        for _, step in ipairs(result and result.steps or {}) do through[step.to] = true end
        return result, through
    end
    local alliance, a = trip("Alliance", "TAXI_6")        -- Ironforge's flight master
    check(alliance and alliance.goal == "INSTANCE_GNOMEREGAN" and a.NEW_TINKERTOWN_TUNNEL and a.GNOMEREGAN_TUNNEL
        and a.GNOMEREGAN_ELEVATOR_TOP and a.GNOMEREGAN_ELEVATOR_BASE,
        "the Alliance goes down New Tinkertown's tunnel and the elevator: " .. (alliance and methods(alliance) or "no route"))
    local horde, h = trip("Horde", "TAXI_20")             -- Grom'gol's flight master
    check(horde and horde.goal == "INSTANCE_GNOMEREGAN_HORDE" and not h.NEW_TINKERTOWN_TUNNEL,
        "the Horde goes in at Grom'gol, not past the guards: " .. (horde and tostring(horde.goal) or "no route"))
    -- From underground, the Horde can't walk out through the tunnel or take the teleporter.
    local ctx = makeCtx({ faction = "Horde", level = 80 })
    local graph = addon.TravelGraph:Build(ctx)
    check(not addon.Pathfinder:FindPath(graph, "INSTANCE_GNOMEREGAN", "NEW_TINKERTOWN_TUNNEL"), "no way out to New Tinkertown for the Horde")
end

-- The Exodar, Azuremyst and Bloodmyst (captured in game 2026-10-09): out of the city through its doors, over the road into
-- Bloodmyst, and the Exodar's flights; Blood Watch, unreachable in the old data, is reached.
do
    local ctx = makeCtx({ faction = "Alliance", level = 80 })
    local graph = addon.TravelGraph:Build(ctx)
    local walk = addon.Pathfinder:FindPath(graph, "EXODAR", "TAXI_624", nil, {})
    local doors = false
    for _, step in ipairs(walk and walk.steps or {}) do
        if step.to == "BORDER_AZUREMYST_EXODAR_EAST" or step.to == "BORDER_AZUREMYST_EXODAR_WEST" then doors = true end
    end
    check(walk and (doors or walk.steps[#walk.steps].method == "taxi"), "from the Exodar to Azure Watch, by a door or the flight: " .. (walk and methods(walk) or "no route"))
    check(addon.Pathfinder:FindPath(graph, "EXODAR", "INN_17553"), "Blood Watch's inn is reachable")
    local noFlights = makeCtx({ faction = "Alliance", level = 80 })
    noFlights.flightUsable = function() return false end
    local road = addon.Pathfinder:FindPath(addon.TravelGraph:Build(noFlights), "TAXI_624", "INN_17553")
    local crossed = false
    for _, step in ipairs(road and road.steps or {}) do if step.to == "BORDER_BLOODMYST_AZUREMYST" then crossed = true end end
    check(road and crossed, "and on foot from Azure Watch, over the road into Bloodmyst: " .. (road and methods(road) or "no route"))
end

-- Zaralek Cavern (captured in game 2026-10-09): down through its cave mouths from Ohn'ahran Plains and the Azure Span.
-- (This test's distances put any two maps 3000 yards apart, so it can't show the cavern is cut off without them: in the
-- client it is a continent of its own. It checks the three ways through are there, both ways.)
do
    local graph = addon.TravelGraph:Build(makeCtx({ faction = "Horde", level = 80 }))
    local function linked(a, b)
        for _, edge in ipairs(graph.adjacency[a] or {}) do if edge.to == b then return true end end
        return false
    end
    for _, pair in ipairs({ { "BORDER_OHNAHRAN_ZARALEK_EAST", "BORDER_ZARALEK_OHNAHRAN_EAST" },
                            { "BORDER_OHNAHRAN_ZARALEK_WEST", "BORDER_ZARALEK_OHNAHRAN_WEST" },
                            { "BORDER_AZURE_SPAN_ZARALEK", "BORDER_ZARALEK_AZURE_SPAN" } }) do
        check(linked(pair[1], pair[2]) and linked(pair[2], pair[1]), "through the cave both ways: " .. pair[1])
    end
end

-- Modern characters are mostly well travelled: flight points not yet seen at a flight master count as found.
check(addon.Options:Get("assumeFlightsFound") == true, "on Modern, unseen flight points are assumed found by default")

-- The dungeon and raid teleports share one 8-hour cooldown: a trip of several legs (a tour, a round trip) can use one
-- of them, not one each.
do
    local keys, dungeon = {}, 0
    for _, a in ipairs(addon.Abilities.Teleports) do
        if a.sharedCooldown == "dungeon" then
            dungeon = dungeon + 1
            keys[addon.Pathfinder.AbilityKey(a)] = true
        end
    end
    local distinct = 0
    for _ in pairs(keys) do distinct = distinct + 1 end
    check(dungeon > 50 and distinct == 1, "every dungeon teleport is one ability: " .. dungeon .. " teleports, " .. distinct .. " key(s)")
    check(addon.Pathfinder.AbilityKey({ spellID = 3561 }) == 3561, "a mage teleport keeps its own key")
end

-- Teleport: Undercity lands by Zidormi in present Tirisfal, whatever the phase: a trip into Undercity (only there in the
-- past) talks to her, even with Tirisfal's phase unknown (the client can't tell it).
do
    local mage = makeCtx({ faction = "Horde", spells = { 3563 }, quests = { [50769] = true, [47098] = true } })
    useRetailDistances()
    local from = { id = "START_NAGRAND_UC", mapID = 107, x = 0.5, y = 0.5 }     -- Outland: the teleport is the way
    local plan, why = addon.Journey:Plan(addon.Journey:Build(mage, from), "UNDERCITY")
    useTestDistances()
    local cast, zidormi, seen = false, false, {}
    for _, step in ipairs(plan and plan.raw or plan and plan.steps or {}) do
        if step.source and step.source.spellID == 3563 then cast = true end
        if step.method == "phaseswitch" then zidormi = true end
        seen[#seen + 1] = tostring(step.method) .. ">" .. tostring(step.to or step.nodeID)
    end
    check(cast and zidormi, "Teleport: Undercity, then Zidormi to the past: " .. table.concat(seen, ", ") .. " " .. tostring(why))
end

-- Orgrimmar's portal to Undercity lands on your side of Tirisfal (by present Zidormi 2026-10-20, at the past tower
-- 2026-12-16), and the way back is past Tirisfal's tower portal.
do
    local horde = makeCtx({ faction = "Horde", level = 80, mapArt = { [18] = 19 }, quests = { [50769] = true, [47098] = true } })   -- in the past
    local present = makeCtx({ faction = "Horde", level = 80, mapArt = { [18] = 1136 }, quests = { [50769] = true, [47098] = true } })
    useRetailDistances()
    local function kinds(plan)
        local seen = {}
        for _, step in ipairs(plan and plan.steps or {}) do seen[#seen + 1] = step.method .. ">" .. tostring(step.nodeID) end
        return table.concat(seen, ", ")
    end
    local session = addon.Journey:Build(horde, { id = "START_ORG_UC", mapID = 85, x = 0.51, y = 0.56 })
    local landings = {}
    for _, e in ipairs(session.graph.adjacency["PORTAL_ORGRIMMAR_UNDERCITY"] or {}) do
        if e.method == "portal" then landings[e.to] = e end
    end
    local now, past = landings["TIRISFAL_ZIDORMI_PRESENT"], landings["TIRISFAL_PAST_PORTAL_LANDING"]
    check(now and not now.overridesPhase and now.inPhase and now.inPhase[2] == 1136
        and past and past.inPhase and past.inPhase[2] == 19,
        "Orgrimmar's portal lands by present Zidormi in the present, at the past tower in the past")
    -- From the past it now lands in the past, where the city is: no Zidormi needed.
    local described = kinds(addon.Journey:Plan(addon.Journey:Build(horde, { id = "START_ORG_UC", mapID = 85, x = 0.50, y = 0.60 }), "UNDERCITY"))
    check(described:find("portal>TIRISFAL_PAST_PORTAL_LANDING", 1, true) and not described:find("phaseswitch", 1, true),
        "from the past, Orgrimmar's portal lands in the past: " .. described)
    -- From the present it lands by Zidormi, who takes you back to the past.
    described = kinds(addon.Journey:Plan(addon.Journey:Build(present, { id = "START_ORG_UC", mapID = 85, x = 0.50, y = 0.60 }), "UNDERCITY"))
    check(described:find("TIRISFAL_ZIDORMI_PRESENT", 1, true) and described:find("phaseswitch", 1, true),
        "from the present, a portal then Zidormi: " .. described)
    local mage = makeCtx({ faction = "Horde", class = "MAGE", spells = { 3563 }, mapArt = { [18] = 19 }, quests = { [50769] = true, [47098] = true } })
    described = kinds(addon.Journey:Plan(addon.Journey:Build(mage, { id = "START_NAGRAND_UC2", mapID = 107, x = 0.5, y = 0.5 }), "UNDERCITY"))
    check(described:find("TIRISFAL_ZIDORMI_PRESENT", 1, true) and described:find("phaseswitch", 1, true),
        "and Teleport: Undercity then Zidormi, with the past known: " .. described)
    -- Grom'gol's and Vengeance Landing's portals still land by present Zidormi from the past (rechecked 2026-12-16).
    for _, from in ipairs({ "PORTAL_GROMGOL_UNDERCITY", "PORTAL_VENGEANCE_LANDING_UNDERCITY" }) do
        local outs = {}
        for _, e in ipairs(session.graph.adjacency[from] or {}) do
            if e.method == "portal" then outs[#outs + 1] = e end
        end
        check(#outs == 1 and outs[1].to == "TIRISFAL_ZIDORMI_PRESENT" and outs[1].overridesPhase and not outs[1].inPhase,
            from .. " lands only by present Zidormi, whatever your phase")
    end
    local outbound = addon.Journey:Plan(addon.Journey:Build(horde, { id = "START_UC_ORG", mapID = 90, x = 0.66, y = 0.44 }), "ORGRIMMAR_PORTAL_ROOM_UPPER")
    described = kinds(outbound)
    check(described:find("portal>ORGRIMMAR_PORTAL_ROOM_UPPER", 1, true), "back by the tower's portal: " .. described)
    -- Only the leg that reaches a portal (or its door) is named for it: the flight to the sewer, before going through it,
    -- isn't "Go to Grom'gol Portal".
    local toGromgol = addon.Journey:Plan(addon.Journey:Build(horde, { id = "START_UC_GROM", mapID = 90, x = 0.66, y = 0.44 }), "PORTAL_GROMGOL_UNDERCITY")
    local named = 0
    for _, step in ipairs(toGromgol and toGromgol.steps or {}) do
        if step.method ~= "portal" and step.text:find("Portal", 1, true) then named = named + 1 end
    end
    check(toGromgol and named == 1, "one step on the way names the Grom'gol portal: " .. kinds(toGromgol))
    -- The inn is a couple of seconds from the city's centre node: too short a walk to show, so the step before it ends
    -- there instead, and the route's last step is the inn, not "Go to Undercity".
    local toInn = addon.Journey:Plan(addon.Journey:Build(horde, { id = "START_ORG_INN", mapID = 85, x = 0.50, y = 0.60 }), "INN_6741")
    local lastStep = toInn and toInn.steps[#toInn.steps]
    check(lastStep and lastStep.nodeID == "INN_6741", "the last step goes to the inn itself: " .. kinds(toInn))
    useTestDistances()
end

-- The Den (Harandar's rootways and flight master) is a cave: out of it by a cave mouth, never flown straight out.
do
    local ctx = makeCtx({ faction = "Horde", level = 90 })
    useRetailDistances()
    local seen = {}
    local plan = addon.Journey:Plan(addon.Journey:Build(ctx, { id = "START_DEN", mapID = 2576, x = 0.6450, y = 0.7084 }), "TAXI_3192")
    for _, step in ipairs(plan and plan.steps or {}) do seen[#seen + 1] = step.method .. ">" .. tostring(step.nodeID) end
    local described = table.concat(seen, ", ")
    check(described:find("BORDER_DEN_HARANDAR_", 1, true), "out of the Den by a cave mouth: " .. described)
    useTestDistances()
end

-- Zephyr (Shattrath's World's End Tavern) ports to the Caverns of Time only at Revered with the Keepers of Time (989).
do
    local function zephyr(reaction)
        local graph = addon.TravelGraph:Build(makeCtx({ faction = "Horde", reps = { [989] = reaction } }))
        for _, e in ipairs(graph.adjacency["WORLDS_END_TAVERN"] or {}) do
            if e.to == "CAVERNS_OF_TIME" then return true end
        end
        return false
    end
    check(zephyr(7) and zephyr(8), "Revered or better: Zephyr's port is there")
    check(not zephyr(6) and not zephyr(nil), "Honored, or no standing known: it isn't")
end

-- A quest spot standing on a portal (the game's next waypoint for a quest elsewhere is the portal on the way) is named
-- for that portal, not "Your quest" (Modern navigator, 2026-12-19); one away from any portal keeps its own name.
do
    local horde = makeCtx({ faction = "Horde", level = 80 })
    useRetailDistances()
    local function lastText(start, quest)
        local plan = addon.Journey:Plan(addon.Journey:Build(horde, start, { quest }), quest.id)
        local steps = plan and plan.steps or {}
        return steps[#steps] and steps[#steps].text or "no route"
    end
    local onPortal = lastText({ id = "START_ORG_Q1", mapID = 85, x = 0.40, y = 0.80 },
        { id = "QUEST_85_1", mapID = 85, x = 0.5073, y = 0.3655 })       -- Orgrimmar's portal to Deepholm
    local open = lastText({ id = "START_ORG_Q2", mapID = 85, x = 0.40, y = 0.80 },
        { id = "QUEST_85_2", mapID = 85, x = 0.4500, y = 0.6000 })
    useTestDistances()
    check(not onPortal:find(addon.L["QUEST_NAME"], 1, true) and onPortal:find("Portal", 1, true),
        "a quest spot on a portal is named for the portal: " .. onPortal)
    check(open:find(addon.L["QUEST_NAME"], 1, true), "one away from portals is still your quest: " .. open)
end
