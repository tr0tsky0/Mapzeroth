local addonName, addon = ...

-- The route on the minimap, for the trip being followed (Navigator hands it over): the same looks as on the
-- world map (dots on foot, dashes for flights, solid for boats, each on a dark casing in the theme's map colours,
-- and the same markers: where steps start, teleports, stops and the end), smaller, drawn round the player. Lines and
-- markers are drawn with RouteLines' own pieces (textured runs, badges).
--
-- The minimap is a window on the world, centred on the player, north up unless the player has set it to rotate:
-- round, unless a minimap addon has made it square or square in some corners (it says so through the global
-- GetMinimapShape(), as minimap buttons read it). How many yards it spans depends on its zoom and on whether the player is indoors: the
-- client says (C_Minimap.GetViewRadius()). One that doesn't has separate zoom scales for each and no call to ask which,
-- so there it is found by nudging the zoom and seeing which of its two settings follows, falling back to IsIndoors().
-- Each piece of the route is worked out in yards on the
-- map the player is on, with how far along it each point is (so the dots stay put on the ground as the player
-- moves), and every 0.1 s its runs are shifted to the player, turned if the minimap rotates, scaled to pixels
-- and clipped to its shape. A marker past the rim isn't shown (the navigator's arrow already points the way).
-- It draws nothing if the client can't do this (IsAvailable), or the setting is
-- off. Colours come from the theme.

local MinimapLines = {}
addon.MinimapLines = MinimapLines

local Theme = addon.Theme
local MapRoute = addon.MapRoute

-- How many yards the minimap spans across, by zoom level (0 furthest out), for when the client doesn't say.
local SIZES = {
    indoor = { [0] = 300, 240, 180, 120, 80, 50 },
    outdoor = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 },
}

