-- Roads (RoadNet.lua): the way along the road between two points, when it is worth taking; walks drawn along it
-- (MapRoute:DrawnPath); walks priced by it in a geometry dump; and each map's factor from its roads.
local RoadNet, TravelGraph, MapRoute = addon.RoadNet, addon.TravelGraph, addon.MapRoute
local shipped = addon.RoadData
check(shipped and shipped[0] and shipped[1] and #shipped[0] > 100 and #shipped[1] > 100 and shipped[2991] and #shipped[2991] > 0,
    "Forever ships roads for Eastern Kingdoms, Kalimdor and Zephras Isle")

-- A small made-up network on continent 7: an L from (0,0) east to (1000,0) and north to (1000,1000), and a spur
-- from the corner on east to (2000,0).
addon.RoadData = { [7] = {
    { 0, 0, 1000, 0 },
    { 1000, 0, 1000, 1000 },
    { 1000, 0, 2000, 0 },
} }
RoadNet:Reset()
local function near(a, b, tol) return a and b and math.abs(a - b) <= (tol or 1e-6) end

-- The two route modes: Safest scores open ground 2.4 yards of road, Fastest 1.1; Safest unless chosen.
check(addon.Options:Get("routeMode") == "safest" and RoadNet:Mode() == "safest" and RoadNet:Offroad() == 2.4
    and RoadNet:Offroad("fastest") == 1.1 and RoadNet:DefaultOffroad() == 2.4, "Safest scores open ground 2.4, Fastest 1.1")
addon.Options:Set("routeMode", "nonsense")
check(addon.Options:Get("routeMode") == "safest", "the setting is one of the two")
-- The made-up network's checks below are worked out at 1.8 a yard (the old middle setting): Safest stands in for it.
local SAFEST = RoadNet.MODES.safest
RoadNet.MODES.safest = 1.8

-- Choosing the way, open ground scores OFFROAD (1.8) a yard of road. A goal off to the side of the spur is walked to
-- along the road, leaving it at the best slant, not square on: (distance from the road) / sqrt(1.8^2 - 1) short of
-- the foot. What comes back is the walk's real length: on, along, off.
local r = 1 / math.sqrt(1.8 ^ 2 - 1)
local road, straight, points = RoadNet:Route(7, 0, -10, 1500, 400)
local exitX = 1500 - 400 * r
local expect = math.sqrt((10 * r) ^ 2 + 100) + (exitX - 10 * r) + math.sqrt((400 * r) ^ 2 + 400 ^ 2)
check(road and near(road, expect, 0.01), ("along the road, then across: %s vs %.1f"):format(tostring(road), expect))
check(near(straight, math.sqrt(1500 ^ 2 + 410 ^ 2)), "the straight line is known too")
check(#points == 3 and near(points[1].x, 10 * r) and points[1].y == 0 and points[2].x == 1000 and points[2].y == 0
    and near(points[3].x, exitX) and points[3].y == 0, "joins at a slant, follows the road, leaves before the foot")

-- Round a right angle (the road 1.41 times the straight line): the road, as Westfall's through Sentinel Hill.
road, straight, points = RoadNet:Route(7, 0, -10, 1010, 1000)
check(road and #points == 3 and points[2].x == 1000 and points[2].y == 0 and near(points[3].y, 1000 - 10 * r)
    and near(road, 2 * math.sqrt((10 * r) ^ 2 + 100) + 2000 - 20 * r, 0.01), "a goal round a corner goes by the road")
-- Both ends beside one stretch: on, along, off, without reaching either end of it.
road, straight, points = RoadNet:Route(7, 100, 5, 900, 5)
check(near(road, 2 * math.sqrt((5 * r) ^ 2 + 25) + 800 - 10 * r, 0.01) and #points == 2
    and near(points[1].x, 100 + 5 * r) and near(points[2].x, 900 - 5 * r), "along one stretch: " .. tostring(road))
-- No road near, a walk too short to bother with, a continent with no roads.
check(RoadNet:Route(7, 5000, 5000, 6000, 5000) == nil, "no road near")
check(RoadNet:Route(7, 100, 0, 130, 0) == nil, "a walk of a few yards is straight")
check(RoadNet:Route(8, 0, 0, 1000, 0) == nil, "no roads on a continent without data")
-- Along two lines that meet: the corner is passed through.
road = RoadNet:Route(7, 200, 0, 1800, 0)
check(near(road, 1600), "straight along two lines that meet: " .. tostring(road))
check(near((RoadNet:Nearest(7, 500, 30)), 30), "the nearest road is 30 yd off")
-- A route is kept: asked again (a plan times a walk, then the map draws it) it is the same answer, not worked out
-- again; by k too, and a walk with no road is kept as such. Reset forgets them.
do
    local _, _, first = RoadNet:Route(7, 0, -10, 1500, 400)
    local len2, _, again = RoadNet:Route(7, 0, -10, 1500, 400)
    check(again == first and near(len2, expect, 0.01), "the same walk again is the kept answer")
    local _, _, otherK = RoadNet:Route(7, 0, -10, 1500, 400, 1.25)
    check(otherK ~= first, "another k is its own route")
    check(RoadNet:Route(7, 5000, 5000, 6000, 5000) == nil, "no road, kept as none")
    RoadNet:Reset()
    local _, _, fresh = RoadNet:Route(7, 0, -10, 1500, 400)
    check(fresh ~= first, "Reset forgets kept routes")
end

