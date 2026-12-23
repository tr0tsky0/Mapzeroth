local addonName, addon = ...

-- The way ahead as the game's own map waypoint (setting routePin, off by default). While a trip is followed, the
-- waypoint sits a little way on along the route (Navigation:PinSpot) and is tracked, so the in-world marker, the
-- minimap and the world map all show where to go next. Get near it and it moves on; a new step moves it at once.
-- Addons can't draw on the ground, so a string of pins is the nearest thing to a line on it.
--
-- Forever never shows the game's in-world marker (its target state reads Invalid and the frame stays at alpha 0), so
-- there our own beacon rides the game's navigation frame (C_Navigation.GetFrame: the engine keeps it on the tracked
-- spot's screen position). Not when another addon already draws one there: Daylight UI's quest marker hides the game's
-- pieces (their alpha 0) and draws any tracked waypoint itself.
--
-- The rules:
-- * The waypoint is only set or cleared while the world map is closed. The client fires USER_WAYPOINT_UPDATED inside
--   Set/ClearUserWaypoint, and with the map open its pin is then made tainted (Daylight UI found that shift-click
--   sharing it broke). A change waits for the map to close.
-- * The player's own waypoint wins. One already there when the trip starts stops the pin for that trip, unless it is
--   where the trip goes: then the pin takes its place, and puts it back if the trip ends with no route to go on with
--   (stopped by the player or there, it goes with the trip: ClearWaypoint). One set during the trip stops the pin too.
-- * Tracking the pin drops the quest the game was tracking; it is tracked again when the pin goes. Meanwhile that quest
--   still counts as the one followed (HeldQuest: WaypointPrompt's follow-on, Location's Your Quest). Something else
--   tracked during the trip stays tracked; the pin still moves on the maps.
-- * addon:GetWaypoint() never sees our pin (Owns), so it is never a destination or a question.
-- * The pin is remembered per character. A /reload ends the trip, so a pin of ours still on the map after one is
--   taken down.

local RoutePin = {}
addon.RoutePin = RoutePin

RoutePin.AHEAD = 60         -- yards along the route the pin is put ahead of the player
RoutePin.NEAR = 20          -- yards: this close to the pin, it moves on
RoutePin.FAR = 110          -- yards: farther than this (left behind, or the player cut across), it moves too
RoutePin.SAME = 5           -- yards: a spot this close to the pin is the pin
RoutePin.SAME_UNITS = 0.002 -- map units, the same for a waypoint read back (the client may round what it stores)
RoutePin.SETTLE = 5         -- seconds after login or /reload before a leftover pin is taken down
RoutePin.BEACON = 44        -- pixels, our in-world beacon