local DROP_PASSED = 2          -- yd: a drop marker behind the player's spot on the line, or this little ahead, counts as passed
local SCALE = 0.7              -- lines and markers, against their size on a zone map
local MARGIN = 3               -- keep the route off the rim
local INTERVAL = 0.1           -- seconds between redraws
local DONE_ALPHA = 0.35        -- steps already done fade
local BEACON = 30              -- the beacon round where the step ends (RouteLines'), at rest, before SCALE

local state = { plan = nil, current = nil, lines = {}, used = 0, casings = {}, casingsUsed = 0, badges = {}, badgesUsed = 0,
                indoors = false, built = nil, pieces = {}, markers = {}, phase = 0, walked = {} }
MinimapLines.state = state     -- for tests and tools

-- Can this client draw on the minimap? (The settings page says so when it can't.)
function MinimapLines:IsAvailable()
    return Minimap ~= nil and type(Minimap.GetZoom) == "function" and type(Minimap.GetWidth) == "function"
        and type(GetPlayerFacing) == "function" and C_Map ~= nil and type(C_Map.GetPlayerMapPosition) == "function"
        and type(C_Map.GetBestMapForUnit) == "function" and type(CreateFrame) == "function"
end

local function enabled()
    return addon.Options:Get("showRouteOnMinimap")
end

-- How many yards the client says the minimap shows from its centre to its rim, or nil when it doesn't say (no such call,
-- a secret, nothing yet).
local function viewRadius()
    if not (C_Minimap and type(C_Minimap.GetViewRadius) == "function") then return nil end
    local ok, yards = pcall(C_Minimap.GetViewRadius)
    if not ok or type(yards) ~= "number" or (issecretvalue and issecretvalue(yards)) or yards <= 0 then return nil end
    return yards
end

-- Without viewRadius: find out whether the minimap is on its indoor or outdoor zoom scale (see the top of the file). The client
-- keeps one zoom setting (CVar) for each and changes the one for the mode it is in when the zoom changes,
-- so: nudge the zoom to a level neither setting has, see which setting followed, and put it back. If neither
-- did (a client that updates them later), the game's own IsIndoors() decides, and failing that, outdoors.
-- It runs on MINIMAP_UPDATE_ZOOM, and the nudge is itself a zoom change: the event it sets off (at once or a moment
-- later) must not nudge again, or it would go round for ever. So not while nudging, nor shortly after a nudge while
-- the zoom and both settings are as that nudge left them (only its own echo then).
local ECHO_SECONDS = 1
local nudging, lastNudge = false, nil       -- lastNudge = { at, zoom, outdoor, indoor } as the last nudge left them
local function refreshIndoors(force)
    if nudging then return end
    state.measured = viewRadius() ~= nil
    if state.measured then return end          -- the client says: the player's zoom is left alone
    if not (GetCVar and Minimap.SetZoom) then return end
    local zoom = Minimap:GetZoom()
    local outdoorBefore, indoorBefore = tonumber(GetCVar("minimapZoom")), tonumber(GetCVar("minimapInsideZoom"))
    local now = GetTime and GetTime() or 0
    local last = lastNudge
    if not force and last and now - last.at < ECHO_SECONDS and last.zoom == zoom and last.outdoor == outdoorBefore
            and last.indoor == indoorBefore then
        return
    end
    local target
    for level = 0, 5 do
        if level ~= zoom and level ~= outdoorBefore and level ~= indoorBefore then target = level break end
    end
    local indoors
    if target then
        nudging = true
        local ok, outdoorAfter, indoorAfter = pcall(function()
            Minimap:SetZoom(target)
            local o, i = tonumber(GetCVar("minimapZoom")), tonumber(GetCVar("minimapInsideZoom"))
            Minimap:SetZoom(zoom)
            return o, i
        end)
        nudging = false
        lastNudge = { at = now, zoom = Minimap:GetZoom(), outdoor = tonumber(GetCVar("minimapZoom")),
                      indoor = tonumber(GetCVar("minimapInsideZoom")) }
        if ok and outdoorAfter ~= outdoorBefore then indoors = false
        elseif ok and indoorAfter ~= indoorBefore then indoors = true end
    end
    if indoors == nil then indoors = IsIndoors ~= nil and IsIndoors() and true or false end
    state.indoors = indoors
    state.built = nil
end

local function yardsAcross()
    local radius = viewRadius()
    if radius then return radius * 2 end
    if state.measured then refreshIndoors(true) end       -- it said until now, so the scale was never looked for
    local scale = SIZES[state.indoors and "indoor" or "outdoor"]
    return scale[Minimap:GetZoom()] or scale[3]
end

-- How many yards the minimap spans now, whether that is taken from the indoor scale, and whether the client said it
-- itself, in which case neither scale was used (for the tools).
function MinimapLines:YardsAcross()
    if not self:IsAvailable() then return nil end
    local across = yardsAcross()
    local measured = viewRadius() ~= nil
    return across, not measured and state.indoors, measured
end

-- The zoom and zone events only matter while a trip is drawn: listen for them then, and not the rest of the session.
local function watchIndoors(on)
    local frame = state.frame
    if not frame or state.watching == on then return end
    state.watching = on
    local method = on and frame.RegisterEvent or frame.UnregisterEvent
    if not method then return end
    pcall(method, frame, "MINIMAP_UPDATE_ZOOM")
    pcall(method, frame, "ZONE_CHANGED_NEW_AREA")
end

local function ensureFrame()
    if state.frame then return state.frame end
    local frame = CreateFrame("Frame", nil, Minimap)
    frame:SetAllPoints(Minimap)
    frame:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 2)
    frame:SetScript("OnUpdate", function(_, elapsed)
        state.phase = (state.phase + elapsed * addon.RouteLines.MARCH_RATE) % 1     -- the marching step's pattern
        state.since = (state.since or 0) + elapsed
        if state.since >= INTERVAL then
            state.since = 0
            MinimapLines:Update()
        end
    end)
    frame:SetScript("OnEvent", function(_, event) refreshIndoors(event == "ZONE_CHANGED_NEW_AREA") end)
    state.frame = frame
    watchIndoors(state.plan ~= nil)
    refreshIndoors(true)
    return frame
end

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

-- One run, on its casing; `shift` moves its pattern on (the marching step).
local function run(frame, look, x1, y1, x2, y2, from, to, thickness, r, g, b, alpha, shift)
    local place = addon.RouteLines.PlaceRun
    local cr, cg, cb, ca = Theme:MapColor("casing", state.plan and state.plan.holiday)
    place(acquire(frame, "casings", "casingsUsed", "ARTWORK"), look, true, frame, "CENTER", x1, y1, x2, y2, from, to,
        thickness, cr, cg, cb, ca * alpha, shift)
    place(acquire(frame, "lines", "used", "OVERLAY"), look, false, frame, "CENTER", x1, y1, x2, y2, from, to,
        thickness, r, g, b, alpha, shift)
