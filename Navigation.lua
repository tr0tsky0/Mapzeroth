local addonName, addon = ...

-- Following a route. Once the player starts a trip, this tracks which step they are on and
-- how far along it is, from samples of where they are:
--   sample = { mapID, x, y, onTaxi, now, facing }   (mapID nil when we can't tell, as in an instance)
-- It knows nothing about frames; the navigator shows what Model() says, and tests feed it
-- samples directly.
--
-- What "progress" means depends on the step:
--   walk       distance left to the step's destination (yards), which way to turn to face it
--              (an arrow), and time left scaled from the distance;
--   flight     waiting until the player is actually on the taxi, then a bar over the flight's
--              planned time, done when they land;
--   transport  (boat, zeppelin, tram) waiting until the player has moved off the boarding
--              point, then a bar from how much of the way to the far dock is covered (or from
--              elapsed time when positions aren't readable at sea), done on arrival;
--   ability    (hearthstone, teleport) a button to use it; done when the player arrives;
--   equip      the step before using an item that has to be worn: a button to put it on; done once
--              it is worn (sample.equipped(itemID));
--   portal     walk into it; done when the player arrives (a jump counts only if it lands near there).
-- A step is done when the player is within a small radius of its destination (a landing or a
-- ship's arrival counts too; a teleport or portal also counts the moment the player is suddenly
-- somewhere else, since a bind point can be well away from the inn node we have for it). If they get to a later step's destination, the steps between are
-- skipped, and finishing the last step ends the trip. A walk, or a ship once it has left, also counts as done when
-- the player is already nearer the next walk's destination than its own destination is: they cut across a field
-- past a checkpoint, or jumped off a boat short of the dock (see `passed`).

local Navigation = {}
addon.Navigation = Navigation

local WALK_RADIUS = 30       -- yards
local INDOOR_RADIUS = 8      -- yards, for a walk into, through or out of an interior: 30 is half a building there
local ARRIVE_RADIUS = 60     -- yards, for everything that isn't walking: a landing spot is looser
local DEPART_RADIUS = 40     -- yards moved from the boarding point before a ship counts as underway
local JUMP = 300             -- yards between two updates that can only be a teleport or a portal
local TICKET_WAIT = 15       -- seconds a chosen flight has to start before we forget it was chosen
local NOTICE_TIME = 8        -- seconds a note ("Route updated") stays up
local PASS_MARGIN = 20       -- yards nearer the next destination than a step's own end must be before it counts as passed

local function kindOf(method)
    return addon:Method(method).kind
end

local active       -- the trip: { entry, plan, steps, index, state, finished, model }
local destinationName   -- (below, with Start) what the navigator's title says

-- A flight is timed from take-off to landing, a boat from leaving the dock to arriving (compared with its
-- ride, where the edge has one, not the plan's number, which includes the wait). Each measurement, { kind, from, to,
-- planned, actual } in seconds, goes to Navigation.onTiming if a tool has set one (MapzerothDataTools
-- does); nothing is kept or shown here.
local function report(record)
    if Navigation.onTiming then Navigation.onTiming(record) end
end

-- A node of ours, or the trip's own destination when it isn't one (the waypoint).
local function nodeOf(id)
    return id and (addon.World:GetNode(id) or (active and active.extra and active.extra[id]))
end

-- The player's spot as a node, reused for every distance (a tick would otherwise allocate one per call); `jumpTo`
-- is a second one, because the jump check compares two samples (the last against the current one). While an
-- Update runs, the current sample is projected to world coordinates once and carried on `world` of whichever
-- scratch node stands for it (TravelGraph's DistanceProvider reads it instead of projecting again); the last
-- known spot keeps its own, so the jump check doesn't project it a second time.
local you = { id = "YOU_NOW", nocache = true }
local jumpTo = { id = "JUMP", nocache = true }
local nowSample, nowWorld           -- the sample being updated, and its { x, y, continent } (nil: not projected)
local worldOfNow, worldOfLast = {}, {}

local function place(node, sample)
    node.mapID, node.x, node.y = sample.mapID, sample.x, sample.y
    if sample == nowSample then node.world = nowWorld else node.world = sample.world end
    return node
end

-- Yards from the sample to a node, or nil if we can't say.
local function distance(sample, node)
    if not (sample and sample.mapID and node and node.mapID) then return nil end
    return addon.TravelGraph.DistanceProvider(place(you, sample), node)
end

-- Where a node is on the map the player is on, as x, y (0 to 1), or nil. Same map: as it is;
-- another (a city and its zone): carried across through world coordinates. A point known only in the world
-- ({ world = { x, y, continent } }, a road's way: RoadNet) is placed from there. Replaceable for tests.
function Navigation.MapPoint(node, mapID)
    if node.mapID == mapID then return node.x, node.y end
    local ok, continent, world
    if node.mapID then
        ok, continent, world = pcall(C_Map.GetWorldPosFromMapPos, node.mapID, CreateVector2D(node.x, node.y))
    elseif node.world then
        ok, continent, world = true, node.world.continent, CreateVector2D(node.world.x, node.world.y)
    end
    if not (ok and world) then return nil end
    local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, world, mapID)
    if not (ok2 and pos) then return nil end
    return pos:GetXY()
end

-- Yards for a step of 1 in x and in y on a map, measured with the same distance the rest of the
-- addon uses (a map isn't square, so a unit in x and a unit in y differ).
-- A map's scale never changes, so it is measured once per map (per provider: tests swap it). A map that
-- can't be measured yet is asked again next time.
local scales, scalesProvider = {}, nil
local function yardsPerUnit(mapID)
    local provider = addon.TravelGraph.DistanceProvider
    if scalesProvider ~= provider then scales, scalesProvider = {}, provider end
    local known = scales[mapID]
    if known then return known[1], known[2] end
    local here = { id = "SCALE_A", nocache = true, mapID = mapID, x = 0.5, y = 0.5 }
    local east = { id = "SCALE_B", nocache = true, mapID = mapID, x = 0.51, y = 0.5 }
    local south = { id = "SCALE_C", nocache = true, mapID = mapID, x = 0.5, y = 0.51 }
    local dx = provider(here, east)
    local dy = provider(here, south)
    if not (dx and dy) then return nil end
    known = { dx / 0.01, dy / 0.01 }
    scales[mapID] = known
    return known[1], known[2]
end

-- Yards for a step of 1 in x and in y on a map (the minimap route needs it too).
Navigation.YardsPerUnit = yardsPerUnit

-- The plan of the trip being followed, or nil.
function Navigation:CurrentPlan()
    return active and active.plan or nil
end

-- The turn needed to face a node, in radians: 0 is straight ahead, positive is to the left
-- (counter-clockwise, as the game measures facing), negative to the right. Needs sample.facing.
-- North is up the map, so a target's north-ness is minus its y difference.
-- The turn to face a spot `east` and `north` yards from the player, who faces `facing`.
local function turnToward(east, north, facing)
    local bearing = math.atan2(-east, north)           -- counter-clockwise from north
    local turn = bearing - facing
    while turn > math.pi do turn = turn - 2 * math.pi end
    while turn <= -math.pi do turn = turn + 2 * math.pi end
    return turn
end

function Navigation:Heading(sample, node)
    if not (sample and sample.facing and sample.mapID and node) then return nil end
    local tx, ty = Navigation.MapPoint(node, sample.mapID)
    local xScale, yScale = yardsPerUnit(sample.mapID)
    if not (tx and xScale) then return nil end
    return turnToward((tx - sample.x) * xScale, -(ty - sample.y) * yScale, sample.facing)
end

-- ---------------------------------------------------------------------------------------
-- A walk along the road: where it is drawn (RoadNet, on a dataset with roads), the arrow points a little way ahead
-- along that line instead of straight at the step's end, and the yards are those left along it. The line is put on the
-- player's map once per step (and again if they cross onto another map), in yards; each reading looks for the player
-- on it near where they were last time, so a road that doubles back doesn't pull them ahead (placeOn). Well off the
-- line (cutting across), it's the straight way, as on a dataset without roads.

local LOOK_AHEAD = 35        -- yards along the road the arrow points to
local OFF_ROAD = 60          -- yards from the road beyond which the arrow points straight at the step's end
local PLACE_NEAR = 40        -- yards along the line, either way from the last spot, looked at first
local PLACE_ON = 8           -- yards from the line within which the player is on it, whatever else is near
local PLACE_CLOSER = 2       -- times nearer another part of the line must be for the spot to move there

local function clampUnit(t)
    if t < 0 then return 0 elseif t > 1 then return 1 end
    return t
end

-- The step's road line on map `mapID`, in yards: { x = {}, y = {}, along = {} (yards from its start), n,
-- s (the player's last spot, yards along) }, or false
-- when it can't be placed (or there is no road line).
local function roadLine(step, mapID)
    -- The ground router's line (development option groundRouter), once drawn: followed as a road's is.
    local NG = addon.NavGround
    if NG and not step.ground and NG:Active() then NG:StepLine(step, nil, addon.MapRoute and addon.MapRoute.GroundDrawn) end
    local ground = NG and NG.LinePoints and NG:LinePoints(step) or nil
    local cache = step.mzRoad
    if cache and cache.mapID == mapID and cache.ground == ground then return cache.line end
    local line = false
    local RoadNet = addon.RoadNet
    if not ground and NG and step.path and NG:Covers(step.path[1]) then RoadNet = nil end   -- the ground line is coming
    local xScale, yScale = yardsPerUnit(mapID)
    if (ground or (RoadNet and addon.RoadData)) and step.path and #step.path >= 2 and xScale then
        local points = ground or RoadNet:Expand(step.path)
        if ground or #points > #step.path then          -- a road went in somewhere: there is a line to follow
            line = { x = {}, y = {}, along = {}, drop = {}, swim = {}, climb = {}, n = 0, s = 0 }
            for _, point in ipairs(points) do
                local px, py = Navigation.MapPoint(point, mapID)
                if not px then
                    line = false
                    break
                end
                local n = line.n + 1
                line.x[n], line.y[n] = px * xScale, py * yScale
                line.drop[n] = point.drop and true or nil
                line.swim[n], line.climb[n] = point.swim, point.climb      -- the ground router's (travel colours)
                line.along[n] = n == 1 and 0
                    or line.along[n - 1] + math.sqrt((line.x[n] - line.x[n - 1]) ^ 2 + (line.y[n] - line.y[n - 1]) ^ 2)
                line.n = n
            end
            if line and line.n < 2 then line = false end
        end
    end
    step.mzRoad = { mapID = mapID, line = line, ground = ground }
    return line
end

-- The nearest spot on the line to (px, py), between `from` and `to` yards along it if given: segment, fraction along
-- it, squared yards off.
local function nearestOn(line, px, py, from, to)
    local bestI, bestT, bestD
    for i = 1, line.n - 1 do
        local a, b = line.along[i], line.along[i + 1]
        if to and a > to then break end
        if not from or b >= from then
            local ax, ay = line.x[i], line.y[i]
            local dx, dy = line.x[i + 1] - ax, line.y[i + 1] - ay
            local len2 = dx * dx + dy * dy
            local t = len2 > 0 and clampUnit(((px - ax) * dx + (py - ay) * dy) / len2) or 0
            if from and b > a then t = math.max((from - a) / (b - a), math.min((to - a) / (b - a), t)) end
            t = clampUnit(t)
            local ox, oy = ax + t * dx - px, ay + t * dy - py
            local d = ox * ox + oy * oy
            if not bestD or d < bestD then bestI, bestT, bestD = i, t, d end
        end
    end
    return bestI, bestT, bestD
end

-- Where the player at (px, py), yards, is on the line, kept on it for the next reading: segment, fraction along it,
-- squared yards off; nil when more than OFF_ROAD from all of it. It stays near the last spot while they are on the
-- line there, or no other part is much nearer: a leg on the far side of a cave wall isn't where they are. A shortcut
-- onto another part, ahead or behind, is, and so is the way back from a wrong one: the spot used to stay on any leg
-- within OFF_ROAD, so in Maraudon's caves the arrow followed one 50 yd off while the player stood on another (Shaun,
-- 2026-12-22).
local function placeOn(line, px, py)
    local i, t, d = nearestOn(line, px, py, line.s - PLACE_NEAR, line.s + PLACE_NEAR)
    if not d or d > PLACE_ON * PLACE_ON then
        local i2, t2, d2 = nearestOn(line, px, py)
        if not d or d > OFF_ROAD * OFF_ROAD or d2 * PLACE_CLOSER * PLACE_CLOSER < d then i, t, d = i2, t2, d2 end
    end
    if d > OFF_ROAD * OFF_ROAD then return nil end
    line.s = line.along[i] + t * (line.along[i + 1] - line.along[i])
    return i, t, d
end

-- Where the player at (px, py), yards on map `mapID`, is on a walk step's line, for the minimap's line to start where
-- the arrow points from: segment, fraction along it, and the line's number of points; nil off it or with no line.
function Navigation.OnLine(step, mapID, px, py)
    if not (step and kindOf(step.method) == "walk") then return nil end
    local line = roadLine(step, mapID)
    if not line then return nil end
    local i, t = placeOn(line, px, py)
    if not i then return nil end
    return i, t, line.n
end

-- The spot `s` yards along the line.
local function pointAlong(line, s, from)
    for i = from, line.n - 1 do
        if line.along[i + 1] >= s then
            local len = line.along[i + 1] - line.along[i]
            local t = len > 0 and (s - line.along[i]) / len or 0
            return line.x[i] + t * (line.x[i + 1] - line.x[i]), line.y[i] + t * (line.y[i + 1] - line.y[i])
        end
    end
    return line.x[line.n], line.y[line.n]
end

-- A drop (RoadNet's: a short fall off a ledge, one way) this many yards ahead along the line, or just passed: the arrow
-- points at its edge, not past it, and the window says to drop down there.
local DROP_NEAR, DROP_PAST = 30, 4
-- The travel colours (setting travelColors) are those of the ground this many yards on: what's just coming.
local TINT_AHEAD = 6

-- For a walk step: the yards left along its road, the turn toward a spot LOOK_AHEAD yards on, and whether that spot
-- is a drop's edge close ahead (nil when it has no road line here, or the player is off it).
local function roadPointer(step, sample)
    if not (sample and sample.mapID and sample.x) then return nil end
    local line = roadLine(step, sample.mapID)
    if not line then return nil end
    local xScale, yScale = yardsPerUnit(sample.mapID)
    local px, py = sample.x * xScale, sample.y * yScale
    local i, _, d = placeOn(line, px, py)
    if not i then return nil end
    local s = line.s
    local left = line.along[line.n] - s + math.sqrt(d)
    local dropAt
    for j = i, line.n do
        if line.along[j] > s + DROP_NEAR then break end
        if line.drop[j] and line.along[j] >= s - DROP_PAST then dropAt = j; break end
    end
    local heading
    if sample.facing then
        local tx, ty
        if dropAt then tx, ty = line.x[dropAt], line.y[dropAt] else tx, ty = pointAlong(line, s + LOOK_AHEAD, i) end
        heading = turnToward(tx - px, -(ty - py), sample.facing)
    end
    -- The ground a little way on (travel colours): whether its leg is swum, and its climb.
    local k = i
    while k < line.n - 1 and line.along[k + 1] < s + TINT_AHEAD do k = k + 1 end
    return left, heading, dropAt ~= nil, line.swim[k], line.climb[k] or (line.drop[k] and 0 or nil)    -- a fall goes down
end

-- Re-plans nobody asked for (the ground router's answers coming in, the player off a walk's line): at most one every
-- REPLAN_GAP_ANY seconds from any source, and none while the player is on a taxi, aboard a boat, zeppelin or tram
-- (a transport step underway), in a vehicle, on a step that isn't a walk, or within LOAD_GRACE seconds of a loading
-- screen. The Stage 3 in-game test re-planned "Ride to Refuge Pointe" again and again from mid-air on a flight.
-- Landing simply goes on with the next step. The player's own asking (the recalculate button) isn't held back.
Navigation.REPLAN_GAP_ANY = 5
Navigation.LOAD_GRACE = 5
local lastReplanAt, loadingSince, loadedAt = nil, nil, nil

function Navigation:LoadingScreen(on, now)
    if on then loadingSince = now else loadingSince, loadedAt = nil, now end
end

-- Whether a re-plan nobody asked for may run now: true, or false and why ("taxi", "transport", "vehicle", "step",
-- "loading", "gap", "trip").
function Navigation:MayReplan(sample)
    if not active or active.finished then return false, "trip" end
    local now = sample and sample.now or (GetTime and GetTime()) or 0
    if sample and sample.onTaxi then return false, "taxi" end
    if sample and sample.inVehicle then return false, "vehicle" end
    if active.offRoute then return false, "taxi" end
    local step = active.steps[active.index]
    if not step or kindOf(step.method) ~= "walk" then return false, "step" end
    if active.state and active.state.underway then return false, "transport" end
    if loadingSince or (loadedAt and now - loadedAt < self.LOAD_GRACE) then return false, "loading" end
    if lastReplanAt and now - lastReplanAt < self.REPLAN_GAP_ANY then return false, "gap" end
    return true
end

-- The re-plan trace (/mzr ground trace): { now, source, reason, first step's text }, newest last, the last 40.
local trace = {}
Navigation.replanTrace = trace
function Navigation:NoteReplan(source, reason, plan, now)
    now = now or (GetTime and GetTime()) or 0
    if source ~= "user" then lastReplanAt = now end
    local first = plan and plan.steps and plan.steps[1]
    trace[#trace + 1] = { now = now, source = source, reason = reason, step = first and first.text or "-" }
    if #trace > 40 then table.remove(trace, 1) end
    if self.onReplan then self.onReplan(source, reason) end
end

-- For tests: forget the last re-plan and loading screen.
function Navigation:ResetReplans()
    lastReplanAt, loadingSince, loadedAt = nil, nil, nil
    for k in pairs(trace) do trace[k] = nil end
end

-- The ground router's walks (development option groundRouter): the player more than NavGround.OFF_LINE yards off the
-- step's drawn line for OFF_LINE_SECONDS, and no re-plan for that in the last REPLAN_GAP seconds.
local OFF_LINE_SECONDS, REPLAN_GAP = 1.5, 8      -- were 3 and 15: a reroute felt unresponsive (Shaun, 2026-12-19)
local lastGroundReplan
local function offGroundLine(step, sample)
    local NG = addon.NavGround
    if not (NG and step and step.ground and step.ground.done and kindOf(step.method) == "walk") then return false end
    if not (sample.mapID and sample.x and sample.now) or sample.onTaxi then return false end
    if not Navigation:MayReplan(sample) then return false end
    if lastGroundReplan and sample.now - lastGroundReplan < REPLAN_GAP then return false end
    local line = roadLine(step, sample.mapID)
    if not line then return false end
    local xScale, yScale = yardsPerUnit(sample.mapID)
    local _, _, d = nearestOn(line, sample.x * xScale, sample.y * yScale)
    if d <= NG.OFF_LINE * NG.OFF_LINE then
        step.groundOffSince = nil
        return false
    end
    step.groundOffSince = step.groundOffSince or sample.now
    if sample.now - step.groundOffSince < OFF_LINE_SECONDS then return false end
    lastGroundReplan = sample.now
    return true
end

-- A walk step's yards left and turn: along its road where there is one, else straight to its end.
local function walkPointer(step, sample)
    local left, heading, drop, swim, climb = roadPointer(step, sample)
    if left then return left, heading, drop, swim, climb end
    local node = nodeOf(step.nodeID)
    return distance(sample, node), Navigation:Heading(sample, node)
end

-- Between updates, for the arrow: the yards to the current step's destination and which way to turn, read from
-- where the player is now, on a step on foot (or flying yourself); nil otherwise. A third answer, true, when the
-- way drops off a ledge close ahead (the arrow then points at its edge). Then, from the ground router's line, whether the
-- ground just ahead is swum and its climb (NavGround.Climbs), for the travel colours. Moves nothing on.
function Navigation:Pointer()
    if not active or active.finished or active.offRoute then return nil end
    local step = active.steps[active.index]
    if not step or kindOf(step.method) ~= "walk" then return nil end
    return walkPointer(step, self:Sample())
end

-- Where the game's waypoint goes for the step being followed (UI/RoutePin.lua): mapID, x, y, and the step's number (a
-- new number is a new step). A walk with a line to follow (road or ground router): the spot `ahead` yards on along it
-- from the player, or a drop's edge if one comes first, never past the line's end; off the line, or with none, the
-- walk's end. A portal, or a boat not yet underway: where it's boarded. Nothing for the rest (a flight, a hearthstone:
-- the player is already where they start). On the player's map where the spot can be placed there, else the node's own.
function Navigation:PinSpot(sample, ahead)
    if not active or active.finished or active.offRoute then return nil end
    local step = active.steps[active.index]
    if not (step and sample and sample.mapID and sample.x) then return nil end
    local kind, node = kindOf(step.method), nil
    if kind == "walk" then
        local line = roadLine(step, sample.mapID)
        if line then
            local xScale, yScale = yardsPerUnit(sample.mapID)
            local px, py = sample.x * xScale, sample.y * yScale
            local i = placeOn(line, px, py)
            if i then
                local s = line.s
                local tx, ty
                for j = i, line.n do
                    if line.along[j] > s + ahead then break end
                    if line.drop[j] and line.along[j] >= s - DROP_PAST then tx, ty = line.x[j], line.y[j]; break end
                end
                if not tx then tx, ty = pointAlong(line, s + ahead, i) end
                return sample.mapID, tx / xScale, ty / yScale, active.index
            end
        end
        node = nodeOf(step.nodeID)
    elseif kind == "portal" or (kind == "transport" and not (active.state and active.state.underway)) then
        node = nodeOf(step.fromID)
    end
    if not node then return nil end
    local x, y = Navigation.MapPoint(node, sample.mapID)
    if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then return sample.mapID, x, y, active.index end
    if node.mapID then return node.mapID, node.x, node.y, active.index end
    return nil
end

-- Time aboard a boat or zeppelin, from leaving the dock: the edge's `ride` where it has one. The step's own time
-- is the plan's, which also counts the average wait for it to come in.
local function rideOf(step)
    return step.source and step.source.ride or step.seconds
end

-- A walk that starts or ends in an interior (the way out of Stormwind's Mage Tower): walls are close, so it is done only
-- at the door, and it can't be passed by cutting across.
local function indoorWalk(step)
    if kindOf(step.method) ~= "walk" then return false end
    local World = addon.World
    local from, to = World:GetNodeContainer(step.fromID), World:GetNodeContainer(step.nodeID)
    return (from ~= nil and World:GetFlag(from, "indoor") == true) or (to ~= nil and World:GetFlag(to, "indoor") == true)
end

local function radiusOf(step)
    if kindOf(step.method) ~= "walk" then return ARRIVE_RADIUS end
    return indoorWalk(step) and INDOOR_RADIUS or WALK_RADIUS
end

-- True when the player is at the step's destination; also the yards to it, when they were measured.
local function arrived(step, sample)
    if step.method == "equip" then return false end       -- putting something on isn't going anywhere
    local d = distance(sample, nodeOf(step.nodeID))
    return d ~= nil and d <= radiusOf(step), d
end

-- The last step that can be looked ahead to from the current one: the end of the leg it is on, else the route's end.
local function lookAheadEnd()
    if active.legOf and active.legOf[active.index] then return active.legEnds[active.legOf[active.index]] end
    return #active.steps
end

local function beginStep(sample)
    local step = active.steps[active.index]
    local node = nodeOf(step.nodeID)
    local kind = kindOf(step.method)
    step.mzRoad = nil                                  -- the road line is found afresh, from its start (roadLine)
    -- A walk's time left is scaled by the yards left, so it starts from the yards it shows (along the road, if any).
    local state = { startedAt = sample.now,
                    startDistance = kind == "walk" and (walkPointer(step, sample)) or distance(sample, node) }
    if kind == "transport" then
        state.origin = nodeOf(step.fromID)
        state.routeLength = state.origin and node and addon.TravelGraph.DistanceProvider(state.origin, node)
    end
    -- A walk or a ship followed by a walk (in the same leg: a tour's stop is never passed) can be passed: `gap` is how
    -- far its end is from the next one's. Not when the player already starts nearer than that, though: the step
    -- may be the way round something (a pass over a ridge), and the next place only looks near in a straight line.
    local nextStep = active.index < lookAheadEnd() and active.steps[active.index + 1]
    if nextStep and kindOf(nextStep.method) == "walk" and (kind == "walk" or kind == "transport") and not indoorWalk(step) then
        local nextNode = nodeOf(nextStep.nodeID)
        local gap = node and nextNode and addon.TravelGraph.DistanceProvider(node, nextNode)
        local fromStart = gap and distance(sample, nextNode)
        if gap and not (fromStart and fromStart < gap - PASS_MARGIN) then state.gap = gap end
    end
    -- A walk to a zone border (BORDER_<A>_TO_<B>, on A's map; its pair BORDER_<B>_TO_<A> is on B's) is passed once the
    -- player is on B's map, however they crossed: over a river or down a slope instead of by the road.
    local a, b
    if type(step.nodeID) == "string" then a, b = step.nodeID:match("^BORDER_(.+)_TO_(.+)$") end
    local pair = a and addon.World:GetNode("BORDER_" .. b .. "_TO_" .. a)
    if kind == "walk" and pair and node and pair.mapID ~= node.mapID then state.farSide = pair.mapID end
    -- A trip started in the air (planned on from a flight the route didn't have): the flight is timed from take-off.
    if kind == "flight" and active.airborneSince then
        state.flying, state.flightStart = true, active.airborneSince
    end
    active.airborneSince = nil
    active.state = state
end

-- True when the current step has been passed without reaching its end (see beginStep): `toNext` is the yards from the
-- player to the next step's destination. A ship has to have been seen leaving first.
local function passed(step, toNext, sample)
    local state = active.state
    if state.farSide and sample.mapID == state.farSide then return true end
    if not (state.gap and toNext) then return false end
    if kindOf(step.method) == "transport" and not state.underway then return false end
    return toNext < state.gap - PASS_MARGIN
end

local function advance(sample)
    active.index = active.index + 1
    if active.index > #active.steps then
        active.finished = true
        active.state = nil
        -- Another addon's trip (MapzerothAPI.RouteTo's onArrive): told once; an error of theirs doesn't stop ours.
        local entry = active.entry
        local onArrive = entry and entry.onArrive
        if onArrive then
            entry.onArrive = nil
            local ok, err = pcall(onArrive)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end
    else
        beginStep(sample)
    end
end

-- True once the current step is done. Also watches for boarding and take-off as it goes.
local function completed(step, sample)
    local kind, state = kindOf(step.method), active.state
    -- A flight or a ship that started far from where it ends and finds the player there is
    -- done, even if we never saw it depart (positions can be unreadable at sea).
    local farStart = state.startDistance == nil or state.startDistance > 2 * ARRIVE_RADIUS

    if kind == "flight" then
        if sample.onTaxi then
            state.flying = true
            state.flightStart = state.flightStart or sample.now
            return false
        end
        if state.flying then
            report({ kind = "flight", from = state.fromID or step.fromID, to = step.nodeID,
                     planned = state.seconds or step.seconds, actual = sample.now - state.flightStart })
            return true
        end
        return farStart and arrived(step, sample)
    elseif kind == "transport" then
        if not state.underway then
            local d = state.origin and distance(sample, state.origin)
            if d and d > DEPART_RADIUS then
                state.underway = true
                state.departedAt = sample.now
            end
        else
            -- Back at the dock: they had only walked about while waiting (to a vendor and back), not left.
            local d = state.origin and distance(sample, state.origin)
            if d and d <= DEPART_RADIUS and not arrived(step, sample) then
                state.underway, state.departedAt = nil, nil
            end
        end
        if (state.underway or farStart) and arrived(step, sample) then
            if state.underway then
                report({ kind = step.method, from = step.fromID, to = step.nodeID,
                         planned = rideOf(step), actual = sample.now - state.departedAt })
            end
            return true
        end
        return false
    end
    if step.method == "equip" then
        -- Done once the item is worn (the sample says: it needs the client).
        return sample.equipped ~= nil and step.source ~= nil and sample.equipped(step.source.itemID) == true
    end
    if kind == "ability" then
        return arrived(step, sample) or active.jumped == true
    end
    if kind == "portal" then
        -- A portal lands where we have it, so a jump ends the step only near there (or onto its map, when the client
        -- can't measure to it): the room's other portal, taken by mistake, isn't this one.
        if arrived(step, sample) then return true end
        if not active.jumped then return false end
        local node = nodeOf(step.nodeID)
        local d = distance(sample, node)
        if d then return d <= JUMP end
        return node ~= nil and sample.mapID == node.mapID
    end
    return arrived(step, sample)
end

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

-- What the navigator shows for the current step.
local function buildModel(sample)
    local steps = active.steps
    if active.finished then
        return { finished = true, total = #steps, destination = active.entry and active.entry.name,
                 dest = Navigation:TripDest() }
    end

    local step, state = steps[active.index], active.state
    local kind = kindOf(step.method)
    local model = {
        finished = false, index = active.index, total = #steps, step = step, kind = kind,
        destination = destinationName(),
    }
    local node = nodeOf(step.nodeID)
    local left = step.seconds
    if state.seconds then left = state.seconds end        -- a flight that covers several steps

    if kind == "walk" then
        model.distance, model.heading = walkPointer(step, sample)
        -- The step began before its ground line was drawn: measured straight then, along the line from now on, and the
        -- time left stood still until less of the line was left than the straight way had been.
        local line = step.mzRoad and step.mzRoad.line
        if line and step.mzRoad.ground and state.measuredOn ~= line then
            state.measuredOn = line
            state.startDistance = math.max(line.along[line.n], model.distance or 0)
        end
        if model.distance and state.startDistance and state.startDistance > 0 then
            left = step.seconds * clamp(model.distance / state.startDistance, 0, 1)
        end
    elseif kind == "flight" then
        if state.flying then
            model.phase = "flying"
            local planned = state.seconds or step.seconds
            model.overrun = (sample.now - state.flightStart) > planned      -- longer than the data says
            model.progress = clamp((sample.now - state.flightStart) / planned, 0, 0.99)
            left = planned * (1 - model.progress)
        else
            model.phase = "waiting"
            model.progress = 0
        end
    elseif kind == "transport" then
        if state.underway then
            model.phase = "underway"
            local ride = rideOf(step)
            local d = distance(sample, node)
            if d and state.routeLength and state.routeLength > 0 then
                model.progress = clamp(1 - d / state.routeLength, 0, 0.99)
            else
                model.progress = clamp((sample.now - state.departedAt) / ride, 0, 0.99)
            end
            model.overrun = (sample.now - state.departedAt) > ride
            left = ride * (1 - model.progress)
        else
            model.phase = "waiting"
            model.progress = 0
        end
    else
        model.phase = "use"
    end

    for i = active.index + 1, #steps do left = left + steps[i].seconds end
    model.remaining = left
    if active.notice then
        active.noticeUntil = active.noticeUntil or (sample.now + NOTICE_TIME)
        if sample.now <= active.noticeUntil then model.notice = active.notice end
    end
    return model
end

-- ---------------------------------------------------------------------------------------

-- Begin following a plan (from Journey:PlanEntry) to a destination entry.
-- `notice` (optional) is a string key shown for a few seconds ("NAV_REROUTED"). `airborneSince` (optional): the
-- plan begins with a flight the player is already on, which took off then (GetTime()).
-- A plan with legs (Journey:Legs: a round trip's way there and back, a tour's stops) is followed as one trip, leg after
-- leg. `legEnds` holds where each leg ends: the later legs' places are not looked for before then (the way back ends
-- where the player is now; a tour can pass a later stop on the way to an earlier one).
function Navigation:Start(entry, plan, notice, airborneSince)
    local steps, legs, legEnds, legOf = plan.steps, addon.Journey:Legs(plan), nil, nil
    if legs then
        steps, legEnds, legOf = {}, {}, {}
        for k, leg in ipairs(legs) do
            for _, step in ipairs(leg.steps) do
                steps[#steps + 1] = step
                legOf[#steps] = k
            end
            legEnds[k] = #steps
        end
        local joined = {}
        for key, v in pairs(plan) do joined[key] = v end
        joined.steps = steps
        plan = joined
    end
    -- Where steps end that are no nodes of ours: the waypoint, a tour's stops, the way back's end (Journey's returnDestination).
    local extra
    for _, place in ipairs(entry and addon.Journey:ExtrasOf(entry) or {}) do
        extra = extra or {}
        extra[place.id] = place
    end
    if plan.returnTo then
        extra = extra or {}
        extra["RETURN_" .. plan.returnTo.id] = plan.returnTo
    end
    active = { entry = entry, plan = plan, steps = steps, legs = legs, legEnds = legEnds, legOf = legOf, returnTo = plan.returnTo,
               index = 1, finished = false, jumped = false, notice = notice, extra = extra, airborneSince = airborneSince }
end

-- What the navigator's title says: where the trip goes, or for a tour the stop this leg goes to (the step count beside
-- it already says how far along the trip is).
destinationName = function()
    local entry = active.entry
    if active.legs and entry and entry.stops then
        local leg = active.legs[active.legOf[active.index] or #active.legs]
        return leg.name
    end
    return entry and entry.name
end

local function legStopID(leg)
    return leg.stop and leg.stop.place and leg.stop.place.id
end

-- The rest of a tour from the leg the trip is on, as an entry to plan again (MultiRoute:Plan with `keep`): its stop
-- first, then the later legs as they were. gone (optional): stop place ids to leave out; with any of them among the
-- stops left, the rest is a tour of its own (no `keep`), its order found afresh.
local function restOfTour(gone)
    local entry = active.entry
    local k = active.legOf[active.index] or #active.legs
    local rest = { name = entry.name, stops = {}, keep = {}, holiday = entry.holiday, tomtom = entry.tomtom,
                   onArrive = entry.onArrive, inOrder = entry.inOrder }
    local dropped = false
    for i = k, #active.legs do
        local leg = active.legs[i]
        if gone and gone[legStopID(leg) or false] then
            dropped = true
        else
            rest.stops[#rest.stops + 1] = leg.stop
            if i > k then rest.keep[#rest.keep + 1] = leg end
        end
    end
    if dropped then rest.keep = nil end
    return rest
end

-- The way back of a round trip as an entry of its own, one way, for planning again part way along it: to where the trip
-- began, without the abilities the way there spent. tripDest: the place the trip was to (its map waypoint goes when the
-- trip ends, as it would have).
local function wayHome()
    local entry, home = active.entry, active.returnTo
    local dest = { id = "RETURN_" .. home.id, mapID = home.mapID, x = home.x, y = home.y, name = addon.L["PLACE_START"] }
    return { name = entry.name, nodeID = dest.id, nodeIDs = { dest.id }, dest = dest, tripDest = entry.dest,
             banned = entry.backBanned, holiday = entry.holiday, onArrive = entry.onArrive }
end

-- What to plan again from where the player is now, to carry on the trip: the destination entry (for a tour, the stops
-- still to come, less any whose place id is in `gone`; for a round trip on its way back, that way alone) and where a
-- round trip goes back to. Nil when no trip is being followed. Leaves the trip as it is.
function Navigation:ReplanTarget(gone)
    if not active or active.finished then return nil end
    local entry = active.entry
    if entry and entry.stops and active.legs then
        entry = restOfTour(gone)
    elseif entry and active.returnTo and active.legs and (active.legOf[active.index] or 1) > 1 then
        return wayHome()
    end
    return entry, active.returnTo
end

-- The place of its own (a map waypoint, a quest's spot) the trip was started to, or nil: on a round trip's way back
-- too, where ReplanTarget's entry goes home.
function Navigation:TripDest()
    local entry = active and active.entry
    return entry and (entry.tripDest or entry.dest)
end

-- For a tour of TomTom's waypoints (entry.tomtom): the place ids of its stops still to come that are not in `present`
-- (a set of place ids, the waypoints TomTom has now), or nil when none are gone or the trip is no such tour.
function Navigation:StopsGone(present)
    if not (active and not active.finished and active.legs and active.entry and active.entry.tomtom) then return nil end
    local gone
    for i = active.legOf[active.index] or #active.legs, #active.legs do
        local id = legStopID(active.legs[i])
        if id and not present[id] then
            gone = gone or {}
            gone[id] = true
        end
    end
    return gone
end

-- A flight was chosen at a flight master: stops = the node ids the ticket lands at, the last being where
-- it ends (FlightKnowledge:StopsForSlot); now = GetTime(); fromID (optional) the flight point it leaves from. It
-- takes effect once the taxi is moving.
function Navigation:OnTakeTaxi(stops, now, fromID)
    if not active or active.finished or not stops or #stops == 0 then return end
    active.ticket = { stops = stops, at = now or 0, from = fromID }
end

-- Where the trip flies to from a flight master (a node id, "TAXI_<id>"), for marking it on the flight map: the last
-- landing of the flights that leave fromID one after another (the game sells those as one ticket). Nil when the trip
-- has no flight from there still to come on this leg.
function Navigation:FlightTarget(fromID)
    if not active or active.finished or active.offRoute or not fromID then return nil end
    local last = lookAheadEnd()
    for i = active.index, last do
        local step = active.steps[i]
        if kindOf(step.method) == "flight" and step.fromID == fromID then
            local target = step.nodeID
            for k = i + 1, last do
                local after = active.steps[k]
                if kindOf(after.method) ~= "flight" or after.fromID ~= target then break end
                target = after.nodeID
            end
            return target
        end
    end
    return nil
end

-- The flight has begun. If it ends where a step of the route ends, that is the step being flown (the
-- ones before it, if any, were flown through, or are skipped); otherwise it is somewhere the route doesn't go, and
-- the route is worked out again at once with this flight as its first step (the update's model asks, `flightReplan`),
-- or, if that can't be done, on landing.
local function applyTicket(sample)
    local destination = active.ticket.stops[#active.ticket.stops]
    local match
    for i = active.index, lookAheadEnd() do
        if kindOf(active.steps[i].method) == "flight" and active.steps[i].nodeID == destination then
            match = i
            break
        end
    end
    if not match then
        active.offRoute = { destination = destination, stops = active.ticket.stops, from = active.ticket.from,
                            takeoff = sample.now }
    elseif match > active.index then
        local seconds = 0
        for i = active.index, match do
            if kindOf(active.steps[i].method) == "flight" then seconds = seconds + active.steps[i].seconds end
        end
        local from = active.steps[active.index].fromID
        active.index = match
        beginStep(sample)
        active.state.seconds = seconds       -- one ticket over what were several steps
        active.state.fromID = from           -- and it began where the first of them did
    end
end

-- The player says the step is done (the navigator's skip button): they only needed the general area, not the exact
-- spot. The next step begins from where they are; skipping the last one ends the trip. Not in the air or at sea, nor
-- while flying somewhere the route doesn't go: those end by themselves. Returns whether it moved on.
function Navigation:Skip(sample)
    if not active or active.finished or active.offRoute or not active.state then return false end
    if sample.onTaxi or active.state.underway then return false end
    active.ticket = nil
    advance(sample)
    active.jumped = false
    return true
end

function Navigation:Stop()
    active = nil
end

function Navigation:IsActive()
    return active ~= nil
end

-- The latest model, or nil when no trip is being followed.
function Navigation:Model()
    return active and active.model
end

-- The player's last known spot, kept in one table for the whole trip.
local function remember(sample)
    if not sample.mapID then return end
    local last = active.last
    if not last then last = {}; active.last = last end
    last.mapID, last.x, last.y = sample.mapID, sample.x, sample.y
    if nowWorld then
        worldOfLast.x, worldOfLast.y, worldOfLast.continent = nowWorld.x, nowWorld.y, nowWorld.continent
        last.world = worldOfLast
    else
        last.world = nil
    end
end

local update

-- Feed a sample of the player. Returns the model (nil when no trip).
function Navigation:Update(sample)
    if not active then return nil end
    -- Project the sample once, for every distance this update measures from it (a client without the
    -- projection, or a sample it can't place, just leaves `world` nil and each distance projects for itself).
    nowSample, nowWorld = sample, nil
    if sample.mapID and C_Map and C_Map.GetWorldPosFromMapPos then
        local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, sample.mapID, CreateVector2D(sample.x, sample.y))
        if ok and pos then
            local x, y = pos:GetXY()
            worldOfNow.x, worldOfNow.y, worldOfNow.continent = x, y, continent
            nowWorld = worldOfNow
        end
    end
    local result = update(sample)
    nowSample, nowWorld = nil, nil          -- the sample may be changed before the next update
    return result
end

update = function(sample)
    if not active.finished then
        if not active.state then beginStep(sample) end

        if active.ticket then
            if sample.onTaxi then
                applyTicket(sample)
                active.ticket = nil
            elseif sample.now - active.ticket.at > TICKET_WAIT then
                active.ticket = nil              -- it never took off (no money, cancelled)
            end
        end

        if active.offRoute then
            if not sample.onTaxi then            -- landed somewhere the route didn't go: plan again from here
                local entry, returnTo = Navigation:ReplanTarget()
                active = nil
                Navigation:NoteReplan("landed", "landed where the route didn't go", nil, sample.now)
                return { replan = true, entry = entry, returnTo = returnTo, source = "landed" }
            end
            remember(sample)
            active.model = buildModel(sample)
            active.model.offRoute, active.model.flyingTo = true, active.offRoute.destination
            -- Asked once, the moment the flight begins: the navigator plans on from this flight's landing, with the
            -- flight as the first step (Journey:PlanFromFlight), and starts that. If it can't, this goes on as is.
            local off = active.offRoute
            if off.from and not off.asked then
                off.asked = true
                local entry, returnTo = Navigation:ReplanTarget()
                active.model.flightReplan = { from = off.from, stops = off.stops, takeoff = off.takeoff,
                                              entry = entry, returnTo = returnTo }
            end
            return active.model
        end

        -- Already at a later step's destination: skip everything before it. (Not in the air: a flight
        -- passing over a later stop hasn't got there.) On the way, the yards to the next step's end, for `passed`.
        local was, toNext = active.index, nil
        if not sample.onTaxi then
            for j = lookAheadEnd(), active.index + 1, -1 do
                local there, d = arrived(active.steps[j], sample)
                if there then
                    active.index = j
                    beginStep(sample)
                    advance(sample)
                    break
                end
                if j == was + 1 then toNext = d end
            end
        end
        -- Did the player just appear somewhere far from where they were a moment ago?
        local jump = active.last and distance(active.last, place(jumpTo, sample))
        active.jumped = jump ~= nil and jump > JUMP
        -- No distance can be read between two maps the client won't put on one plane (a teleport into an interior:
        -- Bizmo's Brawlpub is its own map), but the map itself changing in one update is as good as a jump.
        if jump == nil and active.last and active.last.mapID and sample.mapID and sample.mapID ~= active.last.mapID then
            active.jumped = true
        end
        while not active.finished and completed(active.steps[active.index], sample) do
            advance(sample)
            active.jumped = false           -- one jump ends one step
        end
        -- Not there, but past it: the next step is the one to follow now. (Only for the step the distance was read for.)
        if not active.finished and active.index == was and passed(active.steps[was], toNext, sample) then
            advance(sample)
        end
    end
    -- Well off a walk's ground line for a few seconds: plan again from here (not more than once in REPLAN_GAP).
    if not active.finished and offGroundLine(active.steps[active.index], sample) then
        local entry, returnTo = Navigation:ReplanTarget()
        active = nil
        Navigation:NoteReplan("offline", "off the walk's ground line", nil, sample.now)
        return { replan = true, entry = entry, returnTo = returnTo, source = "offline" }
    end
    remember(sample)
    active.model = buildModel(sample)
    return active.model
end

local function equipped(itemID)
    local f = addon.ItemFn("IsEquippedItem")
    return f ~= nil and f(itemID) and true or false
end

-- Where the player is right now, as a sample (needs the client).
function Navigation:Sample()
    local sample = { now = GetTime(), onTaxi = UnitOnTaxi and UnitOnTaxi("player") or false,
                     inVehicle = UnitInVehicle and UnitInVehicle("player") or false,
                     facing = GetPlayerFacing and GetPlayerFacing() or nil, equipped = equipped }
    local mapID = C_Map.GetBestMapForUnit("player")
    local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
    if pos then
        local x, y = pos:GetXY()
        if x and not (x == 0 and y == 0) then
            sample.mapID, sample.x, sample.y = mapID, x, y
        end
    end
    return sample
end

-- Loading screens, for MayReplan (a re-plan through one, or just after, has the player somewhere it can't read yet).
do
    local f = CreateFrame and CreateFrame("Frame")
    if f and f.RegisterEvent and f.SetScript then
        f:RegisterEvent("LOADING_SCREEN_ENABLED")
        f:RegisterEvent("LOADING_SCREEN_DISABLED")
        f:SetScript("OnEvent", function(_, event)
            Navigation:LoadingScreen(event == "LOADING_SCREEN_ENABLED", GetTime and GetTime() or 0)
        end)
    end
end
