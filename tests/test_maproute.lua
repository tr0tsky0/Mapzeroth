-- A route as lines on the map: which look each kind of travel has, how a plan is cut into pieces on the map
-- that is open, and clipping to the minimap. (Drawing them is UI/RouteLines, tested with the UI.)
useTestDistances()
addon.World:Build()

local MapRoute = addon.MapRoute

-- Looks.
check(MapRoute:StyleOf("walk") == "foot" and MapRoute:StyleOf("transition") == "foot", "walking is on foot")
check(MapRoute:StyleOf("taxi") == "flight", "a flight is a flight")
check(MapRoute:StyleOf("ship") == "boat" and MapRoute:StyleOf("zeppelin") == "boat" and MapRoute:StyleOf("tram") == "boat", "boats, zeppelins and trams look alike")
check(MapRoute:StyleOf("teleport") == "ability" and MapRoute:StyleOf("hearthstone") == "ability" and MapRoute:StyleOf("portal") == "ability", "teleports, the hearthstone and portals too")
check(MapRoute:StyleOf("nonsense") == "foot", "anything else is on foot")
check(MapRoute:StyleOf("equip") == "ability", "putting an item on is the player's own ability, like using it")

-- Clipping to a minimap of another shape: square in some quarters (MINIMAP_SHAPES, in LibDBIcon's order).
do
    local shapes = MapRoute.MINIMAP_SHAPES
    check(MapRoute.InsideShape(9, 9, 10, shapes.SQUARE) and not MapRoute.InsideShape(9, 9, 10, shapes.ROUND),
        "a corner point is inside a square minimap, not a round one")
    check(MapRoute.InsideShape(9, 9, 10, shapes["CORNER-BOTTOMLEFT"]) and not MapRoute.InsideShape(-9, -9, 10, shapes["CORNER-BOTTOMLEFT"]),
        "CORNER-BOTTOMLEFT is round only at the bottom left")
    local parts = MapRoute.ClipShape(0, 0, 20, 20, 10, shapes.SQUARE)
    check(#parts == 1 and parts[1][3] == 10 and parts[1][4] == 10, "a diagonal out of a square stops at its corner")
    parts = MapRoute.ClipShape(-20, 5, 20, 5, 10, shapes["SIDE-LEFT"])     -- round on the left, square on the right
    check(#parts == 2 and math.abs(parts[1][1] + math.sqrt(75)) < 1e-9 and parts[2][3] == 10,
        "a line across a half-round one is cut at the circle on the round side and the edge on the square side")
    check(#MapRoute.ClipShape(20, 20, 30, 30, 10, shapes.SQUARE) == 0, "nothing of a segment outside it")
end

-- Clipping to a round minimap.
local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) < 1e-9 end
local x1, y1, x2, y2 = MapRoute.ClipCircle(-3, 0, 3, 0, 10)
check(x1 == -3 and x2 == 3, "a segment inside the circle is left alone")
x1, y1, x2, y2 = MapRoute.ClipCircle(0, 0, 30, 0, 10)
check(near(x1, 0) and near(x2, 10) and near(y2, 0), "one that runs out is cut at the rim: " .. tostring(x2))
x1, y1, x2, y2 = MapRoute.ClipCircle(-30, 0, 30, 0, 10)
check(near(x1, -10) and near(x2, 10), "one that crosses the whole circle is cut at both ends")
check(MapRoute.ClipCircle(20, 0, 30, 0, 10) == nil and MapRoute.ClipCircle(-30, 12, 30, 12, 10) == nil, "one outside, or passing wide of it, is dropped")
check(MapRoute.ClipCircle(5, 5, 5, 5, 10) == 5 and MapRoute.ClipCircle(50, 50, 50, 50, 10) == nil, "a point is in or out")
local re, rn = MapRoute.Rotate(0, 1, math.pi / 2)
check(near(re, -1) and near(rn, 0), "north turned a quarter turn counter-clockwise is west")
re, rn = MapRoute.Rotate(1, 0, -math.pi / 2)
check(near(re, 0) and near(rn, -1), "east turned a quarter turn clockwise is south")

-- Pieces of a plan on the map that is open. Points on other maps can't be placed there.
local realMapPoint = addon.Navigation.MapPoint
addon.Navigation.MapPoint = function(node, mapID)
    if node.mapID == mapID then return node.x, node.y end
    return nil
end
local plan = { steps = {
    { method = "walk", path = { { mapID = 1, x = 0.1, y = 0.1 }, { mapID = 1, x = 0.2, y = 0.2 }, { mapID = 1, x = 0.3, y = 0.3 } } },
    { method = "taxi", path = { { mapID = 1, x = 0.3, y = 0.3 }, { mapID = 2, x = 0.5, y = 0.5 } } },
    { method = "ship", path = { { mapID = 2, x = 0.5, y = 0.5 }, { mapID = 1, x = 0.7, y = 0.7 } } },
    { method = "walk", path = { { mapID = 1, x = 0.7, y = 0.7 }, { mapID = 1, x = 0.9, y = 0.9 } } },
} }
local pieces, markers = MapRoute:Pieces(plan, 1)
check(#pieces == 2 and pieces[1].style == "foot" and pieces[1].step == 1 and #pieces[1].points == 3 and pieces[2].style == "foot" and pieces[2].step == 4,
    "on map 1 the two walks are drawn; the flight and the boat go off the map and aren't: " .. #pieces .. " pieces")
check(#markers == 5 and markers[1].kind == "step" and markers[1].index == 2 and markers[1].style == "flight" and markers[2].index == 4
    and markers[3].kind == "edge" and markers[3].step == 2 and markers[3].x == 0.3 and markers[4].kind == "edge" and markers[4].step == 3
    and markers[4].style == "boat" and markers[4].x == 0.7 and markers[5].kind == "dest",
    "where the flight leaves the map and the boat comes onto it, an edge marker (they'd draw nothing: one end each is elsewhere), "
        .. "a dot where each step that starts on this map starts (not the first: the player is there), and the end")
check(markers[#markers].x == 0.9 and markers[#markers].y == 0.9, "the end is where the last piece ends")
local _, onTwo = MapRoute:Pieces(plan, 2)
check(#onTwo == 3 and onTwo[1].kind == "step" and onTwo[1].index == 3 and onTwo[2].kind == "edge" and onTwo[3].kind == "edge", "on map 2 the route passes through but doesn't end there: no end marker where it leaves the map")
plan.legs = { { steps = { plan.steps[1] } }, { steps = { plan.steps[2], plan.steps[3] } }, { steps = { plan.steps[4] } } }
local _, tour = MapRoute:Pieces(plan, 1)
check(#tour == 7 and tour[5].kind == "stop" and tour[5].leg == 1 and tour[5].x == 0.3 and tour[6].leg == 2 and tour[6].x == 0.7
    and tour[7].kind == "dest", "a tour marks each stop (the last step of every leg but the last) and the end: " .. #tour)
local _, tourOnTwo = MapRoute:Pieces(plan, 2)
check(#tourOnTwo == 3, "and only the ones on the map that is open")
plan.legs = nil
local none, noMarkers = MapRoute:Pieces(plan, 3)
check(#none == 0 and #noMarkers == 0, "on a map none of it is on, nothing is drawn")
check(#MapRoute:Pieces({ steps = {} }, 1) == 0 and #MapRoute:Pieces(nil, 1) == 0, "no plan, no lines")
-- A teleport is never a line: a ring where it leaves and a dot where it lands, on whichever map each end shows.
local hop = { steps = {
    { method = "walk", path = { { mapID = 1, x = 0.1, y = 0.1 }, { mapID = 1, x = 0.2, y = 0.2 } } },
    { method = "teleport", path = { { mapID = 1, x = 0.2, y = 0.2 }, { mapID = 1, x = 0.8, y = 0.8 } } },
    { method = "walk", path = { { mapID = 1, x = 0.8, y = 0.8 }, { mapID = 1, x = 0.9, y = 0.8 } } },
    { method = "hearthstone", path = { { mapID = 2, x = 0.4, y = 0.4 } } },
} }
local hopPieces, hopMarkers = MapRoute:Pieces(hop, 1)
local kinds = {}
for _, m in ipairs(hopMarkers) do kinds[#kinds + 1] = m.kind end
check(#hopPieces == 2 and hopPieces[1].style == "foot" and hopPieces[2].style == "foot", "the teleport between the walks draws no line")
check(table.concat(kinds, ",") == "portOut,portIn", "a port out and a port in, and no step dots where they are: " .. table.concat(kinds, ","))
local _, hopTwo = MapRoute:Pieces(hop, 2)
check(#hopTwo == 2 and hopTwo[1].kind == "portIn" and hopTwo[1].step == 4 and hopTwo[2].kind == "dest",
    "a hearth cast from anywhere has only its landing (and here the route ends): " .. #hopTwo)
addon.Navigation.MapPoint = realMapPoint

-- A real plan carries the points of its steps: a merged walk through its stops, the start, the end.
addon.GetNodeName = function(_, id) return "Place " .. id end
addon.GetZoneName = function(_, mapID) return "Zone " .. tostring(mapID) end
local ctx = makeCtx({ faction = "Alliance" })
local a, b = addon.World:GetNode("TAXI_2"), addon.World:GetNode("TAXI_6")
local start = { id = "YOU_path", mapID = a.mapID, x = a.x + 0.05, y = a.y + 0.05 }
local session = addon.Journey:Build(ctx, start)
local route = addon.Journey:Plan(session, "TAXI_6")
check(route and #route.steps >= 1, "there is a route to plan")
for i, step in ipairs(route.steps) do
    check(step.path and #step.path >= 2, "step " .. i .. " has the points it goes through: " .. tostring(step.path and #step.path))
    for _, point in ipairs(step.path) do check(point.mapID and point.x and point.y, "each point is a place on a map") end
end
local first = route.steps[1].path[1]
check(first.mapID == start.mapID and first.x == start.x and first.y == start.y, "the first point is where the player stands")
local lastStep = route.steps[#route.steps]
local finish = lastStep.path[#lastStep.path]
check(finish.mapID == b.mapID and finish.x == b.x and finish.y == b.y, "and the last is where the route ends")

-- Travel colours: a drop before swimming before the climb; green on the flat, going down and dropping, red from CLIMB_STEEP up,
-- yellow halfway; nothing known, no colour.
do
    local MR, C = addon.MapRoute, addon.MapRoute.TRAVEL_COLORS
    local function is(c, r, g, b) return math.abs(c[1] - r) < 1e-9 and math.abs(c[2] - g) < 1e-9 and math.abs(c[3] - b) < 1e-9 end
    check(is(C.flat, MR.TravelColor(true, 0.9, true)), "a drop is a way down: green")
    check(is(C.swim, MR.TravelColor(true, 0.9, nil)), "swum is blue")
    check(is(C.flat, MR.TravelColor(nil, 0, nil)) and is(C.flat, MR.TravelColor(nil, -1, nil)), "flat or down is green")
    check(is(C.mid, MR.TravelColor(nil, MR.CLIMB_STEEP / 2, nil)), "halfway is yellow")
    check(is(C.steep, MR.TravelColor(nil, 5, nil)), "steep is red")
    check(MR.TravelColor(nil, nil, nil) == nil, "nothing known: no colour")
end

-- NavGround.Climbs: height per yard over the next CLIMB_RUN yards, stopping at a jump.
do
    local NG = addon.NavGround
    local function pt(x, z, jump) return { world = { x = x, y = 0 }, z = z, jump = jump } end
    local pts = NG.Climbs({ pt(0, 0), pt(6, 3), pt(12, 6), pt(30, 6, true), pt(31, -20), pt(40, -20) })
    check(math.abs(pts[1].climb - 0.5) < 1e-9, "12 yd up 6: 0.5, got " .. tostring(pts[1].climb))
    check(math.abs(pts[2].climb - 3 / 24) < 1e-9, "on to the jump's edge: 3 up in 24, got " .. tostring(pts[2].climb))
    check(pts[4].climb == nil, "none from a jump's start")
    check(pts[5].climb == 0 and pts[6].climb == nil, "flat after it; none from the last point")
    check(NG.Climbs({ pt(0, 10), pt(20, 0) })[1].climb < 0, "going down is negative: green")
end
