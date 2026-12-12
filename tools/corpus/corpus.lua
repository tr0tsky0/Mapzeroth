-- The route corpus' Lua side (tools/corpus/corpus.py loads it into the headless addon, tests/harness.py).
-- Places maps in the world from MapBounds.lua (the Forever client's UiMapAssignment), then offers:
--   Corpus.Zones()                 the maps that have bounds, with their continent
--   Corpus.Probe(mapID, list)      for map points {x, y, ...}: world x, y, continent and whether the ground is blocked
--   Corpus.Destinations(mapID)     the nodes on a map a player might be routed to (not borders or passes)
--   Corpus.Score(query, mode)      plans one query on the player's own way (walking) and measures the result
--   Corpus.NodeWorld(id)           a node's world x, y, continent
--   Corpus.Measure(w, faction)     the ground measures of a line {{x, y, continent}, ...} from another engine
--   Corpus.BlockedGrid(c, x0, y0, step, nx, ny)   1/0 per cell of a world grid (x falling, then y falling): blocked
--   Corpus.lastLine                the last scored query's drawn line {{x, y, continent, step}, ...}
local boundsFile = ...
local BOUNDS = dofile(boundsFile)

C_Map = C_Map or {}
C_Map.GetWorldPosFromMapPos = function(mapID, v)
    local b = BOUNDS[mapID]
    if not b then return nil end
    return b[5], CreateVector2D(b[3] - v.y * (b[3] - b[1]), b[4] - v.x * (b[4] - b[2]))
end
C_Map.GetMapPosFromWorldPos = function(continent, v, mapID)
    local b = BOUNDS[mapID]
    if not b or b[5] ~= continent then return nil end
    return mapID, CreateVector2D((b[4] - v.y) / (b[4] - b[2]), (b[3] - v.x) / (b[3] - b[1]))
end
C_Map.GetMapInfo = C_Map.GetMapInfo or function() return nil end
C_Spell = C_Spell or { GetSpellInfo = function() return nil end }   -- step text names profession trainers by spell
C_TaxiMap = C_TaxiMap or { GetTaxiNodesForMap = function() return {} end }
addon.GetZoneName = addon.GetZoneName or function(_, mapID) return "Zone " .. tostring(mapID) end
addon.World:Build()

local RN, TG, World = addon.RoadNet, addon.TravelGraph, addon.World
local OWN = { walk = true, transition = true, phaseswitch = true, fly = true }
local SAMPLE = 1          -- yards between samples when measuring a drawn line against the ground
local REVERSAL = 135      -- degrees: a turn this sharp (between legs of 20 yd or more) counts as doubling back
local HOSTILE = 150       -- yards: the other faction's flight masters nearer the line than this are counted

Corpus = {}

function Corpus.Zones()
    local out = {}
    for mapID, b in pairs(BOUNDS) do out[#out + 1] = { mapID, b[5] } end
    return out
end

function Corpus.Probe(mapID, list)
    local out = {}
    for i, p in ipairs(list) do
        local x, y, c = TG.WorldPosition({ mapID = mapID, x = p[1], y = p[2] })
        if x then
            out[i] = { x, y, c, RN:BlockedAt(c, x, y) and 1 or 0 }
        else
            out[i] = false
        end
    end
    return out
end

function Corpus.Destinations(mapID)
    local out = {}
    World:ForEachNode(function(n)
        if n.mapID == mapID and not n.id:match("^BORDER_") and not n.id:match("^PASS_") then
            out[#out + 1] = { n.id, n.x, n.y }
        end
    end)
    table.sort(out, function(a, b) return a[1] < b[1] end)
    return out
end

local function setMode(mode)
    addon.Options = addon.Options or {}
    if not Corpus.realGet then Corpus.realGet = addon.Options.Get or false end
    addon.Options.Get = function(self, key)
        if key == "routeMode" then return mode end
        return Corpus.realGet and Corpus.realGet(self, key) or nil
    end
end

local function worldOf(p)
    if p.world then return p.world.x, p.world.y, p.world.continent end
    return TG.WorldPosition(p)
end

-- The ground under a drawn line, sampled every SAMPLE yards: blocked and wet yards.
local function groundOf(w)
    local blocked, wet, worst, run = 0, 0, 0, 0
    for i = 1, #w - 1 do
        local a, b = w[i], w[i + 1]
        if a[3] == b[3] then
            local dx, dy = b[1] - a[1], b[2] - a[2]
            local len = math.sqrt(dx * dx + dy * dy)
            local n = math.max(1, math.floor(len / SAMPLE))
            for k = 0, n - 1 do
                local t = (k + 0.5) / n
                if RN:BlockedAt(a[3], a[1] + dx * t, a[2] + dy * t) then
                    blocked = blocked + len / n
                    run = run + len / n
                    if run > worst then worst = run end
                else
                    run = 0
                end
            end
            wet = wet + (RN:WetYards(a[3], a[1], a[2], b[1], b[2]) or 0)
        end
    end
    return blocked, wet, worst
end

local function reversals(w)
    local count, last = 0, nil
    for i = 1, #w - 1 do
        local a, b = w[i], w[i + 1]
        local dx, dy = b[1] - a[1], b[2] - a[2]
        local len = math.sqrt(dx * dx + dy * dy)
        if len >= 20 and a[3] == b[3] then
            if last then
                local cos = (last[1] * dx + last[2] * dy) / (last[3] * len)
                if cos < math.cos(math.rad(REVERSAL)) then count = count + 1 end
            end
            last = { dx, dy, len }
        end
    end
    return count
end

local function hostileNearest(w, faction)
    local best = math.huge
    World:ForEachNode(function(n)
        if n.id:match("^TAXI_") then
            local owner = addon.GetFlightOwner and addon:GetFlightOwner(n.id)
            if owner and owner ~= faction and owner ~= "Neutral" then
                local x, y, c = TG.WorldPosition(n)
                if x then
                    for i = 1, #w - 1 do
                        local a, b = w[i], w[i + 1]
                        if a[3] == c and b[3] == c then
                            local dx, dy = b[1] - a[1], b[2] - a[2]
                            local l2 = dx * dx + dy * dy
                            local t = l2 > 0 and math.max(0, math.min(1, ((x - a[1]) * dx + (y - a[2]) * dy) / l2)) or 0
                            local d = math.sqrt((a[1] + t * dx - x) ^ 2 + (a[2] + t * dy - y) ^ 2)
                            if d < best then best = d end
                        end
                    end
                end
            end
        end
    end)
    return best < HOSTILE and best or -1
end

function Corpus.NodeWorld(id)
    local n = World:GetNode(id)
    if not n then return nil end
    return { TG.WorldPosition(n) }
end

function Corpus.BlockedGrid(c, x0, y0, step, nx, ny)
    local out = {}
    for j = 0, ny - 1 do
        for i = 0, nx - 1 do
            out[#out + 1] = RN:BlockedAt(c, x0 - i * step, y0 - j * step) and 1 or 0
        end
    end
    return out
end

function Corpus.Measure(w, faction)
    local line = {}
    for i, p in ipairs(w) do line[i] = { p[1], p[2], p[3] } end
    local blocked, wet, worst = groundOf(line)
    return { blocked = blocked, worstWall = worst, wet = wet, reversals = reversals(line),
             hostile = hostileNearest(line, faction) }
end

-- One query: { faction, level, fromMap, fx, fy, toMap, tx, ty, toNode }. Returns a flat table of measurements.
function Corpus.Score(q, mode)
    setMode(mode)
    RN:ClearRoutes()
    local ctx = makeCtx({ faction = q.faction, level = q.level })
    local from = { id = "YOU_CORPUS", mapID = q.fromMap, x = q.fx, y = q.fy }
    local goal, extras
    if q.toNode and q.toNode ~= "" then
        goal, extras = q.toNode, {}
    else
        goal, extras = "WAYPOINT_CORPUS", { { id = "WAYPOINT_CORPUS", mapID = q.toMap, x = q.tx, y = q.ty } }
    end
    local r = { status = "ok" }
    local t0 = os.clock()
    local ok, plan = pcall(function()
        local session = addon.Journey:Build(ctx, from, extras)
        if not session then return nil end
        return addon.Journey:Plan(session, goal, nil, nil, OWN)
    end)
    r.ms = (os.clock() - t0) * 1000
    if not ok then
        r.status = "error"
        r.error = tostring(plan):gsub("[\t\n]", " ")
        return r
    end
    if not plan then r.status = "noroute" return r end

    local priced = 0
    for _, s in ipairs(plan.raw or {}) do priced = priced + (s.cost or 0) end
    local shown, borders, via, steps = 0, 0, 0, #plan.steps
    local w = {}
    for si, s in ipairs(plan.steps) do
        shown = shown + (s.seconds or 0)
        if s.method == "walk" and s.path then
            for i, p in ipairs(s.path) do
                if i > 1 and i < #s.path then
                    via = via + 1
                    if p.id and p.id:match("^BORDER_") then borders = borders + 1 end
                end
            end
            for _, p in ipairs(RN:Expand(s.path)) do
                local x, y, c = worldOf(p)
                if x then w[#w + 1] = { x, y, c, si } end
            end
        end
    end
    local drawn = 0
    for i = 1, #w - 1 do
        if w[i][3] == w[i + 1][3] then
            drawn = drawn + math.sqrt((w[i + 1][1] - w[i][1]) ^ 2 + (w[i + 1][2] - w[i][2]) ^ 2)
        end
    end
    local ax, ay, ac = TG.WorldPosition(from)
    local gx, gy, gc
    if q.toNode and q.toNode ~= "" then gx, gy, gc = TG.WorldPosition(World:GetNode(q.toNode))
    else gx, gy, gc = TG.WorldPosition(extras[1]) end
    local straight = (ac and ac == gc) and math.sqrt((gx - ax) ^ 2 + (gy - ay) ^ 2) or -1
    r.priced, r.shown, r.steps, r.via, r.borders = priced, shown, steps, via, borders
    r.straight, r.drawn, r.points = straight, drawn, #w
    Corpus.lastLine = w
    for k, v in pairs(Corpus.Measure(w, q.faction)) do r[k] = v end
    r.ms = (os.clock() - t0) * 1000
    return r
end