local ours          -- { map, x, y }: the waypoint set here, still on the map (or about to be)
local trip          -- the trip being pinned: { saved = the player's waypoint to put back, quest, yielded, step, finished }
local pending = {}  -- the changes waiting for the world map to close: pin (ours) and clear (the player's waypoint)
local hooked        -- the map's OnHide is hooked

local function call(t, name, ...)
    t = _G[t]
    if type(t) ~= "table" or type(t[name]) ~= "function" then return nil end
    local ok, a, b = pcall(t[name], ...)
    if ok then return a, b end
end

local function enabled()
    return addon.Options:Get("routePin") == true
end

local function store(p)
    if not (MapzerothRebuildDB and addon.CharacterKey) then return end
    MapzerothRebuildDB.routePins = MapzerothRebuildDB.routePins or {}
    MapzerothRebuildDB.routePins[addon:CharacterKey()] = p and { map = p.map, x = p.x, y = p.y } or nil
end

local function stored()
    local pins = MapzerothRebuildDB and MapzerothRebuildDB.routePins
    return pins and addon.CharacterKey and pins[addon:CharacterKey()] or nil
end

-- The map waypoint now: { map, x, y }, or nil.
local function current()
    if call("C_Map", "HasUserWaypoint") ~= true then return nil end
    local p = call("C_Map", "GetUserWaypoint")
    if type(p) ~= "table" or not p.uiMapID or type(p.position) ~= "table" then return nil end
    local x, y
    if type(p.position.GetXY) == "function" then x, y = p.position:GetXY() else x, y = p.position.x, p.position.y end
    if type(x) ~= "number" or type(y) ~= "number" then return nil end
    return { map = p.uiMapID, x = x, y = y }
end

local function sameUnits(a, map, x, y)
    return a ~= nil and a.map == map and math.abs(a.x - x) < RoutePin.SAME_UNITS and math.abs(a.y - y) < RoutePin.SAME_UNITS
end

-- Yards between two spots on one map, or nil (another map, or one that can't be measured).
local function yards(map, x1, y1, x2, y2)
    local xScale, yScale = addon.Navigation.YardsPerUnit(map)
    if not xScale then return nil end
    return math.sqrt(((x2 - x1) * xScale) ^ 2 + ((y2 - y1) * yScale) ^ 2)
end

-- Whether the waypoint at mapID, x, y is our pin (Location.lua's GetWaypoint leaves it out).
function RoutePin:Owns(mapID, x, y)
    return sameUnits(ours or stored(), mapID, x, y)
end

-- The quest the game was tracking before the pin took its place, while a trip is pinned.
function RoutePin:HeldQuest()
    return trip and trip.quest or nil
end

local function mapOpen()
    local f = _G.WorldMapFrame
    return type(f) == "table" and f.IsShown ~= nil and f:IsShown() == true
end

local function mapShut()
    if mapOpen() then return end
    local pin, clear = pending.pin, pending.clear
    pending.pin, pending.clear = nil, nil
    if pin then pin() end
    if clear then clear() end
end

-- Runs fn now with the map closed, else when it closes (only the latest change of each kind waits: "pin" or "clear").
local function whenMapShut(kind, fn)
    if not mapOpen() then
        pending[kind] = nil
        fn()
        return
    end
    pending[kind] = fn
    if not hooked and _G.WorldMapFrame and WorldMapFrame.HookScript then
        hooked = true
        WorldMapFrame:HookScript("OnHide", function() C_Timer.After(0, mapShut) end)
    end
end

-- Tracking the pin: when it is tracked already, or nothing is (the game drops what's tracked once a pin is reached),
-- or `force` (the trip's first pin, taking over from a quest).
local function track(force)
    if not force and call("C_SuperTrack", "IsSuperTrackingUserWaypoint") ~= true
        and call("C_SuperTrack", "IsSuperTrackingAnything") == true then
        return
    end
    call("C_SuperTrack", "SetSuperTrackedUserWaypoint", true)
end

local function place(map, x, y, force)
    if call("C_Map", "CanSetUserWaypointOnMap", map) == false then return false end
    local point = _G.UiMapPoint
    if type(point) ~= "table" or type(point.CreateFromCoordinates) ~= "function" then return false end
    ours = { map = map, x = x, y = y }
    store(ours)
    whenMapShut("pin", function()
        call("C_Map", "SetUserWaypoint", point.CreateFromCoordinates(map, x, y))
        track(force)
    end)
    return true
end

-- Takes the pin down. `saved`: the player's waypoint it replaced, put back; `quest`: tracked again.
local function unpin(saved, quest)
    local mine = ours
    if not mine and not saved and not quest then return end
    whenMapShut("pin", function()
        local now = current()
        if mine and sameUnits(mine, now and now.map, now and now.x, now and now.y) then
            if saved then
                -- Put back, not new: WaypointPrompt doesn't ask about it (RoutePin.quiet).
                RoutePin.quiet = true
                call("C_Map", "SetUserWaypoint", UiMapPoint.CreateFromCoordinates(saved.map, saved.x, saved.y))
                call("C_SuperTrack", "SetSuperTrackedUserWaypoint", true)
                RoutePin.quiet = nil
            else
                call("C_Map", "ClearUserWaypoint")
            end
        end
        if ours == mine then ours = nil; store(nil) end
        -- The quest tracked before, again, while it is in the log and nothing else has been picked.
        if quest and call("C_QuestLog", "GetLogIndexForQuestID", quest) ~= nil
            and call("C_SuperTrack", "IsSuperTrackingAnything") ~= true then
            call("C_SuperTrack", "SetSuperTrackedQuestID", quest)
        end
    end)
end

-- The pin's end: taken down, the replaced waypoint back if the trip was stopped short, the quest tracked again.
function RoutePin:Release()
    if not trip then
        unpin(nil, nil)
        return
    end
    local t = trip
    trip = nil
    unpin(not t.finished and t.saved or nil, t.quest)
    RoutePin:UpdateBeacon()
end

-- A trip to `dest` is over: it got there, or the player stopped it (UI/Navigator.lua, whether or not the setting is on).
-- When `dest` was the player's map waypoint, that goes too, unless they have set another meanwhile or, by the time the
-- map closes, are on their way there again.
function RoutePin:ClearWaypoint(dest)
    local id = dest and dest.id
    if type(id) ~= "string" or not id:find("^WAYPOINT_") then return end
    if trip then trip.saved = nil end           -- our pin stands in its place: not put back
    whenMapShut("clear", function()
        local entry = addon.Navigation:ReplanTarget()
        if entry and entry.dest and entry.dest.id == id then return end
        local now = addon:GetWaypoint()
        if now and now.id == id then call("C_Map", "ClearUserWaypoint") end
    end)
end

-- The trip starts being pinned: the waypoint already on the map is the player's, and wins unless the trip goes there.
local function engage()
    trip = {}
    local now = current()
    if now and not RoutePin:Owns(now.map, now.x, now.y) then
        local entry = addon.Navigation:ReplanTarget()
        local dest = entry and entry.dest
        local theirs = dest and type(dest.id) == "string" and dest.id:find("^WAYPOINT_") and addon:GetWaypoint()
        if theirs and theirs.id == dest.id then
            trip.saved = now
        else
            trip.yielded = true
            return
        end
    end
    local quest = call("C_SuperTrack", "GetSuperTrackedQuestID")
    if type(quest) == "number" and quest > 0 then trip.quest = quest end
    trip.first = true
end

-- Each update of the trip (UI/Navigator.lua, every half second; nil once it ends).
function RoutePin:OnTrip(model)
    if not enabled() or not model then
        if trip or ours then RoutePin:Release() end
        return
    end
    if model.finished then
        if trip and not trip.finished then
            trip.finished = true
            unpin(nil, trip.quest)
            trip.quest = nil
        end
        return
    end
    if not trip then engage() end
    if trip.yielded or trip.finished then return end
    if mapOpen() then return end                   -- the pin can't be read or moved now
    local now = current()
    -- The player set a waypoint of their own: theirs wins for the rest of the trip.
    if ours and now and not sameUnits(ours, now.map, now.x, now.y) then
        ours = nil
        store(nil)
        trip.yielded = true
        RoutePin:UpdateBeacon()
        return
    end
    local sample = addon.Navigation:Sample()
    local map, x, y, stepIndex = addon.Navigation:PinSpot(sample, RoutePin.AHEAD)
    if not map then
        if ours then unpin(nil, nil) end         -- a flight, a hearthstone: nothing to walk to
        trip.step = nil
        return
    end
    if ours and now and stepIndex == trip.step then
        local moved = ours.map ~= map and math.huge or yards(map, ours.x, ours.y, x, y)
        if (moved and moved < RoutePin.SAME) or (not moved and sameUnits(ours, map, x, y)) then return end
        local away = sample and sample.mapID == ours.map and yards(ours.map, sample.x, sample.y, ours.x, ours.y)
        if not away or (away > RoutePin.NEAR and away < RoutePin.FAR) then return end
    end
    if place(map, x, y, trip.first) then
        trip.first = nil
        trip.step = stepIndex
    end
    RoutePin:UpdateBeacon()
end

-- After login or a /reload (Core.lua): a pin of ours left on the map, with no trip to follow, comes down.
function RoutePin:Init()
    if not (C_Timer and C_Timer.After) then return end
    C_Timer.After(RoutePin.SETTLE, function()
        if trip or addon.Navigation:IsActive() then return end
        local left = stored()
        if not left then return end
        ours = { map = left.map, x = left.x, y = left.y }
        unpin(nil, nil)
    end)
end

-- ---------------------------------------------------------------------------------------
-- Our beacon on the game's navigation frame (Forever, where the game's own marker doesn't show).

local beacon, holder

-- Someone draws the tracked spot already: the game (its frame shown, as on retail) or another addon (the game's
-- pieces hidden, as Daylight UI's marker does).
local function drawnElsewhere()
    local game = _G.SuperTrackedFrame
    if type(game) ~= "table" or type(game.GetAlpha) ~= "function" then return false end
    if game:IsShown() and game:GetAlpha() > 0.05 then return true end
    local icon = game.Icon
    return type(icon) == "table" and type(icon.GetAlpha) == "function" and icon:GetAlpha() == 0
end

local function beaconFrame()
    if beacon then return beacon end
    holder = CreateFrame("Frame", nil, UIParent)
    holder:SetSize(1, 1)
    holder:SetFrameStrata("BACKGROUND")
    holder:EnableMouse(false)
    beacon = addon.Theme:Beacon(holder)
    beacon:SetSize(RoutePin.BEACON, RoutePin.BEACON)
    beacon:SetPoint("CENTER", holder, "CENTER")
    holder:SetScript("OnUpdate", function() RoutePin:PlaceBeacon() end)
    holder:Hide()
    return beacon
end

-- Each frame while it shows: on the navigation frame, hidden off-screen or where something else draws the spot.
function RoutePin:PlaceBeacon()
    local nav = call("C_Navigation", "GetFrame")
    local valid = call("C_Navigation", "HasValidScreenPosition")
    local clamped = call("C_Navigation", "WasClampedToScreen")
    if not (nav and valid == true and clamped ~= true and ours) or drawnElsewhere()
        or call("C_SuperTrack", "IsSuperTrackingUserWaypoint") ~= true then
        beacon:SetAlpha(0)
        return
    end
    holder:ClearAllPoints()
    holder:SetPoint("CENTER", nav, "CENTER")
    local d = call("C_Navigation", "GetDistance")
    local a = 1
    if type(d) == "number" and not (issecretvalue and issecretvalue(d)) and d < RoutePin.NEAR then
        a = math.max(0.3, d / RoutePin.NEAR)
    end
    beacon:SetAlpha(a)
end

-- Shown while a trip has a pin of ours on the map; painted the current step's colour.
function RoutePin:UpdateBeacon()
    local on = trip ~= nil and not trip.yielded and ours ~= nil and C_Navigation ~= nil and C_Navigation.GetFrame ~= nil
    if not on then
        if holder then holder:Hide() end
        return
    end
    local b = beaconFrame()
    local plan = addon.Navigation:CurrentPlan()
    local model = addon.Navigation:Model()
    if plan and model and model.index and addon.RouteLines and addon.RouteLines.CurrentColor then
        b:Paint(addon.RouteLines.CurrentColor(plan, model.index))
    else
        b:Paint(addon.Theme:MapColor("foot"))
    end
    b:SetMoving(addon.Theme:MotionOn())
    b:Show()
    holder:Show()
end

addon.Options:OnChange(function(key)
    if key == "routePin" and not enabled() then RoutePin:Release() end
end)
