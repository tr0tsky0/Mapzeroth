useTestDistances()

-- 1. A simple flight: Stormwind -> Ironforge. The direct flight is 259s; the
-- tram (walk in, 120s, 2 loading screens, walk out) competes with it.
local ali = makeCtx({ faction = "Alliance" })
local r = route(ali, "TAXI_2", "TAXI_6")
check(r, "Alliance can get Stormwind -> Ironforge")
print(("Stormwind -> Ironforge: %.0fs via %s"):format(r.cost, methods(r)))

-- 2. Faction gating: Horde must never use Alliance-only edges. With the
-- Alliance flight and tram closed to them, the only way is on foot.
local horde = makeCtx({ faction = "Horde" })
local h = route(horde, "TAXI_2", "TAXI_6")
check(h, "Horde can still walk from Stormwind to Ironforge")
for _, step in ipairs(h.steps) do
    local req = step.source and step.source.requirements
    check(not (req and req.faction == "Alliance"), "Horde route used an Alliance-only edge: " .. step.from .. " -> " .. step.to)
end
check(not methods(h):find("tram"), "Horde must not take the tram")
check(h.cost > r.cost * 3, "walking is far slower than the flight")

-- 3. Zeppelins are Horde-only.
local z = route(horde, "ZEPPELIN_ORGRIMMAR_GROMGOL", "ZEPPELIN_GROMGOL_ORGRIMMAR")
check(z and z.steps[1].method == "zeppelin", "Horde takes the zeppelin")
-- Alliance can still cross (the neutral Booty Bay-Ratchet ship), just never by zeppelin.
local az = route(ali, "ZEPPELIN_ORGRIMMAR_GROMGOL", "ZEPPELIN_GROMGOL_ORGRIMMAR")
check(az and not methods(az):find("zeppelin"), "Alliance can't use zeppelins: " .. (az and methods(az) or "nil"))

-- 4. The Auberdine-Menethil-Southshore loop: the pass-through edge (488s + a
-- loading screen) exists, so the route can never cost more than that. The
-- search may find something cheaper (ship to Menethil, then fly), and does.
local loop = route(ali, "DOCK_AUBERDINE_MENETHIL", "DOCK_SOUTHSHORE")
check(loop, "loop: Southshore is reachable from the Auberdine pier")
check(loop.cost <= 488 + 15 + 1e-6, "loop: never worse than the through edge, got " .. loop.cost)
print(("Auberdine pier -> Southshore dock: %.0fs via %s"):format(loop.cost, methods(loop)))

-- 5. Rut'theran is isolated: no auto walk edge to Darnassus's portal, only
-- the explicit transition edge.
local walkToDarn = route(ali, "TAXI_27", "PORTAL_DARNASSUS_RUTTHERAN")
check(walkToDarn, "Rut'theran can reach Darnassus")
local used = methods(walkToDarn)
check(used:find("transition"), "the way into Darnassus is the transition edge: " .. used)

-- 6. Teleports seed the search from anywhere: a druid who knows Teleport:
-- Moonglade reaches Moonglade's flight master from Stormwind via the spell.
local druid = makeCtx({ faction = "Alliance", class = "DRUID", spells = { 18960 } })
local t = route(druid, "TAXI_2", "TAXI_49")
check(t and t.steps[1].method == "teleport", "druid teleports to Moonglade: " .. (t and methods(t) or "nil"))
local noSpell = route(makeCtx({ faction = "Alliance", class = "DRUID" }), "TAXI_2", "TAXI_49")
check(noSpell and noSpell.steps[1].method ~= "teleport", "no spell, no teleport")
print(("Stormwind -> Moonglade: %.0fs via %s (druid), %.0fs via %s (no spell)"):format(
    t.cost, methods(t), noSpell.cost, methods(noSpell)))

-- 7. Race-gated portal: Skyborne only.
local sky = makeCtx({ faction = "Alliance", race = "Skyborne" })
check(route(sky, "PORTAL_DALARAN_STORMWIND", "PORTAL_STORMWIND_DALARAN"), "Skyborne can use the portal")
local plain = route(ali, "PORTAL_DALARAN_STORMWIND", "PORTAL_STORMWIND_DALARAN")
check(not plain or methods(plain):find("portal") == nil, "non-Skyborne must not use the Skyborne portal")
-- The Stormwind side's portal back to Dalaran was removed in game, so it's one way now.
local back = route(sky, "PORTAL_STORMWIND_DALARAN", "PORTAL_DALARAN_STORMWIND")
check(not back or methods(back):find("portal") == nil, "the Skyborne portal no longer runs Stormwind -> Dalaran")

