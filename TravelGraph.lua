local addonName, addon = ...

-- Builds the adjacency list the pathfinder searches, for one player context:
--   * authored edges (addon.Edges) the player meets the requirements for;
--   * auto-generated walk edges between nodes that share the SAME container
--     (zone-scoped, never across a zone border or into an interior/sub-area);
--   * auto-generated fly edges continent-wide, but only between nodes whose
--     containers allow flying (none exist in Forever);
--   * "Anywhere -> Node" abilities (teleports), kept separately for the
--     pathfinder to seed the search with.
-- Costs are seconds and already include the loading-screen tax.

local TravelGraph = {}
addon.TravelGraph = TravelGraph

local worldPosCache = {}

-- The player's own spots (start, map waypoint) are one-off ids: caching them would only grow the cache.
local function uncached(node)
    local id = node.id
    return node.nocache or id == nil or (type(id) == "string" and (id:find("^YOU_") or id:find("^WAYPOINT_")))
end

local function worldPos(node)
    if not node.mapID then return nil end     -- a synthetic point built from an unplaceable sample
    local world = node.world                  -- the player's spot, already projected this tick (Navigation)
    if world then return world.x, world.y, world.continent end
    local nocache = uncached(node)
    local cached = not nocache and worldPosCache[node.id]
    if cached then return cached[1], cached[2], cached[3] end
    if not (C_Map and C_Map.GetWorldPosFromMapPos) then return nil end   -- headless tests
    local continent, pos = C_Map.GetWorldPosFromMapPos(node.mapID, CreateVector2D(node.x, node.y))
    if not pos then return nil end
    local x, y = pos:GetXY()
    if not nocache then worldPosCache[node.id] = { x, y, continent } end   -- the player moves: never cache
    return x, y, continent
end

-- A node's (or a route point's) world position as x, y, continent, or nil. Replaceable for tests.
function TravelGraph.WorldPosition(node)
    return worldPos(node)
end

