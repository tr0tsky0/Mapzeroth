local addonName, addon = ...

-- The route of the trip being followed, drawn on the world map (the design's "route on the map" board): on foot dotted, a flight
-- dashed, a boat solid, a teleport a ring and arrow where it leaves and where it lands, a small dot where each step
-- starts, a square at each stop of a tour and the end marked. What to draw is MapRoute's; this file puts it on the map's canvas, in whatever map the
-- player has open, and redraws it when the map changes. Colours come from the theme's map colours
-- (Theme:MapColor): the map is parchment and sepia, so every line and marker sits on a dark casing, a slightly
-- wider line under it, which keeps it readable on any of the map's art.
--
-- Each straight run of a line is one textured Line (and one more for its casing), the dots or dashes tiled along it
-- by its texture coordinates from one soft-edged picture (Media/Line*, made by tools/gen_media.py), so a long route
-- costs a few lines rather than one per dot, and its edges are smooth.
--
-- It draws on a frame of its own that fills the canvas, so it pans and zooms with the map, and sizes are
-- worked out against the canvas' scale so lines and markers look the same at any zoom. Frames are built
-- on first use. Drawing never raises an error into the map: a failure just leaves the route undrawn.

local RouteLines = {}
addon.RouteLines = RouteLines

local Theme = addon.Theme
local MapRoute = addon.MapRoute

local MEDIA = "Interface\\AddOns\\" .. addonName .. "\\Media\\"
-- Each style's tile: its picture, and the screen pixels one repeat covers along the line (`period`) and across it
-- (`thickness`, the casing's full width; the line itself is drawn inside that). These match tools/gen_media.py.
local LOOK = {
    foot = { tile = "LineDot", period = 12, thickness = 8 },
    flight = { tile = "LineDash", period = 18, thickness = 8 },
    boat = { tile = "LineSolid", period = 8, thickness = 8, solid = true },
    ability = { tile = "LineDot", period = 12, thickness = 8 },
}
RouteLines.LOOK = LOOK              -- for tests
-- Marker sizes: a step's start is a round dot, a tour stop a rounded square, the end a target; where a boat or
-- flight runs off the map (MapRoute's "edge") a ring in its colour; a teleport is a ring with an arrow out of it
-- where it leaves (portOut) and one with an arrow into it where it lands (portIn), in the teleport colour, never a
-- line. Each is a white picture (Media/, from tools/gen_media.py, drawn for these sizes) tinted, over its own dark
-- edge picture tinted with the casing colour.
local MARKER = { step = 7, edge = 14, portOut = 20, portIn = 20, stop = 11, dest = 15, bucket = 18, drop = 13 }
local PICTURE = {
    step = { MEDIA .. "Step", MEDIA .. "StepEdge" },
    stop = { MEDIA .. "Stop", MEDIA .. "StopEdge" },
    dest = { MEDIA .. "Dest", MEDIA .. "DestEdge" },
    edge = { MEDIA .. "Ring", MEDIA .. "RingEdge" },
    portOut = { MEDIA .. "PortOut", MEDIA .. "PortOutEdge" },
    portIn = { MEDIA .. "PortIn", MEDIA .. "PortInEdge" },
    bucket = { MEDIA .. "Bucket", MEDIA .. "BucketEdge" },
    drop = { MEDIA .. "Drop", MEDIA .. "DropEdge" },
}
RouteLines.PICTURE = PICTURE       -- for tests
-- A holiday route's stops (and its last one) drawn as that holiday's picture instead (plan.holiday, an addon.HOLIDAYS key).
local HOLIDAY_STOP = { hallows_end = "bucket" }
RouteLines.HOLIDAY_STOP = HOLIDAY_STOP
local DONE_ALPHA = 0.35            -- steps already done fade
-- Everything above is for a zone map. A continent or the whole world puts far more ground in the same space, so
-- lines and markers shrink there to keep from smothering it, by the map's kind (Enum.UIMapType: 0 cosmic,
-- 1 world, 2 continent; zones and anything smaller stay at 1). Lines that thin are all casing, so the world
-- map's have none.
local SHRINK = { [0] = 0.5, [1] = 0.5, [2] = 0.7 }
local NO_CASING = { [0] = true, [1] = true }
local MIN_THICKNESS = 4            -- screen pixels: shrunk below this, a dot is a smudge
-- The step being followed: its dots or dashes march toward where it ends, this many repeats of the pattern a second,
-- and a beacon (Theme:Beacon) swells round its end, this big at rest (screen pixels, before SHRINK). Both sit still
-- while motion is off (Theme:MotionOn).
local MARCH_RATE = 1
local BEACON = 30
RouteLines.MARCH_RATE = MARCH_RATE

local state = { plan = nil, current = nil, lines = {}, linesUsed = 0, casings = {}, casingsUsed = 0, badges = {}, badgesUsed = 0,
                marching = {}, phase = 0, walked = {} }
RouteLines.state = state            -- for tests

local function canvas()
    if WorldMapFrame and WorldMapFrame.GetCanvas then return WorldMapFrame:GetCanvas() end
end

local function ensureFrame()
    if state.frame then return state.frame end
    local parent = canvas()
    if not parent then return nil end
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints(parent)
    frame:SetFrameLevel((parent:GetFrameLevel() or 1) + 40)
    state.frame = frame
    return frame
end

-- The markers and the beacon stand on a frame of their own over the canvas, not on it: on the canvas their size
-- went with the zoom until the next redraw, and a zoom that jumps (OpenMap's) showed them huge for a frame. Here
-- each is pinned to a point on the canvas (its anchor), so it moves with the map while its size stays put. It
-- fills the map's scroll frame, which clips it as it does the canvas. Without one, the canvas frame itself.
local function ensureTop(frame)
    if state.top then return state.top end
    local c = canvas()
    local holder = c and c.GetParent and c:GetParent()
    if not holder then
        state.top = frame
        return frame
    end
    local top = CreateFrame("Frame", nil, holder)
    top:SetAllPoints(holder)
    state.top = top
    return top
end

-- A point on the canvas frame for a marker to be pinned to: (x, y) are the frame's own units from its top left.
local function pin(region, anchor, frame, x, y)
    anchor:ClearAllPoints()
    anchor:SetPoint("CENTER", frame, "TOPLEFT", x, -y)
    region:ClearAllPoints()
    region:SetPoint("CENTER", anchor, "CENTER", 0, 0)
end

-- The map draws its own art (the zone's detail layers, the explored-area overlays) in frames of its own, and a
-- frame under those is hidden by them. So ours goes just above the highest of them: the map's pins (points of
-- interest, the player's arrow) are meant to be above the art, so they stay above the route, or at least
-- level with it. Read from the map each time, since layers come and go with the map on show.
local function levelAbove(map, canvas)
    local level = canvas:GetFrameLevel() or 1
    local function scan(pool, wanted)
        if type(pool) ~= "table" or type(pool.EnumerateActive) ~= "function" then return end
        for frame in pool:EnumerateActive() do
            if not wanted or wanted(frame) then level = math.max(level, frame:GetFrameLevel() or 0) end
        end
    end
    scan(map.detailLayerPool)
    for template, pool in pairs(type(map.pinPools) == "table" and map.pinPools or {}) do
        if type(template) == "string" and template:find("Exploration") then scan(pool) end
    end
    return math.min(level + 1, 9990)
end

-- How many of our units make one screen pixel on the canvas.
local function unitOf(frame)
    local mine, ui = frame:GetEffectiveScale(), UIParent and UIParent:GetEffectiveScale()
    if mine and ui and mine > 0 then return ui / mine end
    return 1
end

-- Lines come from two pools: the casings (under) and the coloured lines (over), so no casing covers a line.
local function acquire(frame, pool, used, layer)
    state[used] = state[used] + 1
    local line = state[pool][state[used]]
    if not line then
        line = frame:CreateLine(nil, layer)
        state[pool][state[used]] = line
    end
    line:Show()
    return line
end

-- One straight run of a line in `look`, its edge (casing) picture if `edge`, from (x1, y1) to (x2, y2) off `anchor`
-- of `frame`. `from` and `to` are how far along the whole line it starts and ends, so the pattern carries on across
-- a bend; they and `thickness` (the tile's) are in the frame's units. `shift` (optional) moves the pattern that many
-- repeats on toward the end (the marching step). The minimap draws with this too.
function RouteLines.PlaceRun(line, look, edge, frame, anchor, x1, y1, x2, y2, from, to, thickness, r, g, b, alpha, shift)
    line:SetTexture(MEDIA .. look.tile .. (edge and "Edge" or ""), "REPEAT", "CLAMP", "TRILINEAR")
    local period = thickness * look.period / look.thickness
    shift = shift or 0
    line:SetTexCoord(from / period - shift, to / period - shift, 0, 1)
    line:SetThickness(thickness)
    line:SetVertexColor(r, g, b, alpha)
    line:SetStartPoint(anchor, frame, x1, y1)
    line:SetEndPoint(anchor, frame, x2, y2)
end
local function place(line, frame, look, edge, ax, ay, bx, by, from, to, thickness, r, g, b, alpha, shift)
    RouteLines.PlaceRun(line, look, edge, frame, "TOPLEFT", ax, -ay, bx, -by, from, to, thickness, r, g, b, alpha, shift)
end

-- One run, on its casing (unless the map has none: state.noCasing). `march`: it is the step being followed, so its
-- lines are listed for the marching (each with where it runs along the line, in repeats of its pattern).
local function run(frame, look, ax, ay, bx, by, from, to, thickness, r, g, b, alpha, march)
    local shift = march and state.phase or 0
    local period = thickness * look.period / look.thickness
    if not state.noCasing then
        local cr, cg, cb, ca = Theme:MapColor("casing", state.holiday)
        local casing = acquire(frame, "casings", "casingsUsed", "ARTWORK")
        place(casing, frame, look, true, ax, ay, bx, by, from, to, thickness, cr, cg, cb, ca * alpha, shift)
        if march then state.marching[#state.marching + 1] = { casing, from / period, to / period } end
    end
    local line = acquire(frame, "lines", "linesUsed", "OVERLAY")
    place(line, frame, look, false, ax, ay, bx, by, from, to, thickness, r, g, b, alpha, shift)
    if march then state.marching[#state.marching + 1] = { line, from / period, to / period } end
end

-- A marker: its picture on a dark edge. The minimap makes its markers with this too.
function RouteLines.NewBadge(parent)
    local badge = CreateFrame("Frame", nil, parent)
    badge.ring = badge:CreateTexture(nil, "BACKGROUND")
    badge.ring:SetAllPoints()
    badge.fill = badge:CreateTexture(nil, "BORDER")
    return badge
end

local function acquireBadge(frame)
    state.badgesUsed = state.badgesUsed + 1
    local badge = state.badges[state.badgesUsed]
    if not badge then
        badge = RouteLines.NewBadge(ensureTop(frame))
        badge.anchor = frame:CreateTexture(nil, "BACKGROUND")
        badge.anchor:SetSize(1, 1)
        state.badges[state.badgesUsed] = badge
    end
    badge:Show()
    return badge
end

-- The step being followed starts where the player is on it (MapRoute.Walked): the segment and fraction to start from,
-- or nil to draw it all. `player` is { x, y, xs, ys } in yards on this map; `key` names the piece for next time.
local function walkedPart(piece, player, key)
    local points, along = {}, 0
    for i, p in ipairs(piece.points) do
        local x, y = p.x * player.xs, p.y * player.ys
        if i > 1 then along = along + math.sqrt((x - points[i - 1].x) ^ 2 + (y - points[i - 1].y) ^ 2) end
        points[i] = { x = x, y = y, along = along }
    end
    -- Only a spot on this same line (MinimapLines says why).
    local last = state.walked[key]
    if last and last.source ~= piece.source then last = nil end
    local seg, t = addon.MapRoute.Walked(points, player.x, player.y, last)
    if seg then state.walked[key] = { seg = seg, t = t, source = piece.source } end
    return seg, t
end

local function drawPiece(frame, piece, unit, shrink, W, H, seg, cut)
    local look = LOOK[piece.style] or LOOK.foot
    local thickness = math.max(look.thickness * shrink, MIN_THICKNESS) * unit
    local r, g, b = Theme:MapColor(LOOK[piece.style] and piece.style or "foot", state.holiday)
    local alpha = (state.current and piece.step < state.current) and DONE_ALPHA or 1
    -- The step being followed: in the theme's colour for it (a holiday route keeps its own look), and marching.
    local now = state.following and piece.step == state.current
    if now and not state.holiday and Theme:CurrentStepColor() then r, g, b = Theme:CurrentStepColor() end
    local march = now and state.moving and not look.solid
    -- A solid line's runs reach half its width past each end, so a bend has no notch on its outside.
    local reach = look.solid and thickness / 2 or 0
    local along = 0
    for i = 1, #piece.points - 1 do
        local p, q = piece.points[i], piece.points[i + 1]
        local ax, ay, bx, by = p.x * W, p.y * H, q.x * W, q.y * H
        local dx, dy = bx - ax, by - ay
        local length = math.sqrt(dx * dx + dy * dy)
        if length > 0 and not (seg and i < seg) then
            -- From the player's spot on their segment, measured from the piece's start so the pattern stays put.
            local skip = (seg and i == seg) and cut * length or 0
            local sx, sy = ax + dx * (skip / length), ay + dy * (skip / length)
            local ux, uy = dx / length * reach, dy / length * reach
            run(frame, look, sx - ux, sy - uy, bx + ux, by + uy, along + skip - reach, along + length + reach,
                thickness, r, g, b, alpha, march)
        end
        along = along + length
    end
end

-- Dress a badge as `marker` (MapRoute's): its size (unscaled), picture and colours, faded if its step is before
-- `current`; `holiday` for a holiday route's look. Where it goes is the caller's.
function RouteLines.StyleBadge(badge, marker, current, holiday)
    local shape = marker.kind
    if (shape == "stop" or shape == "dest") and holiday and HOLIDAY_STOP[holiday] then shape = HOLIDAY_STOP[holiday] end
    local size = MARKER[shape] or MARKER.step
    badge:SetSize(size, size)
    local picture = PICTURE[shape] or PICTURE.step
    badge.fill:SetTexture(picture[1], "CLAMP", "CLAMP", "TRILINEAR")
    badge.ring:SetTexture(picture[2], "CLAMP", "CLAMP", "TRILINEAR")
    badge.fill:ClearAllPoints()
    badge.fill:SetAllPoints()
    local r, g, b
    local done = false
    if marker.kind == "dest" then
        r, g, b = Theme:MapColor("dest", holiday)
    elseif marker.kind == "portOut" or marker.kind == "portIn" then
        r, g, b = Theme:MapColor("ability")
        done = current and marker.step < current
    elseif marker.kind == "edge" then
        r, g, b = Theme:MapColor(LOOK[marker.style] and marker.style or "foot", holiday)
        done = current and marker.step < current
    elseif marker.kind == "stop" then
        r, g, b = Theme:MapColor("stop", holiday)
        done = current and marker.step < current
    elseif marker.kind == "drop" then
        r, g, b = Theme:MapColor("foot", holiday)
        done = current and marker.step < current
    else
        r, g, b = Theme:MapColor(LOOK[marker.style] and marker.style or "foot", holiday)
        done = current and marker.index < current
    end
    local alpha = done and DONE_ALPHA or 1
    local cr, cg, cb, ca = Theme:MapColor("casing", holiday)
    badge.ring:SetVertexColor(cr, cg, cb, math.max(ca, 0.9) * alpha)
    badge.fill:SetVertexColor(r, g, b, alpha)
end

-- Whether `marker` (MapRoute's) is where step `current` of `total` ends: the next step's dot, the teleport that
-- starts the next step, this step's landing or tour stop, or the route's end after its last step.
function RouteLines.EndsStep(marker, current, total)
    local kind = marker.kind
    if kind == "step" then return marker.index == current + 1 end
    if kind == "portOut" then return marker.step == current + 1 end
    if kind == "portIn" or kind == "stop" then return marker.step == current end
    if kind == "dest" then return current == total end
    return false
end

-- The colour of the step being followed (and its beacon): the theme's colour for it, else its travel style's.
function RouteLines.CurrentColor(plan, current)
    local holiday = plan.holiday
    if not holiday and Theme:CurrentStepColor() then return Theme:CurrentStepColor() end
    local step = plan.steps[current]
    local style = step and MapRoute:StyleOf(step.method)
    return Theme:MapColor(LOOK[style] and style or "foot", holiday)
end

-- `scale`: the badge's, on the frame over the canvas (see ensureTop).
local function drawMarker(frame, marker, scale, W, H)
    local badge = acquireBadge(frame)
    badge:SetScale(scale)
    pin(badge, badge.anchor, frame, marker.x * W, marker.y * H)
    RouteLines.StyleBadge(badge, marker, state.current, state.holiday)
end

-- How much smaller than on a zone map to draw on map `mapID` (see SHRINK), and whether its lines go without casing.
local function shrinkFor(mapID)
    local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    return info and SHRINK[info.mapType] or 1, info and NO_CASING[info.mapType] or false
end
RouteLines.ShrinkFor = shrinkFor    -- for tests

-- OpenMap (another addon) draws every zone stitched into one map over Blizzard's, and the map underneath is only
-- the zone the view is on. While it does, a point is placed through its API (its docs/api.md): where it is on that
-- map's canvas, outside 0-1 too, so the route carries on over the zones round it. nil: not loaded, or not stitching.
local function openMap()
    local om = OpenMapAPI
    if type(om) == "table" and om.major == 1 and (om.version or 0) >= 2 and type(om.IsStitched) == "function"
        and om.IsStitched() then
        return om
    end
end
RouteLines.OpenMap = openMap              -- for tests

local function stitchedPoint(point)
    local continent, wx, wy
    if point.mapID then
        local ok, c, world = pcall(C_Map.GetWorldPosFromMapPos, point.mapID, CreateVector2D(point.x, point.y))
        if not (ok and world) then return nil end
        continent, wx, wy = c, world:GetXY()
    elseif point.world then
        continent, wx, wy = point.world.continent, point.world.x, point.world.y
    end
    local om = continent and openMap()
    if not om then return nil end
    return om.CanvasFromWorldPos(continent, wx, wy)
end

-- A plan's pieces on a map, worked out once: the trip's redraws as the player moves (twice a second) and a zoom's
-- (every frame of it) draw the same ones. Worked out again for another plan or map, or another road setting, or
-- when OpenMap starts or stops stitching, or a ground line lands (MapRoute.lineGen).
local pieceCache = {}
local function piecesFor(plan, mapID)
    local c, k = pieceCache, addon.RoadNet and addon.RoadNet:Offroad()
    local stitched = openMap() ~= nil
    local gen = MapRoute.lineGen
    if not (c.plan == plan and c.mapID == mapID and c.k == k and c.steps == #plan.steps and c.stitched == stitched
            and c.gen == gen) then
        c.plan, c.mapID, c.k, c.steps, c.stitched, c.gen = plan, mapID, k, #plan.steps, stitched, gen
        c.pieces, c.markers = MapRoute:Pieces(plan, mapID, stitched and stitchedPoint or nil)
    end
    return c.pieces, c.markers
end

local function draw(frame, plan, mapID)
    local W, H = frame:GetWidth(), frame:GetHeight()
    if not (W and H and W > 0 and H > 0) then return end
    local shrink, noCasing = shrinkFor(mapID)
    local unit = unitOf(frame)
    state.noCasing = noCasing
    state.holiday = plan.holiday           -- a holiday route's look (Theme:MapColor, HOLIDAY_STOP)
    -- Only a trip being followed has a step on now (not a route the panel is only showing).
    state.following = plan == state.plan and state.current ~= nil
    state.moving = state.following and Theme:MotionOn()
    local pieces, markers = piecesFor(plan, mapID)
    -- Where the player is on this map, in yards, to leave out the part of the step behind them (none on a map with
    -- no scale, or one they aren't on).
    local player
    if state.following then
        local xs, ys = addon.Navigation.YardsPerUnit(mapID)
        local px, py
        if xs and openMap() then
            -- Stitched: the player can be on a zone beside the one underneath, so placed as the route's points are.
            local best = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
            local pos = best and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(best, "player")
            if pos then
                local bx, by = pos:GetXY()
                if bx and not (bx == 0 and by == 0) then px, py = stitchedPoint({ mapID = best, x = bx, y = by }) end
            end
        else
            local pos = xs and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
            if pos then px, py = pos:GetXY() end
        end
        if px and not (px == 0 and py == 0) then player = { x = px * xs, y = py * ys, xs = xs, ys = ys } end
    end
    local count = {}
    for _, piece in ipairs(pieces) do
        local seg, t
        if player and piece.step == state.current then
            count[piece.step] = (count[piece.step] or 0) + 1
            seg, t = walkedPart(piece, player, piece.step .. ":" .. count[piece.step])
        end
        drawPiece(frame, piece, unit, shrink, W, H, seg, t)
    end
    local top = ensureTop(frame)
    local scale = unitOf(top) * shrink
    for _, marker in ipairs(markers) do drawMarker(frame, marker, scale, W, H) end
    -- The beacon, on the first marker where the step being followed ends (none on this map: none shown).
    if state.following then
        for _, marker in ipairs(markers) do
            if RouteLines.EndsStep(marker, state.current, #plan.steps) then
                local beacon = state.beacon or Theme:Beacon(top)
                state.beacon = beacon
                if not state.beaconAnchor then
                    state.beaconAnchor = frame:CreateTexture(nil, "BACKGROUND")
                    state.beaconAnchor:SetSize(1, 1)
                end
                beacon:SetSize(BEACON, BEACON)
                beacon:SetScale(scale)
                pin(beacon, state.beaconAnchor, frame, marker.x * W, marker.y * H)
                beacon:Paint(RouteLines.CurrentColor(plan, state.current))
                beacon:Show()
                beacon:SetMoving(state.moving)
                break
            end
        end
    end
    -- March: move the step's pattern on every frame while the map is open (this frame is hidden with it).
    frame:SetScript("OnUpdate", #state.marching > 0 and RouteLines.March or nil)
end

-- One frame of the marching: every line of the step being followed, its pattern moved on toward the step's end.
function RouteLines.March(_, elapsed)
    state.phase = (state.phase + (elapsed or 0) * MARCH_RATE) % 1
    local shift = state.phase
    for _, m in ipairs(state.marching) do m[1]:SetTexCoord(m[2] - shift, m[3] - shift, 0, 1) end
end

-- Take down everything drawn (the pieces stay pooled for next time).
-- (`keepBeacon`: a redraw as the player moves, where the beacon stays put and keeps swelling.)
function RouteLines:Hide(keepBeacon)
    for i = 1, state.linesUsed do state.lines[i]:Hide() end
    for i = 1, state.casingsUsed do state.casings[i]:Hide() end
    for i = 1, state.badgesUsed do state.badges[i]:Hide() end
    state.linesUsed, state.casingsUsed, state.badgesUsed = 0, 0, 0
    state.marching = {}
    if state.beacon and not keepBeacon then
        state.beacon:SetMoving(false)
        state.beacon:Hide()
    end
    if state.frame then state.frame:SetScript("OnUpdate", nil) end
end

-- OpenMap switching between its stitched map and Blizzard's: placed the other way now. Hooked the first time the
-- map draws (OpenMap can load after us, and after the map).
local function watchOpenMap()
    if state.openMapWatched or type(OpenMapAPI) ~= "table" or type(OpenMapAPI.RegisterCallback) ~= "function" then return end
    state.openMapWatched = true
    pcall(OpenMapAPI.RegisterCallback, RouteLines, "OpenMap_StitchedChanged", function() RouteLines:Redraw() end)
end

-- Draw the plan again on the map that is open.
function RouteLines:Redraw(keepBeacon)
    watchOpenMap()
    self:Hide(keepBeacon)
    local plan = state.plan or state.preview      -- the trip being followed comes first
    local NG = addon.NavGround
    local trace = self.traceNext and NG and NG.Trace     -- a redraw for a line that landed (MapRoute.LinesChanged)
    self.traceNext = nil
    if not plan or not addon.Options:Get("showRouteOnMap") then
        if trace then trace("map", plan and "route off on the map" or "no plan") end
        return
    end
    local map = WorldMapFrame
    if not (map and map.GetMapID and map:IsShown()) then
        if trace then trace("map", "map closed") end
        return
    end
    local frame = ensureFrame()
    if not frame then return end
    local ok, err = pcall(function()
        local level = levelAbove(map, frame:GetParent() or canvas())
        -- OpenMap's stitched art stands far above the map's own, and covers whatever is under it.
        local om = openMap()
        local top = om and type(om.ArtTopLevel) == "function" and om.ArtTopLevel()
        if type(top) == "number" then level = math.min(math.max(level, top + 2), 9990) end
        frame:SetFrameLevel(level)
        local top = ensureTop(frame)
        if top ~= frame then
            top:SetFrameStrata(frame:GetFrameStrata())
            top:SetFrameLevel(math.min(level + 1, 9999))
        end
        draw(frame, plan, map:GetMapID())
        if trace then
            local walks, lines = 0, 0
            for _, step in ipairs(plan.steps or {}) do
                if step.method == "walk" then
                    walks = walks + 1
                    if step.ground and step.ground.done then lines = lines + 1 end
                end
            end
            trace("map", ("drawn on map %s, %s, %d pieces, walks %d with lines %d"):format(tostring(map:GetMapID()),
                plan == state.plan and "trip" or "preview", #(pieceCache.pieces or {}), walks, lines))
        end
    end)
    if not ok then
        if trace then trace("map", "error: " .. tostring(err)) end
        state.error = err              -- kept for the tools; the map carries on
        self:Hide()
    end
end

-- Follow the trip that has been started: draw its plan, and fade the steps before `current`. nil stops.
-- (The navigator hands this over as the trip updates. A route only planned on the panel is Preview's.)
function RouteLines:Follow(plan, current)
    if plan ~= state.plan then
        state.plan, state.current = plan, current
        state.walked = {}
        self:Redraw()
    elseif state.current ~= current then
        state.current = current
        state.walked = {}
        self:Redraw()
    elseif plan and WorldMapFrame and WorldMapFrame:IsShown() then
        self:Redraw(true)               -- the same step, the player further along it: the part behind them goes
    end
end

-- A route planned on the panel but not started: drawn while it is on show there, unless a trip is being followed
-- (that one is drawn instead). nil takes it down.
function RouteLines:Preview(plan)
    if plan == state.preview then return end
    state.preview = plan
    if not state.plan then self:Redraw() end
end

-- Which step the trip is on: earlier ones fade.
function RouteLines:SetCurrent(index)
    if state.current == index then return end
    state.current = index
    self:Redraw()
end

-- The map's scale changed (a zoom).
local zoomBusy, zoomAgain = false, false
function RouteLines.OnZoom()
    if not (C_Timer and C_Timer.After) then return RouteLines:Redraw() end
    if zoomBusy then
        zoomAgain = true
        return
    end
    zoomBusy = true
    RouteLines:Redraw(true)
    C_Timer.After(0, function()
        zoomBusy = false
        if zoomAgain then
            zoomAgain = false
            RouteLines:Redraw(true)
        end
    end)
end

-- Redraw when the map opens or changes what it shows (another map, a zoom). Nothing is drawn while the map is
-- closed, so a step reached then has to be drawn on opening, when the map may come up with no change of its own.
function RouteLines:Init()
    if state.hooked or not WorldMapFrame then return end
    state.hooked = true
    addon.Options:OnChange(function(key) if key == "showRouteOnMap" or key == "routeMode" or key == "groundMode"
        or key == "groundRough" then RouteLines:Redraw() end end)
    WorldMapFrame:HookScript("OnShow", function() RouteLines:Redraw() end)
    if WorldMapFrame.OnMapChanged then
        hooksecurefunc(WorldMapFrame, "OnMapChanged", function() RouteLines:Redraw() end)
    end
    -- A zoom changes the scale on every frame it animates, sometimes more than once a frame. The first change in a
    -- frame redraws at once: put off to the next frame, the markers keep the old scale for a frame, and a zoom that
    -- jumps (OpenMap's) flashes them huge. Further changes that frame make one more redraw, next frame.
    if WorldMapFrame.OnCanvasScaleChanged then
        hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", function() RouteLines.OnZoom() end)
    end
end
