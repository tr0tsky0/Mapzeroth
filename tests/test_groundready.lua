-- When the ground router's answers reach the trip being followed, without its data (navdata/ isn't in git): a made-up
-- continent whose searches answer with the straight line. What is checked is the waiting, not the walking:
--   - several answers on their way: the trip is planned again once, with all of them;
--   - a mounted player's prices are still good at the next re-plan, so riding on doesn't ask, search and plan again
--     every few seconds for as long as the ride lasts;
--   - a destination's prices aren't used for another one near it (the foot of its cliff);
--   - a job that fails doesn't leave the others' answers waiting for ever;
--   - a trip that goes on the same way is kept, however far along it is and however its walks were timed again.
local NG, Nav, Navigator, Journey = addon.NavGround, addon.Navigation, addon.Navigator, addon.Journey
useTestDistances()
addon.World:Build()

local real = { Ensure = NG.Ensure, OneToMany = NG.OneToMany, GetTime = GetTime, C_Timer = C_Timer,
               GetUnitSpeed = GetUnitSpeed, onReady = NG.onReady }
local clock, timers, searches, failing = 100, {}, 0, false
GetTime = function() return clock end
C_Timer = { After = function(s, fn) timers[#timers + 1] = { at = clock + s, fn = fn } end }
local function runTimers()
    local due = {}
    for i = #timers, 1, -1 do
        if timers[i].at <= clock then due[#due + 1] = table.remove(timers, i).fn end
    end
    for _, fn in ipairs(due) do fn() end
end

local fake = { instance = 1, fac = { A = {}, H = {} }, hubIndex = {}, zones = {}, rough = {}, N = {}, ncfg = 4 }
NG.Ensure = function() return fake end
NG.OneToMany = function(_, _, from, targets)
    searches = searches + 1
    if failing then error("a search that fails") end
    local out = {}
    for i, t in ipairs(targets) do
        out[i] = { status = "ok", cost = math.sqrt((t[1] - from[1]) ^ 2 + (t[2] - from[2]) ^ 2) }
    end
    return out
end
addon.Options:Set("groundRouter", true)
local roughWas = addon.Options:Get("groundRough")
addon.Options:Set("groundRough", "any")            -- one search an answer: no ground preferred to other
local ctx = { level = 40, faction = "Alliance" }
local function spot(id, x, y) return { id = id, world = { continent = 1, x = x, y = y or 0 } } end
local function fresh()
    NG:ResetJobs()
    NG.manual, searches, timers, failing = true, 0, {}, false
    clock = clock + 100
end
local readies = 0
NG.onReady = function() readies = readies + 1 end

-- Two answers on their way: one re-plan, once both are in.
fresh()
local node, dest = spot("NODE", 500), spot("WAYPOINT_A", 900)
check(NG:WalkPrices(ctx, spot("YOU_1", 0), { node }) == nil, "the start's prices are queued")
check(NG:WalkPrices(ctx, dest, { node }, true) == nil and NG:Pending() == 2, "and the destination's")
NG:Drain()
check(readies == 1 and searches == 2, "planned again once, with both: " .. readies)

-- One of them fails: the other's answer still gets there.
fresh()
readies = 0
NG:WalkPrices(ctx, spot("YOU_1", 0), { node })
NG:Step()                                                  -- the first runs; nothing else is waiting yet
NG:Drain()
check(readies == 1, "one answer, one re-plan")
fresh()
readies = 0
NG:WalkPrices(ctx, spot("YOU_1", 0), { node })
NG:WalkPrices(ctx, dest, { node }, true)
NG:Step()
check(readies == 0, "the first of two is in: it waits for the other")
failing = true
NG:Drain()
check(readies == 1, "which fails: planned again with the first's answer")

-- A destination's answer is its own: one 40 yd off asks for itself. The player's holds 60 yd on.
fresh()
NG:WalkPrices(ctx, dest, { node }, true)
NG:Drain()
check(NG:WalkPrices(ctx, dest, { node }, true), "a destination's prices")
check(NG:WalkPrices(ctx, spot("WAYPOINT_B", 940), { node }, true) == nil, "aren't those of another one 40 yd away")
NG:Drain()
NG:WalkPrices(ctx, spot("YOU_1", 0), { node })
NG:Drain()
check(NG:WalkPrices(ctx, spot("YOU_2", 40), { node }), "the player 40 yd on: the same answer")

-- Walks to a destination are priced from each place to it, not outwards from it: here a yard west to east (x growing) is
-- a drop, 1, and back up is 3. A trainer's (only ever walked to) stay one search outwards.
do
    fresh()
    local straight, lined = NG.OneToMany, NG.LINED
    NG.LINED = 0                                           -- these stand-in answers have no drawn lines
    NG.OneToMany = function(self, c, from, targets, opts)
        local out = straight(self, c, from, targets, opts)
        for i, t in ipairs(targets) do if t[1] < from[1] then out[i].cost = out[i].cost * 3 end end
        return out
    end
    local top, foot, trainer = spot("TOP", 700), spot("FOOT", 1000), spot("TRAINER_X", 1000)
    NG:WalkPrices(ctx, dest, { top, foot, trainer }, true, true)
    NG:Drain()
    local into = NG:WalkPrices(ctx, dest, { top, foot, trainer }, true, true)
    check(into and into[1] == 200 and into[2] == 300 * NG.LINE_SHARE, "down to it from the top, up to it from the foot")
    check(into[3] == 100 and searches == 3, "a trainer by one search outwards: " .. searches)
    check(NG:WalkPrices(ctx, dest, { top, foot }, true) == nil, "the walks away from it are another question")
    NG:Drain()
    check(NG:WalkPrices(ctx, dest, { top, foot }, true)[1] == 600 * NG.LINE_SHARE, "with its own answer")
    NG.OneToMany = straight
    NG.LINED = lined
end

-- A walk is compared with flights and hearths by its real time, not by the price that picks the way: a second search, for
-- the quickest way, says how much of the price is only the preference (NavGround.TIME_SHARE).
do
    fresh()
    addon.Options:Set("groundRough", "little")
    local straight, dear = NG.OneToMany, 2
    NG.OneToMany = function(self, c, from, targets, opts)
        local out = straight(self, c, from, targets, opts)
        if opts.rough > 0 then for _, r in ipairs(out) do r.cost = r.cost * dear end end
        return out
    end
    NG:WalkPrices(ctx, spot("YOU_9", 0), { spot("NODE", 400) })
    NG:Drain()
    local got = NG:WalkPrices(ctx, spot("YOU_9", 0), { spot("NODE", 400) })
    check(searches == 2 and got and got[1] == (400 + 400 * NG.TIME_SHARE) * NG.LINE_SHARE, "priced 800, 400 at the quickest: "
        .. tostring(got and got[1]))
    check(NG.TimeYards(300, 400) == 300 * NG.LINE_SHARE and NG.TimeYards(300, nil) == 300 * NG.LINE_SHARE,
        "never over the price, less what straightening the line saves")
    check(NG.TimeYards(300, nil, 290) == 290 and NG.TimeYards(300, nil, 310) == 300, "but not under the straight line")
    NG.OneToMany = straight
    addon.Options:Set("groundRough", "any")
end

-- Past its reach a walk is only priced when it is the one straight to the trip's own place.
fresh()
check(NG:WalkPrices(ctx, spot("YOU_1", 0), { spot("FAR", 3000) }) == nil and NG:Pending() == 0, "3,000 yd: not asked")
NG:WalkPrices(ctx, spot("YOU_1", 0), { spot("FAR", 3000), far = true })
NG:Drain()
check((NG:WalkPrices(ctx, spot("YOU_1", 0), { spot("FAR", 3000), far = true }) or {})[1] == 3000, "but straight there it is")
-- Over a zone border too, though not past FAR; and a flight master or a dock is asked for past the reach.
local function asked(places)
    fresh()
    NG:WalkPrices(ctx, spot("YOU_1", 0), places)
    NG:Drain()
    return (NG:WalkPrices(ctx, spot("YOU_1", 0), places) or {})[1]
end
check(asked({ spot("FAR", 3000), far = "border" }) == 3000, "over a border, 3,000 yd")
check(asked({ spot("FAR", NG.FAR + 100), far = "border" }) == nil, "not past FAR")
check(asked({ spot("TAXI_9", 3000) }) == 3000, "a flight master 3,000 yd off")

-- A trip to one place: the search stops there (places.enough). What it didn't reach is answered for that trip, and asked
-- for again by any other.
do
    fresh()
    local straight, stopAt = NG.OneToMany, nil
    NG.OneToMany = function(self, c, from, targets, opts)
        local out = straight(self, c, from, targets, opts)
        stopAt = opts.enough
        if stopAt then for i, r in ipairs(out) do if r.cost > out[stopAt].cost then out[i] = { status = "noroute" } end end end
        return out
    end
    local near, far, there = spot("TAXI_1", 200), spot("TAXI_2", 1500), spot("WAYPOINT_A", 900)
    local function ask(enough) return NG:WalkPrices(ctx, spot("YOU_1", 0), { near, far, there, enough = enough }) end
    ask(3)
    NG:Drain()
    local got = ask(3)
    check(stopAt == 3 and got and got[1] == 200 and got[2] == nil and got[3] == 900, "stopped at the place it goes to")
    NG:Drain()
    check(searches == 1, "and not asked again: " .. searches)
    check(NG:WalkPrices(ctx, spot("YOU_1", 0), { near })[1] == 200, "what it did reach answers for others")
    check(NG:WalkPrices(ctx, spot("YOU_1", 0), { near, far }) == nil, "what it didn't is asked for without that place")
    NG:Drain()
    check(NG:WalkPrices(ctx, spot("YOU_1", 0), { near, far })[2] == 1500, "and answered")
    NG.OneToMany = straight
end
check(Journey:TripOnly({ dest = { id = "W" }, nodeID = "W", nodeIDs = { "W" } })
    and not Journey:TripOnly({ dest = { id = "W" }, nodeIDs = { "W", "INN_1" } }) and not Journey:TripOnly({ nodeID = "INN_1" })
    and not Journey:TripOnly({ dest = { id = "W" }, stops = {} }), "a trip to one place that isn't a node")

-- Riding on an epic mount (14 yd a second): each re-plan asks for prices from where the player is. They come in and are
-- used at the next one, so it ends there.
fresh()
GetUnitSpeed = function() return 14, 14 end
local ridden, plans = 0, 0
local function planHere()
    plans = plans + 1
    NG:WalkPrices(ctx, spot("YOU_" .. plans, ridden), { spot("FAR", 1900) })
end
NG.onReady = planHere
NG:WalkPrices(ctx, spot("YOU_0", ridden), { spot("FAR", 1900) })
NG:Drain()                                                 -- planned with the answer at once
planHere()
ridden = 100                                               -- off the line: planned again from there, a new question
planHere()
for _ = 1, 60 do
    clock, ridden = clock + 1, ridden + 14
    NG:Drain()
    runTimers()
end
check(plans <= 6, "a minute's ride: the re-plans end once the answers are used, " .. plans)
GetUnitSpeed, NG.onReady = real.GetUnitSpeed, real.onReady

-- A route planned while a continent's data loads, and planned again meanwhile for another answer: planned again once
-- the data is in, at once for a route the player just asked for, and the panel is told when nothing more is coming.
do
    local realRough, realNav = NG.LoadRough, MapzerothNav
    local realPanelReady, realSettled = addon.Panel.GroundReady, addon.Panel.GroundSettled
    local loaded, told, again = false, 0, {}
    NG.Ensure = function(self, inst, quiet, rough)
        if loaded then return fake end
        return real.Ensure(self, inst, quiet, rough)
    end
    NG.LoadRough = function() loaded = true end
    addon.Panel.GroundSettled = function() told = told + 1 end
    local far = { spot("FAR", 1900) }
    local function plan() again[#again + 1] = NG:WalkPrices(ctx, spot("YOU_0", 0), far) or false end
    addon.Panel.GroundReady = plan
    for _, preloading in ipairs({ false, true }) do
        fresh()
        NG:Reset()
        MapzerothNav = { [1] = { loaded = true, version = 1, scale = 1, zones = {}, hubs = {}, va = "" } }
        loaded, told, again = false, 0, {}
        if preloading then
            NG:Ensure(1, true)
            check(not NG:Settling(), "a preload alone holds no route")
        end
        NG:RouteShown()
        plan()
        check(again[1] == false and NG:Settling(), "the data isn't in: the route may change")
        NG:Ready()                                              -- another answer in first
        check(#again == 1, "waits for the data too, planned again once with both")
        NG:Drain()
        runTimers()
        check(again[#again] and again[#again][1] == 1900, "planned again with the walks, with no wait")
        check(not NG:Settling() and told >= 1, "and the panel told nothing more is coming")
    end
    NG:Reset()
    NG.LoadRough, MapzerothNav = realRough, realNav
    addon.Panel.GroundReady, addon.Panel.GroundSettled = realPanelReady, realSettled
end
NG.manual = nil
NG:ResetJobs()
NG.Ensure, NG.OneToMany = real.Ensure, real.OneToMany
addon.Options:Set("groundRouter", false)
addon.Options:Set("groundRough", roughWas)

-- Planned again on the same way (Navigator:Refine): kept, part way along a walk its line has timed again.
do
    local function walk(seconds)
        return { method = "walk", fromID = "TAXI_6", nodeID = "TAXI_4", seconds = seconds, text = "Walk" }
    end
    local flight = { method = "taxi", fromID = "TAXI_4", nodeID = "TAXI_2", seconds = 200, text = "Fly" }
    local realPlan, realModel, realCurrent = Journey.PlanFromHere, Nav.Model, Nav.CurrentPlan
    local realTarget, realNote, realStart = Nav.ReplanTarget, Nav.NoteReplan, Nav.Start
    local first = walk(120)                                -- priced at 300 s by the planner, 120 s along its line
    first.plannedSeconds = 300
    local current, notes, started = { steps = { first, flight } }, {}, 0
    Nav.ReplanTarget = function() return { name = "Somewhere" } end
    Nav.CurrentPlan = function() return current end
    Nav.Model = function() return { index = 1, kind = "walk", remaining = 60 + 200 } end      -- half way along it
    Nav.NoteReplan = function(_, _, reason) notes[#notes + 1] = reason end
    Nav.Start = function() started = started + 1 end
    Journey.PlanFromHere = function() return { steps = { walk(150), flight } } end
    Navigator:Refine("ground")
    check(started == 0 and notes[1] == "kept: the same way", "half way along, the same way: the trip is kept")
    Nav.ReplanTarget, Nav.CurrentPlan, Nav.Model = realTarget, realCurrent, realModel
    Nav.NoteReplan, Nav.Start, Journey.PlanFromHere = realNote, realStart, realPlan
end
GetTime, C_Timer = real.GetTime, real.C_Timer