end

local function acquireBadge(frame)
    state.badgesUsed = state.badgesUsed + 1
    local badge = state.badges[state.badgesUsed]
    if not badge then
        badge = addon.RouteLines.NewBadge(frame)
        state.badges[state.badgesUsed] = badge
    end
    badge:Show()
    return badge
end

-- keepBeacon: the 0.1 s redraw, which moves the beacon or hides it itself (hiding it each time would start its swell over).
local function hideAll(keepBeacon)
    for i = 1, state.used do state.lines[i]:Hide() end
    for i = 1, state.casingsUsed do state.casings[i]:Hide() end
    for i = 1, state.badgesUsed do state.badges[i]:Hide() end
    state.used, state.casingsUsed, state.badgesUsed = 0, 0, 0
    if state.beacon and not keepBeacon then state.beacon:Hide() end
end

-- The route in yards on map `mapID` (x east, y south): each piece's points with how far along it they are, and the
-- markers.
local function rebuild(mapID)
    state.pieces, state.markers = {}, {}
    state.built = { mapID = mapID, plan = state.plan, gen = MapRoute.lineGen }
    local xScale, yScale = addon.Navigation.YardsPerUnit(mapID)
    if not xScale then return end
    local pieces, markers = MapRoute:Pieces(state.plan, mapID)
    for _, piece in ipairs(pieces) do
        local points, along = {}, 0
        for i, p in ipairs(piece.points) do
            local x, y = p.x * xScale, p.y * yScale
            if i > 1 then along = along + math.sqrt((x - points[i - 1].x) ^ 2 + (y - points[i - 1].y) ^ 2) end
            points[i] = { x = x, y = y, along = along, swim = p.swim, climb = p.climb, drop = p.drop }
        end
        state.pieces[#state.pieces + 1] = { style = piece.style, step = piece.step, points = points, source = piece.source }
    end
    -- A drop's place on its walk ("step:piece", the key draw keeps the walked part under, and yards along), so it can
    -- go once the player is past it.
    local function onPiece(step, x, y)
        local ordinal = 0
        for _, piece in ipairs(state.pieces) do
            if piece.step == step then
                ordinal = ordinal + 1
                for _, p in ipairs(piece.points) do
                    if p.x == x and p.y == y then return step .. ":" .. ordinal, p.along end
                end
            end
        end
    end
    for _, marker in ipairs(markers) do
        local copy = {}
        for k, v in pairs(marker) do copy[k] = v end
        copy.x, copy.y = marker.x * xScale, marker.y * yScale
        if copy.kind == "drop" then copy.piece, copy.along = onPiece(copy.step, copy.x, copy.y) end
        state.markers[#state.markers + 1] = copy
    end
end

local function draw(frame)
    local mapID = C_Map.GetBestMapForUnit("player")
    local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return end
    local px, py = pos:GetXY()
    if not px or (px == 0 and py == 0) then return end

    local width = Minimap:GetWidth()
    if not width or width <= 0 then return end
    local radius = width / 2 - MARGIN
    -- Round unless a minimap addon has made it square (or square in some corners) and says so.
    local shape = type(GetMinimapShape) == "function" and GetMinimapShape() or "ROUND"
    local quarters = MapRoute.MINIMAP_SHAPES[shape] or MapRoute.MINIMAP_SHAPES.ROUND
    local ypp = yardsAcross() / width
    local built = state.built
    -- worked out again for another map or plan, or when a ground line has landed (MapRoute.lineGen): kept, the walk
    -- stayed undrawn until the minimap's zoom changed (going indoors), Stage 3 in-game test
    if not built or built.mapID ~= mapID or built.plan ~= state.plan or built.gen ~= MapRoute.lineGen then
        rebuild(mapID)
        local NG = addon.NavGround
        if state.traceNext and NG and NG.Trace then
            local walks, lines = 0, 0
            for _, step in ipairs(state.plan.steps or {}) do
                if step.method == "walk" then
                    walks = walks + 1
                    if step.ground and step.ground.done then lines = lines + 1 end
                end
            end
            NG.Trace("minimap", ("rebuilt on map %s, %d pieces, walks %d with lines %d"):format(tostring(mapID),
                #state.pieces, walks, lines))
        end
    end
    local xScale, yScale = addon.Navigation.YardsPerUnit(mapID)
    if not xScale then return end
    local playerX, playerY = px * xScale, py * yScale

    -- The minimap turns with the player if they have set it to.
    local angle = 0
    if GetCVar and GetCVar("rotateMinimap") == "1" then angle = -(GetPlayerFacing() or 0) end
    local function toPixels(x, y)
        local east, north = x - playerX, -(y - playerY)
        if angle ~= 0 then east, north = MapRoute.Rotate(east, north, angle) end
        return east / ypp, north / ypp
    end

    local unit = 1
    local mine, ui = frame:GetEffectiveScale(), UIParent and UIParent:GetEffectiveScale()
    if mine and ui and mine > 0 then unit = ui / mine end

    local RouteLines = addon.RouteLines
    local LOOK = RouteLines.LOOK
    local holiday = state.plan.holiday
    local moving = state.current ~= nil and Theme:MotionOn()
    local ordinal, walkedTo = {}, {}       -- walkedTo: "step:piece" -> yards along it the player has come
    for _, piece in ipairs(state.pieces) do
        local look = LOOK[piece.style] or LOOK.foot
        local thickness = look.thickness * SCALE * unit
        local r, g, b = Theme:MapColor(LOOK[piece.style] and piece.style or "foot", holiday)
        local alpha = (state.current and piece.step < state.current) and DONE_ALPHA or 1
        -- The step being followed: in the theme's colour for it (not on a holiday route), its pattern marching.
        local now = state.current ~= nil and piece.step == state.current
        if now and not holiday and Theme:CurrentStepColor() then r, g, b = Theme:CurrentStepColor() end
        local shift = (now and moving and not look.solid) and state.phase or 0
        -- The step being followed starts where the player is on it: the part behind them is gone.
        local first, cut = 1, nil
        if now then
            -- Kept by step (and which of its pieces), so a rebuild on another map doesn't forget how far they came.
            ordinal[piece.step] = (ordinal[piece.step] or 0) + 1
            local key = piece.step .. ":" .. ordinal[piece.step]
            -- Only a spot on this same line: one kept from the line before (the stand-in a re-plan draws, then the
            -- ground line landing in its place) is a segment number on other points, often far ahead, and since the
            -- spot never moves back the line stayed gone from the player to there for the whole step (Shaun,
            -- Desolace, 2026-12-21).
            local last = state.walked[key]
            if last and last.source ~= piece.source then last = nil end
            -- The arrow's own spot on the line, so the two can't disagree (Shaun, Maraudon, 2026-12-22); its own
            -- reckoning when the piece isn't the arrow's whole line, or the player is well off it.
            local seg, t, count = addon.Navigation.OnLine(state.plan.steps[piece.step], mapID, playerX, playerY)
            if not seg or count ~= #piece.points then
                seg, t = MapRoute.Walked(piece.points, playerX, playerY, last)
            end
            if seg then
                state.walked[key] = { seg = seg, t = t, source = piece.source }
                local a, b = piece.points[seg], piece.points[seg + 1]
                first = seg
                cut = { x = a.x + t * (b.x - a.x), y = a.y + t * (b.y - a.y), along = a.along + t * (b.along - a.along) }
                walkedTo[key] = cut.along
            end
        end
        -- Travel colours (MapRoute.TravelColor): the step being followed, each leg in the colour of its ground.
        local tint = now and addon.Options:Get("travelColors")
        for i = first, #piece.points - 1 do
            local p, q = piece.points[i], piece.points[i + 1]
            local r, g, b = r, g, b
            if tint then
                local tr, tg, tb = MapRoute.TravelColor(p.swim, p.climb, p.drop)
                if tr then r, g, b = tr, tg, tb end
            end
            if i == first and cut then p = cut end
            local ax, ay = toPixels(p.x, p.y)
            local bx, by = toPixels(q.x, q.y)
            -- A run with both ends past the same side of the minimap's square can't show: skipped before ClipShape,
            -- which makes two tables a run (a ground line's hundreds of runs, ten times a second)
            local off = (ax > radius and bx > radius) or (ax < -radius and bx < -radius)
                or (ay > radius and by > radius) or (ay < -radius and by < -radius)
            if not off and (bx ~= ax or by ~= ay) then
                for _, part in ipairs(MapRoute.ClipShape(ax, ay, bx, by, radius, quarters)) do
                    -- Where the clipped run starts and ends along the line, in pixels, so the pattern stays on the ground.
                    local x1, y1, x2, y2 = part[1], part[2], part[3], part[4]
                    local start = p.along / ypp
                    local from = start + math.sqrt((x1 - ax) ^ 2 + (y1 - ay) ^ 2)
                    local to = start + math.sqrt((x2 - ax) ^ 2 + (y2 - ay) ^ 2)
                    run(frame, look, x1, y1, x2, y2, from, to, thickness, r, g, b, alpha, shift)
                end
            end
        end
    end

    local beaconAt
    for _, marker in ipairs(state.markers) do
        local x, y = toPixels(marker.x, marker.y)
        -- A drop is gone once passed: on a step already done, or behind the player on the one being walked.
        local passed = marker.kind == "drop" and state.current ~= nil and (marker.step < state.current
            or (marker.step == state.current and marker.piece and walkedTo[marker.piece] ~= nil
                and marker.along <= walkedTo[marker.piece] + DROP_PASSED))
        if not passed and MapRoute.InsideShape(x, y, radius, quarters) then
            local badge = acquireBadge(frame)
            badge:SetScale(unit * SCALE)
            badge:ClearAllPoints()
            badge:SetPoint("CENTER", frame, "CENTER", x / (unit * SCALE), y / (unit * SCALE))
            RouteLines.StyleBadge(badge, marker, state.current, holiday)
            if not beaconAt and state.current and RouteLines.EndsStep(marker, state.current, #state.plan.steps) then
                beaconAt = { x, y }
            end
        end
    end
    -- The beacon where the step ends, while that is on the minimap.
    if beaconAt then
        local beacon = state.beacon or Theme:Beacon(frame)
        state.beacon = beacon
        beacon:SetSize(BEACON, BEACON)
        beacon:SetScale(unit * SCALE)
        beacon:ClearAllPoints()
        beacon:SetPoint("CENTER", frame, "CENTER", beaconAt[1] / (unit * SCALE), beaconAt[2] / (unit * SCALE))
        beacon:Paint(RouteLines.CurrentColor(state.plan, state.current))
        beacon:Show()
        beacon:SetMoving(moving)
        state.beaconPlaced = true
    end
end

-- Draw the route for where the player is now. Never raises an error into the minimap.
function MinimapLines:Update(traced)
    state.traceNext = traced
    hideAll(true)
    if not (state.plan and enabled() and self:IsAvailable()) then
        local NG = addon.NavGround
        if traced and NG and NG.Trace then
            NG.Trace("minimap", not state.plan and "no trip" or not enabled() and "route off on the minimap"
                or "minimap not available")
        end
        hideAll()
        return
    end
    local frame = ensureFrame()
    state.beaconPlaced = false
    local ok, err = pcall(draw, frame)
    state.traceNext = nil
    if not ok then
        local NG = addon.NavGround
        if traced and NG and NG.Trace then NG.Trace("minimap", "error: " .. tostring(err)) end
        state.error = err
        hideAll()
    elseif state.beacon and not state.beaconPlaced then
        state.beacon:SetMoving(false)
        state.beacon:Hide()
    end
end

-- Follow this plan (the trip being followed) and its current step; nil stops. Called as the trip updates.
function MinimapLines:Follow(plan, current)
    state.current = current
    if plan == state.plan then
        if state.frame and not plan then hideAll() end
        return
    end
    state.plan = plan
    state.built = nil
    state.walked = {}                  -- "step:piece" -> where the player was last on it, { seg, t } (MapRoute.Walked)
    watchIndoors(plan ~= nil)
    if not plan then
        hideAll()
        if state.frame then state.frame:Hide() end
        return
    end
    if enabled() and self:IsAvailable() then
        ensureFrame():Show()
        self:Update()
    end
end

-- The settings: switching it on or off takes effect at once.
addon.Options:OnChange(function(key)
    if key == "routeMode" or key == "groundMode" or key == "groundRough" then
        if enabled() and state.plan and MinimapLines:IsAvailable() then MinimapLines:Update() end
        return
    end
    if key ~= "showRouteOnMinimap" then return end
    if enabled() and state.plan and MinimapLines:IsAvailable() then
        ensureFrame():Show()
        MinimapLines:Update()
    else
        hideAll()
        if state.frame then state.frame:Hide() end
    end
end)
