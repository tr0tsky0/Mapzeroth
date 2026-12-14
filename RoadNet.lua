local addonName, addon = ...

-- Roads: walking along the road instead of in a straight line.
--
-- addon.RoadData (Data/Forever/Roads.lua, generated from the game's own terrain by tools/roads/gen_roads.py) holds
-- each continent's road centre-lines in world yards. They are a layer beside the travel graph, never part of it:
-- the pathfinder still walks node to node, and only two things ask for a road:
--   * tools/dump_geometry.py prices each walk between two nodes by its road (TravelGraph's buildStaticGeometry), so the
--     shipped Geometry.lua carries real walking distances, at no cost to routing;
--   * the map draws a walk step along the road (MapRoute).
--
-- The way: in choosing it, a yard of road scores 1 and a yard of open ground OFFROAD, a preference for roads (players
-- keep to them, and the road knows the bridges and passes a straight line doesn't). A walk is the best-scoring mix:
-- straight across open ground onto the road wherever it pays to join it, along the road, and off it again where it
-- pays to leave for the goal (at the angle that scores best, not square to the road); or, when no road helps,
-- straight there. So a goal off the road is walked to along the road as far as it goes the right way, then across.
-- What the walk costs in time is its real length, road and open ground alike: OFFROAD only picks the way. Water
-- (addon.RoadWater) is the exception: it scores WATER times open ground, and a swum yard counts SWIM yards of time.
--
-- Blocked ground (addon.RoadBlocked, Data/Forever/Blocked.lua, from the game's own terrain and models: slopes too
-- steep to climb, walls, buildings, big rocks) is a wall: no stretch across open ground goes through it. Where no road
-- goes round, trails do (addon.RoadTrails, the middle lines of the open ground): they join the road graph, and a yard
-- of trail scores as a yard of open ground. When nothing gets round, the walk has no way (Route's fourth answer).
-- Drops (addon.RoadDrops, Data/Forever/Drops.lua, tools/roads/gen_drops.py) are the one way down a wall: a short fall
-- off a ledge, walked from its top to its foot and never back, so a walk's way and length can differ by direction.
-- The top of a drop taken carries `drop` (the fall in yards) among the points to draw. RoadNet.noDrops (set by
-- dump_geometry's pricing, TravelGraph) finds the way as if there were none. Drops.lua also holds taller falls, for
-- the ground router (NavGround, by the character's level); RoadNet takes only those up to MAX_FALL, which do no harm.
--
-- The player picks OFFROAD in the route picker ("routeMode", MODES below): Safest keeps to roads, Fastest goes as
-- straight as the walls allow. Walk times shipped in Geometry.lua are worked out for both (dump_geometry).
--
-- Each continent's graph is built the first time it is asked for: vertices joined where polylines share an end, and
-- a grid of segments for finding road near a point.

local RoadNet = {}
addon.RoadNet = RoadNet

-- In choosing the way, a yard of open ground scores this many yards of road, by the "routeMode" setting. 2.4 keeps a
-- walk on the road unless leaving it saves a good deal; 1.1 leaves it wherever that is shorter.
RoadNet.MODES = { safest = 2.4, fastest = 1.1 }
RoadNet.DEFAULT_MODE = "safest"
RoadNet.MAX_FALL = 15       -- yards: taller drops in Drops.lua (NavGround's) are left out
RoadNet.MIN_WALK = 60        -- yards: a shorter walk is a straight line
RoadNet.MAX_SNAP = 600       -- yards: road farther than this from either end isn't joined
-- Water: a big lake (addon.RoadWater, hand-drawn shores) is swum, not run across. In choosing the way a yard of it
-- scores WATER times a yard of open ground, so a walk goes round by road unless that is far longer; a yard swum
-- takes SWIM times a yard run (swimming about 4.7 yd/s against running 7). Streams and rivers aren't drawn: they're
-- crossed in a moment.
RoadNet.WATER = 3
RoadNet.SWIM = 1.5
-- Blocked ground at either end of a stretch is let through for this many yards: a place on a slope, or a road's edge
-- the cells round it caught. (Buildings round a node are kept open in the data itself: gen_blocked's NODE_CLEAR. A
-- wider slack here let Rut'theran walk off the cliff below Teldrassil's top.)
RoadNet.END_SLACK = 12
-- Trails join roads where a junction or end of one comes this near a vertex of the other, by a clear line.
RoadNet.CONNECT = 120

local CELL = 250             -- grid cell, yards

local graphs = {}

local function cellKey(cx, cy) return (cx + 20000) * 40000 + (cy + 20000) end

-- The generated files' numbers (Blocked.lua's rows and trails): base 32, low digit first, "0-9A-V" a last digit and
-- "W-Za-z-_" one with more to come.
local DIGIT = {}
do
    local digits = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
    for i = 1, #digits do DIGIT[digits:byte(i)] = i - 1 end
end

local function numbers(str)
    local nums, k, pos, n = {}, 0, 1, #str
    while pos <= n do
        local v, mul = 0, 1
        while true do
            local d = DIGIT[str:byte(pos)]
            pos = pos + 1
            if d >= 32 then v = v + (d - 32) * mul; mul = mul * 32
            else v = v + d * mul; break end
        end
        k = k + 1
        nums[k] = v
    end
    return nums, k
end

-- A trail (Blocked.lua's RoadTrails) as cells: the first (row, column), then each step zigzagged (2v, or -2v - 1).
local function trailCells(str)
    local nums, k = numbers(str)
    local cells = { nums[1], nums[2] }
    local r, c = nums[1], nums[2]
    for i = 3, k - 1, 2 do
        local dr, dc = nums[i], nums[i + 1]
        r = r + (dr % 2 == 0 and dr / 2 or -(dr + 1) / 2)
        c = c + (dc % 2 == 0 and dc / 2 or -(dc + 1) / 2)
        cells[#cells + 1] = r
        cells[#cells + 1] = c
    end
    return cells
end

-- A graph's key is a continent (the terrain's roads, addon.RoadData) or "city:<mapID>" (a capital's own streets,
-- addon.CityPaths, in its map's coordinates: each point is put into the world through its map, so a city's streets
-- sit in the same yards as everything else but in a graph of their own, apart from roads above or around it).
local function build(key)
    local data, place
    local mapID = type(key) == "string" and tonumber(key:match("^city:(%d+)$"))
    if mapID then
        data = addon.CityPaths and addon.CityPaths[mapID]
        local spot = { mapID = mapID }
        place = function(x, y)
            spot.x, spot.y = x, y
            local wx, wy = addon.TravelGraph.WorldPosition(spot)
            return wx, wy
        end
    else
        data = addon.RoadData and addon.RoadData[key]
    end
    if not data then return false end
    local vx, vy, adj, index = {}, {}, {}, {}
    local sa, sb, grid, trail = {}, {}, {}, {}
    local failed = false
    local function vertex(x, y, id)
        id = id or (x .. ":" .. y)                   -- the same point as given joins, before any placing
        local i = index[id]
        if not i then
            i = #vx + 1
            if place then
                local wx, wy = place(x, y)
                if not wx then failed = true; wx, wy = 0, 0 end
                x, y = wx, wy
            end
            vx[i], vy[i], adj[i] = x, y, {}
            index[id] = i
        end
        return i
    end
    -- A continent's trails go in after its roads, as lines of world points; their vertices are their own ("t" ids),
    -- never joined to a road's by sharing a point (hopsFor joins them).
    local lines = data
    local trails = not mapID and addon.RoadTrails and addon.RoadTrails[key]
    local blocked = addon.RoadBlocked
    if trails and blocked then
        lines = {}
        for _, line in ipairs(data) do lines[#lines + 1] = line end
        local cell, origin = blocked.cell, blocked.origin
        for _, str in ipairs(trails) do
            local cells = trailCells(str)
            local line = { trail = true }
            for k = 1, #cells - 1, 2 do
                line[k] = origin - (cells[k] + 0.5) * cell
                line[k + 1] = origin - (cells[k + 1] + 0.5) * cell
                line[#cells + (k + 1) / 2] = "t" .. cells[k] .. ":" .. cells[k + 1]
            end
            lines[#lines + 1] = line
        end
    end
    -- Drops (addon.RoadDrops, Drops.lua): a short fall off a ledge, top to foot, walked down only, with the ways over
    -- open ground from a trail point to its top and from its foot to a trail point (worked out by gen_drops.py, so
    -- joining them takes no line tests here). Their points are trail vertices ("t" ids: the first and last are the
    -- trails' own points, so they join), bar the top and foot ("d" ids, shared by drops that start or land in one
    -- cell). The fall is an edge from the top to the foot alone. None of it is in the grid of segments, so a walk's
    -- ends never join it directly (a join is a line test with END_SLACK, which could reach a foot from the top of a
    -- thin cliff, or a top from its foot), and its top and foot get no hops (hopsFor).
    local drop, fall, extra = {}, {}, {}
    local drops = not mapID and addon.RoadDrops and addon.RoadDrops[key]
    if drops and blocked then
        local cell, origin = blocked.cell, blocked.origin
        local function link(a, b)
            if a == b then return end
            local d = math.sqrt((vx[a] - vx[b]) ^ 2 + (vy[a] - vy[b]) ^ 2)
            local la, lb = adj[a], adj[b]
            la[#la + 1] = b; la[#la + 1] = d
            lb[#lb + 1] = a; lb[#lb + 1] = d
            extra[a], extra[b] = (extra[a] or 0) + 2, (extra[b] or 0) + 2
        end
        for _, str in ipairs(drops) do
            local nums, k = numbers(str)
            local yards, up = nums[1], nums[2]
            local r, c = nums[3], nums[4]
            local count = yards <= RoadNet.MAX_FALL and (k - 4) / 2 + 1 or 0
            local prev, top
            for i = 1, count do
                if i > 1 then
                    local dr, dc = nums[3 + 2 * (i - 1)], nums[4 + 2 * (i - 1)]
                    r = r + (dr % 2 == 0 and dr / 2 or -(dr + 1) / 2)
                    c = c + (dc % 2 == 0 and dc / 2 or -(dc + 1) / 2)
                end
                local isEnd = i == up or i == up + 1
                local v = vertex(origin - (r + 0.5) * cell, origin - (c + 0.5) * cell, (isEnd and "d" or "t") .. r .. ":" .. c)
                trail[v] = true
                if isEnd then drop[v] = true end
                if i == up then
                    top = v
                    if prev then link(prev, v) end
                elseif i == up + 1 then
                    if top ~= v then                     -- the fall: down only
                        local list = adj[top]
                        list[#list + 1] = v
                        list[#list + 1] = math.sqrt((vx[top] - vx[v]) ^ 2 + (vy[top] - vy[v]) ^ 2)
                        extra[top] = (extra[top] or 0) + 2
                        fall[top] = fall[top] or {}
                        fall[top][v] = yards
                    end
                elseif prev then
                    link(prev, v)
                end
                prev = v
            end
        end
    end
    for _, line in ipairs(lines) do
        local n = line.trail and #line * 2 / 3 or #line     -- a trail's ids follow its points
        local function at(k)
            local v = vertex(line[k], line[k + 1], line.trail and line[n + (k + 1) / 2] or nil)
            if line.trail then trail[v] = true end
            return v
        end
        local prev = at(1)
        for k = 3, n - 1, 2 do
            local cur = at(k)
            if cur ~= prev then
                local d = math.sqrt((vx[cur] - vx[prev]) ^ 2 + (vy[cur] - vy[prev]) ^ 2)
                local a, b = adj[prev], adj[cur]
                a[#a + 1] = cur; a[#a + 1] = d
                b[#b + 1] = prev; b[#b + 1] = d
                local s = #sa + 1
                sa[s], sb[s] = prev, cur
                local x0, x1 = math.floor(math.min(vx[prev], vx[cur]) / CELL), math.floor(math.max(vx[prev], vx[cur]) / CELL)
                local y0, y1 = math.floor(math.min(vy[prev], vy[cur]) / CELL), math.floor(math.max(vy[prev], vy[cur]) / CELL)
                for cx = x0, x1 do
                    for cy = y0, y1 do
                        local key = cellKey(cx, cy)
                        local list = grid[key]
                        if not list then list = {}; grid[key] = list end
                        list[#list + 1] = s
                    end
                end
            end
            prev = cur
        end
    end
    if failed then return false end                  -- a city the client can't place (yet): no streets
    return { vx = vx, vy = vy, adj = adj, sa = sa, sb = sb, grid = grid, trail = trail, drop = drop, fall = fall,
        extra = extra }
end

local function graphFor(key)
    if key == nil then return nil end
    local g = graphs[key]
    if g == nil then
        g = build(key)
        graphs[key] = g
    end
    return g or nil
end

-- OFFROAD as the player has set it ("routeMode", Safest when unset), and for a mode by name.
function RoadNet:Mode()
    local mode = addon.Options and addon.Options:Get("routeMode")
    return self.MODES[mode] and mode or self.DEFAULT_MODE
end

function RoadNet:Offroad(mode) return self.MODES[mode or self:Mode()] end

function RoadNet:DefaultOffroad() return self.MODES[self.DEFAULT_MODE] end

-- Each continent's water shapes, with their boxes, the first time they are asked for (false: none).
local waters = {}
local function waterFor(continent)
    local w = waters[continent]
    if w == nil then
        w = false
        local data = addon.RoadWater and addon.RoadWater[continent]
        if data then
            w = {}
            for _, poly in ipairs(data) do
                local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
                for k = 1, #poly - 1, 2 do
                    local x, y = poly[k], poly[k + 1]
                    if x < x0 then x0 = x end
                    if x > x1 then x1 = x end
                    if y < y0 then y0 = y end
                    if y > y1 then y1 = y end
                end
                w[#w + 1] = { pts = poly, x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
            end
        end
        waters[continent] = w
    end
    return w
end

local function inside(pts, x, y)
    local hit, n = false, #pts
    local jx, jy = pts[n - 1], pts[n]
    for k = 1, n - 1, 2 do
        local ix, iy = pts[k], pts[k + 1]
        if (iy > y) ~= (jy > y) and x < (jx - ix) * (y - iy) / (jy - iy) + ix then hit = not hit end
        jx, jy = ix, iy
    end
    return hit
end

-- Yards of the straight line from (ax, ay) to (bx, by) that run through water: cut where it crosses each shore,
-- each piece in or out by its middle.
local function wetYards(w, ax, ay, bx, by)
    if not w then return 0 end
    local wet = 0
    local dx, dy = bx - ax, by - ay
    for _, p in ipairs(w) do
        if math.max(ax, bx) >= p.x0 and math.min(ax, bx) <= p.x1 and math.max(ay, by) >= p.y0 and math.min(ay, by) <= p.y1 then
            local ts, pts, n = { 0, 1 }, p.pts, #p.pts
            local jx, jy = pts[n - 1], pts[n]
            for k = 1, n - 1, 2 do
                local ix, iy = pts[k], pts[k + 1]
                local ex, ey = jx - ix, jy - iy
                local den = dx * ey - dy * ex
                if den ~= 0 then
                    local t = ((ix - ax) * ey - (iy - ay) * ex) / den
                    local u = ((ix - ax) * dy - (iy - ay) * dx) / den
                    if t > 0 and t < 1 and u >= 0 and u <= 1 then ts[#ts + 1] = t end
                end
                jx, jy = ix, iy
            end
            table.sort(ts)
            for k = 2, #ts do
                local m = (ts[k - 1] + ts[k]) / 2
                if ts[k] > ts[k - 1] and inside(pts, ax + dx * m, ay + dy * m) then wet = wet + (ts[k] - ts[k - 1]) end
            end
        end
    end
    return wet * math.sqrt(dx * dx + dy * dy)
end

-- Yards of water between two world points on a continent (for tests and /mzr).
function RoadNet:WetYards(continent, ax, ay, bx, by)
    return wetYards(waterFor(continent), ax, ay, bx, by)
end

-- Blocked ground (addon.RoadBlocked, Data/Forever/Blocked.lua): rows of cells, each row its blocked runs, decoded the
-- first time a walk crosses it. See tools/roads/gen_blocked.py for the format.
local blocks = {}

local function blockedFor(continent)
    local s = blocks[continent]
    if s == nil then
        s = false
        local all = addon.RoadBlocked
        local data = all and all[continent]
        if data then s = { rows = data, r0 = data.r0, cell = all.cell, origin = all.origin, decoded = {} } end
        blocks[continent] = s
    end
    return s
end

-- Row r's runs as { start1, end1, start2, end2, ... } (columns, end exclusive), or false.
local function blockedRow(s, r)
    local row = s.decoded[r]
    if row ~= nil then return row end
    local str = s.rows[r - s.r0 + 1]
    row = false
    if str and str ~= "" then
        row = {}
        local nums, k = numbers(str)
        local col = 0
        for i = 1, k - 1, 2 do
            col = col + nums[i]
            row[#row + 1] = col
            col = col + nums[i + 1]
            row[#row + 1] = col
        end
    end
    s.decoded[r] = row
    return row
end

local floor = math.floor

-- Whether the cell (row r, column c) is blocked.
local function blockedCell(s, r, c)
    local row = s.decoded[r]
    if row == nil then row = blockedRow(s, r) end
    if not row or c < row[1] then return false end
    local lo, hi = 1, #row / 2                    -- the last run starting at or before c
    while lo < hi do
        local mid = floor((lo + hi + 1) / 2)
        if row[2 * mid - 1] <= c then lo = mid else hi = mid - 1 end
    end
    return c < row[2 * lo]
end

-- Whether the straight line from (ax, ay) to (bx, by) crosses blocked ground, leaving out END_SLACK yd at each end:
-- sampled every STEP cells along it, so a wall a cell thick can't slip between samples. Only blocked ground with open
-- ground (or an open end) on both sides of it counts: an end that stands on blocked ground (a spot on a slope, a
-- roof, a ledge) gets off it the way the line goes. The road search asks this for a line from every road point it reaches, so it stops
-- as soon as it is sure, keeps a sample's row while the next ones fall in it, and finds the cell in the row by halving.
-- `slackA`, `slackB` (optional): the yards let through at each end, END_SLACK when nil (tighten passes 0 for a point
-- on the way itself, which is open ground already).
local STEP = 0.6
local function crosses(s, ax, ay, bx, by, slackA, slackB)
    if not s then return false end
    local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
    slackA, slackB = slackA or RoadNet.END_SLACK, slackB or RoadNet.END_SLACK
    if len <= slackA + slackB then return false end
    local cell, origin, decoded = s.cell, s.origin, s.decoded
    local n = math.ceil((len - slackA - slackB) / (STEP * cell))
    local t0, dt = slackA / len, (len - slackA - slackB) / len / n
    local dx, dy = bx - ax, by - ay
    local lastR, row, runs
    -- Open ground seen yet (an end on open ground counts); blocked ground seen after it.
    local open, walled = not blockedCell(s, floor((origin - ax) / cell), floor((origin - ay) / cell)), false
    for i = 0, n do
        local t = t0 + dt * i
        local r = floor((origin - (ax + dx * t)) / cell)
        if r ~= lastR then
            lastR, row = r, decoded[r]
            if row == nil then row = blockedRow(s, r) end
            runs = row and #row / 2
        end
        local hit = false
        if row then
            local c = floor((origin - (ay + dy * t)) / cell)
            if c >= row[1] then
                local lo, hi = 1, runs
                while lo < hi do
                    local mid = floor((lo + hi + 1) / 2)
                    if row[2 * mid - 1] <= c then lo = mid else hi = mid - 1 end
                end
                hit = c < row[2 * lo]
            end
        end
        if hit then
            if open then walled = true end
        elseif walled then
            return true
        else
            open = true
        end
    end
    -- Blocked up to the far end: a wall in the way unless that end stands on blocked ground itself.
    return walled and not blockedCell(s, floor((origin - bx) / cell), floor((origin - by) / cell))
end

-- Whether the line between two world points on a continent crosses blocked ground, and whether a point is on it
-- (for tests and /mzr).
function RoadNet:Crosses(continent, ax, ay, bx, by)
    return crosses(blockedFor(continent), ax, ay, bx, by)
end

function RoadNet:BlockedAt(continent, x, y)
    local s = blockedFor(continent)
    return s and blockedCell(s, floor((s.origin - x) / s.cell), floor((s.origin - y) / s.cell)) or false
end

-- Hops: open ground between two pieces of road that don't join. The terrain's roads come in pieces (a road painted
-- with a texture that isn't on the list, a town's tangle, a bridge that is a model), and a walk can only follow
-- road that joins up: it would leave one piece for its goal and never reach the next. So from each dead end of a road,
-- the nearest crossings onto every other piece within HOP yards become hops, at most HOP_PER_PAIR between two pieces.
-- Trails join roads the same way: from each junction or end of a trail, the nearest road vertex within CONNECT yards,
-- and from each junction or end of a road, the nearest trail vertex. Worked out once per continent; a hop never crosses
-- blocked ground. In the search a hop scores as open ground does (OFFROAD a yard, more over water), so it is only taken
-- where it pays. Its time is its length (a swim on it isn't timed slower).
RoadNet.HOP = 400
local HOP_PER_PAIR = 3
local EMPTY = {}

local function hopsFor(g, continent)
    if g.hops ~= nil then return g.hops end
    local vx, vy, adj, trail = g.vx, g.vy, g.adj, g.trail
    local n = #vx
    local piece, count = {}, 0
    for i = 1, n do
        if not piece[i] then
            count = count + 1
            piece[i] = count
            local stack = { i }
            while #stack > 0 do
                local u = table.remove(stack)
                local list = adj[u]
                for m = 1, #list, 2 do
                    local v = list[m]
                    if not piece[v] then piece[v] = count; stack[#stack + 1] = v end
                end
            end
        end
    end
    local hops = {}
    g.hops = hops
    local blocked, water = blockedFor(continent), waterFor(continent)
    local drop = g.drop or EMPTY            -- a drop's top and foot: no hops (they stand a cell from their cliff)
    local extra = g.extra or EMPTY          -- the ends drops' ways added to a vertex: not counted as a junction
    local made = {}
    local function hop(i, j, d)
        local key = math.min(i, j) * (n + 1) + math.max(i, j)
        if made[key] then return true end
        if crosses(blocked, vx[i], vy[i], vx[j], vy[j]) then return false end
        made[key] = true
        local w = wetYards(water, vx[i], vy[i], vx[j], vy[j])
        hops[i] = hops[i] or {}
        hops[j] = hops[j] or {}
        table.insert(hops[i], { j, d, w })
        table.insert(hops[j], { i, d, w })
        return true
    end
    local function grid(size, keep)
        local cells = {}
        for i = 1, n do
            if keep(i) then
                local key = cellKey(math.floor(vx[i] / size), math.floor(vy[i] / size))
                local list = cells[key]
                if not list then list = {}; cells[key] = list end
                list[#list + 1] = i
            end
        end
        return cells
    end
    -- From each dead end of a road, the nearest vertex of every other road piece in reach.
    local HOP = RoadNet.HOP
    local roads = grid(HOP, function(i) return not trail[i] end)
    local candidates = {}                            -- piece pair -> { { d, i, j }, ... }
    for i = 1, n do
        if #adj[i] == 2 and not trail[i] then
            local cx, cy = math.floor(vx[i] / HOP), math.floor(vy[i] / HOP)
            local nearestOf = {}
            for dx = -1, 1 do
                for dy = -1, 1 do
                    for _, j in ipairs(roads[cellKey(cx + dx, cy + dy)] or EMPTY) do
                        if piece[j] ~= piece[i] then
                            local d = math.sqrt((vx[i] - vx[j]) ^ 2 + (vy[i] - vy[j]) ^ 2)
                            local was = nearestOf[piece[j]]
                            if d <= HOP and (not was or d < was[1]) then nearestOf[piece[j]] = { d, i, j } end
                        end
                    end
                end
            end
            for p, c in pairs(nearestOf) do
                local a, b = math.min(p, piece[i]), math.max(p, piece[i])
                local key = a * (count + 1) + b
                local list = candidates[key]
                if not list then list = {}; candidates[key] = list end
                list[#list + 1] = c
            end
        end
    end
    for _, list in pairs(candidates) do
        table.sort(list, function(p, q) return p[1] < q[1] end)
        local taken = 0
        for m = 1, #list do
            if taken >= HOP_PER_PAIR then break end
            if hop(list[m][2], list[m][3], list[m][1]) then taken = taken + 1 end
        end
    end
    -- Trails to roads and roads to trails: from each junction or end of one, the nearest clear vertex of the other.
    local C = RoadNet.CONNECT
    local byKind = { [true] = grid(C, function(i) return trail[i] and not drop[i] end),
                     [false] = grid(C, function(i) return not trail[i] end) }
    for i = 1, n do
        local own = #adj[i] - (extra[i] or 0)
        if own > 0 and own ~= 4 and not drop[i] then
            local others = byKind[not trail[i]]
            local cx, cy = math.floor(vx[i] / C), math.floor(vy[i] / C)
            local near = {}
            for dx = -1, 1 do
                for dy = -1, 1 do
                    for _, j in ipairs(others[cellKey(cx + dx, cy + dy)] or EMPTY) do
                        local d = math.sqrt((vx[i] - vx[j]) ^ 2 + (vy[i] - vy[j]) ^ 2)
                        if d <= C then near[#near + 1] = { d, j } end
                    end
                end
            end
            table.sort(near, function(p, q) return p[1] < q[1] end)
            for m = 1, math.min(#near, 4) do
                if hop(i, near[m][2], near[m][1]) then break end
            end
        end
    end
    return hops
end

-- How many hops a continent's roads have (for tests and /mzr).
function RoadNet:HopCount(continent)
    local g = graphFor(continent)
    if not g then return 0 end
    local total = 0
    for _, list in pairs(hopsFor(g, continent)) do total = total + #list end
    return total / 2
end

-- For tests (a different RoadData, RoadTrails, RoadWater or RoadBlocked): forget the built graphs.
function RoadNet:Reset() graphs = {}; waters = {}; blocks = {}; self:ClearRoutes() end

-- For /mzr ground: which graphs are built, and how many hops each has worked out ("none" when none).
function RoadNet:Built()
    local out = {}
    for key, g in pairs(graphs) do
        if g then out[#out + 1] = tostring(key) .. (g.hops and "+hops" or "") end
    end
    table.sort(out)
    return #out > 0 and table.concat(out, ", ") or "none"
end

-- Every segment with some part within `radius` of (x, y) (by grid cell: a few more, never fewer).
local function segmentsNear(g, x, y, radius)
    local out, seen = {}, {}
    local x0, x1 = math.floor((x - radius) / CELL), math.floor((x + radius) / CELL)
    local y0, y1 = math.floor((y - radius) / CELL), math.floor((y + radius) / CELL)
    for cx = x0, x1 do
        for cy = y0, y1 do
            local list = g.grid[cellKey(cx, cy)]
            if list then
                for _, s in ipairs(list) do
                    if not seen[s] then seen[s] = true; out[#out + 1] = s end
                end
            end
        end
    end
    return out
end

-- The point q on the road from (ax, ay) to (bx, by) where coming across open ground from P and going on along the
-- road to b costs least: OFFROAD * |Pq| + |qb|. It lies past the foot of the perpendicular from P, towards b, by
-- (distance from the road) / sqrt(OFFROAD^2 - 1): joining at a slant, not square on. Returns qx, qy, the cost, and
-- how far along from a q is.
local function join(k, px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local L = math.sqrt(dx * dx + dy * dy)
    if L == 0 then
        return ax, ay, k * math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2), 0
    end
    local ux, uy = dx / L, dy / L
    local foot = (px - ax) * ux + (py - ay) * uy
    local perp = math.abs((px - ax) * uy - (py - ay) * ux)
    local s = foot + perp / math.sqrt(k * k - 1)
    if s < 0 then s = 0 elseif s > L then s = L end
    local qx, qy = ax + ux * s, ay + uy * s
    return qx, qy, k * math.sqrt((px - qx) ^ 2 + (py - qy) ^ 2) + (L - s), s
end

-- The nearest point of road to (x, y), within MAX_SNAP: distance and the point.
local function nearest(g, x, y)
    local best, bx, by, bs
    for _, s in ipairs(segmentsNear(g, x, y, RoadNet.MAX_SNAP)) do
        local ax, ay = g.vx[g.sa[s]], g.vy[g.sa[s]]
        local dx, dy = g.vx[g.sb[s]] - ax, g.vy[g.sb[s]] - ay
        local l2 = dx * dx + dy * dy
        local t = l2 > 0 and ((x - ax) * dx + (y - ay) * dy) / l2 or 0
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        local px, py = ax + dx * t, ay + dy * t
        local d = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
        if d <= RoadNet.MAX_SNAP and (not best or d < best) then best, bx, by, bs = d, px, py, s end
    end
    return best, bx, by, bs
end

-- The nearest road to a world point: distance and the point on the road, or nil (none within MAX_SNAP).
function RoadNet:Nearest(continent, x, y)
    local g = graphFor(continent)
    if not g then return nil end
    local d, px, py = nearest(g, x, y)
    return d, px, py
end

-- Each continent's graph size, building them all (for /mzr roads).
function RoadNet:Stats()
    local out = {}
    for continent in pairs(addon.RoadData or {}) do
        local g = graphFor(continent)
        if g then out[continent] = { vertices = #g.vx, segments = #g.sa } end
    end
    for mapID in pairs(addon.CityPaths or {}) do
        local g = graphFor("city:" .. mapID)
        if g then out["city:" .. mapID] = { vertices = #g.vx, segments = #g.sa } end
    end
    return out
end

-- A small binary heap of (priority, vertex).
local function push(h, p, v)
    local n = #h + 1
    h[n] = { p, v }
    while n > 1 do
        local parent = math.floor(n / 2)
        if h[parent][1] <= h[n][1] then break end
        h[parent], h[n] = h[n], h[parent]
        n = parent
    end
end

local function pop(h)
    local top = h[1]
    local last = h[#h]
    h[#h] = nil
    if #h > 0 then
        h[1] = last
        local n, size = 1, #h
        while true do
            local l, r, m = 2 * n, 2 * n + 1, n
            if l <= size and h[l][1] < h[m][1] then m = l end
            if r <= size and h[r][1] < h[m][1] then m = r end
            if m == n then break end
            h[m], h[n] = h[n], h[m]
            n = m
        end
    end
    return top[1], top[2]
end

-- A city's walk: its streets are the only ways through (walls, water and buildings lie between them), so each end
-- joins the street nearest to it, and the walk keeps to the streets between: no open-ground shortcuts, and the
-- Walking routes setting doesn't come into it. Returns as Route does; nil when the streets don't join the two.
local function streetsOnly(g, ax, ay, bx, by, straight)
    local vx, vy, adj, sa, sb = g.vx, g.vy, g.adj, g.sa, g.sb
    local d1, p1x, p1y, s1 = nearest(g, ax, ay)
    local d2, p2x, p2y, s2 = nearest(g, bx, by)
    if not (d1 and d2) then return nil end
    local function from(px, py, v) return math.sqrt((vx[v] - px) ^ 2 + (vy[v] - py) ^ 2) end
    local best, bestPoints, bestVia
    if s1 == s2 then
        best = d1 + math.sqrt((p1x - p2x) ^ 2 + (p1y - p2y) ^ 2) + d2
        bestPoints = { { x = p1x, y = p1y }, { x = p2x, y = p2y } }
    end
    local goal = { [sa[s2]] = from(p2x, p2y, sa[s2]) + d2, [sb[s2]] = from(p2x, p2y, sb[s2]) + d2 }
    local dist, prev, heap, closed = {}, {}, {}, {}
    local function h(v) return math.sqrt((vx[v] - p2x) ^ 2 + (vy[v] - p2y) ^ 2) end
    for _, v in ipairs({ sa[s1], sb[s1] }) do
        local c = d1 + from(p1x, p1y, v)
        if not dist[v] or c < dist[v] then dist[v] = c; push(heap, c + h(v), v) end
    end
    while #heap > 0 do
        local f, u = pop(heap)
        if best and f >= best then break end
        if not closed[u] then
            closed[u] = true
            local du = dist[u]
            if goal[u] and (not best or du + goal[u] < best) then best, bestVia, bestPoints = du + goal[u], u, nil end
            local list = adj[u]
            for n = 1, #list, 2 do
                local v, w = list[n], list[n + 1]
                local nd = du + w
                if not closed[v] and (not dist[v] or nd < dist[v]) then
                    dist[v], prev[v] = nd, u
                    push(heap, nd + h(v), v)
                end
            end
        end
    end
    if not best then return nil end
    if not bestPoints then
        local chain, v = {}, bestVia
        while v do table.insert(chain, 1, v); v = prev[v] end
        bestPoints = { { x = p1x, y = p1y } }
        for _, c in ipairs(chain) do bestPoints[#bestPoints + 1] = { x = vx[c], y = vy[c] } end
        bestPoints[#bestPoints + 1] = { x = p2x, y = p2y }
    end
    return best, straight, bestPoints
end

-- The way from world point A to B on one continent when some road scores better than straight across: its length in
-- yards (A onto the road, along it, off it to B), the straight line's length, and the points to draw between A and
-- B ({ x, y } each: where it joins the road, along it, where it leaves). nil when no road helps. When the straight line
-- crosses blocked ground and nothing gets round it either, nil with a fourth answer, true: there is no way.
-- `continent`: which graph, a continent or "city:<mapID>" (a city's walk keeps to its streets: streetsOnly).
-- Each answer is kept (by its ends and k) until Reset: a plan times its walks along the road and the map then
-- draws the same walks, and a long one can take a tenth of a second. Callers must not change the points they get.
local routes, routeCount = {}, 0
local MAX_ROUTES = 4000
local route
-- `near` (optional): look only for a way round within NEAR_DETOUR straight lines and NEAR_EXTRA yards (a walk from the
-- player's spot to a nearby node, TravelGraph's spotWalks: the route goes on from another node if this one is far round).
function RoadNet:Route(continent, ax, ay, bx, by, k, near)
    k = k or self:Offroad()
    local key = table.concat({ tostring(continent), ax, ay, bx, by, k, near and "n" or "", self.noDrops and "x" or "" }, ",")
    local hit = routes[key]
    if hit then
        if not hit[1] then return nil, hit[2], nil, hit[4] end
        return hit[1], hit[2], hit[3]
    end
    local length, straight, points, noWay = route(self, continent, ax, ay, bx, by, k, near)
    if routeCount >= MAX_ROUTES then routes, routeCount = {}, 0 end
    routes[key] = { length or false, straight, points, noWay }
    routeCount = routeCount + 1
    return length, straight, points, noWay
end

function RoadNet:ClearRoutes() routes, routeCount = {}, 0 end

-- A way round blocked ground longer than this (in what it scores: MAX_DETOUR straight lines and DETOUR_EXTRA yards
-- more, at OFFROAD) isn't looked for: the walk has no way. It bounds the search when the goal can't be reached at all
-- (a valley ringed by mountains, a ledge), which would otherwise go over the whole continent's roads and trails.
RoadNet.MAX_DETOUR = 3
RoadNet.DETOUR_EXTRA = 1500
RoadNet.NEAR_DETOUR = 2
RoadNet.NEAR_EXTRA = 400
RoadNet.NEAR_SNAP = 200
RoadNet.NEAR_EXIT = 300

-- Tightening the way found: a trail is a chain of 4 yd cells and steps like a staircase, and a road's bends and a hop
-- onto it make corners a player cuts. So the points are pulled tight, string-pulled: from each point kept, the way
-- goes straight to the farthest point ahead it can see, past the ones between, when that straight line
--   * crosses no blocked ground (only the walk's own ends get END_SLACK: the points between are on the way already),
--   * is dry (water is scored and timed apart, on the stretches onto and off the road only), and
--   * scores no more than the way it cuts out, a yard of it scoring OFFROAD (k) as open ground does: so Safest
--     still keeps to a road's bends, and Fastest cuts them where that is shorter, as the search itself would.
-- Being shorter, the walk's length (its time) is the tightened way's, the same for drawing (MapRoute), retiming
-- (Journey:RetimeWalks) and the shipped walk times (dump_geometry). Each point looks at most TIGHT_AHEAD points on,
-- and the pass runs twice, so a long trail costs a few line tests a point, not one for every point after it.
RoadNet.TIGHT_AHEAD = 40

local function pullPass(blocked, water, k, P, sc, ahead)
    local n, slack = #P, RoadNet.END_SLACK
    local out, outSc = { P[1] }, {}
    local i = 1
    while i < n do
        local best, bestSc, acc, pi = i + 1, sc[i], sc[i], P[i]
        for j = i + 1, math.min(n - 1, i + ahead) do
            acc = acc + sc[j]                                   -- the way's score from i to j + 1
            local t = j + 1
            local pt = P[t]
            local chord = k * math.sqrt((pt.x - pi.x) ^ 2 + (pt.y - pi.y) ^ 2)
            if chord <= acc + 1e-6 and not (water and wetYards(water, pi.x, pi.y, pt.x, pt.y) > 0) then
                if crosses(blocked, pi.x, pi.y, pt.x, pt.y, i == 1 and slack or 0, t == n and slack or 0) then break end
                best, bestSc = t, chord
            end
        end
        out[#out + 1] = P[best]
        outSc[#outSc + 1] = bestSc
        i = best
    end
    return out, outSc
end

-- `points`, `weights` as route builds them; returns the points to draw between A and B, tightened.
local function tighten(blocked, water, k, ax, ay, bx, by, points, weights)
    local P, sc = { { x = ax, y = ay } }, {}
    for _, p in ipairs(points) do P[#P + 1] = p end
    P[#P + 1] = { x = bx, y = by }
    for i = 1, #P - 1 do
        local a, b = P[i], P[i + 1]
        local w = (i == 1 or i == #P - 1) and k or weights[i - 1] or k
        sc[i] = w * math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    end
    local ahead = RoadNet.TIGHT_AHEAD
    P, sc = pullPass(blocked, water, k, P, sc, ahead)
    P = pullPass(blocked, water, k, P, sc, ahead)
    local out = {}
    for i = 2, #P - 1 do out[#out + 1] = P[i] end
    return out
end
-- The same on a continent's blocked ground and water, for tests: `weights` as route's (1 a yard of road, else k).
function RoadNet:Tighten(continent, k, ax, ay, bx, by, points, weights)
    return tighten(blockedFor(continent), waterFor(continent), k, ax, ay, bx, by, points, weights)
end

local function search(self, continent, ax, ay, bx, by, k, near, porchA, porchB)
    local straight = math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
    local blocked = blockedFor(continent)
    if straight < self.MIN_WALK then return nil, straight end
    local g = graphFor(continent)
    local clear = not crosses(blocked, ax, ay, bx, by)
    if not g then
        if clear then return nil, straight end
        return nil, straight, nil, true
    end
    if type(continent) == "string" then return streetsOnly(g, ax, ay, bx, by, straight) end
    local vx, vy, adj, sa, sb, trail = g.vx, g.vy, g.adj, g.sa, g.sb, g.trail
    local drop, fall = g.drop or EMPTY, g.fall or EMPTY
    local noFalls = self.noDrops
    local hops = hopsFor(g, continent)
    -- A stretch across open ground: what it scores over its length, through water WATER times more, and never
    -- through blocked ground (math.huge).
    local water = waterFor(continent)
    local extra = k * (self.WATER - 1)
    local INF = math.huge
    -- `strict`: no END_SLACK at the first end (from a drop's end, which stands a cell from its cliff).
    local function open(x1, y1, x2, y2, strict)
        if crosses(blocked, x1, y1, x2, y2, strict and 0 or nil) then return INF end
        return water and extra * wetYards(water, x1, y1, x2, y2) or 0
    end
    local direct = clear and (k * straight + (water and extra * wetYards(water, ax, ay, bx, by) or 0)) or INF
    local limit = near and k * (self.NEAR_DETOUR * straight + self.NEAR_EXTRA)
        or k * (self.MAX_DETOUR * straight + self.DETOUR_EXTRA)
    limit = math.min(direct, limit)
    local best, bestPoints, bestVia, bestExit = limit, nil, nil, nil
    local bestPorch                                  -- B's porch the way goes in by (porches), or nil

    -- Straight to one of B's porches and in from it, or from one of A's straight to B: a few yards of blocked ground
    -- between them, with open ground round it.
    for _, p in ipairs(porchB or EMPTY) do
        local c = k * (math.sqrt((ax - p.x) ^ 2 + (ay - p.y) ^ 2) + p.d)
        if c < best then c = c + open(ax, ay, p.x, p.y) end
        if c < best then best, bestPoints, bestPorch = c, { { x = p.x, y = p.y } }, nil end
    end
    for _, p in ipairs(porchA or EMPTY) do
        local c = k * (p.d + math.sqrt((bx - p.x) ^ 2 + (by - p.y) ^ 2))
        if c < best then c = c + open(p.x, p.y, bx, by, true) end
        if c < best then best, bestPoints, bestPorch = c, { { x = p.x, y = p.y } }, nil end
    end

    -- Onto the road: every segment near A, joined towards each of its ends. A segment can also be joined and left
    -- again without reaching either end (both ends of the walk beside one stretch of road). A trail is joined at its
    -- vertices only: a yard along it scores as a yard across open ground, so a slant onto it gains nothing.
    local dist, prev, entry, heap, closed = {}, {}, {}, {}, {}
    local function h(v) return math.sqrt((vx[v] - bx) ^ 2 + (vy[v] - by) ^ 2) end
    local function enter(v, cost, qx, qy, porch)
        if cost < limit and (not dist[v] or cost < dist[v]) then
            dist[v], entry[v], prev[v] = cost, { x = qx, y = qy, porch = porch }, nil
            push(heap, cost + h(v), v)
        end
    end
    -- Straight from A to vertex v, within `radius`; where blocked ground hides it, by way of one of A's porches.
    local function fromA(v, radius)
        local d = math.sqrt((ax - vx[v]) ^ 2 + (ay - vy[v]) ^ 2)
        if d > radius then return end
        local c = open(ax, ay, vx[v], vy[v])
        if c < INF or not porchA then enter(v, k * d + c, vx[v], vy[v]); return end
        for _, p in ipairs(porchA) do
            local cost = k * (p.d + math.sqrt((p.x - vx[v]) ^ 2 + (p.y - vy[v]) ^ 2))
            if cost < limit and (not dist[v] or cost < dist[v]) then
                cost = cost + open(p.x, p.y, vx[v], vy[v], true)
                if cost < INF then enter(v, cost, vx[v], vy[v], p) end
            end
        end
    end
    -- A near search (a spot's walk) joins only road and trail this close: trails run through all open ground, and every
    -- segment near costs a line test or two (hundreds of segments within MAX_SNAP, most of a search's time).
    local radius = near and self.NEAR_SNAP or self.MAX_SNAP
    if clear then radius = math.min(radius, straight) end
    for _, s in ipairs(segmentsNear(g, ax, ay, radius)) do
        local i, j = sa[s], sb[s]
        if trail[i] and trail[j] then
            for _, v in ipairs({ i, j }) do
                if not dist[v] then fromA(v, radius) end
            end
        else
            for pass = 1, 2 do
                local from, to = i, j
                if pass == 2 then from, to = j, i end
                local qx, qy, cost, along = join(k, ax, ay, vx[from], vy[from], vx[to], vy[to])
                local L = cost - k * math.sqrt((ax - qx) ^ 2 + (ay - qy) ^ 2)     -- road from the join to `to`
                local onto = k * math.sqrt((ax - qx) ^ 2 + (ay - qy) ^ 2)
                local wetIn = (onto < limit) and open(ax, ay, qx, qy) or INF
                if wetIn == INF then
                    -- The slant onto it is blocked: straight to the end it leads to, if that is clear.
                    fromA(to, radius)
                else
                    enter(to, cost + wetIn, qx, qy)
                    -- Left again on the same stretch, further along it towards `to`.
                    local ox, oy, _, outAlong = join(k, bx, by, vx[to], vy[to], vx[from], vy[from])
                    local segLen = along + L
                    local outFromStart = segLen - outAlong
                    if outFromStart > along then
                        local total = onto + wetIn + (outFromStart - along)
                            + k * math.sqrt((bx - ox) ^ 2 + (by - oy) ^ 2)
                        if total < best then total = total + open(ox, oy, bx, by) end
                        if total < best then
                            best, bestVia, bestExit, bestPorch = total, nil, nil, nil
                            bestPoints = { { x = qx, y = qy }, { x = ox, y = oy } }
                        end
                    end
                end
            end
        end
    end

    -- Along the road, A*: at each vertex, and part way along each road segment out of it, the way off to B is tried.
    -- A near search leaves the road or trail for B only this close to it: each try is a line test, and a near walk's
    -- last stretch across open ground is short anyway.
    local reach = near and self.NEAR_EXIT or INF
    while #heap > 0 do
        local f, u = pop(heap)
        if f >= best or f >= limit then break end
        if not closed[u] then
            closed[u] = true
            local du = dist[u]
            local hu = h(u)
            local off = hu <= reach and du + k * hu or INF
            if off < best then off = off + open(vx[u], vy[u], bx, by, drop[u]) end
            if off < best then best, bestVia, bestExit, bestPoints, bestPorch = off, u, nil, nil, nil end
            -- Blocked ground hides B from here: in by way of one of its porches.
            if porchB and hu <= math.min(reach, self.PORCH_REACH) and off >= INF then
                for _, p in ipairs(porchB) do
                    local c = du + k * (math.sqrt((vx[u] - p.x) ^ 2 + (vy[u] - p.y) ^ 2) + p.d)
                    if c < best then c = c + open(vx[u], vy[u], p.x, p.y, drop[u]) end
                    if c < best then best, bestVia, bestExit, bestPoints, bestPorch = c, u, nil, nil, p end
                end
            end
            local list = adj[u]
            local onTrail = trail[u]
            for n = 1, #list, 2 do
                local v, w = list[n], list[n + 1]
                if noFalls and fall[u] and fall[u][v] then
                    w = INF                                  -- RoadNet.noDrops: the fall isn't taken
                elseif onTrail and trail[v] then
                    w = k * w
                else
                    -- Leaving part way along the road u -> v.
                    local ox, oy, cost = join(k, bx, by, vx[v], vy[v], vx[u], vy[u])
                    if reach < INF and (ox - bx) ^ 2 + (oy - by) ^ 2 > reach * reach then cost = INF end
                    if du + cost < best then cost = cost + open(ox, oy, bx, by) end
                    if du + cost < best then
                        best, bestVia, bestExit, bestPoints, bestPorch = du + cost, u, { x = ox, y = oy }, nil, nil
                    end
                end
                local nd = du + w
                if not closed[v] and (not dist[v] or nd < dist[v]) and nd < best then
                    dist[v], prev[v], entry[v] = nd, u, nil
                    push(heap, nd + h(v), v)
                end
            end
            -- Across open ground onto another piece of road or trail (hopsFor).
            for _, hop in ipairs(hops[u] or EMPTY) do
                local v = hop[1]
                local nd = du + k * hop[2] + (water and extra * hop[3] or 0)
                if not closed[v] and (not dist[v] or nd < dist[v]) and nd < best then
                    dist[v], prev[v], entry[v] = nd, u, nil
                    push(heap, nd + h(v), v)
                end
            end
        end
    end
    if best >= limit then
        if direct == INF then return nil, straight, nil, true end
        -- Straight there, but swimming part of it: the straight line, timed with the swim, and nothing to draw.
        local swum = water and wetYards(water, ax, ay, bx, by) or 0
        if swum > 0 then return straight + (self.SWIM - 1) * swum, straight, {} end
        return nil, straight
    end
    -- What each stretch between two drawn points scored a yard (weights[i]: point i to i + 1): 1 along a road, k on a
    -- trail or a hop across open ground. tighten needs it to keep the scoring the search went by.
    local weights
    if bestPoints then
        weights = { 1 }                              -- on and off one stretch of road
    else
        local chain = {}
        local v = bestVia
        while v do
            table.insert(chain, 1, v)
            if entry[v] then break end
            v = prev[v]
        end
        local function roadBetween(u, w)
            if trail[u] and trail[w] then return false end
            local list = adj[u]
            for n = 1, #list, 2 do
                if list[n] == w then return true end
            end
            return false                             -- a hop
        end
        local e = entry[chain[1]]
        bestPoints, weights = { { x = e.x, y = e.y } }, {}
        if e.porch then                              -- out by one of A's porches: across open ground from it
            bestPoints, weights = { { x = e.porch.x, y = e.porch.y }, bestPoints[1] }, { k }
        end
        for i, c in ipairs(chain) do
            local e = bestPoints[#bestPoints]
            if not (e.x == vx[c] and e.y == vy[c]) then
                -- Into the chain's first vertex from where the road was joined: along that road (or trail).
                local w = (i == 1) and (trail[c] and k or 1) or (roadBetween(chain[i - 1], c) and 1 or k)
                weights[#bestPoints] = w
                -- Down a drop: its top is where to step off (drop: the fall in yards), for the map and the arrow.
                local onto = i > 1 and fall[chain[i - 1]] and fall[chain[i - 1]][c]
                if onto then bestPoints[#bestPoints].drop = onto end
                bestPoints[#bestPoints + 1] = { x = vx[c], y = vy[c] }
            end
        end
        if bestExit then
            weights[#bestPoints] = 1                 -- left part way along a road
            bestPoints[#bestPoints + 1] = bestExit
        end
        if bestPorch then
            weights[#bestPoints] = k                 -- in by one of B's porches
            bestPoints[#bestPoints + 1] = { x = bestPorch.x, y = bestPorch.y }
        end
    end
    bestPoints = tighten(blocked, water, k, ax, ay, bx, by, bestPoints, weights)
    local length, px, py = 0, ax, ay
    for _, p in ipairs(bestPoints) do
        length = length + math.sqrt((p.x - px) ^ 2 + (p.y - py) ^ 2)
        px, py = p.x, p.y
    end
    length = length + math.sqrt((bx - px) ^ 2 + (by - py) ^ 2)
    -- The stretches onto and off the road may be swum in part: timed slower.
    if water then
        local first, last = bestPoints[1], bestPoints[#bestPoints]
        local swum = wetYards(water, ax, ay, first.x, first.y) + wetYards(water, last.x, last.y, bx, by)
        length = length + (self.SWIM - 1) * swum
    end
    return length, straight, bestPoints
end

-- Porches: where a place stands with blocked ground close round it (a corpse or a waypoint behind a rock, a tree or a
-- bank the cells caught), no road or trail may have a clear line to it, and a walk there had no way at all, even with
-- open ground a few yards to one side (Swamp of Sorrows 64, 10, below the Riverglades border, seen in game
-- 2026-12-12: the route went up to the Redridge border and back down to reach a place beside the way it came). So
-- when the search finds no way, it is tried again with each end's porches: the farthest open point, up to PORCH yards
-- out, along each of PORCH_RAYS lines out from it, across open ground only (past END_SLACK of blocked ground under the
-- place itself). The way may then go in (or out) by one of them. A porch only sees round blocked ground, never across
-- it, so a place walled in stays without a way. Tried from road and trail within PORCH_REACH yards of the place, and
-- only for an end with blocked ground within PORCH yards of it (a goal in a valley ringed by far mountains isn't
-- searched twice).
RoadNet.PORCH = 60
RoadNet.PORCH_MIN = 8
RoadNet.PORCH_RAYS = 16
RoadNet.PORCH_REACH = 400

local function porches(blocked, x, y)
    if not blocked then return nil end
    local cell, origin = blocked.cell, blocked.origin
    local step = cell / 2
    local out, hidden
    for i = 0, RoadNet.PORCH_RAYS - 1 do
        local a = 2 * math.pi * i / RoadNet.PORCH_RAYS
        local dx, dy = math.cos(a), math.sin(a)
        local last
        local t = step
        while t <= RoadNet.PORCH do
            local px, py = x + dx * t, y + dy * t
            if blockedCell(blocked, floor((origin - px) / cell), floor((origin - py) / cell)) then
                if t > RoadNet.END_SLACK then hidden = true; break end
            else
                last = t
            end
            t = t + step
        end
        if last and last >= RoadNet.PORCH_MIN then
            local px, py = x + dx * last, y + dy * last
            if not crosses(blocked, x, y, px, py, nil, 0) then
                out = out or {}
                out[#out + 1] = { x = px, y = py, d = last }
            end
        end
    end
    return hidden and out or nil                      -- nothing close round it: porches would see no more than it does
end

route = function(self, continent, ax, ay, bx, by, k, near)
    local length, straight, points, noWay = search(self, continent, ax, ay, bx, by, k, near)
    if not noWay or type(continent) == "string" then return length, straight, points, noWay end
    local blocked = blockedFor(continent)
    local porchA, porchB = porches(blocked, ax, ay), porches(blocked, bx, by)
    if not (porchA or porchB) then return length, straight, points, noWay end
    local l2, s2, p2, n2 = search(self, continent, ax, ay, bx, by, k, near, porchA, porchB)
    if l2 then return l2, s2, p2, n2 end
    return length, straight, points, noWay
end

-- The same between two places (nodes, or route points { mapID, x, y }), through their world positions.
-- Places the terrain's roads have nothing to do with: a capital's own map (its streets are buildings, not painted
-- road, and Undercity lies under Tirisfal's roads), and indoors. A capital on a zone's map (Dalaran, with an `area`)
-- is just part of that zone. A capital's walks go by its own streets where they have been drawn (CityPaths.lua);
-- otherwise they keep the measured city factors (PathFactors.lua).
local function containerOf(place)
    local World = addon.World
    if place.floorContainer then return place.floorContainer end          -- the player, on a level (Floor.lua)
    return place.id and World and World.GetNodeContainer and World:GetNodeContainer(place.id) or nil
end

local function indoors(place)
    local container = containerOf(place)
    return container and addon.World:GetFlag(container, "indoor") and true or false
end

-- A place on a city's map its streets aren't for (CityPathsSkip: Undercity's ruins, drawn above its streets).
local function skipsStreets(place)
    local container = containerOf(place)
    return container and addon.CityPathsSkip and addon.CityPathsSkip[container.path] or false
end

local function offRoads(place)
    for _, city in pairs(addon.Cities or {}) do
        if city.mapID == place.mapID and not city.area then return true end
    end
    return indoors(place)
end

-- `k`: OFFROAD to choose with (the player's setting when nil). A walk with both ends on a capital's map goes by its
-- streets (when drawn); one with an end in a city, otherwise, or indoors, has none. Returns the way's length, the
-- straight line's, the points to draw, the continent, and drawOnly: true when the way is only to draw (a measured
-- city's streets), not to time the walk by.
function RoadNet:Between(a, b, k, near)
    if indoors(a) or indoors(b) then return nil end
    local key
    local streets = a.mapID and a.mapID == b.mapID and addon.CityPaths and addon.CityPaths[a.mapID]
        and not skipsStreets(a) and not skipsStreets(b)
    if streets then
        key = "city:" .. a.mapID
    elseif offRoads(a) or offRoads(b) then
        -- A capital's place to one outside it (Darnassus to Rut'theran below the tree, on Teldrassil's map): no roads,
        -- but no way either where blocked ground stands between them. Two places on a capital's own map are left be:
        -- its map isn't the ground they stand on (Undercity, under the ruins).
        if offRoads(a) ~= offRoads(b) and not (indoors(a) or indoors(b)) then
            local ax, ay, ac = addon.TravelGraph.WorldPosition(a)
            local bx, by, bc = addon.TravelGraph.WorldPosition(b)
            if ax and bx and ac ~= nil and ac == bc and crosses(blockedFor(ac), ax, ay, bx, by) then
                return nil, math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2), nil, ac, false, true
            end
        end
        return nil
    end
    local ax, ay, ac = addon.TravelGraph.WorldPosition(a)
    local bx, by, bc = addon.TravelGraph.WorldPosition(b)
    if not (ax and bx) or ac == nil or ac ~= bc then return nil end
    local cost, straight, points, noWay = self:Route(key or ac, ax, ay, bx, by, k, near)
    -- A city whose walking was measured in game (PathFactors.lua) keeps that for its walking times: its streets are
    -- flat lines, and real city walking (stairs, ramps, corners) measured well above their length. They are drawn.
    local drawOnly = key ~= nil and addon.PathFactors and addon.PathFactors[a.mapID] ~= nil or false
    if cost then return cost, straight, points, ac, drawOnly end
    if noWay then return nil, straight, nil, ac, false, true end
end

-- Whether blocked ground (Blocked.lua) stands between two places with no way round it, on foot: the walk between
-- them has no way. False when they can't be measured (other continents, indoors, a capital's own map).
function RoadNet:NoWay(a, b, k)
    return select(6, self:Between(a, b, k)) == true
end

-- The places a walk goes by: its path without the nodes it only passes on open ground (one container before, at and
-- after them). The route search picks such a node when two separately worked-out ways through it come a few yards
-- under the one way past it (Hillsbrad's herbalism trainer, between the Arathi and Alterac borders); walked through,
-- it is a dog-leg on the map. Kept: the ends, and any place where the ground changes (a border, a gate, indoors, a
-- spot that isn't a node). A capital with drawn streets counts as open ground between two places on its own map: the
-- player at Stormwind's Trade District, routed to the Mage Quarter's tailoring trainer by way of the bank (a few yards
-- under the way past it), was drawn up the main street, down the bank's dead-end alley and back (2026-12-08).
function RoadNet:Waypoints(path)
    if not (path and #path > 2) then return path end
    local out = { path[1] }
    for i = 2, #path - 1 do
        local c = containerOf(path[i])
        local p = path[i]
        local streets = addon.CityPaths and addon.CityPaths[p.mapID] and not skipsStreets(p)
            and out[#out].mapID == p.mapID and path[i + 1].mapID == p.mapID
        local open = c and not addon.World:GetFlag(c, "indoor") and (streets or not offRoads(p))
        -- The walk's end may be a spot that isn't a node (a waypoint): a walk only reaches one from a node of the
        -- container it lies in, so it counts as in this one (Light's Hope's flight master, on the way to a waypoint).
        -- Its start likewise (where the player stands): a walk from a spot only goes to nodes of the spot's container.
        local after = containerOf(path[i + 1])
        if after == nil and i + 1 == #path then after = c end
        local before = containerOf(out[#out])
        if before == nil and #out == 1 and not addon.World:GetNode(out[1].id or "") then before = c end
        if not (open and before == c and after == c) then out[#out + 1] = path[i] end
    end
    out[#out + 1] = path[#path]
    return out
end

-- The points to draw a walk through, with the road's way put in between each two: the path's own points stay
-- (they are where the step starts, turns and ends; less those it only passes, Waypoints), and the road's are
-- { world = { x, y, continent } }.
function RoadNet:Expand(path)
    if not (addon.RoadData and path and #path >= 2) then return path end
    path = self:Waypoints(path)
    local out = { path[1] }
    for i = 2, #path do
        local _, _, points, continent = self:Between(path[i - 1], path[i])
        if points then
            for _, p in ipairs(points) do
                out[#out + 1] = { world = { x = p.x, y = p.y, continent = continent }, drop = p.drop }
            end
        end
        out[#out + 1] = path[i]
    end
    return out
end