-- Big water (RoadWater, a hand-drawn shore): a lake inside the L, x and y 200 to 800, and a pond out east. Across
-- it a yard scores WATER (3) times open ground, and takes SWIM (1.5) times as long.
do
    local shippedWater = addon.RoadWater
    addon.RoadWater = { [7] = { { 200, 200, 800, 200, 800, 800, 200, 800 }, { 4900, 4900, 5100, 4900, 5100, 5100, 4900, 5100 } } }
    RoadNet:Reset()
    check(near(RoadNet:WetYards(7, 0, 500, 1000, 500), 600), "600 yd of the line across the lake is water")
    check(near(RoadNet:WetYards(7, 500, 500, 1000, 500), 300), "from the middle: 300 yd")
    check(RoadNet:WetYards(7, 0, 900, 1000, 900) == 0, "past the shore, none")
    -- From the lake's far side to the road's corner arm: without the lake straight across (1000 yd, scoring 1800)
    -- beats the road round; with it the walk goes onto the bottom road, round the corner and up.
    addon.RoadWater = { [7] = {} }
    RoadNet:Reset()
    check(RoadNet:Route(7, 0, 500, 1000, 500) == nil, "no lake: straight across")
    addon.RoadWater = { [7] = { { 200, 200, 800, 200, 800, 800, 200, 800 } } }
    RoadNet:Reset()
    local around, straight, points = RoadNet:Route(7, 0, 500, 1000, 500)
    check(around and straight == 1000 and #points >= 2 and points[#points].x == 1000,
        "the lake sends it round by the road: " .. tostring(around))
    check(around < 1000 * 1.5 + 600 * 0.5 + 1000, "timed by its real length: " .. tostring(around))
    -- No road near enough: straight across, swimming, timed slower, nothing to draw.
    addon.RoadWater = { [7] = { { 4900, 4900, 5100, 4900, 5100, 5100, 4900, 5100 } } }
    RoadNet:Reset()
    local swim, flat, none = RoadNet:Route(7, 4500, 5000, 5500, 5000)
    check(near(swim, 1000 + 0.5 * 200) and flat == 1000 and #none == 0, "swum straight: " .. tostring(swim))
    addon.RoadWater = shippedWater
    RoadNet:Reset()
end

-- Blocked ground (RoadBlocked, rows of cells from the terrain and its models): a wall. Made up here with 10-yd cells
-- from origin 10000: row r is x from 10000 - 10r down, column c is y from 10000 - 10c down.
local DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
local function num(v)
    local s = ""
    while v >= 32 do s = s .. DIGITS:sub(33 + v % 32, 33 + v % 32); v = math.floor(v / 32) end
    return s .. DIGITS:sub(v + 1, v + 1)
end
-- Boxes of blocked cells: { x from, x to, y from, y to } (x and y in (from, to]), on the given continents.
local function blockedRows(boxes)
    local rows, r0, r1 = {}, math.huge, -math.huge
    local runs = {}
    for _, b in ipairs(boxes) do
        for r = (10000 - b[2]) / 10, (10000 - b[1]) / 10 - 1 do
            runs[r] = runs[r] or {}
            table.insert(runs[r], { (10000 - b[4]) / 10, (b[4] - b[3]) / 10 })
            r0, r1 = math.min(r0, r), math.max(r1, r)
        end
    end
    for r = r0, r1 do
        local s, prev = "", 0
        table.sort(runs[r] or {}, function(a, b) return a[1] < b[1] end)
        for _, run in ipairs(runs[r] or {}) do s = s .. num(run[1] - prev) .. num(run[2]); prev = run[1] + run[2] end
        rows[#rows + 1] = s
    end
    rows.r0 = r0
    return rows
end
local function grid(boxes, continents)
    local out = { cell = 10, origin = 10000 }
    for _, c in ipairs(continents or { 7 }) do out[c] = blockedRows(boxes) end
    return out
end
do
    local shippedBlocked, shippedTrails = addon.RoadBlocked, addon.RoadTrails
    addon.RoadTrails = nil
    -- A box north of the bottom road, x 400 to 600 and y 100 to 300, and a second one in the same rows far off at
    -- y 2000 to 2100 (two runs in a row).
    addon.RoadBlocked = grid({ { 400, 600, 100, 300 }, { 400, 600, 2000, 2100 } })
    RoadNet:Reset()
    check(RoadNet:BlockedAt(7, 500, 200) and RoadNet:BlockedAt(7, 500, 2050), "inside each box is blocked")
    check(not RoadNet:BlockedAt(7, 500, 50) and not RoadNet:BlockedAt(7, 500, 1000) and not RoadNet:BlockedAt(7, 700, 200),
        "beside and between them isn't")
    check(RoadNet:Crosses(7, 500, -500, 500, 500), "a line through the box crosses it")
    check(RoadNet:Crosses(7, 500, 1000, 500, 3000), "and through the second run of its rows")
    check(not RoadNet:Crosses(7, 300, -500, 300, 500), "beside it, not")
    check(not RoadNet:Crosses(7, 500, 105, 500, -500), "a line starting just inside its edge (END_SLACK) gets out")
    check(not RoadNet:Crosses(8, 500, -500, 500, 500), "a continent with none blocks nothing")
    -- Up from below the road to above the box: straight with no box; with it, along the road and round the box.
    addon.RoadBlocked = nil
    RoadNet:Reset()
    check(RoadNet:Route(7, 500, -100, 500, 400) == nil, "nothing in the way: straight up")
    addon.RoadBlocked = grid({ { 400, 600, 100, 300 } })
    RoadNet:Reset()
    local round, straight, points, noWay = RoadNet:Route(7, 500, -100, 500, 400)
    check(round and straight == 500 and #points >= 2 and not noWay, "the box sends it by the road: " .. tostring(round))
    local px, py, through = 500, -100, false
    for _, p in ipairs(points or {}) do
        if RoadNet:Crosses(7, px, py, p.x, p.y) then through = true end
        px, py = p.x, p.y
    end
    check(not through and not RoadNet:Crosses(7, px, py, 500, 400), "and never through it")
    -- A way round longer than the search's bound (MAX_DETOUR straight lines and DETOUR_EXTRA yards) isn't looked for:
    -- the walk has no way.
    local cap, extra = RoadNet.MAX_DETOUR, RoadNet.DETOUR_EXTRA
    RoadNet.MAX_DETOUR, RoadNet.DETOUR_EXTRA = 1.2, 0
    RoadNet:ClearRoutes()
    local none, flat, nothing, blocked = RoadNet:Route(7, 500, -100, 500, 400)
    check(none == nil and flat == 500 and nothing == nil and blocked == true, "past the bound: no way")
    RoadNet.MAX_DETOUR, RoadNet.DETOUR_EXTRA = cap, extra
    RoadNet:ClearRoutes()
    -- Walled in: a ring round the goal, no road through it.
    addon.RoadBlocked = grid({ { 4800, 5200, 4800, 4850 }, { 4800, 5200, 5150, 5200 }, { 4800, 4850, 4850, 5150 },
        { 5150, 5200, 4850, 5150 } })
    RoadNet:Reset()
    check(select(4, RoadNet:Route(7, 4500, 5000, 5000, 5000)) == true, "a goal walled in has no way")
    check(select(4, RoadNet:Route(8, 4500, 5000, 5000, 5000)) == nil, "a continent with no roads and nothing blocked: straight")

    -- Trails (RoadTrails): the middle lines of open ground, joined into the road graph. With no road at all (continent
    -- 9 has none), the box above leaves no way up; a trail round its east side makes one. Cells as (row, column),
    -- then steps zigzagged: (505, -45), (705, -45), (705, 355), (505, 355).
    addon.RoadData[9] = {}
    addon.RoadBlocked = grid({ { 400, 600, 100, 300 } }, { 9 })
    RoadNet:Reset()
    check(select(4, RoadNet:Route(9, 500, -100, 500, 400)) == true, "no road and no trail round the box: no way")
    addon.RoadTrails = { [9] = { num(949) .. num(1004) .. num(39) .. num(0) .. num(0) .. num(79) .. num(40) .. num(0) } }
    RoadNet:Reset()
    local len, _, trailPoints = RoadNet:Route(9, 500, -100, 500, 400)
    local east = false
    for _, p in ipairs(trailPoints or {}) do if p.x == 705 and p.y == 355 then east = true end end
    check(len and len < 1000 and east, "the trail goes round it: " .. tostring(len))
    -- ...and the drawn way is pulled tight: it cuts the trail's corners where nothing is in the way (A to the corner
    -- at (705, -45) is clear of the box), but no straight line in it goes through the box.
    check(#trailPoints < 4, "the trail's corners that can be cut are: " .. #trailPoints)
    do
        local px, py, through = 500, -100, false
        for _, p in ipairs(trailPoints) do
            if RoadNet:Crosses(9, px, py, p.x, p.y) then through = true end
            px, py = p.x, p.y
        end
        check(not through and not RoadNet:Crosses(9, px, py, 500, 400), "the tightened way still goes round the box")
    end

    -- Tighten on its own. A staircase of 10 yd steps (a trail, scored k a yard) round the box's east side, from
    -- below it to above it: pulled tight, it keeps only the corners the box needs, and gets shorter.
    local stairs, weights = {}, {}
    local x, y = 500, -100
    local function add(nx, ny) x, y = nx, ny; stairs[#stairs + 1] = { x = x, y = y } end
    while x < 650 do add(x + 10, y); add(x, y + 10) end      -- up and east, stepping
    while y < 350 do add(x, y + 10) end                       -- along the box's side
    while x > 500 do add(x - 10, y); add(x, y + 10) end       -- up and west, stepping
    for i = 1, #stairs - 1 do weights[i] = 1.1 end
    local function length(pts, ax, ay, bx, by)
        local total, px2, py2 = 0, ax, ay
        for _, p in ipairs(pts) do total = total + math.sqrt((p.x - px2) ^ 2 + (p.y - py2) ^ 2); px2, py2 = p.x, p.y end
        return total + math.sqrt((bx - px2) ^ 2 + (by - py2) ^ 2)
    end
    local tight = RoadNet:Tighten(9, 1.1, 500, -100, x, y, stairs, weights)
    check(#tight >= 1 and #tight <= 4 and length(tight, 500, -100, x, y) < length(stairs, 500, -100, x, y) - 50,
        ("the staircase is pulled tight: %d points to %d"):format(#stairs, #tight))
    do
        local px, py, through = 500, -100, false
        for _, p in ipairs(tight) do
            if RoadNet:Crosses(9, px, py, p.x, p.y, 0, 0) then through = true end
            px, py = p.x, p.y
        end
        check(not through, "and none of it goes through the box")
    end
    -- A road's corner: Safest (2.4) keeps it, as the search would; Fastest (1.1) cuts it.
    local bend = { { x = 0, y = 0 }, { x = 1000, y = 0 }, { x = 1000, y = 1000 } }
    local kept = RoadNet:Tighten(8, 2.4, 0, -10, 1010, 1000, bend, { 1, 1 })
    check(#kept == 3, "Safest keeps to the road round its corner: " .. #kept)
    local cut = RoadNet:Tighten(8, 1.1, 0, -10, 1010, 1000, bend, { 1, 1 })
    check(#cut < 3, "Fastest cuts it: " .. #cut)

    -- Drops (RoadDrops): a cliff, two cells of blocked ground from x 400 to 420 right across continent 9, a trail along
    -- its top (x 505) and one along its foot (x 305), each with a point at y -5, and one drop from the top's edge
    -- (row 957, column 1000: x 425, y -5) three rows down to its foot (x 395), a fall of 8 yd. Down is the drop; up
    -- has no way.
    addon.RoadBlocked = grid({ { 400, 420, -3000, 3000 } }, { 9 })
    addon.RoadTrails = { [9] = {
        num(949) .. num(1030) .. num(0) .. num(59) .. num(0) .. num(59),
        num(969) .. num(1030) .. num(0) .. num(59) .. num(0) .. num(59),
    } }
    addon.RoadDrops = nil
    RoadNet:Reset()
    check(select(4, RoadNet:Route(9, 600, -5, 200, -5)) == true, "no drop: no way down the cliff")
    -- The drop's string: its fall, 2 cells up to its top, then the cells: the top trail's point (949, 1000), the top,
    -- the foot, the foot trail's point (969, 1000).
    addon.RoadDrops = { [9] = { num(8) .. num(2) .. num(949) .. num(1000) .. num(16) .. num(0) .. num(6) .. num(0)
        .. num(18) .. num(0) } }
    RoadNet:Reset()
    local downLen, _, downPoints, downNoWay = RoadNet:Route(9, 600, -5, 200, -5)
    local dropAt
    for _, p in ipairs(downPoints or {}) do if p.drop then dropAt = p end end
    check(downLen and not downNoWay and downLen < 450, "with it, down the cliff by the drop: " .. tostring(downLen))
    check(dropAt and dropAt.drop == 8 and dropAt.x == 425 and dropAt.y == -5,
        "and the drop's top is marked, with its fall: " .. tostring(dropAt and dropAt.drop))
    check(select(4, RoadNet:Route(9, 200, -5, 600, -5)) == true, "but up it there is still no way")
    check(select(4, RoadNet:Route(9, 390, -5, 600, -5)) == true, "not even from right under the drop's foot")
    RoadNet.noDrops = true                                   -- as dump_geometry prices a walk without them
    check(select(4, RoadNet:Route(9, 600, -5, 200, -5)) == true, "noDrops: the way down as if there were none")
    RoadNet.noDrops = nil
    check(RoadNet:Route(9, 600, -5, 200, -5) == downLen, "and with drops again, the drop")
    addon.RoadDrops = nil
    addon.RoadData[9] = nil
    addon.RoadBlocked, addon.RoadTrails = shippedBlocked, shippedTrails
    RoadNet:Reset()
end

-- Two places, through their world positions (stubbed here: x, y as given, all on continent 7).
local realWorld = TravelGraph.WorldPosition
TravelGraph.WorldPosition = function(p) return p.wx, p.wy, p.continent end
local A = { wx = 0, wy = -10, continent = 7 }
local B = { wx = 1500, wy = 400, continent = 7 }
road = RoadNet:Between(A, B)
check(near(road, expect, 0.01), "between two places")
check(RoadNet:Between(A, { wx = 1010, wy = 1000, continent = 9 }) == nil, "not between two continents")
-- No roads in a capital on its own map (Undercity lies under Tirisfal's), but Dalaran is part of Alterac's map.
check(RoadNet:Between({ wx = 0, wy = -10, continent = 7, mapID = 1458 }, B) == nil, "no roads in Undercity")
check(RoadNet:Between(A, { wx = 1500, wy = 400, continent = 7, mapID = 1453 }) == nil, "nor into Stormwind")
check(RoadNet:Between({ wx = 0, wy = -10, continent = 7, mapID = 1416 }, B), "Alterac's roads, Dalaran and all")

-- A capital's own streets (CityPaths.lua): Stormwind's are drawn. A made-up city on map 9999, placed into the world
-- at 1000 yd a map unit, right on top of the terrain roads above: its walks go by its streets, never those roads.
check(addon.CityPaths and addon.CityPaths[1453] and #addon.CityPaths[1453] > 50, "Stormwind's streets ship")
do
    local shippedCities, stub = addon.CityPaths, TravelGraph.WorldPosition
    local streets = { { 0.1, 0.5, 0.9, 0.5 }, { 0.9, 0.5, 0.9, 0.1 } }
    addon.CityPaths = { [9999] = streets, [1453] = streets }
    TravelGraph.WorldPosition = function(p)
        if p.mapID == 9999 or p.mapID == 1453 then return p.x * 1000, p.y * 1000, 7 end
        return stub(p)
    end
    RoadNet:Reset()
    local inA = { mapID = 9999, x = 0.1, y = 0.52 }
    local inB = { mapID = 9999, x = 0.88, y = 0.1 }
    local len, straight, points, continent = RoadNet:Between(inA, inB)
    check(len and continent == 7 and #points == 3 and points[2].x == 900 and points[2].y == 500,
        "a walk in the city goes by its streets, round the corner")
    check(points[1].x == 100 and points[1].y == 500 and points[3].x == 900 and points[3].y == 100,
        "joining the street nearest each end, not the terrain road at y 0")
    -- Streets only: the two ends of a U are close across its gap (a harbour wall, say), but the walk goes round it.
    addon.CityPaths[9999] = { { 0.1, 0.5, 0.9, 0.5 }, { 0.9, 0.5, 0.9, 0.9 }, { 0.9, 0.9, 0.2, 0.9 } }
    RoadNet:Reset()
    local uLen, uStraight, uPoints = RoadNet:Between({ mapID = 9999, x = 0.1, y = 0.52 }, { mapID = 9999, x = 0.2, y = 0.88 })
    check(uLen and near(uLen, 20 + 800 + 400 + 700 + 20, 1e-6) and #uPoints == 4 and uPoints[2].x == 900 and uPoints[3].y == 900,
        ("round the U by its streets, not across the gap: %s yd for a %.0f yd straight line"):format(tostring(uLen), uStraight or 0))
    addon.Options:Set("routeMode", "fastest")
    check(near(RoadNet:Between({ mapID = 9999, x = 0.1, y = 0.52 }, { mapID = 9999, x = 0.2, y = 0.88 }), uLen, 1e-6),
        "the route mode doesn't change a city's walk")
    addon.Options:Set("routeMode", "safest")
    addon.CityPaths[9999] = streets
    RoadNet:Reset()
    -- An unmeasured city's streets time its walks; a measured one's (Stormwind, PathFactors.lua) are only drawn.
    local _, _, _, _, drawOnly = RoadNet:Between(inA, inB)
    check(drawOnly == false, "an unmeasured city is timed by its streets")
    local swLen, _, swPoints, _, swDrawOnly = RoadNet:Between({ mapID = 1453, x = 0.1, y = 0.52 }, { mapID = 1453, x = 0.88, y = 0.1 })
    check(swLen and #swPoints == 3 and swDrawOnly == true, "Stormwind's streets are drawn, its measured walking kept")
    -- Without drawn streets, a capital's walks still have none.
    check(RoadNet:Between({ wx = 0, wy = 0, continent = 7, mapID = 1458 }, { wx = 900, wy = 900, continent = 7, mapID = 1458 }) == nil,
        "Undercity has no streets drawn yet: none")
    addon.CityPaths, TravelGraph.WorldPosition = shippedCities, stub
    RoadNet:Reset()
end

-- A walk drawn along the road: its own points stay, the road's go between them as world points.
local expanded = RoadNet:Expand({ A, B })
check(#expanded == 5 and expanded[1] == A and expanded[5] == B and expanded[3].world.x == 1000
    and expanded[3].world.continent == 7, "a walk's path gets the road's way in between")
local step = { method = "walk", path = { A, B } }
local drawn = MapRoute:DrawnPath(step)
check(#drawn == 5 and MapRoute:DrawnPath(step) == drawn, "drawn along the road, worked out once")
step.path[#step.path + 1] = { wx = 1010, wy = 1200, continent = 7 }
check(MapRoute:DrawnPath(step) ~= drawn, "worked out again when the walk's path grows")
local flight = { method = "taxi", path = { A, B } }
check(MapRoute:DrawnPath(flight) == flight.path, "a flight is drawn as it is")

-- The player's route mode. The way round the corner (the road 1.41 times the straight line) is straight across when
-- Fastest, by the road when Safest.
local corner = { wx = 1010, wy = 1000, continent = 7 }
addon.Options:Set("routeMode", "fastest")
check(RoadNet:Offroad() == 1.1 and RoadNet:Between(A, corner) == nil, "Fastest: straight round the corner")
addon.Options:Set("routeMode", "safest")
check(RoadNet:Between(A, corner), "Safest: round by the road")
-- A walk drawn in one mode is drawn again in the other.
local walk = { method = "walk", path = { A, corner } }
addon.Options:Set("routeMode", "fastest")
local across = MapRoute:DrawnPath(walk)
addon.Options:Set("routeMode", "safest")
local byRoad = MapRoute:DrawnPath(walk)
check(#across == 2 and #byRoad > 2, "changing the mode redraws the walk: " .. #across .. " then " .. #byRoad)
-- A mode can be asked for by name, whatever the player's.
addon.Options:Set("routeMode", "fastest")
check(RoadNet:Between(A, corner, RoadNet:Offroad("safest")), "a mode passed in is the one used")
addon.Options:Set("routeMode", "safest")

-- Placing a road point on the map goes through the world, not a map of its own.
do
    local realMap = C_Map
    C_Map = { GetMapPosFromWorldPos = function(continent, world, mapID)
        return mapID, CreateVector2D(world.x / 10000, world.y / 10000)
    end }
    local x, y = addon.Navigation.MapPoint({ world = { x = 1000, y = 2000, continent = 7 } }, 1429)
    check(near(x, 0.1) and near(y, 0.2), "a world point is placed through GetMapPosFromWorldPos")
    C_Map = realMap
end

-- A geometry dump prices a walk by its road, and notes the ratio for its map.
useTestDistances()
addon.World:Build()
local geometry = TravelGraph:BuildFreshGeometry()
local a, b, plain
for from, list in pairs(geometry) do
    for _, e in ipairs(list) do
        local na, nb = addon.World:GetNode(from), addon.World:GetNode(e[1])
        if e[3] == "walk" and na and nb and na.mapID == nb.mapID and TravelGraph.DistanceProvider(na, nb) > 300 then
            a, b, plain = na, nb, e[2]
            break
        end
    end
    if a then break end
end
check(a and b, "two walkable places on one map")
-- Their world positions in the test's yards, and a road between them with a kink in it: 1.2 times as long.
TravelGraph.WorldPosition = function(p)
    if p.wx then return p.wx, p.wy, p.continent end
    return p.x * 2500, p.y * 1700, 7
end
local ax, ay = TravelGraph.WorldPosition(a)
local bx, by = TravelGraph.WorldPosition(b)
local mx, my = (ax + bx) / 2, (ay + by) / 2
local dx, dy = bx - ax, by - ay
local len = math.sqrt(dx * dx + dy * dy)
local off = len * math.sqrt(0.36 - 0.25)           -- a kink this far out makes the road 1.2 x the straight line
local kx, ky = mx - dy / len * off, my + dx / len * off
addon.RoadData = { [7] = { { math.floor(ax + 0.5), math.floor(ay + 0.5), math.floor(kx + 0.5), math.floor(ky + 0.5),
    math.floor(bx + 0.5), math.floor(by + 0.5) } } }
RoadNet:Reset()
local ratios = {}
local priced = TravelGraph:BuildFreshGeometry({ roads = true, ratios = ratios })
local roadDtf
for _, e in ipairs(priced[a.id] or {}) do if e[1] == b.id and e[3] == "walk" then roadDtf = e[2] end end
check(roadDtf and near(roadDtf, len * 1.2, 3), ("the walk costs its road: %s vs %.0f"):format(tostring(roadDtf), len * 1.2))
check(roadDtf ~= plain, "not the straight line times a factor")
local noted = false
for _, r in ipairs(ratios[a.mapID] or {}) do if near(r, 1.2, 0.01) then noted = true end end
check(noted, "its ratio is noted for the map")

-- Map factors: measured first, then the roads', then the default.
addon.GeometryPacked = { mapFactors = { [a.mapID] = 1.33, [1453] = 1.2 } }
local measured = addon.PathFactors[a.mapID]
check(near(TravelGraph.MapFactor(a.mapID), measured or 1.33), "a map's road factor applies unless it was measured")
check(TravelGraph.MapFactor(1453) == addon.PathFactors[1453], "Stormwind's measured factor beats a road one")
check(TravelGraph.MapFactor(99999) == addon.DEFAULT_PATH_FACTOR, "a map with neither has the default")

-- A chosen plan's walks are timed again as they are drawn. Back on the made-up network: a 100 s walk round the corner,
-- priced (as a walk from the player's spot is) at the straight line times the default factor.
do
    addon.RoadData = { [7] = { { 0, 0, 1000, 0 }, { 1000, 0, 1000, 1000 }, { 1000, 0, 2000, 0 } } }
    RoadNet:Reset()
    TravelGraph.WorldPosition = function(p) return p.wx, p.wy, p.continent end
    local realDistance = TravelGraph.DistanceProvider
    TravelGraph.DistanceProvider = function(p, q) return math.sqrt((p.wx - q.wx) ^ 2 + (p.wy - q.wy) ^ 2) end
    local from, to = { wx = 0, wy = -10, continent = 7 }, { wx = 1010, wy = 1000, continent = 7 }
    local straightLine = math.sqrt(1010 ^ 2 + 1010 ^ 2)
    local priced = straightLine * addon.DEFAULT_PATH_FACTOR

    addon.Options:Set("routeMode", "safest")                -- drawn round by the road
    local roadWay = RoadNet:Between(from, to)
    local steps = { { method = "walk", seconds = 100, path = { from, to } }, { method = "taxi", seconds = 50, path = { from, to } } }
    local added = addon.Journey:RetimeWalks(steps)
    check(near(steps[1].seconds, 100 * roadWay / priced, 1e-6) and near(added, steps[1].seconds - 100, 1e-6),
        ("a walk drawn by the road takes the road's yards: %.1f s"):format(steps[1].seconds))
    check(steps[2].seconds == 50, "a flight keeps its time")
    check(addon.Journey:RetimeWalks(steps) == 0, "a step is timed again only once")
    -- In a plan (MultiRoute's yield) each road route lets a frame go by if the frame's time is up.
    local yields = 0
    steps = { { method = "walk", seconds = 100, path = { from, to } } }
    addon.Journey:RetimeWalks(steps, function() yields = yields + 1 end)
    check(yields == 1, "the planner may yield after each walk's road route: " .. yields)

    addon.Options:Set("routeMode", "fastest")               -- drawn straight across
    steps = { { method = "walk", seconds = 100, path = { from, to } } }
    check(near(addon.Journey:RetimeWalks(steps), 0, 1e-9) and near(steps[1].seconds, 100, 1e-9),
        "a walk drawn straight, as it was priced, keeps its time")
    addon.Options:Set("routeMode", "safest")
    TravelGraph.DistanceProvider = realDistance
end

-- Undercity's map shows the Ruins of Lordaeron above its streets: a walk in the ruins (the entrance to a lift top)
-- stays straight, while one underground (a lift bottom to a battlemaster) goes by the streets.
do
    check(addon.CityPathsSkip and addon.CityPathsSkip["easternkingdoms.tirisfal_glades.undercity_ruins"], "the ruins skip the streets")
    local shippedCities, stub = addon.CityPaths, TravelGraph.WorldPosition
    addon.CityPaths = { [1458] = { { 0.6, 0.05, 0.6, 0.95 } } }
    TravelGraph.WorldPosition = function(p)
        if p.mapID == 1458 then return p.x * 1000, p.y * 1000, 7 end
        return stub(p)
    end
    RoadNet:Reset()
    local World = addon.World
    check(RoadNet:Between(World:GetNode("ENTRANCE_UNDERCITY_INNER"), World:GetNode("UNDERCITY_ELEVATOR_TOP_1")) == nil,
        "the ruins' corridor stays straight")
    check(RoadNet:Between(World:GetNode("UNDERCITY_ELEVATOR_BOTTOM_1"), World:GetNode("BATTLEMASTER_347")),
        "underground goes by the streets")
    addon.CityPaths, TravelGraph.WorldPosition = shippedCities, stub
    RoadNet:Reset()
end

TravelGraph.WorldPosition = realWorld
addon.RoadData = shipped
addon.GeometryPacked = nil
RoadNet.MODES.safest = SAFEST
RoadNet:Reset()

-- A walk past a node it only passes on open ground goes straight past it: the route search can pick Hillsbrad's
-- herbalism trainer between the Arathi and Alterac borders (two ways through it a few yards under the one past it),
-- and drawn through it that is a dog-leg. Ends, borders and places that aren't nodes stay.
do
    local World = addon.World
    World:Build()
    local arathi = World:GetNode("BORDER_HILLSBRAD_FOOTHILLS_TO_ARATHI_HIGHLANDS")
    local trainer = World:GetNode("TRAINER_HERBALISM_2390")
    local alterac = World:GetNode("BORDER_HILLSBRAD_FOOTHILLS_TO_ALTERAC_MOUNTAINS")
    local over = World:GetNode("BORDER_ALTERAC_MOUNTAINS_TO_HILLSBRAD_FOOTHILLS")
    check(arathi and trainer and alterac and over, "the Hillsbrad nodes are there")
    local by = RoadNet:Waypoints({ arathi, trainer, alterac })
    check(#by == 2 and by[1] == arathi and by[2] == alterac, "the trainer it only passes is left out")
    local spot = { id = "WAYPOINT_h", mapID = trainer.mapID, x = trainer.x, y = trainer.y }
    by = RoadNet:Waypoints({ arathi, spot, alterac })
    check(#by == 3, "a spot that isn't a node stays")
    by = RoadNet:Waypoints({ arathi, alterac, over })
    check(#by == 3, "and so does a border")

    -- In a capital with drawn streets the same: Stormwind's bank, passed on the way from the Trade District to the
    -- Mage Quarter's tailoring trainer, isn't walked to and back up its alley. Its gate, where the map changes, stays.
    local bank = World:GetNode("BANK_C1453_638_808")
    local tailor = World:GetNode("TRAINER_TAILORING_1300")
    local you = { id = "YOU_sw", mapID = 1453, x = 0.669, y = 0.805 }
    check(bank and tailor, "Stormwind's bank and tailoring trainer are there")
    by = RoadNet:Waypoints({ you, bank, tailor })
    check(#by == 2 and by[1] == you and by[2] == tailor, "the bank it only passes is left out")
    local inner, outer
    World:ForEachNode(function(node)
        if node.kind == "entrance" and node.city == "stormwind" then
            if node.mapID == 1453 then inner = node else outer = node end
        end
    end)
    by = RoadNet:Waypoints({ bank, inner, outer })
    check(#by == 3, "the city's gate stays: the walk leaves the city's map there")
end

-- Hops: two pieces of road that don't join, x 0 to 1000 and x 1300 to 3000 along y = 0. A walk from beside the
-- first's start to beside the second's end crosses the 300 yd between them on open ground, scored as open ground;
-- without the hop it could only leave the first piece for the goal, 2000 yd across country.
do
    local shippedRoads, shippedBlocked = addon.RoadData, addon.RoadBlocked
    addon.RoadData = { [9] = { { 0, 0, 1000, 0 }, { 1300, 0, 3000, 0 } } }
    addon.RoadBlocked = nil
    RoadNet:Reset()
    check(RoadNet:HopCount(9) == 1, "one hop between the two pieces: " .. RoadNet:HopCount(9))
    local len, straight, points = RoadNet:Route(9, 0, -20, 3000, -20)
    local xs = {}
    for _, p in ipairs(points or {}) do xs[#xs + 1] = p.x end
    check(len and len < 3100 and #points >= 3, "along both pieces, hopping the gap: " .. tostring(len) .. " via "
        .. table.concat(xs, ","))
    local hopped = false
    for i = 2, #(points or {}) do
        if points[i - 1].x == 1000 and points[i].x == 1300 then hopped = true end
    end
    check(hopped, "the hop is the straight line from one end to the other")
    -- A cliff on the gap, x 1050 to 1250 and y -30 to 30: no hop crosses blocked ground, so there is none, and a walk
    -- along the first piece can't get onto the second.
    addon.RoadBlocked = grid({ { 1050, 1250, -30, 30 } }, { 9 })
    RoadNet:Reset()
    check(RoadNet:Crosses(9, 1000, 0, 1300, 0), "the cliff is on the gap")
    check(RoadNet:HopCount(9) == 0, "so no hop over it: " .. RoadNet:HopCount(9))
    local _, _, cliffPoints = RoadNet:Route(9, 0, -20, 3000, -100)
    local over = false
    for i = 2, #(cliffPoints or {}) do
        if cliffPoints[i - 1].x == 1000 and cliffPoints[i].x == 1300 then over = true end
    end
    check(not over, "and no walk goes over it")
    addon.RoadData, addon.RoadBlocked = shippedRoads, shippedBlocked
    RoadNet:Reset()
end

-- Porches: a goal with a short wall between it and the road, x 950 to 1050 and y 260 to 290, the goal at (1000, 300)
-- just north of it. No line from the road along y = 0 reaches the goal without crossing the wall, and the goal's own
-- END_SLACK doesn't reach past it, so the walk had no way (a corpse below the Riverglades border in Swamp of Sorrows,
-- 2026-12-12). Open ground a few yards west of the goal sees the road: the walk goes in by it.
do
    local shippedRoads, shippedBlocked, shippedTrails = addon.RoadData, addon.RoadBlocked, addon.RoadTrails
    addon.RoadData, addon.RoadTrails = { [9] = { { 0, 0, 2000, 0 } } }, nil
    addon.RoadBlocked = grid({ { 950, 1050, 260, 290 } }, { 9 })
    RoadNet:Reset()
    check(RoadNet:Crosses(9, 0, 0, 1000, 300) and RoadNet:Crosses(9, 2000, 0, 1000, 300)
        and RoadNet:Crosses(9, 1000, 0, 1000, 300), "the wall hides the goal from the road")
    local len, _, points, noWay = RoadNet:Route(9, 0, -20, 1000, 300)
    check(len and not noWay and #points >= 1, "in by a porch: " .. tostring(len))
    local px, py, through = 0, -20, false
    for _, p in ipairs(points or {}) do
        if RoadNet:Crosses(9, px, py, p.x, p.y) then through = true end
        px, py = p.x, p.y
    end
    check(not through and not RoadNet:Crosses(9, px, py, 1000, 300), "and never through the wall")
    local back = RoadNet:Route(9, 1000, 300, 0, -20)
    check(back and math.abs(back - len) < 1, "out by one the other way: " .. tostring(back))
    addon.RoadData, addon.RoadBlocked, addon.RoadTrails = shippedRoads, shippedBlocked, shippedTrails
    RoadNet:Reset()
end

-- Lake Everstill (Redridge, tools/roads/links/redridge_water.json): a walk from Lakeshire to the road south-west of
-- the lake went straight across it before the shore was drawn. Now it goes round by road and swims none of it.
do
    addon.RoadData = shipped
    RoadNet:Reset()
    local ax, ay, bx, by = -9228, -2225, -9492, -2044         -- Lakeshire's north shore; the road south-west of the lake
    check(RoadNet:WetYards(0, ax, ay, bx, by) > 50, "the straight line crosses Lake Everstill: "
        .. RoadNet:WetYards(0, ax, ay, bx, by))
    local len, straight, points = RoadNet:Route(0, ax, ay, bx, by)
    check(len and points and #points > 0, "the walk goes by road: " .. tostring(len))
    local wet, px, py = 0, ax, ay
    for _, p in ipairs(points or {}) do
        wet = wet + RoadNet:WetYards(0, px, py, p.x, p.y)
        px, py = p.x, p.y
    end
    wet = wet + RoadNet:WetYards(0, px, py, bx, by)
    check(wet < 10, ("and swims none of the lake: %.0f yd of %s"):format(wet, tostring(len)))
end

-- Auberdine's piers: one long pier out from the harbour, crossed by a second one out over deep water, which counts as
-- blocked ground. Before they were drawn (by hand, then from the models: tools/roads/decks.py, 2026-12-08), a walk from
-- the town to a ship's pier had no way and was drawn as one straight line. Now, in both modes, it goes along the piers,
-- the Rut'theran and Menethil piers by way of the crossing (near world 6500, 794), and no stretch of it crosses blocked
-- ground.
do
    addon.RoadData = shipped
    RoadNet:Reset()
    local tx, ty = 6412, 518                                  -- TOWN_AUBERDINE (Darkshore 37.0, 44.0)
    local docks = {                                           -- each dock node's spot, as Darkshore's map places it
        DOCK_AUBERDINE_STORMWIND = { 6543, 926 }, DOCK_AUBERDINE_RUTTHERAN = { 6581, 768 },
        DOCK_AUBERDINE_MENETHIL = { 6420, 821 },
    }
    for _, mode in ipairs({ "safest", "fastest" }) do
        for _, id in ipairs({ "DOCK_AUBERDINE_STORMWIND", "DOCK_AUBERDINE_RUTTHERAN", "DOCK_AUBERDINE_MENETHIL" }) do
            local dx, dy = docks[id][1], docks[id][2]
            local len, _, points, noWay = RoadNet:Route(1, tx, ty, dx, dy, RoadNet.MODES[mode])
            check(len and points and not noWay, mode .. ": a way from Auberdine to " .. id .. ": " .. tostring(len))
            local px, py, wall, crossing = tx, ty, false, false
            for _, p in ipairs(points or {}) do
                if RoadNet:Crosses(1, px, py, p.x, p.y) then wall = true end
                if math.abs(p.x - 6500) < 12 and math.abs(p.y - 794) < 12 then crossing = true end
                px, py = p.x, p.y
            end
            if RoadNet:Crosses(1, px, py, dx, dy) then wall = true end
            check(not wall, mode .. ": and it crosses no blocked ground to " .. id)
            check(crossing or id == "DOCK_AUBERDINE_STORMWIND", mode .. ": by way of the piers' crossing to " .. id)
        end
    end
end
