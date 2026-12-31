-- The route on the minimap: drawn round the player, north up or turned with them, scaled by the minimap's zoom,
-- clipped to its circle, and following the trip being followed. (Frames here record what they are asked to draw.)
useTestDistances()
addon.World:Build()

local Options, MinimapLines = addon.Options, addon.MinimapLines

-- The minimap and what the client tells us about the player.
local zoom, cvars, facing = 0, { minimapZoom = "0", minimapInsideZoom = "1", rotateMinimap = "0" }, 0
local playerX, playerY, playerMap = 0.5, 0.5, 1453
local lines, badges = {}, {}
local function newFrame()
    local f = { _shown = true, _scripts = {} }
    f.SetAllPoints = function() end
    f.SetScale = function(self, scale) self._scale = scale end
    f.SetSize = function() end
    f.ClearAllPoints = function() end
    f.SetPoint = function(self, _, _, _, x, y) self._x, self._y = x, y end
    f.CreateTexture = function()
        local t = {}
        for _, name in ipairs({ "SetAllPoints", "SetTexture", "SetColorTexture", "SetVertexColor", "SetPoint", "ClearAllPoints" }) do
            t[name] = function() end
        end
        return t
    end
    f.SetFrameLevel = function() end
    f.EnableMouse = function() end
    -- The beacon's swelling (Theme:Beacon): records whether it is playing.
    f.CreateAnimationGroup = function(self)
        local group = { _playing = false }
        local anim = setmetatable({}, { __index = function() return function() end end })
        group.SetLooping = function() end
        group.CreateAnimation = function() return anim end
        group.Play = function(g) g._playing = true end
        group.Stop = function(g) g._playing = false end
        group.IsPlaying = function(g) return g._playing end
        return group
    end
    f.RegisterEvent = function() end
    f.SetScript = function(self, name, fn) self._scripts[name] = fn end
    f.Show = function(self) self._shown = true end
    f.Hide = function(self) self._shown = false end
    f.GetEffectiveScale = function() return 1 end
    f.CreateLine = function(_, _, layer)
        local line = { _shown = true, _layer = layer }
        line.SetThickness = function(self, t) self._thickness = t end
        line.SetVertexColor = function(self, r, g, b, a) self._alpha, self._rgb = a, { r, g, b } end
        line.SetTexture = function(self, file) self._texture = file end
        line.SetTexCoord = function(self, left, right) self._u = { left, right } end
        line.SetStartPoint = function(self, _, _, x, y) self._x1, self._y1 = x, y end
        line.SetEndPoint = function(self, _, _, x, y) self._x2, self._y2 = x, y end
        line.Show = function(self) self._shown = true end
        line.Hide = function(self) self._shown = false end
        lines[#lines + 1] = line
        return line
    end
    return f
end
local mode, followsAtOnce = "outdoor", true                   -- which scale the minimap is on, and whether its settings update at once
Minimap = {
    GetZoom = function() return zoom end,
    SetZoom = function(_, z)
        zoom = z
        if followsAtOnce then cvars[mode == "indoor" and "minimapInsideZoom" or "minimapZoom"] = tostring(z) end
    end,
    GetWidth = function() return 140 end,
    GetFrameLevel = function() return 3 end,
}
CreateFrame = function(...)
    local f = newFrame(...)
    badges[#badges + 1] = f
    return f
end
UIParent = newFrame()
GetCVar = function(name) return cvars[name] end
GetPlayerFacing = function() return facing end
C_Map = {
    GetBestMapForUnit = function() return playerMap end,
    GetPlayerMapPosition = function() return { GetXY = function() return playerX, playerY end } end,
}
addon.Theme:Init("moderndark")

-- The coloured lines shown (each also has a dark casing under it, a little longer: see the casing check).
local function visible()
    local out = {}
    for _, line in ipairs(lines) do if line._shown and line._layer ~= "ARTWORK" then out[#out + 1] = line end end
    return out
end
local function casings()
    local n = 0
    for _, line in ipairs(lines) do if line._shown and line._layer == "ARTWORK" then n = n + 1 end end
    return n
end
-- The markers shown (every frame made after the minimap's own is one), and where, in pixels from the player.
local function markers()
    local out = {}
    for _, badge in ipairs(badges) do
        if badge._shown and badge._scale and badge ~= MinimapLines.state.beacon then
            out[#out + 1] = { x = badge._x * badge._scale, y = badge._y * badge._scale }
        end
    end
    return out
end
local function extent()
    local minX, maxX, minY, maxY, farthest = 1e9, -1e9, 1e9, -1e9, 0
    for _, line in ipairs(visible()) do
        for _, p in ipairs({ { line._x1, line._y1 }, { line._x2, line._y2 } }) do
            minX, maxX = math.min(minX, p[1]), math.max(maxX, p[1])
            minY, maxY = math.min(minY, p[2]), math.max(maxY, p[2])
            farthest = math.max(farthest, math.sqrt(p[1] ^ 2 + p[2] ^ 2))
        end
    end
    return minX, maxX, minY, maxY, farthest
end

-- A route 170 yards due north of the player (0.1 of this map's height is 170 yards).
local function walk(fromY, toY)
    return { method = "walk", path = { { mapID = 1453, x = 0.5, y = fromY }, { mapID = 1453, x = 0.5, y = toY } } }
end
local plan = { steps = { walk(0.5, 0.4) } }

check(MinimapLines:IsAvailable(), "a client with a minimap and the map calls can draw on it")
local savedMinimap = Minimap
Minimap = nil
check(not MinimapLines:IsAvailable(), "and one without a minimap can't")
Minimap = savedMinimap

local across, indoors = MinimapLines:YardsAcross()
check(math.abs(across - 466 - 2 / 3) < 1e-6 and indoors == false, "at the furthest zoom outdoors the minimap spans 466 yards: " .. tostring(across))

-- Drawn round the player: 3.33 yards to the pixel on this zoom outdoors, so 170 yards is 51 pixels up.
MinimapLines:Follow(plan, 1)
check(#visible() > 0, "the route is drawn: " .. #visible())
local tiled = true
for _, line in ipairs(visible()) do
    if not (line._texture and line._texture:find("LineDot", 1, true) and line._u[2] > line._u[1]) then tiled = false end
end
check(tiled, "as dots tiled along it")
local shownMarkers = markers()
check(#shownMarkers == 1 and math.abs(shownMarkers[1].x) < 1e-6 and math.abs(shownMarkers[1].y - 51) < 0.5,
    "with the end marked where the route ends, 51 pixels up: " .. #shownMarkers)
check(casings() == #visible(), "each on a dark casing")
local beacon = MinimapLines.state.beacon
check(beacon and beacon._shown and math.abs(beacon._y * beacon._scale - 51) < 0.5 and beacon.pulse:IsPlaying(),
      "a beacon swells where the step being followed ends")

-- The step being followed marches: a moment later its dots have moved on toward the end (the pattern shifted back).
local before = visible()[1]._u[1]
MinimapLines.state.frame._scripts.OnUpdate(nil, 0.25)
local after = visible()[1]._u[1]
check(math.abs((before - after) - 0.25) < 1e-6, "the dots march on a quarter repeat in a quarter second: " .. (before - after))
addon.Theme.motionOff = function() return true end
MinimapLines:Update()
check(not beacon.pulse:IsPlaying() and beacon._shown, "with motion off the beacon sits still")
local still = visible()[1]._u[1]
MinimapLines.state.frame._scripts.OnUpdate(nil, 0.25)
check(visible()[1]._u[1] == still, "and the dots don't march")
addon.Theme.motionOff = nil
local minX, maxX, minY, maxY, farthest = extent()
check(math.abs(minX) < 1e-6 and math.abs(maxX) < 1e-6, "straight up from the player")
check(minY >= -0.01 and maxY > 50 and maxY <= 51.01, "as far as the route goes (51 pixels): " .. maxY)
check(farthest <= 67 + 1e-6, "never past the rim")

-- Walking the step takes the part behind the player away, and the dots ahead stay put on the ground.
playerY = 0.45
MinimapLines:Update()
minX, maxX, minY, maxY = extent()
check(math.abs(minY) < 0.5 and maxY > 25 and maxY <= 25.51, "walked half way: the step starts at the player, half of it left: " .. minY .. " to " .. maxY)
local line = visible()[1]
local perPixel = (line._u[2] - line._u[1]) / math.sqrt((line._x2 - line._x1) ^ 2 + (line._y2 - line._y1) ^ 2)
check(math.abs((line._u[1] + MinimapLines.state.phase) - 25.5 * perPixel) < 0.02,
      "and its dots stay on the ground: the pattern goes on from half way, not from the start again")
-- Stepping off the line after walking part of it (a corner cut) keeps what was taken off.
playerX = 0.55                                  -- about 85 yards east of the line
MinimapLines:Update()
check(math.abs((visible()[1]._u[1] + MinimapLines.state.phase) - 25.5 * perPixel) < 0.02, "off the line, the walked part stays off")
playerX = 0.5
-- Never on it yet, and far off it: nothing is taken off.
MinimapLines.state.walked = {}
playerX = 0.55
MinimapLines:Update()
check(math.abs(visible()[1]._u[1] + MinimapLines.state.phase) < 1e-6, "off the line from the start, the whole step shows")
playerX, playerY = 0.5, 0.5
MinimapLines:Update()
minX, maxX, minY, maxY = extent()
check(math.abs(minY) < 0.5 and maxY > 50, "at the start the whole step shows")

-- A long walk in many short pieces of road: with where they were forgotten (the trip planned again, a rebuild),
-- a player far along it still has the walked part taken off, not the whole step back.
do
    local path = {}
    for i = 0, 20 do path[#path + 1] = { mapID = 1453, x = 0.5, y = 0.5 - i * 0.01 } end    -- 340 yards north in 17s
    MinimapLines:Follow({ steps = { { method = "walk", path = path } } }, 1)
    playerY = 0.38                                                                           -- 204 yards along
    MinimapLines.state.walked = {}
    MinimapLines:Update()
    minX, maxX, minY, maxY = extent()
    check(math.abs(minY) < 0.5, "far along a long step with nothing remembered, it still starts at the player: " .. minY)
    playerY = 0.5
    MinimapLines:Follow(plan, 1)
end

-- Turned with the player when the minimap rotates: facing east, north is on their left.
cvars.rotateMinimap, facing = "1", -math.pi / 2
MinimapLines:Update()
minX, maxX, minY, maxY = extent()
check(minX < -45 and minX >= -51.01 and math.abs(maxX) < 1e-3 and math.abs(minY) < 0.5 and math.abs(maxY) < 0.5,
    "facing east the route is about 50 pixels to the left: " .. minX)
cvars.rotateMinimap, facing = "0", 0

-- Clipped to the circle: a long route runs off the edge and stops at the rim.
local far = { steps = { walk(0.5, 0.0) } }
MinimapLines:Follow(far, 1)
minX, maxX, minY, maxY, farthest = extent()
check(#visible() > 0 and farthest <= 67 + 1e-6 and maxY > 60, "a route past the rim is cut at it: " .. maxY .. " from the centre")
check(#markers() == 0, "and its end, out of sight, isn't shown (the navigator's arrow points the way)")

-- A minimap addon can make it square (saying so through GetMinimapShape): a route toward a corner then runs on
-- past where the circle would end, to the square's edge.
local function corner() return { steps = { { method = "walk", path = { { mapID = 1453, x = 0.5, y = 0.5 }, { mapID = 1453, x = 0.6, y = 0.4 } } } } } end
MinimapLines:Follow(corner(), 1)
minX, maxX, minY, maxY, farthest = extent()
check(farthest <= 67 + 1e-6, "round: a route toward the corner stops at the rim: " .. farthest)
GetMinimapShape = function() return "SQUARE" end
MinimapLines:Update()
minX, maxX, minY, maxY, farthest = extent()
check(farthest > 67 + 1 and maxX <= 67 + 1e-6 and maxY <= 67 + 1e-6, "square: it reaches into the corner, never past the edge: " .. farthest)
GetMinimapShape = function() return "CORNER-TOPRIGHT" end        -- round only at the top right, where the route goes
MinimapLines:Update()
minX, maxX, minY, maxY, farthest = extent()
check(farthest <= 67 + 1e-6, "a shape round in that corner stops at the rim again")
GetMinimapShape = nil

local clock = 0
GetTime = function() return clock end
-- A zoom change the player makes, a while after the last: the nudge's own echo is ignored only just after it.
local function zoomEvent()
    clock = clock + 5
    MinimapLines.state.frame._scripts.OnEvent(nil, "MINIMAP_UPDATE_ZOOM")
end
-- The minimap's zoom sets the scale, and indoors it has its own scale.
MinimapLines:Follow(plan, 1)
zoom = 5
MinimapLines:Update()
minX, maxX, minY, maxY = extent()
check(math.abs(maxY - 170 / (133 + 1 / 3) * 140) < 0.5 or maxY > 66, "zoomed in, the same 170 yards is many more pixels (past the rim, so cut off): " .. maxY)
zoom, mode = 1, "indoor"                                 -- indoors: a zoom change moves the indoor setting
cvars.minimapZoom, cvars.minimapInsideZoom = "3", "1"
zoomEvent()
check(MinimapLines.state.indoors == true and zoom == 1, "indoors is found by which setting follows the zoom, and the zoom is put back")
check(cvars.minimapZoom == "3" and cvars.minimapInsideZoom == "1", "with both settings as they were")
MinimapLines:Update()
minX, maxX, minY, maxY = extent()
check(maxY > 66, "on the indoor scale zoom 1 spans 240 yards, so 170 yards is 99 pixels: cut at the rim " .. maxY)
zoom, mode = 0, "outdoor"
cvars.minimapZoom, cvars.minimapInsideZoom = "0", "0"     -- both settings equal, as on the beta: the nudge can't reuse either value
zoomEvent()
check(MinimapLines.state.indoors == false and zoom == 0, "outdoors is found the same way, even with both settings equal")
-- A client that only updates its settings later: neither setting follows, so the game's own answer decides.
followsAtOnce = false
IsIndoors = function() return true end
zoomEvent()
check(MinimapLines.state.indoors == true, "when neither setting follows, IsIndoors() decides")
IsIndoors = function() return false end
zoomEvent()
check(MinimapLines.state.indoors == false, "either way")
IsIndoors = nil
zoomEvent()
check(MinimapLines.state.indoors == false, "and with no answer at all, outdoors")

-- The nudge is a zoom change too: its event, at once or a moment later, doesn't nudge again (it went round for ever).
followsAtOnce = true
zoom, mode = 2, "outdoor"
cvars.minimapZoom, cvars.minimapInsideZoom = "2", "1"
local nudges, inner = 0, Minimap.SetZoom
Minimap.SetZoom = function(self, z)
    nudges = nudges + 1
    if nudges > 50 then error("the nudge keeps nudging") end
    inner(self, z)
    MinimapLines.state.frame._scripts.OnEvent(nil, "MINIMAP_UPDATE_ZOOM")      -- the event at once
end
zoomEvent()
check(nudges == 2 and zoom == 2, "one nudge and back, the events it fires at once ignored: " .. nudges)
Minimap.SetZoom = function(self, z) nudges = nudges + 1 inner(self, z) end
nudges = 0
clock = clock + 0.2
MinimapLines.state.frame._scripts.OnEvent(nil, "MINIMAP_UPDATE_ZOOM")      -- the event a moment later
check(nudges == 0, "and its echo a moment later doesn't nudge again")
MinimapLines.state.frame._scripts.OnEvent(nil, "ZONE_CHANGED_NEW_AREA")
check(nudges == 2, "a new zone always looks again")

-- A client that says how far the minimap sees is asked, and the player's zoom is never touched.
local viewYards = 60
C_Minimap = { GetViewRadius = function() return viewYards end }
nudges = 0
zoomEvent()
MinimapLines.state.frame._scripts.OnEvent(nil, "ZONE_CHANGED_NEW_AREA")
MinimapLines:Update()
check(nudges == 0 and zoom == 2, "asked for its view radius, the client's zoom isn't nudged: " .. nudges)
local across, _, measured = MinimapLines:YardsAcross()
check(across == 120 and measured == true, "the minimap spans twice its view radius: " .. tostring(across))
viewYards = 400                                          -- the scale changes with no event (through a door)
MinimapLines:Update()
minX, maxX, minY, maxY = extent()
check(math.abs(maxY - 170 / 800 * 140) < 0.5, "the next redraw is at the new scale, with no event: " .. maxY)
check(nudges == 0, "still without a nudge")
-- It stops saying (a secret, zero, an error): the zoom scales again, looked for once.
local SECRET = 12345
issecretvalue = function(v) return v == SECRET end
mode, viewYards = "indoor", SECRET
cvars.minimapZoom, cvars.minimapInsideZoom = "1", "2"
MinimapLines:Update()
MinimapLines:Update()
across, _, measured = MinimapLines:YardsAcross()
check(nudges == 2 and across == 180 and measured == false, "a secret radius: nudged once, indoors at zoom 2 is 180 yards: "
    .. nudges .. ", " .. tostring(across))
issecretvalue = nil
viewYards = 0
check(MinimapLines:YardsAcross() == 180, "zero isn't a radius")
C_Minimap.GetViewRadius = function() error("not now") end
check(MinimapLines:YardsAcross() == 180, "nor is an error")
C_Minimap.GetViewRadius = nil
check(MinimapLines:YardsAcross() == 180, "and a client without the call uses the zoom scales")
C_Minimap = nil
zoom, mode = 2, "outdoor"
cvars.minimapZoom, cvars.minimapInsideZoom = "2", "1"
zoomEvent()
Minimap.SetZoom = inner
followsAtOnce = true
MinimapLines:Update()

-- Steps already done fade.
local two = { steps = { walk(0.5, 0.45), walk(0.45, 0.4) } }
MinimapLines:Follow(two, 2)
local faded, solid = 0, 0
for _, line in ipairs(visible()) do
    if line._alpha < 1 then faded = faded + 1 else solid = solid + 1 end
end
check(faded > 0 and solid > 0, "the step done is faint, the step on is not: " .. faded .. " / " .. solid)

-- Only the trip being followed: nothing drawn for no plan, and stopping takes it down.
MinimapLines:Follow(nil)
check(#visible() == 0 and not MinimapLines.state.frame._shown, "no trip, no route")

-- The setting turns it off and on.
MinimapLines:Follow(plan, 1)
check(#visible() > 0, "drawn again for a new trip")
Options:Set("showRouteOnMinimap", false)
check(#visible() == 0, "switched off in the settings, it goes")
Options:Set("showRouteOnMinimap", true)
check(#visible() > 0, "and back on")

-- Off its map: a route on another map can't be placed round the player, and that is no error.
playerMap = 2
MinimapLines:Update()
check(#visible() == 0 and not MinimapLines.state.error, "nothing to draw when the player is on a map the route isn't on")
playerMap = 1453

-- A walk whose ground line lands after the minimap drew the trip (Stage 3 in-game test, Alterac: nothing on the minimap
-- until going indoors changed its zoom). It kept the pieces it had worked out; a landed line (MapRoute.LinesChanged)
-- has it work them out again.
do
    local MapRoute = addon.MapRoute
    local realDrawn, pending = MapRoute.DrawnPath, true
    MapRoute.DrawnPath = function(self, step)
        if pending and step.method == "walk" then return {} end      -- the ground line not in yet
        return realDrawn(self, step)
    end
    local lone = { steps = { walk(0.5, 0.45) } }
    MinimapLines:Follow(lone, 1)
    check(#visible() == 0, "nothing drawn while the walk's line is pending")
    pending = false
    MapRoute.LinesChanged()
    check(#visible() > 0, "drawn once the line lands, with nothing else happening: " .. #visible())
    MapRoute.DrawnPath = realDrawn
    MinimapLines:Follow(plan, 1)
end

-- A stand-in line walked far along, then the real line landing in its place with its points in other places: the
-- spot kept on the stand-in (a segment number) isn't carried over, or the line went missing from the player to that
-- segment of the new one for the rest of the step (Shaun, Desolace, 2026-12-21).
do
    local MapRoute = addon.MapRoute
    local realDrawn = MapRoute.DrawnPath
    local standIn, real = {}, {}
    for i = 0, 20 do standIn[#standIn + 1] = { mapID = 1453, x = 0.5, y = 0.5 - i * 0.01 } end       -- 21 points north
    real = { { mapID = 1453, x = 0.5, y = 0.5 }, { mapID = 1453, x = 0.5, y = 0.45 }, { mapID = 1453, x = 0.5, y = 0.44 },
             { mapID = 1453, x = 0.5, y = 0.3 } }
    local line = standIn
    MapRoute.DrawnPath = function(self, step)
        if step.method == "walk" then return line end
        return realDrawn(self, step)
    end
    MinimapLines:Follow({ steps = { { method = "walk", path = { standIn[1], standIn[#standIn] } } } }, 1)
    playerY = 0.39                                          -- segment 11 of the stand-in
    MinimapLines:Update()
    line = real                                             -- lands, the player on its first segment
    playerY = 0.46
    MapRoute.LinesChanged()
    MinimapLines:Update()
    minX, maxX, minY, maxY = extent()
    check(#visible() > 0 and math.abs(minY) < 0.5, "a landed line starts at the player, not where the stand-in was walked to: "
        .. #visible() .. " " .. minY)
    MapRoute.DrawnPath = realDrawn
    playerY = 0.5
    MinimapLines:Follow(plan, 1)
end

-- A drop off a ledge on the step being walked is marked until the player is past it, and gone on a step already done.
do
    local function drops()
        local n = 0
        for _, m in ipairs(MinimapLines.state.markers) do if m.kind == "drop" then n = n + 1 end end
        return n
    end
    local function dropShown()           -- a marker where the ledge is: 1700 yards to the map's height
        local want = (playerY - 0.47) * 1700 / (MinimapLines:YardsAcross() / 140)
        for _, m in ipairs(markers()) do
            if math.abs(m.x) < 0.5 and math.abs(m.y - want) < 0.5 then return true end
        end
        return false
    end
    local ledge = { mapID = 1453, x = 0.5, y = 0.47, drop = 8 }        -- 51 yards north
    local step = { method = "fly", path = { { mapID = 1453, x = 0.5, y = 0.5 }, ledge, { mapID = 1453, x = 0.5, y = 0.44 } } }
    local trip = { steps = { step, walk(0.44, 0.43) } }
    playerX, playerY = 0.5, 0.5
    MinimapLines:Follow(trip, 1)
    local shown = {}
    for _, m in ipairs(markers()) do shown[#shown + 1] = ("%.1f,%.1f"):format(m.x, m.y) end
    check(drops() == 1 and dropShown(), "a drop ahead on the step being walked is marked: " .. drops() .. " " .. table.concat(shown, " "))
    playerY = 0.48
    MinimapLines:Update()
    check(dropShown(), "still marked just before it")
    playerY = 0.46
    MinimapLines:Update()
    check(not dropShown(), "gone once the player is past it")
    playerY = 0.5
    MinimapLines.state.walked = {}
    MinimapLines:Follow(trip, 2)
    MinimapLines:Update()
    check(not dropShown(), "and gone on a step already done")
    MinimapLines:Follow(plan, 1)
end

-- Travel colours (setting travelColors): the step being followed, each leg in its ground's colour; off, the usual.
do
    local C = addon.MapRoute.TRAVEL_COLORS
    local step = { method = "fly", path = {
        { mapID = 1453, x = 0.5, y = 0.5, swim = true },
        { mapID = 1453, x = 0.5, y = 0.49, climb = 0 },
        { mapID = 1453, x = 0.5, y = 0.48, climb = 1 },
        { mapID = 1453, x = 0.5, y = 0.47 } } }
    local function colours()
        local seen = {}
        for _, line in ipairs(visible()) do
            if line._rgb then seen[("%.2f,%.2f,%.2f"):format(line._rgb[1], line._rgb[2], line._rgb[3])] = true end
        end
        return seen
    end
    local function key(c) return ("%.2f,%.2f,%.2f"):format(c[1], c[2], c[3]) end
    playerX, playerY = 0.5, 0.5
    Options:Set("travelColors", true)
    MinimapLines:Follow({ steps = { step } }, 1)
    MinimapLines:Update()
    local seen = colours()
    check(seen[key(C.swim)] and seen[key(C.flat)] and seen[key(C.steep)], "on: swum blue, flat green, steep red")
    Options:Set("travelColors", false)
    MinimapLines:Update()
    seen = colours()
    check(not (seen[key(C.swim)] or seen[key(C.steep)]), "off: none of them")
    MinimapLines:Follow(plan, 1)
end

-- The step being followed starts at the arrow's own spot on its line (Navigation.OnLine), even one the minimap had
-- gone past, while the line is the arrow's whole one.
do
    local realOnLine = addon.Navigation.OnLine
    local count = 3
    addon.Navigation.OnLine = function() return 1, 0.25, count end
    playerX, playerY = 0.5, 0.5
    local step = { method = "walk", path = { { mapID = 1453, x = 0.5, y = 0.5 }, { mapID = 1453, x = 0.5, y = 0.49 },
        { mapID = 1453, x = 0.5, y = 0.48 } } }
    MinimapLines:Follow({ steps = { step } }, 1)
    local piece = MinimapLines.state.pieces[1]
    MinimapLines.state.walked["1:1"] = { seg = 2, t = 0.5, source = piece.source }
    MinimapLines:Update()
    local spot = MinimapLines.state.walked["1:1"]
    check(spot.seg == 1 and spot.t == 0.25, "the line starts where the arrow is on it: " .. spot.seg .. ", " .. spot.t)
    count = 9
    MinimapLines.state.walked["1:1"] = { seg = 2, t = 0.5, source = piece.source }
    MinimapLines:Update()
    check(MinimapLines.state.walked["1:1"].seg == 2, "a piece that isn't the arrow's whole line keeps its own reckoning")
    addon.Navigation.OnLine = realOnLine
    MinimapLines:Follow(plan, 1)
end

-- Whatever goes wrong while drawing stays out of the minimap.
C_Map.GetPlayerMapPosition = function() error("no position") end
local ok = pcall(function() MinimapLines:Update() end)
check(ok and #visible() == 0 and MinimapLines.state.error, "an error is caught and leaves it undrawn: " .. tostring(MinimapLines.state.error))
MinimapLines:Follow(nil)

-- Finding 5: a map's scale is measured once; asking again (MinimapLines does, every 0.1 s) costs no distance at all.
do
    local provider = addon.TravelGraph.DistanceProvider
    local calls = 0
    addon.TravelGraph.DistanceProvider = function(a, b) calls = calls + 1; return provider(a, b) end
    local x1, y1 = addon.Navigation.YardsPerUnit(1453)
    local first = calls
    local x2, y2 = addon.Navigation.YardsPerUnit(1453)
    check(x1 and y1 and x1 == x2 and y1 == y2, "the same scale on two calls: " .. tostring(x1) .. ", " .. tostring(y1))
    check(first == 2 and calls == first, "the first call measures (2 distances), the second makes none: " .. first .. " then " .. calls)
    local x3 = addon.Navigation.YardsPerUnit(1454)
    check(x3 and calls == first + 2, "another map is measured on its own")
    addon.TravelGraph.DistanceProvider = provider
end