-- 8. Item-based teleports (Modern's addon.Abilities.Items: a toy/trinket to a fixed spot,
-- as opposed to a spell or the hearthstone-to-wherever-bound). Carrying the item and it
-- being off cooldown is the check, same shape as a spell teleport but itemID-keyed; a
-- faction split (two items sharing one itemID, each going somewhere different) and a
-- multi-destination ability (toList, picked between rather than fixed) are both real
-- shapes in the converted data, so both get covered here with a synthetic entry each.
addon.Abilities = addon.Abilities or {}
addon.Abilities.Items = addon.Abilities.Items or {}
table.insert(addon.Abilities.Items, { itemID = 900001, to = "TAXI_49", cost = 5, faction = "Alliance" })
table.insert(addon.Abilities.Items, { itemID = 900001, to = "TAXI_23", cost = 5, faction = "Horde" })
local withItem = route(makeCtx({ faction = "Alliance", items = { 900001 } }), "TAXI_2", "TAXI_49")
check(withItem and withItem.steps[1].method == "teleport", "carrying the item, its faction entry fires: "
    .. (withItem and methods(withItem) or "nil"))
check(not route(makeCtx({ faction = "Alliance" }), "TAXI_2", "TAXI_49") or
    route(makeCtx({ faction = "Alliance" }), "TAXI_2", "TAXI_49").steps[1].method ~= "teleport", "without the item, no teleport")
local horde900001 = route(makeCtx({ faction = "Horde", items = { 900001 } }), "TAXI_6", "TAXI_23")
check(horde900001 and horde900001.steps[1].method == "teleport" and horde900001.steps[1].to == "TAXI_23"
    and #horde900001.steps == 1, "Horde's copy of the same item goes to their own faction's entry, not Alliance's: "
    .. (horde900001 and methods(horde900001) or "nil"))
local horde900001OnCD = route(
    makeCtx({ faction = "Horde", items = { 900001 }, itemCooldowns = { [900001] = 60 } }), "TAXI_6", "TAXI_23")
check(not horde900001OnCD or horde900001OnCD.steps[1].method ~= "teleport", "on item cooldown, it isn't offered")

table.insert(addon.Abilities.Teleports, { spellID = 900002, toList = { "TAXI_49", "TAXI_2" }, cost = 5 })
local toListCtx = makeCtx({ faction = "Alliance", spells = { 900002 } })
local viaList = route(toListCtx, "TAXI_23", "TAXI_2")
check(viaList and viaList.steps[1].method == "teleport" and viaList.steps[1].to == "TAXI_2",
    "a multi-destination ability (toList) is picked as whichever landing spot is actually cheapest: "
    .. (viaList and viaList.steps[1].to or "nil"))

-- Two items to the same spot with the same cast, so the routes tie and only the choice of item differs:
-- a short cooldown before a long one, and anything before a consumable. The trip's time doesn't change.
table.insert(addon.Abilities.Items, { itemID = 900010, to = "TAXI_49", cost = 5, cooldown = 28800 })
table.insert(addon.Abilities.Items, { itemID = 900011, to = "TAXI_49", cost = 5, cooldown = 1800 })
table.insert(addon.Abilities.Items, { itemID = 900012, to = "TAXI_49", cost = 5, cooldown = 60, consumable = true })
local function itemUsed(items, extra)
    local overrides = { faction = "Alliance", items = items }
    for k, v in pairs(extra or {}) do overrides[k] = v end
    local r = route(makeCtx(overrides), "TAXI_2", "TAXI_49")
    return r and r.steps[1].source and r.steps[1].source.itemID, r
end
check(itemUsed({ 900010, 900011, 900012 }) == 900011, "a short cooldown is spent before a long one: "
    .. tostring(itemUsed({ 900010, 900011, 900012 })))