-- Yards between two nodes. Uses the client's world-space projection, so nodes
-- on different maps compare correctly. Replaceable for tests.
function TravelGraph.DistanceProvider(a, b)
    local ax, ay, ac = worldPos(a)
    local bx, by, bc = worldPos(b)
    if not (ax and bx) then return nil end
    -- World coordinates are per continent: Eversong and Hyjal can have the same x/y, yards apart on
    -- paper and two continents apart in fact. No distance at all is the honest answer between them.
    if ac ~= nil and bc ~= nil and ac ~= bc then return nil end
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- How much longer the real walk is than the straight line, averaged over the
-- two ends (a city and open country differ a lot). A map's own measured factor (PathFactors.lua) comes first,
-- then the one tools/dump_geometry.py worked out from its roads (Geometry.lua's mapFactors), then the default.
local function mapFactor(mapID)
    local measured = addon.PathFactors and addon.PathFactors[mapID]
    if measured then return measured end
    local roads = addon.GeometryPacked and addon.GeometryPacked.mapFactors
    return roads and roads[mapID] or addon.DEFAULT_PATH_FACTOR
end

local function pathFactor(a, b)
    return (mapFactor(a.mapID) + mapFactor(b.mapID)) / 2
end
TravelGraph.MapFactor = mapFactor

local function loadingCost(edge, ctx)
    local screens = edge.loadingScreens
    if screens == nil then
        screens = addon:Method(edge.method).screens
    end
    return screens * ctx.loadingScreenTax
end

-- A city with a map of its own is walled: getting in or out on foot goes through its gate. Each such city
-- has entrance nodes on its own map (inside) and on the zone's (outside), captured at the same gate. Walking
-- edges never join an inside node to an outside one; the two sides of a gate are joined by a zero-cost walk,
-- so a route says "walk to the gates" and not a straight line through the wall. (A city with no entrance
-- pair on record isn't walled, so it can't be cut off. Dalaran's map is its zone's, so it isn't either.)
local walls
local function cityWalls()
    if walls then return walls end
    walls = {}
    local gates = {}
    addon.World:ForEachNode(function(node)
        if node.kind == "entrance" and node.city then
            gates[node.city] = gates[node.city] or {}
            table.insert(gates[node.city], node)
        end
    end)
    for _, list in pairs(gates) do table.sort(list, function(a, b) return a.id < b.id end) end
    for key, city in pairs(addon.Cities or {}) do
        local inner, outer = {}, {}
        for _, node in ipairs(gates[key] or {}) do table.insert(node.mapID == city.mapID and inner or outer, node) end
        if #inner > 0 and #outer > 0 then walls[city.mapID] = { city = key, inner = inner, outer = outer } end
    end
    return walls
end

-- Which walled city a node or position is inside (its map is the city's own), or nil.
local function insideCity(place)
    local wall = place and cityWalls()[place.mapID]
    return wall and wall.city or nil
end

-- Which faction a flight point belongs to, when only one faction's flights touch it ("Alliance" or
-- "Horde"; nil for a point both use, or one no faction-bound flight reaches). A flight master of the other
-- faction is hostile and can't be spoken to, so no flight into or out of it is ever used.
local flightOwners
function addon:GetFlightOwner(nodeID)
    local node = addon.World:GetNode(nodeID)
    if node and node.faction then return node.faction end   -- said by the data (a one-faction flight master)
    if not flightOwners then
        local seen = {}
        for _, edge in ipairs(addon.Edges or {}) do
            local faction = edge.method == "taxi" and edge.requirements and edge.requirements.faction
            if faction then
                for _, id in ipairs({ edge.from, edge.to }) do
                    seen[id] = seen[id] or {}
                    seen[id][faction] = true
                end
            end
        end
        flightOwners = {}
        for id, factions in pairs(seen) do
            local only, count = nil, 0
            for faction in pairs(factions) do only, count = faction, count + 1 end
            if count == 1 then flightOwners[id] = only end
        end
    end
    return flightOwners[nodeID]
end

-- A node the fly mesh can use: its container exists, allows flying and is outdoors. Returns the container.
-- A phase-tagged node (Zidormi's past or present) is flyable too: the search only lets a route into it on the
-- side the player is on (Pathfinder.lua), and the fly pass never joins two sides of one group (see below).
local function isFlyable(node)
    local World = addon.World
    local c = World:GetNodeContainer(node.id)
    if c and World:GetFlag(c, "fly") and not World:GetFlag(c, "indoor") then
        return c
    end
    return nil
end

-- An inn is somewhere to arrive, never a waypoint on the way to somewhere else: the geometry only leads into it,
-- from the nodes of its own container, and it takes no part in the fly mesh (hundreds of them would triple the
-- edges for nothing). The one inn a trip leaves from, where the hearthstone lands, gets its ways out per context
-- (TravelGraph:Build, as the player's own spot does). Repairers, vendors and trade suppliers (Forever) likewise: some 475
-- of them, and nobody walks from one to the next.
local LEAF = { inn = true, repair = true, vendor = true, trade = true }
local function isLeaf(node)
    return LEAF[node.kind] == true
end

local departure     -- (below, with AddStart) every way out of a place a trip leaves from

-- Two containers that are different sides of one phase group: the same ground in two states, never
-- a flight apart (Zidormi is the way between them).
local function otherSide(a, b)
    local World = addon.World
    local groupA, sideA = World:GetPhase(a)
    if not groupA then return false end
    local groupB, sideB = World:GetPhase(b)
    return groupA == groupB and sideA ~= sideB
end

-- The geometry-only part of the graph: walk edges (container-scoped), city-gate joins and fly
-- edges (continent-wide). None of it depends on the player (ctx) -- only on node positions --
-- so it doesn't need computing at all client-side, ideally: node/edge data only ever changes
-- through a new version, so this can be generated once (by tools/dump_geometry.py, headless, after any
-- change to nodes, containers or roads) and shipped as Data/<ruleset>/Geometry.lua, the same way Flights.lua/Pois.lua are
-- generated from live client data rather than re-derived at runtime. addon.Geometry (if present
-- and its addon.GeometryMeta.nodeCount still matches the loaded node count -- a forgotten
-- regeneration after a data change is caught this way, not served silently) is used as-is, no
-- computation at all; otherwise this falls back to computing it live, once, cached (keyed on
-- World.generation, so a World:Build() invalidates it) rather than redone on every single route
-- request. Fly edges alone are an O(n^2) pairwise check per continent (Eastern Kingdoms has ~200
-- outdoor nodes); redoing that on every graph build -- which used to happen twice over for one
-- click, once to price the picker's sections and again to plan the chosen route -- is what
-- "script ran too long" was actually coming from, not the search itself.
--
-- Each entry is { to, dtf, kind } (a plain array, not named fields -- shipped-file size adds up
-- across thousands of edges): `dtf` is distance * path factor for a "walk" edge (ground speed is
-- the only ctx-dependent piece left, a single per-container divide applied cheaply in Build
-- below, not a reason to redo the O(n^2) distance pass), 0 for a "gate" edge (no time at any
-- speed), or the already-finished cost for a "fly" edge (FLY_SPEED is a flat constant, no
-- ctx-dependent piece at all).
--
-- opts (only tools/dump_geometry.py passes it): `roads` prices a walk by its road (RoadNet:Between) when it has one
-- worth taking: dtf is then the road's length, with no path factor (the road is the real way), and the road's
-- length over the straight line is noted per map in opts.ratios (both ends on that map), for the dump's
-- mapFactors. Each walk is priced in both route modes (RoadNet.MODES): dtf is Safest's, and a 4th field
-- Fastest's where it differs. Either is false where blocked ground (Blocked.lua) leaves that mode no way between
-- them; a walk with no way in either mode isn't an edge.
local staticGeometry, staticGeneration

TravelGraph.staticBuildCount = 0    -- for tests: how many times the expensive geometry pass actually ran

local function buildStaticGeometry(opts)
    TravelGraph.staticBuildCount = TravelGraph.staticBuildCount + 1
    opts = opts or {}
    local roads = opts.roads and addon.RoadNet
    local World = addon.World
    local geometry = {}

    local function link(from, to, dtf, kind, fast)
        local list = geometry[from]
        if not list then list = {}; geometry[from] = list end
        list[#list + 1] = { to, dtf, kind, fast }
    end

    -- Walking: every pair of nodes in one container (into an inn or a vendor only, never out of one or between two).
    local cutOff = {}           -- pairs blocked ground leaves no way between: { a, b, straight yards, leafA, leafB }
    local allPairs = {}         -- every pair walked between, the same way
    World:ForEachContainer(function(container)
        local list = container.nodes
        if #list < 2 then return end
        for i = 1, #list - 1 do
            for j = i + 1, #list do
                local a, b = list[i], list[j]
                local leafA, leafB = isLeaf(a), isLeaf(b)
                -- A node marked noWalk (a shore only a boat or a swim reaches) is never walked to or from.
                local dist = not (leafA and leafB) and not a.noWalk and not b.noWalk and insideCity(a) == insideCity(b)
                    and TravelGraph.DistanceProvider(a, b)
                if dist then
                    -- One way's yards in both modes, and whether either way goes down a drop. Drops (RoadNet) go
                    -- down only, so with roads the two ways are priced apart: b to a may be longer than a to b, or
                    -- have no way at all. Where neither uses a drop, a to b's price stands for both, as before (the
                    -- search isn't exactly symmetric: an end on blocked ground, a near-tie of two ways).
                    local function usesDrop(points)
                        for _, p in ipairs(points or {}) do
                            if p.drop then return true end
                        end
                        return false
                    end
                    local function price(from, to, ratios)
                        local dtf, fast = dist * pathFactor(a, b), nil
                        if not roads then return dtf, fast, false end
                        local road, straight, points, _, drawOnly, noWay = roads:Between(from, to, roads:Offroad("safest"))
                        if noWay then
                            dtf = false
                        elseif road and not drawOnly then
                            dtf = road
                            if ratios and a.mapID == b.mapID and opts.ratios then
                                local list = opts.ratios[a.mapID] or {}
                                opts.ratios[a.mapID] = list
                                list[#list + 1] = road / straight
                            end
                        end
                        local froad, _, fpoints, _, fdraw, fnoWay = roads:Between(from, to, roads:Offroad("fastest"))
                        if fnoWay then
                            fast = false
                        else
                            fast = froad and not fdraw and froad or dist * pathFactor(a, b)
                        end
                        if fast == dtf then fast = nil end
                        return dtf, fast, usesDrop(points) or usesDrop(fpoints)
                    end
                    local dtf, fast, dropThere = price(a, b, true)
                    local back, backFast = dtf, fast
                    if roads and addon.RoadDrops then
                        local dropBack
                        back, backFast, dropBack = price(b, a, false)
                        if not (dropThere or dropBack) then
                            back, backFast = dtf, fast
                        else
                            -- With a drop either way, each way is the better of its own and a to b's without drops
                            -- (what it was before drops), so no walk comes out longer than it was for them.
                            roads.noDrops = true
                            local plain, plainFast = price(a, b, false)
                            roads.noDrops = nil
                            local function better(x, y)
                                if not x then return y end
                                if not y then return x end
                                return math.min(x, y)
                            end
                            local function inMode(d, f, mode) if mode == "fastest" and f ~= nil then return f end return d end
                            local function both(d, f)
                                local s = better(d, plain)
                                local q = better(inMode(d, f, "fastest"), inMode(plain, plainFast, "fastest"))
                                if q == s then q = nil end
                                return s, q
                            end
                            dtf, fast = both(dtf, fast)
                            back, backFast = both(back, backFast)
                        end
                    end
                    local there, home = dtf or fast, back or backFast
                    allPairs[#allPairs + 1] = { a, b, dist * pathFactor(a, b), leafA, leafB }
                    if there or home then
                        -- A way that has none back (or the reverse) is still linked, with no yards in either mode, so
                        -- the shipped file can tell it from a pair priced the same both ways.
                        if not leafA then link(a.id, b.id, dtf, "walk", fast) end
                        if not leafB then link(b.id, a.id, back, "walk", backFast) end
                    else
                        cutOff[#cutOff + 1] = { a, b, dist * pathFactor(a, b), leafA, leafB }
                    end
                end
            end
        end
    end)

    -- A node blocked ground leaves with no walk at all (a pier over deep water, a spot the cells got wrong) keeps one:
    -- the straight line to its nearest node, as before there was blocked ground. Better a walk over a wall than a
    -- place no route reaches; the nearest only, so it isn't a way past the wall for everything else (Rut'theran's dock
    -- to Dolanaar, up the tree).
    local walks = {}
    for from, list in pairs(geometry) do
        for _, e in ipairs(list) do
            if e[3] == "walk" and (e[2] or e[4]) then walks[from] = true; walks[e[1]] = true end
        end
    end
    local nearest = {}
    for _, pair in ipairs(cutOff) do
        for side = 1, 2 do
            local node = pair[side]
            if not walks[node.id] and (not nearest[node.id] or pair[3] < nearest[node.id][3]) then nearest[node.id] = pair end
        end
    end
    local added = {}
    for _, pair in pairs(nearest) do
        if not added[pair] then
            added[pair] = true
            local a, b, yards, leafA, leafB = pair[1], pair[2], pair[3], pair[4], pair[5]
            if not leafA then link(a.id, b.id, yards, "walk") end
            if not leafB then link(b.id, a.id, yards, "walk") end
        end
    end

    -- Likewise a node a drop (RoadNet: down only) left with ways out but none in, or in but none out (a pocket below a
    -- ledge, a dig site in a pit): one straight walk the missing way, from or to its nearest node. Only where drops are.
    if roads and addon.RoadDrops then
        local into, outOf = {}, {}
        for from, list in pairs(geometry) do
            for _, e in ipairs(list) do
                if e[3] == "walk" and (e[2] or e[4]) then outOf[from] = true; into[e[1]] = true end
            end
        end
        local function set(from, to, yards)
            for _, e in ipairs(geometry[from] or {}) do
                if e[1] == to and e[3] == "walk" then
                    e[2], e[4] = yards, nil
                    return
                end
            end
            link(from, to, yards, "walk")
        end
        local near = {}
        for _, pair in ipairs(allPairs) do
            for side = 1, 2 do
                local node = pair[side].id
                if walks[node] and not (into[node] and outOf[node]) and (not near[node] or pair[3] < near[node][3]) then
                    near[node] = pair
                end
            end
        end
        for id, pair in pairs(near) do
            local a, b, yards, leafA, leafB = pair[1], pair[2], pair[3], pair[4], pair[5]
            local other, otherLeaf, ownLeaf = b, leafB, leafA
            if b.id == id then other, otherLeaf, ownLeaf = a, leafA, leafB end
            if not into[id] and not otherLeaf then set(other.id, id, yards) end
            if not outOf[id] and not ownLeaf then set(id, other.id, yards) end
        end
    end

    -- The two sides of each city gate: a step through it takes no time of its own, at any speed.
    for _, wall in pairs(cityWalls()) do
        for _, inner in ipairs(wall.inner) do
            local nearest, best
            for _, outer in ipairs(wall.outer) do
                local dist = TravelGraph.DistanceProvider(inner, outer) or 0
                if not best or dist < best then nearest, best = outer, dist end
            end
            if nearest and World:GetNode(inner.id) and World:GetNode(nearest.id) then
                link(inner.id, nearest.id, 0, "gate")
                link(nearest.id, inner.id, 0, "gate")
            end
        end
    end

    -- Flying: continent-wide, only between flyable, outdoor nodes, never between two sides of a phase group or across a wall.
    local flyable = {}
    for _, list in pairs(addon.Nodes or {}) do
        for _, node in ipairs(list) do
            local c = not isLeaf(node) and isFlyable(node)
            if c then
                local continent = World:GetContinent(c)
                local key = continent and continent.path
                if key then
                    flyable[key] = flyable[key] or {}
                    table.insert(flyable[key], node)
                end
            end
        end
    end
    for _, nodes in pairs(flyable) do
        -- Every pair, however many nodes: the pass is cheap (positions are cached per node, so a pair is
        -- plain arithmetic; about 0.05 s for Modern's whole node set). It was once capped per continent
        -- (2026-09-23), but a continent over the cap got no fly edges at all, so a stale Geometry.lua
        -- made whole regions unreachable ("no route") to save time that was never being spent.
        for i = 1, #nodes - 1 do
            for j = i + 1, #nodes do
                local dist = not otherSide(World:GetNodeContainer(nodes[i].id), World:GetNodeContainer(nodes[j].id))
                    and insideCity(nodes[i]) == insideCity(nodes[j])   -- nor over a walled city's wall
                    and TravelGraph.DistanceProvider(nodes[i], nodes[j])
                if dist and dist <= addon.MAX_AUTO_EDGE_DISTANCE then
                    local cost = dist / (addon.FLY_SPEED)
                    link(nodes[i].id, nodes[j].id, cost, "fly")
                    link(nodes[j].id, nodes[i].id, cost, "fly")
                end
            end
        end
    end

    return geometry
end

local function countNodes()
    local n = 0
    addon.World:ForEachNode(function() n = n + 1 end)
    return n
end

-- addon.GeometryPacked is the shipped file's compact form (written by tools/dump_geometry.py): `ids` lists every
-- node that has an edge, and `walk` / `gate` / `fly` are rows { from, to, dtf, to, dtf, ... } of 1-based
-- indexes into `ids`, each pair written once (an edge's reverse is the same unless walkBack says otherwise).
-- `walkFast` (Forever) has the same rows for the walks Fastest prices differently from Safest, and a dtf of -1 in
-- either is no way in that mode. `walkBack` / `walkBackFast` (Forever, since drops: RoadNet) give the way from high to
-- low where it isn't the same as low to high. Unpacking gives the { to, dtf, kind, fast } lists above.
local PACKED_KINDS = { "walk", "gate", "fly" }

local function unpackGeometry(packed)
    local ids, geometry = packed.ids, {}
    local function link(from, to, dtf, kind, fast)
        local list = geometry[from]
        if not list then list = {}; geometry[from] = list end
        list[#list + 1] = { to, dtf, kind, fast }
    end
    local function pairs_(rows)
        local out = {}
        for _, row in ipairs(rows or {}) do
            for i = 2, #row, 2 do
                out[row[1] .. ":" .. row[i]] = row[i + 1] >= 0 and row[i + 1] or false
            end
        end
        return out
    end
    local fasts = pairs_(packed.walkFast)
    -- A walk priced differently the other way (a drop, down only): row { low, high, dtf, ... } gives high to low.
    local backs, backFasts = pairs_(packed.walkBack), pairs_(packed.walkBackFast)
    -- Each pair is stored once and mirrored here, except out of an inn or a vendor: the geometry only leads into one (isLeaf).
    local World = addon.World
    local leaf = {}
    for _, id in ipairs(ids) do leaf[id] = isLeaf(World:GetNode(id)) end
    for _, kind in ipairs(PACKED_KINDS) do
        for _, row in ipairs(packed[kind] or {}) do
            local from = ids[row[1]]
            for i = 2, #row, 2 do
                local to, dtf, fast = ids[row[i]], row[i + 1], nil
                local backDtf, backFast
                if kind == "walk" then
                    local key = row[1] .. ":" .. row[i]
                    fast = fasts[key]
                    if dtf < 0 then dtf = false end
                    backDtf, backFast = backs[key], backFasts[key]
                end
                if backDtf == nil then backDtf, backFast = dtf, fast end
                if not leaf[from] then link(from, to, dtf, kind, fast) end
                if not leaf[to] then link(to, from, backDtf, kind, backFast) end
            end
        end
    end
    return geometry
end

-- The shipped geometry, or nil when there is none or it no longer fits the loaded nodes (a forgotten
-- regeneration after a data change). A packed file also has to name only nodes that exist, which catches
-- a renamed node even when the node count hasn't changed.
function TravelGraph:ShippedGeometry()
    local packed = addon.GeometryPacked
    if packed then
        if packed.nodeCount ~= countNodes() then return nil end
        for _, id in ipairs(packed.ids) do
            if not addon.World:GetNode(id) then return nil end
        end
        return unpackGeometry(packed)
    end
    local shipped = addon.Geometry
    if shipped and addon.GeometryMeta and addon.GeometryMeta.nodeCount == countNodes() then
        return shipped
    end
end

local function staticGeometryFor()
    if staticGeometry and staticGeneration == addon.World.generation then
        return staticGeometry
    end
    staticGeometry = TravelGraph:ShippedGeometry() or buildStaticGeometry()
    staticGeneration = addon.World.generation
    return staticGeometry
end

-- The route mode walks are priced in (RoadNet.MODES): the player's choice in the route picker.
local function routeMode()
    return addon.RoadNet and addon.RoadNet:Mode() or "safest"
end

-- A walk's yards in a mode, from a geometry entry: false where that mode has no way.
local function entryYards(e, mode)
    if mode == "fastest" and e[4] ~= nil then return e[4] end
    return e[2]
end

-- A walk from a place that isn't a node (the player's spot, a waypoint, a tour's stop): the straight line times the
-- path factor, unless blocked ground (Forever's Blocked.lua) is in the way: then the way RoadNet finds round it, in
-- the player's mode. nil when there is no way round.
local function spotWalkYards(a, b, dist)
    local roads = addon.RoadNet
    local NG = addon.NavGround
    if NG and NG:Covers(a) then roads = nil end        -- the ground router's answer is coming: no RoadNet graphs meanwhile
    if roads and addon.RoadBlocked then
        local ax, ay, ac = worldPos(a)
        local bx, by, bc = worldPos(b)
        if ax and bx and ac ~= nil and ac == bc and roads:Crosses(ac, ax, ay, bx, by) then
            local yards, _, _, _, drawOnly, noWay = roads:Between(a, b, roads:Offroad(), true)   -- near: see spotWalks
            if noWay then return nil end
            if yards and not drawOnly then return yards end
        end
    end
    return dist * pathFactor(a, b)
end
TravelGraph.SpotWalkYards = spotWalkYards

-- A spot's walks to (or, fromSpot false, from) the nodes of its container: { { node, yards }, ... }. A straight line
-- that blocked ground doesn't cross is cheap; one it does is a road search each (tens of ms, ~7x that in the client,
-- most for the searches that find no way). So those are tried nearest first, and only until ROUND_FOUND have a way or
-- ROUND_TRIES have been tried: the route goes on from those nodes by the geometry's own walks. A re-plan on every
-- quest update was a noticeable hitch with every node searched (Elwynn: 53 searches, 2.3 s headless, 2026-12-08).
-- With no way to any node, the nearest node's straight line (as for a node, buildStaticGeometry).
TravelGraph.ROUND_FOUND = 3
TravelGraph.ROUND_TRIES = 6
TravelGraph.ROUND_SAME = 150

-- With the ground router: whether a spot's walks over a zone border are priced by it (within NavGround.REACH): the
-- start's walk straight to a destination in another zone, priced in the start's own search (departure), not as a run
-- through the border points between (Durotar to Ashenvale was priced 2.7x its line: tools/corpus/walkprice.py,
-- 2026-12-14). The nodes of the zones over the border aren't asked too: each is a goal the search must reach, and
-- with goals all round it searches the whole circle (two of them made the price searches 11-22% slower).
local function acrossBorders(spot, ctx)
    local NG = addon.NavGround
    return ctx ~= nil and NG ~= nil and NG.Active ~= nil and NG:Active() and NG:Covers(spot) and true or false
end

local function spotWalks(spot, nodes, fromSpot, ctx)
    -- The ground router (development option groundRouter, NavGround.lua), where it can answer: one search to every
    -- node within its reach, or to the spot one from each.
    local ground = ctx and addon.NavGround and addon.NavGround:WalkPrices(ctx, spot, nodes, not fromSpot, not fromSpot)
    if ground then
        local out = {}
        for i, node in ipairs(nodes) do
            if ground[i] then out[#out + 1] = { node, ground[i] } end
        end
        return out
    end
    local out, blocked = {}, {}
    local roads = addon.RoadNet
    if addon.NavGround and addon.NavGround:Covers(spot) then roads = nil end    -- as spotWalkYards
    local walls = roads and addon.RoadBlocked
    local sx, sy, sc = worldPos(spot)
    local closest, closestDist
    for _, node in ipairs(nodes) do
        local dist = TravelGraph.DistanceProvider(spot, node)
        if dist then
            if not closestDist or dist < closestDist then closest, closestDist = node, dist end
            local nx, ny, nc
            if walls and sx then nx, ny, nc = worldPos(node) end
            if nx and sc ~= nil and nc == sc and roads:Crosses(sc, sx, sy, nx, ny) then
                blocked[#blocked + 1] = { node, dist }
            else
                out[#out + 1] = { node, dist * pathFactor(spot, node) }
            end
        end
    end
    if #blocked > 0 then
        table.sort(blocked, function(p, q) return p[2] < q[2] end)
        -- A node within ROUND_SAME yards of one already found is the same place (a town's trainers, inn and flight
        -- master): not searched and not counted, so the ways found reach different places. Counting them, the three
        -- nearest were all Splintertree Post's for a quest east of it, a town an Alliance player has no way on from,
        -- and there was no route at all (Ashenvale 62, 57, seen in game 2026-12-11).
        local found, tries, k, reached = 0, 0, roads:Offroad(), {}
        for i = 1, #blocked do
            if found >= TravelGraph.ROUND_FOUND or tries >= TravelGraph.ROUND_TRIES then break end
            local node, dist = blocked[i][1], blocked[i][2]
            local same = false
            for _, r in ipairs(reached) do
                local d = TravelGraph.DistanceProvider(node, r)
                if d and d <= TravelGraph.ROUND_SAME then same = true; break end
            end
            if not same then
                tries = tries + 1
                local a, b = spot, node
                if not fromSpot then a, b = node, spot end
                local yards, _, _, _, drawOnly, noWay = roads:Between(a, b, k, true)
                if not noWay then
                    found = found + 1
                    reached[#reached + 1] = node
                    out[#out + 1] = { node, (yards and not drawOnly) and yards or dist * pathFactor(spot, node) }
                end
            end
        end
    end
    if #out == 0 and closest then out[1] = { closest, closestDist * pathFactor(spot, closest) } end
    return out
end

-- The yards a walk between two places was priced at: the geometry's own figure for two nodes it joins (the road's
-- way, in a road-priced dump, in the player's route mode), else as a walk from the player's spot is (spotWalkYards).
-- `a` and `b` are nodes or route points ({ id, mapID, x, y }). nil when they can't be measured.
function TravelGraph:WalkYards(a, b)
    local geometry = a.id and b.id and staticGeometryFor()
    if geometry then
        local mode = routeMode()
        for _, pair in ipairs({ { a.id, b.id }, { b.id, a.id } }) do
            for _, e in ipairs(geometry[pair[1]] or {}) do
                if e[1] == pair[2] and e[3] == "walk" then return entryYards(e, mode) or nil end
            end
        end
    end
    local dist = TravelGraph.DistanceProvider(a, b)
    return dist and spotWalkYards(a, b, dist)
end
TravelGraph.PathFactor = pathFactor

-- For tools/dump_geometry.py: always computes fresh (never the shipped file, even if one is loaded),
-- since the whole point of that script is to regenerate it.
function TravelGraph:BuildFreshGeometry(opts)
    return buildStaticGeometry(opts)
end

-- The static geometry as finished edge tables, per (World.generation, outdoor ground speed, indoor ground
-- speed): { [from] = { edge, ... } }. Ground speed depends on nothing in a context but whether the container is
-- indoors, so a context has two speeds at most and a session a handful of distinct keys (riding skill, forms).
-- Kept to a few entries, oldest evicted. Edges from this cache are SHARED by every graph built with the key and
-- are read-only: the search copies a step before changing it and nothing else touches one.
local MAX_EDGE_CACHES = 4
local edgeCaches, edgeCacheKeys = {}, {}
function TravelGraph:EdgeCacheCount() return #edgeCacheKeys end   -- for /mzr ground
TravelGraph.materialiseCount = 0    -- for tests: how many times a geometry was turned into edge tables (cache misses)

-- What is true of a World generation whatever the context: the authored-edge set, and an outdoor and an
-- indoor container (nil where there is none) to ask ground speed of.
local worldFacts, worldFactsGeneration

local function factsForWorld()
    if worldFacts and worldFactsGeneration == addon.World.generation then return worldFacts end
    local World = addon.World
    local authored = {}
    for _, edge in ipairs(addon.Edges or {}) do
        authored[edge.from .. "|" .. edge.to .. "|" .. edge.method] = true
    end
    local outdoor, indoor
    World:ForEachContainer(function(container)
        if World:GetFlag(container, "indoor") then
            indoor = indoor or container
        else
            outdoor = outdoor or container
        end
    end)
    worldFacts = { authored = authored, outdoor = outdoor, indoor = indoor }
    worldFactsGeneration = addon.World.generation
    return worldFacts
end

-- The cached edge tables for this context's ground speeds, made on first use from the static geometry.
-- A speed comes with the form behind it (`iconSource`, for the step's picture), so two forms of one speed are
-- two caches.
-- walkOnly (a ghost): no fly edges.
-- hubs, hubKey (optional): the ground router's hub-to-hub walk prices (NavGround:HubWalks), in place of the geometry's
-- for the pairs it has.
local function edgesFor(outdoorSpeed, outdoorIcon, indoorSpeed, indoorIcon, walkOnly, hubs, hubKey)
    local mode = routeMode()
    local function iconKey(icon) return icon and (icon.spellID or (icon.mounted and "mount")) or "" end
    local key = ("%d|%.6f|%s|%.6f|%s|%s|%s|%s"):format(addon.World.generation, outdoorSpeed,
        iconKey(outdoorIcon), indoorSpeed or 0, iconKey(indoorIcon),
        walkOnly and "w" or "", mode, hubKey or "")
    local cached = edgeCaches[key]
    if cached then return cached end

    TravelGraph.materialiseCount = TravelGraph.materialiseCount + 1
    local World = addon.World
    cached = {}
    for from, list in pairs(staticGeometryFor()) do
        local edges = {}
        local speed, icon
        local ground = hubs and hubs[from]
        -- With the ground router's walks, a trainer, bank or vendor is somewhere a walk ends, never one it passes
        -- through: walks through them were priced on the old estimates, node to node, and the run drawn as one
        -- ground search cost far more than it was chosen on (Ironforge to Hyjal, Stage 3 in-game test).
        local through = not (hubs and addon.NavGround.DestinationOnly(from))
        for _, e in ipairs(list) do
            local to, dtf, kind = e[1], e[2], e[3]
            if kind == "walk" then dtf = (ground and ground[to]) or entryYards(e, mode) end
            if kind == "walk" and not through then
                -- not a way on
            elseif kind == "walk" and not dtf then
                -- no way on foot in this mode
            elseif kind == "fly" then
                if not walkOnly then edges[#edges + 1] = { from = from, to = to, cost = dtf, method = "fly" } end
            elseif kind == "gate" then
                edges[#edges + 1] = { from = from, to = to, cost = 0, method = "walk", yards = 0 }
            else
                if not speed then
                    if World:GetFlag(World:GetNodeContainer(from), "indoor") then
                        speed, icon = indoorSpeed, indoorIcon
                    else
                        speed, icon = outdoorSpeed, outdoorIcon
                    end
                end
                edges[#edges + 1] = { from = from, to = to, cost = dtf / speed, method = "walk", iconSource = icon,
                    yards = dtf }
            end
        end
        cached[from] = edges
    end

    edgeCaches[key] = cached
    edgeCacheKeys[#edgeCacheKeys + 1] = key
    -- With the ground router, every new set of hub walks is a new key (~10 MB each): only the last two are kept.
    local keep = hubKey and 2 or MAX_EDGE_CACHES
    while #edgeCacheKeys > keep do edgeCaches[table.remove(edgeCacheKeys, 1)] = nil end
    return cached
end

function TravelGraph:Build(ctx)
    local World = addon.World
    local adjacency = {}
    -- Nodes a trip can come to (AddDestination), and leave from (departure), other than by walking inside their zone.
    local arrive, depart = {}, {}

    local function link(from, to, cost, method, source, overridesPhase, inPhase, iconSource, yards)
        local list = adjacency[from]
        if not list then
            list = {}
            adjacency[from] = list
        end
        arrive[to], depart[from] = true, true
        list[#list + 1] = {
            from = from, to = to, cost = cost, method = method,
            source = source, overridesPhase = overridesPhase, inPhase = inPhase, iconSource = iconSource,
            fare = source and source.fare,           -- copper, for a flight
            yards = yards,                           -- a walk's priced yards (MapRoute.GroundDrawn times its line by them)
        }
    end

    -- You can't fly to a flight point you haven't found: ctx.flightUsable says which ones they can (see
    -- FlightKnowledge.Usable for the rule, and what "not known either way" counts as).
    -- A flight into or out of a hostile faction's flight master can't be taken, whatever else the edge says
    -- (placeholders and hand-written edges may have no faction of their own).
    local function hostile(edge)
        if edge.method ~= "taxi" or not ctx.faction then return false end
        local a, b = addon:GetFlightOwner(edge.from), addon:GetFlightOwner(edge.to)
        return (a ~= nil and a ~= ctx.faction) or (b ~= nil and b ~= ctx.faction)
    end

    local function unfound(edge, toID)
        return edge.method == "taxi" and not ctx.flightUsable(toID)
    end

    -- Authored edges. The reverse direction is generated here, carrying the same requirements
    -- and phase override, unless the reverse is authored itself: flight times differ by
    -- direction (Lakeshire -> Ironforge is 357 s, Ironforge -> Lakeshire 201 s), and generating
    -- a reverse next to an authored one would let the search take the cheaper of the two.
    local facts = factsForWorld()
    local authored = facts.authored
    local hubs, hubKey
    if addon.NavGround then hubs, hubKey = addon.NavGround:HubWalks(ctx) end
    -- A ghost walks: no flights, ships, portals, teleports or hearthstone, and no mount (GetGroundSpeed).
    local ghost = ctx.ghost
    for _, edge in ipairs(addon.Edges or {}) do
        if (not ghost or edge.method == "walk") and not (ctx.avoidTram and edge.method == "tram")
                and addon:MeetsRequirements(edge.requirements, ctx) and not hostile(edge) then
            local a, b = World:GetNode(edge.from), World:GetNode(edge.to)
            local cost, icon, yards = edge.cost, nil, nil
            if cost == 0 and edge.method == "walk" then yards = 0 end   -- a border's crossing: no ground of its own
            if cost == nil and a and b then
                local dist = TravelGraph.DistanceProvider(a, b)
                local speed
                speed, icon = addon:GetGroundSpeed(World:GetNodeContainer(a.id), ctx)
                -- A tunnel walked in game carries its own factor (Borders.lua's pathFactor); others average the two maps'.
                yards = dist and dist * (edge.pathFactor or pathFactor(a, b))
                -- a border crossing between two of the ground router's hubs: its price (the reverse is priced alike)
                local g = edge.method == "walk" and hubs and hubs[edge.from] and hubs[edge.from][edge.to]
                if g then yards = g end
                cost = yards and (yards / speed) or (edge.method == "walk" and addon.UNMEASURED_WALK_SECONDS or nil)
            elseif cost and edge.method == "taxi" then
                cost = cost / addon:GetFlightSpeedMultiplier(ctx)
            end
            if cost then
                cost = cost + loadingCost(edge, ctx)
                if not unfound(edge, edge.to) then
                    link(edge.from, edge.to, cost, edge.method, edge, edge.overridesPhase, edge.inPhase, icon, yards)
                end
                local reverseAuthored = authored[edge.to .. "|" .. edge.from .. "|" .. edge.method]
                if not edge.oneway and not reverseAuthored and not unfound(edge, edge.from) then
                    link(edge.to, edge.from, cost, edge.method, edge, edge.overridesPhase, edge.inPhase, icon, yards)
                end
            end
        end
    end

    -- Walking, city gates and flying: the cached geometry, as edge tables already finished for this context's
    -- ground speeds (the outdoor one and, if any container is indoors, the indoor one) and shared between
    -- graphs: appended by reference, never copied or changed.
    local outdoorSpeed, outdoorIcon = addon:GetGroundSpeed(facts.outdoor, ctx)
    local indoorSpeed, indoorIcon
    if facts.indoor then indoorSpeed, indoorIcon = addon:GetGroundSpeed(facts.indoor, ctx) end
    for from, edges in pairs(edgesFor(outdoorSpeed, outdoorIcon, indoorSpeed, indoorIcon, ghost, hubs, hubKey)) do
        local list = adjacency[from]
        if not list then
            list = {}
            adjacency[from] = list
        end
        for i = 1, #edges do list[#list + 1] = edges[i] end
    end

    -- Teleports and the like: available from wherever the player stands.
    local anywhere = {}
    if ghost then return { adjacency = adjacency, anywhere = anywhere, arrive = arrive, depart = depart } end
    -- Places of the player's own an ability lands at (the spot they bound at when no inn of ours is there, their camp).
    local landings, own = addon:OwnPlaces(ctx), {}
    for _, place in ipairs(landings) do own[place.id] = true end
    for _, entry in ipairs(addon:GetKnownTeleports(ctx)) do
        if World:GetNode(entry.to) or own[entry.to] then
            arrive[entry.to] = true
            local screens = entry.loadingScreens or addon:Method(entry.method).screens
            anywhere[#anywhere + 1] = {
                to = entry.to,
                cost = entry.cost + screens * ctx.loadingScreenTax,
                method = entry.method,
                source = entry.ability,
                bias = entry.bias,             -- the tie-break between abilities (addon:AbilityBias)
            }
        end
    end

    -- Where the hearthstone lands is where the trip carries on from: the bound inn (which the geometry only leads
    -- into) or the bound spot; the camp likewise. Each is given every way out the player's own spot has.
    local inn = not ctx.hearthPlace and ctx.hearthNode and World:GetNode(ctx.hearthNode)
    if inn and isLeaf(inn) then landings[#landings + 1] = inn end
    for _, landing in ipairs(landings) do
        local container = landing == inn and World:GetNodeContainer(inn.id) or World:GetContainerForMap(landing.mapID, nil, landing.x, landing.y)
        if container then departure(adjacency, ctx, landing, container) end
    end

    return { adjacency = adjacency, anywhere = anywhere, arrive = arrive, depart = depart }
end

-- Adds the player's own position to a graph as a node that can only be left: it walks to
-- every node in its container, the way any two nodes there are joined. `start` is
-- { id, mapID, x, y }; its id must be unique to that spot (distances are cached by id).
-- Returns false if we have no nodes on the start's map to walk to.
-- A place that isn't one of our nodes but somewhere to go (the player's map waypoint): { id, mapID, x, y }.
-- Walking edges lead to it from every node in its container, and from the start if that is in the same one.
-- `others` (optional): more places that aren't nodes (a tour's other stops), joined to it the same way as the start,
-- and, as for the start, by flying straight there where both are in the open and flying is allowed.
-- A place marked `past` (a holiday stop: every one in a Zidormi zone is only there in the past) is on its map's past
-- side, whatever the player's phase: every way in needs that side, and a leg from it starts there (graph.pinned,
-- which Pathfinder reads). So is any place on a map only the past has (`pastOnly`: Undercity).
function TravelGraph:AddDestination(graph, ctx, dest, start, others)
    local World = addon.World
    local container = World:GetContainerForMap(dest.mapID, graph.phase, dest.x, dest.y)
    local inPhase
    if dest.past or (container and World:GetFlag(container, "pastOnly")) then
        local past, group, side = World:PastContainerForMap(dest.mapID)
        if past then
            container, inPhase = past, { group, side }
            graph.pinned = graph.pinned or {}
            graph.pinned[dest.id] = { group, side, container = past }
        end
    end
    local function add(from, cost, method, iconSource, yards)
        local list = graph.adjacency[from.id]
        if not list then list = {}; graph.adjacency[from.id] = list end
        list[#list + 1] = { from = from.id, to = dest.id, method = method, cost = cost, iconSource = iconSource, inPhase = inPhase,
                            yards = yards }
    end

    -- Flying to it: from any flyable, outdoor node within range, the same rule the fly mesh between
    -- nodes uses -- so "portal to Nordrassil, fly to the waypoint" is a route, and so is a waypoint on
    -- a map none of our nodes are on (walking has no node to start from there).
    local flyable = not ctx.ghost and (not container or (World:GetFlag(container, "fly") and not World:GetFlag(container, "indoor")))
    local flew = false
    if flyable then
        World:ForEachNode(function(node)
            if isFlyable(node) and insideCity(node) == insideCity(dest) then
                local dist = TravelGraph.DistanceProvider(node, dest)
                if dist and dist <= addon.MAX_AUTO_EDGE_DISTANCE then
                    add(node, dist / (addon.FLY_SPEED), "fly")
                    flew = true
                end
            end
        end)
    end

    -- Straight there from one of the other places (the start, a tour's stops), mounting first, as from the start.
    local function openAir(c)
        return c and World:GetFlag(c, "fly") and not World:GetFlag(c, "indoor")
    end
    if flyable and others then
        for _, from in ipairs(others) do
            if from.id ~= dest.id and openAir(World:GetContainerForMap(from.mapID, graph.phase, from.x, from.y)) and insideCity(from) == insideCity(dest) then
                local dist = TravelGraph.DistanceProvider(from, dest)
                if dist and dist <= addon.MAX_AUTO_EDGE_DISTANCE and dist / addon.FLY_SPEED >= addon.MIN_FLY_SECONDS then
                    add(from, addon.MOUNT_SECONDS + dist / addon.FLY_SPEED, "fly")
                    flew = true
                end
            end
        end
    end

    if not container then return flew end
    local speed, icon = addon:GetGroundSpeed(container, ctx)
    -- Inside one zone it is asked however far it is (places.far): beyond its reach the straight line's estimate, down to
    -- a quarter of the way's real length over mountains, beat every flight. Over a border too (NavGround.FAR): added up
    -- from place to place, a long walk came out up to twice its length and lost to slower flights (2026-12-31).
    local function walk(from, groundOnly)
        local ground = addon.NavGround and addon.NavGround:WalkPrices(ctx, from,
            { dest, far = groundOnly and "border" or true }, from ~= start)
        if ground and ground[1] then
            add(from, ground[1] / speed, "walk", icon, ground[1])
            return
        end
        if groundOnly then return end
        local dist = TravelGraph.DistanceProvider(from, dest)
        local yards = dist and spotWalkYards(from, dest, dist)
        if yards then add(from, yards / speed, "walk", icon, yards) end
    end
    local nodes = {}
    for _, node in ipairs(container.nodes) do
        if insideCity(node) == insideCity(dest) and node.id ~= dest.id then nodes[#nodes + 1] = node end
    end
    local across = acrossBorders(dest, ctx)
    -- Each walk to the destination is a search of its own, so only the places a trip comes to by something other than
    -- a walk inside this zone (a flight, a ship, a border, a gate) are asked for: a walk through a town or a dungeon's
    -- door is never shorter than the walk past it. A tour and a round trip's way back can set out from anywhere.
    if across and not others and not dest.id:find("^RETURN_") then
        local through = {}
        for _, node in ipairs(nodes) do
            if graph.arrive[node.id] or addon.NavGround.Gate(node.id) then through[#through + 1] = node end
        end
        if #through > 0 then nodes = through end
    end
    for _, w in ipairs(spotWalks(dest, nodes, false, ctx)) do add(w[1], w[2] / speed, "walk", icon, w[2]) end
    -- true: in the destination's container; "ground": over a zone border, priced only by the ground router (WalkPrices
    -- answers nil past its FAR)
    local function nearby(place)
        if place.id == dest.id or insideCity(place) ~= insideCity(dest) then return false end
        if World:GetContainerForMap(place.mapID, graph.phase, place.x, place.y) == container then return true end
        return across and "ground"
    end
    -- from the start over a border: priced in the start's own search (departure) within its reach; a tour's other stops keep to their
    -- own zone (each would be a search of its own)
    local near = start and nearby(start)
    if near then walk(start, near == "ground") end
    for _, place in ipairs(others or {}) do
        if place ~= start and nearby(place) == true then walk(place) end
    end
    return true
end

-- On a map split between phases the player walks among the nodes of the side they are on (graph.phase, the
-- live phases Journey:Build set), or for a place pinned to a side (AddDestination) among that side's.
function TravelGraph:AddStart(graph, ctx, start)
    local pin = graph.pinned and graph.pinned[start.id]
    local container = pin and pin.container or start.floorContainer      -- the level the player is on (Floor.lua)
        or addon.World:GetContainerForMap(start.mapID, graph.phase, start.x, start.y)
    if not container then return false end
    return departure(graph.adjacency, ctx, start, container, graph.phase, graph.walkAlso, graph.tripOnly and graph.depart)
end

-- Every way out of a place a trip leaves from (the player's spot, or the inn the hearthstone lands at): a walk
-- to each node of its container, and in the open where flying is allowed a flight to any outdoor node in range.
-- also: places (a trip's destinations, Journey:Build) the ground router's search from here prices along, for
-- AddDestination's walk straight there; no edge to them is made here.
-- leaving (a trip to its extras alone): the nodes something other than a walk leaves from. Only those and the gates to
-- other zones are asked for, and none further off than a lone destination in this zone (NavGround places.enough).
departure = function(adjacency, ctx, start, container, phases, also, leaving)
    local speed, icon = addon:GetGroundSpeed(container, ctx)
    local list = adjacency[start.id]
    if not list then list = {}; adjacency[start.id] = list end
    local nodes = {}
    for _, node in ipairs(container.nodes) do
        if node.id ~= start.id and insideCity(node) == insideCity(start) then nodes[#nodes + 1] = node end
    end
    local only = {}
    if acrossBorders(start, ctx) then
        if leaving then
            local out = {}
            for _, node in ipairs(nodes) do
                if leaving[node.id] or addon.NavGround.Gate(node.id) then out[#out + 1] = node end
            end
            nodes = out
        end
        -- the destinations in this container are priced in full, as their nodes are (one search for both, where
        -- AddDestination's walk from the start was a search of its own); the rest, over a zone border, only up to a
        -- detour (NavGround:WalkPrices capFrom)
        local World, beyond = addon.World, {}
        for _, place in ipairs(also or {}) do
            if place.id ~= start.id then
                only[place] = true
                if World:GetContainerForMap(place.mapID, phases, place.x, place.y) == container then
                    nodes[#nodes + 1] = place
                    if leaving and #also == 1 then nodes.enough = #nodes end
                else
                    beyond[#beyond + 1] = place
                end
            end
        end
        nodes.capFrom = #nodes + 1
        for _, place in ipairs(beyond) do nodes[#nodes + 1] = place end
    end
    for _, w in ipairs(spotWalks(start, nodes, true, ctx)) do
        if not only[w[1]] then list[#list + 1] = {
            from = start.id, to = w[1].id, method = "walk",
            cost = w[2] / speed, iconSource = icon, yards = w[2],
        } end
    end

    -- In the open where flying is allowed the player can also mount up and fly to any outdoor node in range, the
    -- same rule the fly mesh uses; but only for a flight worth the mount (at least MIN_FLY_SECONDS in the air), or
    -- a short walk would read as "fly".
    local World = addon.World
    if not ctx.ghost and World:GetFlag(container, "fly") and not World:GetFlag(container, "indoor") then
        local flySpeed = addon.FLY_SPEED
        World:ForEachNode(function(node)
            if isFlyable(node) and insideCity(node) == insideCity(start) then
                local dist = TravelGraph.DistanceProvider(start, node)
                if dist and dist <= addon.MAX_AUTO_EDGE_DISTANCE and dist / flySpeed >= addon.MIN_FLY_SECONDS then
                    list[#list + 1] = {
                        from = start.id, to = node.id, method = "fly",
                        cost = addon.MOUNT_SECONDS + dist / flySpeed,
                    }
                end
            end
        end)
    end
    return true
end
