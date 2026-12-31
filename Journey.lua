local addonName, addon = ...

-- Planning a trip from where the player stands, for the panel: a session holds the graph
-- and the cost of getting everywhere (so each search result can show a time), and a plan is
-- the route to one destination, as steps a person can read.

local Journey = {}
addon.Journey = Journey

local L = addon.L

-- "3m 54s", "45s", "1h 05m". `seconds` may be fractional.
function Journey:FormatTime(seconds)
    seconds = math.floor(seconds + 0.5)
    if seconds >= 3600 then
        return L["TIME_HOURS"]:format(math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
    elseif seconds >= 60 then
        return L["TIME_MINUTES"]:format(math.floor(seconds / 60), seconds % 60)
    end
    return L["TIME_SECONDS"]:format(seconds)
end

-- Builds the graph for this player from `start` (see TravelGraph:AddStart). Nothing is
-- priced yet: a plan searches for one destination, and Cost prices everywhere on first use.
-- Returns nil, "nowhere" if we have no nodes on the start's map.
-- graph.phase is the side the player is on in each phase group (World:LivePhases): where the start and the
-- extras sit on a map split between phases, and the state every search of this session starts from.
-- An extra marked `leave` (a stop of a tour) is also somewhere a leg starts from: it gets every way out the player's own
-- spot has, and the extras are joined to one another directly (walking, or flying where it's allowed).
-- tripOnly: the session is for a trip to its extras alone, so the ground router's searches leave out the places such a
-- trip has no use for (TravelGraph departure).
function Journey:Build(ctx, start, extras, tripOnly)
    local graph = addon.TravelGraph:Build(ctx)
    graph.tripOnly = tripOnly and extras and #extras > 0 or nil
    graph.phase = addon.World:LivePhases(ctx.mapArtID, ctx.questCompleted)
    graph.walkAlso = extras            -- the start's ground search prices the walks straight to them too (departure)
    if not addon.TravelGraph:AddStart(graph, ctx, start) then return nil, "nowhere" end
    graph.walkAlso = nil
    local linked = { start }                     -- the places a tour's stops are joined to directly
    for _, dest in ipairs(extras or {}) do
        if dest.leave then linked[#linked + 1] = dest end
    end
    for _, dest in ipairs(extras or {}) do
        addon.TravelGraph:AddDestination(graph, ctx, dest, start, dest.leave and linked or nil)
        if dest.leave then addon.TravelGraph:AddStart(graph, ctx, dest) end
    end
    return { ctx = ctx, start = start, graph = graph, extras = extras, tripOnly = tripOnly }
end

-- A "nearest ley line / convergence" pick (not the row that points to SLLCM instead, which has an action).
local function leyPick(entry)
    return entry.pick and not entry.action and (entry.group == "leyline" or entry.group == "convergence") and addon.LeyNodes
end

-- The places that aren't nodes of ours a destination entry needs in the graph: a waypoint, a tour's stops, or for a
-- ley line or convergence pick, the nodes near the player that SLLCM knows (LeyNodes:PlacesFor).
function Journey:ExtrasOf(entry)
    if leyPick(entry) then
        local places = addon.LeyNodes:PlacesFor(entry)
        return #places > 0 and places or nil
    end
    if entry.stops then
        local places = {}
        for _, stop in ipairs(entry.stops) do
            if stop.place then places[#places + 1] = stop.place end
        end
        return places
    end
    return entry.dest and { entry.dest } or nil
end

-- Whether a trip to an entry goes to its one place that isn't a node, and to no node (Build's tripOnly).
function Journey:TripOnly(entry)
    if not entry.dest or entry.stops or leyPick(entry) then return false end
    for _, id in ipairs(entry.nodeIDs or { entry.nodeID }) do
        if id ~= entry.dest.id then return false end
    end
    return true
end

-- (A session can be told, in `returnTo`, that a round trip's way back goes to somewhere other than where it starts.)

-- A flight costs its fare, and a route the player can't pay for isn't a route: with the player's money
-- known (ctx.money, copper) the search only takes routes whose flights it covers, and picks the
-- quickest of those. With no money known, fares are only reported.
-- `banned`: abilities not to use (a set keyed by Pathfinder.AbilityKey), when part of the trip has spent them.
local function searchOptions(session, budget, banned, methods)
    return { fareFactor = session.ctx.fareFactor or 1, budget = budget, banned = banned, methods = methods }
end

-- The player's own way about: on foot, riding or flying, through doors and phases; no teleports, hearthstone,
-- portals, boats or flights. A pick with `ownWay` (Nearest Flight Master) is the nearest this way, and only falls back
-- to every way when none can be reached like this.
local OWN_WAY = { walk = true, fly = true, transition = true, phaseswitch = true }

local function banKey(banned)
    local keys = {}
    for key in pairs(banned or {}) do keys[#keys + 1] = tostring(key) end
    table.sort(keys)
    return table.concat(keys, ",")
end

local function costsFor(session, banned, methods)
    session.costCache = session.costCache or {}
    local cacheKey = banKey(banned) .. (methods and "|own" or "")
    if session.costCache[cacheKey] then return session.costCache[cacheKey] end
    local money = session.ctx.money
    local quickest, fares = addon.Pathfinder:FindCosts(session.graph, session.start.id, session.graph.phase,
        searchOptions(session, nil, banned, methods))
    local result = quickest
    if money then
        -- The exact search that keeps every trade of time against fare is dearer, so it only runs when some
        -- place's quickest route is one the player can't pay for (and then covers the whole map at once).
        for _, fare in pairs(fares) do
            if fare > money then
                result = addon.Pathfinder:FindCosts(session.graph, session.start.id, session.graph.phase,
                    searchOptions(session, money, banned, methods))
                break
            end
        end
    end
    session.costCache[cacheKey] = result
    return result
end

local function costs(session)
    return costsFor(session, nil)
end

-- Seconds to reach each of `ids` (a set), as { [id] = seconds }: a search that stops once they are all priced, not
-- one over the whole map (MapzerothAPI.TimeTo). Money is minded as for costsFor.
function Journey:CostsTo(session, ids)
    local graph, money = session.graph, session.ctx.money
    local quickest, fares = addon.Pathfinder:FindCosts(graph, session.start.id, graph.phase, searchOptions(session), ids)
    if money then
        for id in pairs(ids) do
            if (fares[id] or 0) > money then
                return (addon.Pathfinder:FindCosts(graph, session.start.id, graph.phase, searchOptions(session, money), ids))
            end
        end
    end
    return quickest
end

-- Tests only.
-- Seconds to reach a node, or nil if it can't be reached.
function Journey:Cost(session, nodeID)
    return costs(session)[nodeID]
end

-- A ley line or convergence pick goes to any of its places, until a round trip has chosen one (`placeChosen`).
local function goalsOf(entry)
    if leyPick(entry) and not entry.placeChosen then return addon.LeyNodes:PlaceIDs(entry) end
    return entry.nodeIDs or { entry.nodeID }
end

-- The cheapest of several nodes to reach, and its cost ("nearest ley line"). ownWay: the cheapest the player's own
-- way (OWN_WAY) when any can be reached so.
function Journey:Nearest(session, nodeIDs, ownWay)
    local function cheapest(found)
        local best, bestCost
        for _, id in ipairs(nodeIDs) do
            local cost = found[id]
            if cost and (not bestCost or cost < bestCost) then best, bestCost = id, cost end
        end
        return best, bestCost
    end
    if ownWay then
        local best, bestCost = cheapest(costsFor(session, nil, OWN_WAY))
        if best then return best, bestCost end
    end
    return cheapest(costs(session))
end

-- The route there and back. "Back" is to where the player stands now (a destination added to the graph the
-- first time it is needed). An ability with a cooldown (the hearthstone) is spent by whichever leg uses it, so
-- the other can't: every split of those abilities between the two legs is tried, and the quickest total wins.
local function returnDestination(session)
    if session.returnID == nil then
        -- Where the way back ends: where the player started, or (a trip planned again part way) where it first began.
        local home = session.returnTo or session.start
        local dest = { id = "RETURN_" .. home.id, mapID = home.mapID, x = home.x, y = home.y }
        session.returnID = addon.TravelGraph:AddDestination(session.graph, session.ctx, dest, session.start) and dest.id or false
    end
    return session.returnID or nil
end

-- The abilities usable from anywhere that the trip can only use once: a cooldown longer than REUSABLE_COOLDOWN, or a
-- consumable.
local function spentOnce(session)
    local keys, seen = {}, {}
    for _, ability in ipairs(session.graph.anywhere or {}) do
        local key = addon.Pathfinder.AbilityKey(ability.source)
        local spent = ability.source.consumable or (ability.source.cooldown or 0) > addon.REUSABLE_COOLDOWN
        if key and spent and not seen[key] then
            seen[key] = true
            keys[#keys + 1] = key
        end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)   -- ids and shared-cooldown names together
    return keys
end

function Journey:OneUseAbilities(session)
    return spentOnce(session)
end

-- Seconds from a place back to where the player started, without the `banned` abilities; nil if there's no way.
local function backCost(session, fromID, returnID, banned)
    session.backCache = session.backCache or {}
    local cacheKey = fromID .. "|" .. banKey(banned)
    local cached = session.backCache[cacheKey]
    if cached ~= nil then return cached or nil end
    local graph, money = session.graph, session.ctx.money
    local path = addon.Pathfinder:FindPath(graph, fromID, returnID, graph.phase, searchOptions(session, nil, banned))
    if path and money and path.fare > money then
        path = addon.Pathfinder:FindPath(graph, fromID, returnID, graph.phase, searchOptions(session, money, banned)) or path
    end
    session.backCache[cacheKey] = path and path.cost or false
    return path and path.cost or nil
end

-- The place among `nodeIDs` with the quickest round trip: { nodeID, out, back, total, banned, backBanned } (`banned`: the
-- abilities the way there must leave alone, `backBanned` those the way back must, for planning each leg), or nil when none can be reached and left again.
function Journey:RoundTrip(session, nodeIDs)
    local returnID = returnDestination(session)
    if not returnID then return nil end
    local keys = spentOnce(session)
    -- Each way of dividing the one-use abilities: bit i set means the way there uses key i, so the way back can't.
    local splits = {}
    for mask = 0, 2 ^ #keys - 1 do
        local there, back = {}, {}
        for i, key in ipairs(keys) do
            if math.floor(mask / 2 ^ (i - 1)) % 2 == 1 then back[key] = true else there[key] = true end
        end
        splits[#splits + 1] = { there = there, back = back }
    end
    -- Quickest to reach first: a place whose one-way time alone is no better than the best total can't win.
    local order, free = {}, costs(session)
    for _, id in ipairs(nodeIDs) do
        if free[id] then order[#order + 1] = { id = id, floor = free[id] } end
    end
    table.sort(order, function(a, b) return a.floor < b.floor end)
    local best
    for _, candidate in ipairs(order) do
        if best and candidate.floor >= best.total then break end
        for _, split in ipairs(splits) do
            local out = costsFor(session, split.there)[candidate.id]
            if out and (not best or out < best.total) then
                local back = backCost(session, candidate.id, returnID, split.back)
                if back and (not best or out + back < best.total) then
                    best = { nodeID = candidate.id, out = out, back = back, total = out + back, banned = split.there, backBanned = split.back }
                end
            end
        end
    end
    return best
end

-- The client's name for the spell or item an ability step uses, and which it is ("spell" / "item"), or
-- nil when it has none or the client hasn't loaded it yet (an item's name can take a moment: the request
-- is made, and the text says where the step goes instead until it arrives).
local function abilityName(source)
    if type(source) ~= "table" then return nil end
    if source.itemID then
        local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(source.itemID)
        if not name and type(GetItemInfo) == "function" then name = GetItemInfo(source.itemID) end
        if not name and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(source.itemID) end
        return name, "item"
    end
    if source.spellID then
        local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(source.spellID)
        return info and info.name, "spell"
    end
end

-- The client's name for the spell or item an ability source uses (and "spell" / "item"), or nil. Also for the navigator.
function addon:GetAbilityLabel(source)
    return abilityName(source)
end

-- Steps that are the player using something of their own (addon.METHODS' `ability`): "Cast Path of the Devoted
-- Magistry", "Use Personal Key to the Arcantina", named for the spell or item rather than for where it lands.

local function stepText(method, name, via, source)
    if method == "equip" then
        local label = abilityName(source)
        return L["STEP_EQUIP_ITEM"]:format(label or name)
    end
    if via and #via > 0 then
        return L["STEP_TAXI_VIA"]:format(name, table.concat(via, ", "))
    end
    if addon:Method(method).ability then
        local label, kind = abilityName(source)
        if label and label ~= "" then
            -- One with a choice of landings (Mole Machine, the wormhole generators) says which to pick.
            if type(source) == "table" and source.toList and name then
                return L[kind == "item" and "STEP_USE_ITEM_TO" or "STEP_CAST_TO"]:format(label, name)
            end
            return L[kind == "item" and "STEP_USE_ITEM" or "STEP_CAST"]:format(label)
        end
    end
    local key = "STEP_" .. tostring(method):upper()
    return (addon:HasString(key) and L[key] or L["STEP_OTHER"]):format(name)
end

-- The route as a person reads it: one entry per leg, walking legs merged.
local TRIVIAL_WALK = 4     -- seconds: a walk this short is standing where you already are

-- Where a node id is, as { mapID, x, y }: one of our nodes, or the trip's own start or extra destination.
local function pointOf(session, id)
    local node = addon.World:GetNode(id)
    if not node and session then
        if session.start and (session.start.id == id or session.returnID == id) then node = session.start end
        for _, extra in ipairs(session.extras or {}) do
            if extra.id == id then node = extra end
        end
        for _, place in ipairs(session.ctx and addon:OwnPlaces(session.ctx) or {}) do   -- the bound spot, the camp
            if place.id == id then node = place end
        end
    end
    return node and { id = id, mapID = node.mapID, x = node.x, y = node.y } or nil
end

-- A walk's time as it is drawn. A route is chosen on the walking times shipped in Geometry.lua (in the player's route
-- mode), node to node; the map draws a walk past the nodes it only passes (RoadNet:Waypoints), which can be shorter.
-- So once a plan is chosen, each walk step is timed again for the way drawn: its
-- seconds scaled by the yards drawn over the yards it was priced at. Returns the seconds added to the steps (less
-- than 0 when shorter), to put on the plan's total. A step is only timed again once. `yield` (optional, MultiRoute's)
-- is called after each road route, so a plan with long walks is spread over frames (one took 324 ms in one, 2026-11-24).
function Journey:RetimeWalks(steps, yield)
    local RoadNet, TravelGraph = addon.RoadNet, addon.TravelGraph
    if not (RoadNet and addon.RoadData) then return 0 end
    -- The ground router's walks are timed by their own lines when drawn (MapRoute.GroundDrawn), not by RoadNet's.
    if addon.NavGround and addon.NavGround:Active() then return 0 end
    local added = 0
    for _, step in ipairs(steps or {}) do
        local path = step.path
        if step.method == "walk" and not step.retimed and path and #path >= 2 and (step.seconds or 0) > 0 then
            step.retimed = true
            local priced, drawn = 0, 0
            for i = 2, #path do
                local was = TravelGraph:WalkYards(path[i - 1], path[i])
                if not was then priced = nil break end
                priced = priced + was
            end
            -- Drawn as the map draws it: past the nodes it only passes (RoadNet:Waypoints).
            local by = priced and RoadNet:Waypoints(path) or {}
            for i = 2, #by do
                local a, b = by[i - 1], by[i]
                local was = TravelGraph:WalkYards(a, b)
                local road, _, _, _, drawOnly, noWay = RoadNet:Between(a, b)
                if yield then yield() end
                if drawOnly or noWay then road = was end  -- a measured city's walk keeps its measured time
                local dist = not road and TravelGraph.DistanceProvider(a, b)
                drawn = drawn + (road or (dist and dist * TravelGraph.PathFactor(a, b)) or was or 0)
            end
            if priced and priced > 0 then
                local seconds = step.seconds * drawn / priced
                added = added + seconds - step.seconds
                step.seconds = seconds
            end
        end
    end
    return added
end

local function readableSteps(result, session)
    local portalAt                  -- below: the portal a spot of the player's stands on, by name
    -- The place a round trip ends is where the player started, which has no node name.
    local function nameOf(id)
        if session and session.returnID == id then return L["PLACE_START"] end
        for _, extra in ipairs(session and session.extras or {}) do      -- a tour's stop has the name it was given
            if extra.id == id and extra.name then return extra.name end
        end
        return portalAt(id) or addon:GetNodeName(id)
    end
    -- A node named by a string of ours is a portal's own name (Forever's "Gate to Darnassus"); one named by its
    -- area or kind is a place (Bel'ameth), whose portals are described by where they come out.
    local function portalNamed(id) return addon:HasString("NODE_" .. id) end
    -- Where a portal comes out: the place's own name (Bel'ameth), else its map's. A spot with no name of its own
    -- that is also a portal on (old Silvermoon's arrival) would otherwise read as that portal ("Orgrimmar Portal").
    local function arrivalName(id)
        local node = addon.World:GetNode(id)
        local zone = node and not addon:HasNodeName(id) and addon:GetZoneName(node.mapID)
        return zone or nameOf(id)
    end
    -- The game's own name for the portal a leg takes ("Portal to Twilight Highlands"), when the edge says how the game
    -- names it: `portal` going from -> to, `portalBack` the other way, each { map = id } or { area = id } for the
    -- client's (translated) name of the place it is named after, plus `zone` (a map id) for a name in two parts
    -- ("Dalaran, Crystalsong Forest") and `expansion` (an EXPANSION_NAMEn number). nil otherwise, or when the client
    -- doesn't say.
    local function gamePortalName(leg)
        local edge = leg.source
        if type(edge) ~= "table" or not edge.from then return nil end
        local spec
        if leg.from == edge.from then spec = edge.portal elseif leg.from == edge.to then spec = edge.portalBack end
        if not spec then return nil end
        local place
        if spec.map then
            place = addon:GetZoneName(spec.map)
        elseif spec.area and C_Map and C_Map.GetAreaInfo then
            place = C_Map.GetAreaInfo(spec.area)
        end
        if not place or place == "" then return nil end
        if spec.zone then
            local zone = addon:GetZoneName(spec.zone)
            if not zone then return nil end
            place = place .. ", " .. zone
        end
        -- Old Silvermoon's portal is "(Burning Crusade)": the client's own expansion name, so it is told from the new one.
        local expansion = spec.expansion and _G["EXPANSION_NAME" .. spec.expansion]
        if expansion then place = place .. " (" .. expansion .. ")" end
        return L["PORTAL_TO"]:format(place)
    end
    -- A quest or map waypoint standing on a portal is named for that portal, not "Your quest": the game's next waypoint
    -- for a quest elsewhere is the portal on the way (Location.lua's questSpot), and the leg goes to that portal (seen
    -- in the Modern navigator, 2026-12-19). Only spots of the player's (no node of ours), and a portal within a few yards.
    local PORTAL_SPOT_YARDS = 15
    function portalAt(id)
        if type(id) ~= "string" or not (id:find("^QUEST_") or id:find("^WAYPOINT_")) then return nil end
        local spot = pointOf(session, id)
        if not spot then return nil end
        local World = addon.World
        local best, bestYards
        for _, edge in ipairs(addon.Edges or {}) do
            if addon:Method(edge.method).kind == "portal" then
                local ends = edge.oneway and { edge.from } or { edge.from, edge.to }
                for _, from in ipairs(ends) do
                    local node = World:GetNode(from)
                    local yards = node and node.mapID == spot.mapID and addon.TravelGraph.DistanceProvider(spot, node)
                    if yards and yards <= PORTAL_SPOT_YARDS and (not bestYards or yards < bestYards) then
                        best, bestYards = { from = from, to = from == edge.from and edge.to or edge.from, source = edge }, yards
                    end
                end
            end
        end
        if not best then return nil end
        return gamePortalName(best) or (portalNamed(best.from) and addon:GetNodeName(best.from))
            or L["NODE_PORTAL_ZONE"]:format(arrivalName(best.to))
    end
    -- The portal a walk or flight is heading for: the next leg's, or the one after a single walk (a portal room's door,
    -- then in to the portal), or nil. Not further: a way through (Undercity's sewer) is a stage of its own.
    local function portalAhead(legs, i)
        local next, after = legs[i + 1], legs[i + 2]
        if next and next.method == "portal" then return next end
        if next and next.method == "walk" and after and after.method == "portal" then return after end
    end
    local steps = {}
    local legs = addon.Pathfinder:CollapseSteps(result.steps)
    for i, step in ipairs(legs) do
        local trivial = step.method == "walk" and step.cost < TRIVIAL_WALK and #legs > 1
        local before = steps[#steps]
        if trivial and i == #legs and before and (before.method == "walk" or before.method == "fly") then
            -- The few yards from the last node to the destination (the city's centre to its inn): the step before goes
            -- there instead, so the route ends by naming where it was asked to go.
            before.nodeID = step.to
            before.seconds = before.seconds + step.cost
            if before.pricedYards then before.pricedYards = step.yards and before.pricedYards + step.yards or nil end
            before.name = nameOf(step.to)
            before.text = stepText(before.method, before.name, nil, before.source)
            local point = pointOf(session, step.to)
            if point then before.path[#before.path + 1] = point end
        elseif not trivial or i == #legs then
            -- A portal node is named for where it leads, so the step names the one you take
            -- (where you stand), not the one you come out of.
            -- A portal we have a name for is named for where it leads (Forever's "Stormwind Portal");
            -- one we only know by its map (Modern's) is described by where you come out.
            -- A "transition" (walking through Rut'theran's gate into Darnassus) reads the same way, as using the
            -- gate you stand at, so it isn't mistaken for another walk ("Go to Gate to Rut'theran Village").
            -- Best of all, the game's own name for it ("Use Portal to Twilight Highlands"), where the edge gives one.
            local usesPortal = step.method == "portal" or step.method == "transition"
            local game = step.method == "portal" and gamePortalName(step)
            local ownName = usesPortal and (game or portalNamed(step.from))
            local name = game or ownName and addon:GetNodeName(step.from) or (usesPortal and arrivalName(step.to))
                         or nameOf(step.to)
            -- Walking or flying to a portal, to a spot with no name of its own (a portal room's door) or to a hub of
            -- several (Bel'ameth), names the portal ("Walk to Stormwind Portal"), not the map you're already in.
            local ahead = (step.method == "walk" or step.method == "fly") and portalAhead(legs, i)
            if ahead and (ahead.from == step.to or not addon:HasNodeName(step.to)) then
                -- Where it comes out, as the portal step itself will say it (Bel'ameth, not its map Amirdrassil).
                local game = gamePortalName(ahead)
                if game then
                    name = game
                elseif portalNamed(ahead.from) then
                    name = addon:GetNodeName(ahead.from)
                else
                    name = L["NODE_PORTAL_ZONE"]:format(arrivalName(ahead.to))
                end
            end
            -- A flight ticket that passes through other flight points names them.
            local via
            if step.method == "taxi" and #step.parts > 1 then
                via = {}
                for i = 1, #step.parts - 1 do via[#via + 1] = nameOf(step.parts[i].to) end
            end
            -- The points it goes through, for drawing it on the map: where it starts, each stop it passes
            -- (the nodes a merged walk or a through-ticket is made of), and where it ends.
            local path = {}
            local function add(id)
                local point = pointOf(session, id)
                if point then path[#path + 1] = point end
            end
            add(step.from)
            if step.method == "fly" then
                add(step.to)            -- the player's own flight goes straight there: its hops are only how the search got there
            else
                for _, part in ipairs(step.parts or {}) do add(part.to) end
            end
            -- Using an item that must be worn first is two steps: put it on (priced at its equip cooldown), then use it.
            local seconds = step.cost
            local wait = step.source and step.source.equipSeconds
            if wait then
                steps[#steps + 1] = {
                    method = "equip", nodeID = step.from, fromID = step.from, source = step.source,
                    seconds = wait, name = name, path = {}, text = stepText("equip", name, nil, step.source),
                }
                seconds = step.cost - wait
            end
            steps[#steps + 1] = {
                method = step.method, nodeID = step.to, fromID = step.from, source = step.source,
                iconSource = step.iconSource,
                seconds = seconds, name = name, via = via, path = path,
                clickPortal = game and true or nil,     -- a portal with a tooltip (its game name) is clicked, not walked into
                text = (step.method == "portal" and not ownName)
                    and L["STEP_PORTAL_TO"]:format(name)
                    or stepText(ownName and "portal" or (step.iconSource and step.iconSource.mounted and "ride") or step.method,
                                name, via, step.source),
                approx = step.method == "walk",     -- a walk is an estimate
                pricedYards = step.method == "walk" and step.yards or nil,   -- the priced yards it was chosen on
                legs = step.method == "walk" and step.parts or nil,          -- the planner's walks it was made of
            }
        end
    end
    return steps
end

-- The route with no rule about found flight points (the flights we can't use allowed), or nil.
local function freeRoute(session, goalID)
    local ctx = session.ctx
    local anyFlight = addon.FlightKnowledge.AnyFlight
    if ctx.flightUsable == anyFlight then return nil end     -- already the free route
    local free = {}
    for k, v in pairs(ctx) do free[k] = v end
    free.flightUsable = anyFlight
    session.free = session.free or Journey:Build(free, session.start, session.extras, session.tripOnly)
    if not session.free then return nil end
    return addon.Pathfinder:FindPath(session.free.graph, session.start.id, goalID, session.free.graph.phase)
end

-- The first flight on a route that this player isn't known to be able to take: { nodeID, name, known }
-- (known: a flight master's window said it isn't found; otherwise we just haven't looked), or nil.
local function unusableFlight(ctx, result)
    for _, step in ipairs(result.steps) do
        if step.method == "taxi" and not ctx.flightUsable(step.to) then
            return { nodeID = step.to, name = addon:GetNodeName(step.to), known = ctx.flightNodeFound(step.to) == false }
        end
    end
end

-- With no rule about found flight points, would a flight we can't use get there faster?
-- Then say which point would help, and by how much.
local function flightHint(session, goalID, plan)
    local result = freeRoute(session, goalID)
    if not result or result.cost + 1 >= plan.cost then return nil end
    local hint = unusableFlight(session.ctx, result)
    if hint then hint.saves = plan.cost - result.cost end
    return hint
end

-- No route at all: is it only because of a flight we can't be sure this player can take? Then say so,
-- rather than a bare "no route" ({ nodeID, name, known }, no `saves`: there is no route to save time on).
local function missingFlightHint(session, goalID)
    local result = freeRoute(session, goalID)
    return result and unusableFlight(session.ctx, result) or nil
end

-- The route to goalID (a node id, or a list of them for the nearest): { cost, goal (the
-- node reached), fare (copper the flights cost), steps = {{method, nodeID, seconds, name, text,
-- approx}}, hint = {nodeID, name, saves, known} or nil }. With the player's money known, it is the
-- quickest route they can pay for: `quickest` = { fare, saves } if a dearer route would be quicker,
-- and `unaffordable` if no route is within their means (then it is the cheapest there is).
-- Returns nil if there is no way there (and, second, a hint like `hint` when a flight this player may not
-- have found is all that stands in the way).
-- `banned`: abilities to leave out (the way there of a round trip leaves some for the way back). `backBanned`: given for
-- a round trip (a set, empty for none): the plan then also has `back` = { cost, steps }, the way from the place it
-- reaches to where the player started, without those abilities.
-- The search for one leg, fromID to goalID: the quickest route, and the quickest the player can pay for (the same
-- one unless the quickest's fares are more than their money; nil when nothing is within it). Nil when there's no way.
local function searchLeg(session, fromID, goalID, banned, methods)
    local graph, money = session.graph, session.ctx.money
    local fastest = addon.Pathfinder:FindPath(graph, fromID, goalID, graph.phase, searchOptions(session, nil, banned, methods))
    if not fastest then return nil end
    if money and fastest.fare > money then
        return fastest, addon.Pathfinder:FindPath(graph, fromID, goalID, graph.phase,
            searchOptions(session, money, banned, methods))
    end
    return fastest, fastest
end

-- Flights a route takes on the strength of the "assume found" setting (no flight master's window has said either
-- way), added to `list` by name; returns the list, or nil when there are none.
local function assumedFlights(ctx, raw, list)
    for _, step in ipairs(raw) do
        if step.method == "taxi" and ctx.flightNodeFound(step.to) == nil then
            list = list or {}
            table.insert(list, addon:GetNodeName(step.to))
        end
    end
    return list
end

-- One leg of a longer trip (a tour's way from one stop to the next): { cost, fare, steps (readable), raw, goal,
-- unaffordable }, the quickest the player can pay for (else the quickest there is), or nil when there's no way.
function Journey:PlanLeg(session, fromID, goalID, banned)
    local fastest, chosen = searchLeg(session, fromID, goalID, banned)
    local result = chosen or fastest
    if not result then return nil end
    return { cost = result.cost, fare = result.fare, steps = readableSteps(result, session), raw = result.steps,
             goal = result.goal, unaffordable = not chosen or nil }
end

-- Flights a list of raw steps takes on the "assume found" setting, added to `list` (or a new one); nil for none.
function Journey:AssumedFlights(ctx, raw, list)
    return assumedFlights(ctx, raw, list)
end

-- The legs a plan is followed and shown in, or nil for a plan to one place: a tour's own (plan.legs), or a round
-- trip's way there and way back. Each is { cost, fare, steps, heading (text over it in the list, or nil), name }.
function Journey:Legs(plan)
    if not plan then return nil end
    if plan.legs then return plan.legs end
    if plan.back then
        return {
            { cost = plan.cost, fare = plan.fare, steps = plan.steps },
            { cost = plan.back.cost, fare = plan.back.fare, steps = plan.back.steps, heading = L["ROUTE_BACK_HEADING"] },
        }
    end
end

-- methods (optional): only these edge methods on the way there (OWN_WAY for an `ownWay` pick).
function Journey:Plan(session, goalID, banned, backBanned, methods)
    local money = session.ctx.money
    local fastest, chosen = searchLeg(session, session.start.id, goalID, banned, methods)
    if not fastest then return nil, missingFlightHint(session, goalID) end
    local result = chosen or fastest
    local plan = { cost = result.cost, steps = readableSteps(result, session), goal = result.goal,
                   raw = result.steps,                        -- the search's own steps, before merging: for diagnostics
                   fare = result.fare, money = money }
    if not chosen then
        plan.unaffordable = true                           -- no way there within their means: show the quickest anyway
    elseif chosen ~= fastest and fastest.cost + 1 < chosen.cost then
        plan.quickest = { fare = fastest.fare, saves = chosen.cost - fastest.cost }
    end
    plan.hint = flightHint(session, goalID, plan)
    local returnID = backBanned and returnDestination(session)
    if returnID then
        plan.returnTo = session.returnTo or session.start      -- kept if the trip is planned again part way
        local fastestBack, chosenBack = searchLeg(session, plan.goal, returnID, backBanned)
        local back = chosenBack or fastestBack
        if back then plan.back = { cost = back.cost, steps = readableSteps(back, session), fare = back.fare } end
    end
    plan.assumed = assumedFlights(session.ctx, plan.raw)
    -- Chosen (and compared, above) on the shipped walking times: now timed as the walks are drawn.
    plan.cost = plan.cost + self:RetimeWalks(plan.steps)
    if plan.back then plan.back.cost = plan.back.cost + self:RetimeWalks(plan.back.steps) end
    return plan
end

-- `yield` (optional): called between searches, so a long plan (a tour, MultiRoute.lua) can be spread over several
-- frames (MultiRoute:Run); a plan to one place ignores it. A ley line or convergence pick goes to the nearest of its
-- places (no phases since WoW: Forever's 1.60.1 hotfix, so nothing says which are up for the player).
function Journey:PlanEntry(session, entry, yield)
    if entry.stops then return addon.MultiRoute:Plan(session, entry, yield) end
    if entry.ownWay then
        local plan = self:Plan(session, goalsOf(entry), entry.banned, entry.backBanned, OWN_WAY)
        if plan then return plan end                    -- else none can be reached that way: every way
    end
    return self:Plan(session, goalsOf(entry), entry.banned, entry.backBanned)  -- the plan, or nil and a hint about a missing flight
end

-- A round trip to an entry: to whichever of its places has the quickest way there and back to where the player stands,
-- the one-use abilities split between the two ways (RoundTrip). Returns the plan (with `back`) and the entry it was
-- planned for: that one place and the abilities each way leaves alone, so the trip can be planned again part way
-- (Navigation). Nil when no place can be reached and left again.
function Journey:PlanRoundTrip(session, entry)
    local trip = {}
    for k, v in pairs(entry) do trip[k] = v end
    trip.placeChosen = true
    if entry.ownWay then
        -- The nearest the player's own way, there that way (no ability spent on it), and back by any way.
        local id = self:Nearest(session, goalsOf(entry), true)
        if id then
            trip.nodeID, trip.nodeIDs, trip.banned, trip.backBanned = id, { id }, nil, {}
            local plan = self:PlanEntry(session, trip)
            if plan and plan.back then return plan, trip end
        end
    end
    local best = self:RoundTrip(session, goalsOf(entry))
    if not best then return nil end
    trip.nodeID, trip.nodeIDs, trip.banned, trip.backBanned = best.nodeID, { best.nodeID }, best.banned, best.backBanned
    trip.ownWay = nil                                   -- the place was chosen over every way
    local plan = self:Plan(session, trip.nodeIDs, trip.banned, trip.backBanned)
    return plan, plan and trip or nil
end

-- "1g 20s 5c" for an amount in copper.
function Journey:FormatMoney(copper)
    copper = math.floor((copper or 0) + 0.5)
    local gold, silver, rest = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
    local parts = {}
    if gold > 0 then parts[#parts + 1] = L["MONEY_GOLD"]:format(gold) end
    if silver > 0 then parts[#parts + 1] = L["MONEY_SILVER"]:format(silver) end
    if rest > 0 or #parts == 0 then parts[#parts + 1] = L["MONEY_COPPER"]:format(rest) end
    return table.concat(parts, " ")
end

-- What a plan says about its fares beyond the total: that it can't be paid for, or that it is not the
-- quickest way because that costs more than the player has. Nil when there is nothing to say.
function Journey:FareText(plan)
    if not plan then return nil end
    if plan.unaffordable then
        return L["HINT_BROKE"]:format(self:FormatMoney(plan.fare), self:FormatMoney(plan.money))
    end
    if plan.quickest then
        return L["HINT_QUICKER"]:format(self:FormatTime(plan.quickest.saves), self:FormatMoney(plan.quickest.fare))
    end
end

-- The route to a destination entry from where the player is now (nil if there is none). yield: as for PlanEntry.
function Journey:PlanFromHere(entry, returnTo, yield)
    local start = addon:GetPlayerStart()
    local session = start and self:Build(addon:GetPlayerContext(), start, self:ExtrasOf(entry), self:TripOnly(entry))
    if session then session.returnTo = returnTo end
    return session and self:PlanEntry(session, entry, yield) or nil
end

-- The flight edge from -> to as the search would take it: the session graph's own (priced for this player), else the
-- data's (a hop to a point the rules leave out, which the player is flying through all the same). Nil if neither has it.
local function flightEdge(session, from, to)
    for _, edge in ipairs(session.graph.adjacency[from] or {}) do
        if edge.method == "taxi" and edge.to == to then return edge end
    end
    for _, edge in ipairs(addon.Edges or {}) do
        if edge.method == "taxi" and edge.cost and ((edge.from == from and edge.to == to)
                or (not edge.oneway and edge.from == to and edge.to == from)) then
            return { from = from, to = to, method = "taxi", source = edge, fare = edge.fare,
                     cost = edge.cost / addon:GetFlightSpeedMultiplier(session.ctx) }
        end
    end
end

-- The route on from a flight the player has just taken that the trip didn't have: that flight first (fromID through
-- `stops`, the last being where it lands), then the way on to `entry` from its landing. Nil when the flight's legs or a
-- way on can't be found. returnTo: as for PlanFromHere.
function Journey:PlanFromFlight(entry, returnTo, fromID, stops)
    local World = addon.World
    local landing = stops and #stops > 0 and World:GetNode(stops[#stops])
    if not (fromID and landing and World:GetNode(fromID)) then return nil end
    -- The way on starts at the flight master it lands at, as if the player stood there.
    local start = { id = "LANDING_" .. landing.id, mapID = landing.mapID, x = landing.x, y = landing.y,
                    floorContainer = World:GetNodeContainer(landing.id) }
    local session = self:Build(addon:GetPlayerContext(), start, self:ExtrasOf(entry), self:TripOnly(entry))
    if not session then return nil end
    session.returnTo = returnTo
    local raw, at = {}, fromID
    for i, to in ipairs(stops) do
        local edge = flightEdge(session, at, to)
        if not edge then return nil end
        raw[i] = { from = edge.from, to = edge.to, cost = edge.cost, method = "taxi", source = edge.source,
                   fare = edge.fare, through = i > 1 or nil }
        at = to
    end
    local flight = readableSteps({ steps = raw }, session)
    local plan = self:PlanEntry(session, entry)
    if not (plan and plan.steps and #flight > 0) then return nil end
    local seconds = 0
    for _, step in ipairs(flight) do seconds = seconds + step.seconds end
    -- Before the first leg's steps (a tour's or a round trip's, which Navigation:Start reads from plan.steps when
    -- there are no legs), with its time; the fare is paid already.
    local function prepend(list)
        for i = #flight, 1, -1 do table.insert(list, 1, flight[i]) end
    end
    prepend(plan.steps)
    plan.cost = (plan.cost or 0) + seconds
    if plan.legs and plan.legs[1] then
        if plan.legs[1].steps ~= plan.steps then prepend(plan.legs[1].steps) end
        plan.legs[1].cost = (plan.legs[1].cost or 0) + seconds
    end
    return plan
end

-- A line for a route that flies to points nobody has confirmed the player found, or nil.
function Journey:AssumedText(plan)
    if not (plan and plan.assumed and #plan.assumed > 0) then return nil end
    return L["HINT_ASSUMED"]:format(table.concat(plan.assumed, ", "))
end

-- The sentence for a hint, in our own words around the client's names.
function Journey:HintText(hint)
    if not hint then return nil end
    if not hint.saves then                          -- no route at all without it
        if hint.known then return L["HINT_ONLY_FLIGHT_UNFOUND"]:format(hint.name) end
        return L["HINT_ONLY_FLIGHT_UNKNOWN"]
    end
    if hint.known then
        return L["HINT_UNFOUND"]:format(hint.name, self:FormatTime(hint.saves))
    end
    return L["HINT_UNKNOWN"]:format(self:FormatTime(hint.saves))
end