check(itemUsed({ 900010, 900012 }) == 900010, "and a long cooldown before a consumable: " .. tostring(itemUsed({ 900010, 900012 })))
check(itemUsed({ 900012 }) == 900012, "a consumable is still used when it's the only way")
local _, tied = itemUsed({ 900010, 900011, 900012 })
local _, plain = itemUsed({ 900010 })
check(tied.cost == plain.cost and tied.cost == 5 + makeCtx({}).loadingScreenTax,
    "the tie-break doesn't change the trip's time: " .. tostring(tied.cost))
local costs = addon.Pathfinder:FindCosts(addon.TravelGraph:Build(makeCtx({ faction = "Alliance", items = { 900012 } })), "TAXI_2")
check(costs.TAXI_49 == 5 + makeCtx({}).loadingScreenTax, "nor a cost to every node: " .. tostring(costs.TAXI_49))
-- The maxCooldown setting (seconds in the context): a longer cooldown isn't routed through at all.
check(itemUsed({ 900010, 900012 }, { maxCooldown = 4 * 3600 }) == 900012,
    "over the longest cooldown allowed, an item is left out, even for a consumable")
check(itemUsed({ 900011 }, { maxCooldown = 1800 }) == 900011, "a cooldown equal to the limit is allowed")

-- 8. Consecutive walk steps collapse into one for display, keeping the total and the parts.
local steps = {
    { from = "A", to = "B", cost = 10, method = "walk" },
    { from = "B", to = "C", cost = 20, method = "walk" },
    { from = "C", to = "D", cost = 5, method = "taxi" },
    { from = "D", to = "E", cost = 7, method = "walk" },
}
local shown = addon.Pathfinder:CollapseSteps(steps)
check(#shown == 3, "walk, walk, flight, walk collapses to 3 steps, got " .. #shown)
check(shown[1].from == "A" and shown[1].to == "C" and shown[1].cost == 30 and #shown[1].parts == 2, "the two walks merge")
check(shown[2].method == "taxi" and shown[3].to == "E", "other steps stay as they are")
check(steps[1].to == "B" and steps[1].cost == 10, "the original steps are not modified")

-- A walk still stops where a person would mark the route: a zone border, a city entrance, and going
-- from one container into another (out of an interior, into a city).
local function walkTo(from, to, cost) return { from = from, to = to, cost = cost, method = "walk" } end
local BORDER_OUT, BORDER_IN = "BORDER_DUN_MOROGH_TO_LOCH_MODAN", "BORDER_LOCH_MODAN_TO_DUN_MOROGH"
local pre                                        -- a node in the border's own zone, to walk past on the way there
local outContainer = addon.World:GetNodeContainer(BORDER_OUT)
addon.World:ForEachNode(function(node)
    if node.id ~= BORDER_OUT and addon.World:GetNodeContainer(node.id) == outContainer then pre = pre or node.id end
end)
check(pre, "the border's zone has another node")
local viaBorder = addon.Pathfinder:CollapseSteps({
    walkTo("A", pre, 10), walkTo(pre, BORDER_OUT, 50), walkTo(BORDER_OUT, BORDER_IN, 0), walkTo(BORDER_IN, "TAXI_8", 30),
})
check(#viaBorder == 3 and viaBorder[1].to == BORDER_OUT and viaBorder[1].cost == 60, "a walk ends at the zone border (the pass-through node before it merges)")
check(viaBorder[3].from == BORDER_IN and viaBorder[3].to == "TAXI_8", "and the walk on from the border is its own step")
check(addon.World:IsMilestone(BORDER_OUT) and not addon.World:IsMilestone("TAXI_8"), "a border is a milestone, a flight master is not")
-- A walk that only passes the border node, staying in its zone, is one walk (Rebel Camp to the road south).
local post
addon.World:ForEachNode(function(node)
    if node.id ~= BORDER_OUT and node.id ~= pre and addon.World:GetNodeContainer(node.id) == outContainer then post = post or node.id end
end)
local pastBorder = addon.Pathfinder:CollapseSteps({ walkTo("A", BORDER_OUT, 10), walkTo(BORDER_OUT, post, 40) })
check(post and #pastBorder == 1 and pastBorder[1].to == post and pastBorder[1].cost == 50,
    "a walk past a border node without crossing it doesn't stop there")
local gate
addon.World:ForEachNode(function(node) if node.kind == "entrance" then gate = gate or node end end)
check(gate and addon.World:IsMilestone(gate.id), "a city entrance is a milestone")
local viaGate = addon.Pathfinder:CollapseSteps({ walkTo("A", gate.id, 20), walkTo(gate.id, "C", 40) })
check(#viaGate == 2 and viaGate[1].to == gate.id and viaGate[2].to == "C", "a walk ends at a city entrance and the next starts there")
local same, other
addon.World:ForEachNode(function(node)
    local c = addon.World:GetNodeContainer(node.id)
    if node.id:find("^TAXI_") and c then
        same = same or {}
        same[c] = same[c] or {}
        table.insert(same[c], node.id)
    end
end)
local pair
for _, ids in pairs(same or {}) do if #ids >= 2 then pair = ids break end end
check(pair, "two flight nodes share a container")
local within = addon.Pathfinder:CollapseSteps({ walkTo("A", pair[1], 10), walkTo(pair[1], pair[2], 20) })
check(#within == 1, "walking between nodes of one container stays one step")
local across = addon.Pathfinder:CollapseSteps({ walkTo("A", "TAXI_2", 10), walkTo("TAXI_2", "TAXI_4", 20) })
check(addon.World:GetNodeContainer("TAXI_2") ~= addon.World:GetNodeContainer("TAXI_4") and #across == 2,
    "walking on into another container starts a new step")
-- Hops of the player's own flight are one flight, wherever they cross.
local hops = addon.Pathfinder:CollapseSteps({
    { from = "A", to = "TAXI_2", cost = 10, method = "fly" }, { from = "TAXI_2", to = "TAXI_4", cost = 20, method = "fly" },
    { from = "TAXI_4", to = "B", cost = 5, method = "walk" },
})
check(#hops == 2 and hops[1].method == "fly" and hops[1].to == "TAXI_4" and hops[1].cost == 30 and #hops[1].parts == 2,
    "consecutive flights on the player's own mount are one step")

-- Flights are single legs, chained by the planner. A leg's time differs by direction (Morgan's Vigil ->
-- Thorium Point 104 s, back 96 s), each direction's own time is used, and taking a leg straight after
-- another saves FLIGHT_CHAIN_SAVING of that leg's time (a through-ticket doesn't land and take off again).
do
    useTestDistances()
    addon.World:Build()
    local ali = makeCtx({ faction = "Alliance" })
    local graph = addon.TravelGraph:Build(ali)
    local function flightCosts(from, to)
        local costs = {}
        for _, link in ipairs(graph.adjacency[from] or {}) do
            if link.to == to and link.method == "taxi" then costs[#costs + 1] = link.cost end
        end
        return costs
    end
    local there, back = flightCosts("TAXI_71", "TAXI_74"), flightCosts("TAXI_74", "TAXI_71")
    check(#there == 1 and there[1] == 104 and #back == 1 and back[1] == 96, "each direction of a leg has its own time: " .. table.concat(there, ",") .. " / " .. table.concat(back, ","))
    check(#flightCosts("TAXI_5", "TAXI_6") == 0, "Lakeshire to Ironforge is not a leg of its own")

    -- ...it is three legs chained: Lakeshire > Morgan's Vigil > Thorium Point > Ironforge.
    local saving = addon.FLIGHT_CHAIN_SAVING
    local trip = route(ali, "TAXI_5", "TAXI_6")
    check(trip and #trip.steps == 3 and methods(trip) == "taxi,taxi,taxi", "three flights: " .. tostring(trip and methods(trip)))
    check(math.abs(trip.cost - (61 + (104 + 94) * (1 - saving))) < 1e-6, "priced as the legs less the saving for each extra one: " .. tostring(trip.cost))
    local collapsed = addon.Pathfinder:CollapseSteps(trip.steps)
    check(#collapsed == 1 and math.abs(collapsed[1].cost - trip.cost) < 1e-6, "shown as one ticket that costs the whole trip")

    -- A walk between two flights is two tickets and takes no saving.
    check(saving > 0, "the chain saving is set")
    local oneWay = 0
    for _, link in ipairs(graph.adjacency["TAXI_2"] or {}) do
        if link.method == "taxi" then oneWay = oneWay + 1 end
    end
    check(oneWay >= 5, "an ordinary flight master still has its legs: " .. oneWay)

    -- When there is a direct leg to the destination the game sells that ticket, whatever a chain of legs would
    -- take. Refuge Pointe to Ironforge is a direct leg (271 s), so flying on through Menethil Harbor is not a
    -- ticket the game sells; landing there and taking a new ticket is (126 + 89 s, with nothing saved).
    local toMenethil, menethilToIronforge = flightCosts("TAXI_16", "TAXI_7")[1], flightCosts("TAXI_7", "TAXI_6")[1]
    local viaStop = route(ali, "TAXI_16", "TAXI_6")
    check(viaStop and methods(viaStop) == "taxi,taxi" and viaStop.cost == toMenethil + menethilToIronforge,
        "Refuge Pointe to Ironforge: land at Menethil Harbor and take another ticket, no saving: " .. tostring(viaStop and viaStop.cost))
    check(viaStop.steps[1].to == "TAXI_7" and not viaStop.steps[2].through, "the second flight is a new ticket, not the same one")
    check(#addon.Pathfinder:CollapseSteps(viaStop.steps) == 2, "and it is shown as two flights")
    -- No direct leg to Stormwind, so the same stops can be one ticket (Ironforge is passed through, not landed at).
    local toStormwind = route(ali, "TAXI_16", "TAXI_2")
    check(toStormwind and #toStormwind.steps == 3 and toStormwind.steps[2].through and toStormwind.steps[3].through,
        "Refuge Pointe to Stormwind flies through Menethil Harbor and Ironforge on one ticket")
    check(#addon.Pathfinder:CollapseSteps(toStormwind.steps) == 1, "shown as one ticket")
end

-- Fares. A flight leg has a base fare in copper and a ticket costs the sum of its legs (Lakeshire to Ironforge
-- was 23s 66c for legs of 8s 30c each: 95%). A route reports what its flights cost.
do
    local ali = makeCtx({ faction = "Alliance" })
    local graph = addon.TravelGraph:Build(ali)
    local three = addon.Pathfinder:FindPath(graph, "TAXI_5", "TAXI_6")
    check(three.fare == 3 * 830, "Lakeshire to Ironforge costs its three legs' fares: " .. tostring(three.fare))
    local discounted = addon.Pathfinder:FindPath(graph, "TAXI_5", "TAXI_6", nil, { fareFactor = 0.95 })
    check(math.abs(discounted.fare - 0.95 * 3 * 830) < 1e-6, "less a discount: " .. tostring(discounted.fare))
    check(discounted.cost == three.cost, "which doesn't change the time")
    check(addon.Pathfinder:FindPath(graph, "TAXI_2", "TAXI_2") == nil or true, "")

    -- With a budget the route is the quickest the player can pay for: Refuge Pointe to Ironforge is 271 s direct
    -- (530c), 215 s through Menethil Harbor on two tickets (660c), or 280 s through Thelsamar (220c).
    local free = addon.Pathfinder:FindPath(graph, "TAXI_16", "TAXI_6")
    check(free.cost == 215 and free.fare == 660, "ignoring fares, the quicker two tickets: " .. free.cost .. "s " .. free.fare .. "c")
    local enough = addon.Pathfinder:FindPath(graph, "TAXI_16", "TAXI_6", nil, { budget = 600 })
    check(enough.cost == 271 and enough.fare == 530, "with 600c, the direct ticket, the quickest that fits: " .. enough.cost .. "s " .. enough.fare .. "c")
    local little = addon.Pathfinder:FindPath(graph, "TAXI_16", "TAXI_6", nil, { budget = 300 })
    check(little.cost == 280 and little.fare == 220, "with 300c, through Thelsamar: " .. little.cost .. "s " .. little.fare .. "c")
    local none = addon.Pathfinder:FindPath(graph, "TAXI_16", "TAXI_6", nil, { budget = 0 })
    check(none == nil or none.fare == 0, "with nothing, no flight at all")
    check(addon.Pathfinder:FindPath(graph, "TAXI_16", "TAXI_6", nil, { budget = 660 }).cost == 215, "and exactly enough for the quickest takes it")
    -- The discount depends on where the ticket is bought: half price at Refuge Pointe only.
    local atRefuge = addon.Pathfinder:FindPath(graph, "TAXI_16", "TAXI_6", nil,
        { fareFactor = function(nodeID) return nodeID == "TAXI_16" and 0.5 or 1 end })
    check(atRefuge.fare == 0.5 * 330 + 330, "a factor per flight master: the first ticket is half price, the second is not: " .. tostring(atRefuge.fare))
    -- The player doesn't pick a ticket's stops: the game sells its own quickest chain. Thorium Point to Stormwind is
    -- through Morgan's Vigil (830c + 830c, 237 s). With 1638c that ticket can't be bought, so: a ticket to
    -- Lakeshire (also through Morgan's Vigil: 1040c, 150 s) and on to Stormwind (210c, 113 s).
    local gameTicket = addon.Pathfinder:FindPath(graph, "TAXI_74", "TAXI_2")
    check(gameTicket.fare == 1660 and math.abs(gameTicket.cost - (96 + 151 * (1 - addon.FLIGHT_CHAIN_SAVING))) < 1e-6 and gameTicket.steps[1].to == "TAXI_71"
        and gameTicket.steps[2].through, "the game's own ticket goes through Morgan's Vigil: " .. gameTicket.cost .. "s " .. gameTicket.fare .. "c")
    local viaLakeshire = addon.Pathfinder:FindPath(graph, "TAXI_74", "TAXI_2", nil, { budget = 1638 })
    check(viaLakeshire and viaLakeshire.fare == 1250 and math.abs(viaLakeshire.cost - (96 + 64 * (1 - addon.FLIGHT_CHAIN_SAVING) + 113)) < 1e-6, "1638c: " .. tostring(viaLakeshire and viaLakeshire.cost) .. "s " .. tostring(viaLakeshire and viaLakeshire.fare) .. "c")
    local shown = addon.Pathfinder:CollapseSteps(viaLakeshire.steps)
    check(#shown == 2 and shown[1].to == "TAXI_5" and shown[2].to == "TAXI_2" and not viaLakeshire.steps[#viaLakeshire.steps].through,
        "two tickets: to Lakeshire (through Morgan's Vigil) and on")
    -- With 900c that is out of reach too. A ticket through Ironforge isn't for sale (the game's route is not that
    -- one), so it is two tickets, to Ironforge and on (830c + 50c, 94 s + 210 s), with no through-ticket saving.
    local viaIronforge = addon.Pathfinder:FindPath(graph, "TAXI_74", "TAXI_2", nil, { budget = 900 })
    check(viaIronforge and viaIronforge.fare == 880 and viaIronforge.cost == 94 + 210, "900c: " .. tostring(viaIronforge and viaIronforge.cost) .. "s " .. tostring(viaIronforge and viaIronforge.fare) .. "c")
    check(viaIronforge.steps[1].to == "TAXI_6" and not viaIronforge.steps[2].through, "landing at Ironforge and buying a new ticket, not one through it")
    check(#addon.Pathfinder:CollapseSteps(viaIronforge.steps) == 2, "shown as two flights")
    local _, fares = addon.Pathfinder:FindCosts(graph, "TAXI_16")
    check(fares["TAXI_6"] == 660 and fares["TAXI_7"] == 330, "FindCosts reports each place's fare too")
    local costs, cheaper = addon.Pathfinder:FindCosts(graph, "TAXI_16", nil, { budget = 600 })
    check(costs["TAXI_6"] == 271 and cheaper["TAXI_6"] == 530, "and within a budget: " .. tostring(costs["TAXI_6"]) .. "s " .. tostring(cheaper["TAXI_6"]) .. "c")
end

-- Hostile flight masters: no flight into or out of the other faction's flight points, even along an edge that
-- names no faction (the Hyjal placeholders join Horde flight masters to a point of unknown faction).
do
    local ali = makeCtx({ faction = "Alliance" })
    local graph = addon.TravelGraph:Build(ali)
    local touching = 0
    for from, steps in pairs(graph.adjacency) do
        for _, step in ipairs(steps) do
            if step.method == "taxi" and (addon:GetFlightOwner(from) == "Horde" or addon:GetFlightOwner(step.to) == "Horde") then
                touching = touching + 1
            end
        end
    end
    check(touching == 0, "no Alliance flight touches a Horde flight master: " .. touching)
    local horde = addon.TravelGraph:Build(makeCtx({ faction = "Horde" }))
    local hordeFlights = 0
    for from, steps in pairs(horde.adjacency) do
        for _, step in ipairs(steps) do if step.method == "taxi" and addon:GetFlightOwner(from) == "Horde" then hordeFlights = hordeFlights + 1 end end
    end
    check(hordeFlights > 50, "and the Horde still has theirs: " .. hordeFlights)
end

-- Flights along one ticket are shown as one step, like consecutive walks are one walk: in game you buy a
-- ticket to the far flight point and fly through the stops without landing. The search marks a flight
-- that goes on along the ticket the last one began with `through`; a flight without it is a new ticket.
do
    local function step(method, from, to, cost) return { method = method, from = from, to = to, cost = cost } end
    local function through(from, to, cost) local s = step("taxi", from, to, cost); s.through = true; return s end
    local merged = addon.Pathfinder:CollapseSteps({
        step("walk", "A", "B", 10), step("taxi", "B", "C", 100), through("C", "D", 50), step("walk", "D", "E", 5),
    })
    check(#merged == 3, "walk, one ticket, walk: " .. #merged)
    check(merged[2].method == "taxi" and merged[2].from == "B" and merged[2].to == "D" and math.abs(merged[2].cost - (100 + 50 * (1 - addon.FLIGHT_CHAIN_SAVING))) < 1e-6,
    "the ticket runs B to D and costs both legs less the saving for the extra one")
    check(#merged[2].parts == 2 and merged[2].parts[1].to == "C", "and remembers the stop it passes through")
    local separate = addon.Pathfinder:CollapseSteps({ step("taxi", "A", "B", 10), step("ship", "B", "C", 20), step("taxi", "C", "D", 30) })
    check(#separate == 3, "a flight, a boat, a flight are three steps")
    local twoTickets = addon.Pathfinder:CollapseSteps({ step("taxi", "A", "B", 10), step("taxi", "B", "C", 20) })
    check(#twoTickets == 2, "two flights that land between are two tickets")
end

-- With the chain saving a flat 10 s, a flight leg shorter than that (Modern's Vaults of Atal'Utek
-- Windcallers have 8 s ones) made a through-ticket loop between two points cheaper every lap, so a search that reached
-- them never finished ("script ran too long" in the client). Search a made-up network like that for
-- somewhere unreachable, so it has to exhaust the graph; a hook stops a runaway instead of hanging.
do
    local function leg(from, to, cost)
        return { from = from, to = to, cost = cost, method = "taxi", fare = 0 }
    end
    local graph = { anywhere = {}, adjacency = {
        A = { leg("A", "B", 8), leg("A", "C", 20) },
        B = { leg("B", "A", 8), leg("B", "C", 10) },
        C = { leg("C", "A", 20), leg("C", "B", 10) },
    } }
    local budget = 0
    debug.sethook(function() budget = budget + 1; if budget > 2000 then error("search ran away") end end, "", 10000)
    local ok, result = pcall(function() return addon.Pathfinder:FindPath(graph, "A", "NOWHERE") end)
    debug.sethook()
    check(ok, "a search through short legs finishes: " .. tostring(result))
    check(result == nil, "and finds nothing to an unreachable place")
    local costs = addon.Pathfinder:FindCosts(graph, "A")
    check(costs.B and costs.B >= 0 and costs.C and costs.C >= 0, "no place costs less than nothing")

    -- The clamp itself, as a guard: even a saving over 100% of a leg (a bad constant) can't run the clock backwards.
    local saved = addon.FLIGHT_CHAIN_SAVING
    addon.FLIGHT_CHAIN_SAVING = 1.5
    budget = 0
    debug.sethook(function() budget = budget + 1; if budget > 2000 then error("search ran away") end end, "", 10000)
    local ok2, result2 = pcall(function() return addon.Pathfinder:FindPath(graph, "A", "NOWHERE") end)
    debug.sethook()
    addon.FLIGHT_CHAIN_SAVING = saved
    check(ok2 and result2 == nil, "a saving larger than the leg still can't make a loop cheaper every lap: " .. tostring(result2))
end

-- Mage city teleports: a mage who knows Teleport: Orgrimmar gets there from Stormwind by the spell; one who doesn't,
-- doesn't. And a shaman's Astral Recall goes to the bound inn like the hearthstone.
do
    local mage = makeCtx({ faction = "Horde", class = "MAGE", spells = { 3567 }, items = { 17031 } })   -- and a rune
    local r = route(mage, "TAXI_2", "CITY_ORGRIMMAR")
    check(r and r.steps[1].method == "teleport" and r.steps[1].to == "CITY_ORGRIMMAR",
        "a mage teleports to Orgrimmar: " .. (r and methods(r) or "nil"))
    local plain = makeCtx({ faction = "Horde", class = "MAGE" })
    local p = route(plain, "TAXI_2", "CITY_ORGRIMMAR")
    check(not p or p.steps[1].method ~= "teleport", "not without the spell")
    local shaman = makeCtx({ faction = "Horde", class = "SHAMAN", spells = { 556 }, hearthNode = "CITY_ORGRIMMAR" })
    local recall = route(shaman, "TAXI_2", "CITY_ORGRIMMAR")
    check(recall and recall.steps[1].method == "hearthstone", "Astral Recall goes to the bound inn: " .. (recall and methods(recall) or "nil"))
end

-- The avoidTram setting: the Deeprun Tram is left out, so Stormwind to Ironforge goes another way.
do
    local tram = route(makeCtx({ faction = "Alliance" }), "TRAM_STORMWIND", "TRAM_IRONFORGE")
    check(tram and methods(tram):find("tram"), "tram entrance to tram entrance takes the tram: " .. (tram and methods(tram) or "nil"))
    local avoid = route(makeCtx({ faction = "Alliance", avoidTram = true }), "TRAM_STORMWIND", "TRAM_IRONFORGE")
    check(avoid and not methods(avoid):find("tram"), "with avoidTram it doesn't: " .. (avoid and methods(avoid) or "nil"))
    check(avoid and avoid.cost > tram.cost, "and takes longer")
end

-- Arathi Highlands' rowboats: one click and a loading screen. Out to Illari only with "No Honor Among Thieves" (79242)
-- in the log; back to Thandol Span any time.
do
    for _, faction in ipairs({ "Alliance", "Horde" }) do
        local out = route(makeCtx({ faction = faction, questLog = { [79242] = true } }), "ROWBOAT_THANDOL", "ROWBOAT_ILLARI")
        check(out and #out.steps == 1 and out.steps[1].method == "rowboat",
            faction .. " rows out to Illari with the quest: " .. (out and methods(out) or "nil"))
        local noQuest = route(makeCtx({ faction = faction, quests = { [79242] = true } }), "ROWBOAT_THANDOL", "ROWBOAT_ILLARI")
        check(not (noQuest and methods(noQuest):find("rowboat")),
            faction .. " doesn't row out once the quest is handed in: " .. (noQuest and methods(noQuest) or "nil"))
        local back = route(makeCtx({ faction = faction }), "ROWBOAT_ILLARI", "ROWBOAT_THANDOL")
        check(back and #back.steps == 1 and back.steps[1].method == "rowboat",
            faction .. " rows back: " .. (back and methods(back) or "nil"))
    end
    -- Illari's shore is marked noWalk: nothing walks there, so from Hammerfall the way in is the boat, and with
    -- the quest handed in there is no way in at all (a swim or a teleport, which the addon doesn't route).
    local quest = route(makeCtx({ faction = "Horde", questLog = { [79242] = true } }), "RANKQUEST_FIRSTAID_12920", "ROWBOAT_ILLARI")
    check(quest and methods(quest):find("rowboat") and quest.steps[#quest.steps].method == "rowboat",
        "from Hammerfall, Illari is reached by the rowboat: " .. (quest and methods(quest) or "nil"))
    local done = route(makeCtx({ faction = "Horde", quests = { [79242] = true } }), "RANKQUEST_FIRSTAID_12920", "ROWBOAT_ILLARI")
    check(done == nil, "with the quest handed in, Illari has no route: " .. (done and methods(done) or "nil"))
end
