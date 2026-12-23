-- The way ahead as the game's map waypoint (UI/RoutePin.lua, Navigation:PinSpot), with a stand-in for the client's
-- waypoint and tracking: the pin goes AHEAD yards on along a walk's road and moves on once the player is near it; the
-- player's own waypoint wins; a trip to the player's waypoint takes it over and puts it back when stopped short; the
-- quest tracked before is tracked again; nothing changes while the world map is open; our pin is never "Your Waypoint".
-- Whatever the setting, the waypoint a trip was going to goes when the player stops it or it gets there (ClearWaypoint).
-- Yards: on one map, 0.01 of x is 25 yards and 0.01 of y is 17 (useTestDistances).
useTestDistances()
addon.World:Build()

local N, RP = addon.Navigation, addon.RoutePin
check(RP and N.PinSpot, "the route pin loads")

-- The client: one map waypoint, what's tracked, the world map, the quest log.
local wp, tracking, mapShown, hide = nil, nil, false, nil
local sets = 0
UiMapPoint = { CreateFromCoordinates = function(map, x, y) return { uiMapID = map, position = CreateVector2D(x, y) } end }
C_Map = C_Map or {}
C_Map.HasUserWaypoint = function() return wp ~= nil end
C_Map.GetUserWaypoint = function() return wp end
C_Map.SetUserWaypoint = function(p) wp = p; sets = sets + 1 end
C_Map.ClearUserWaypoint = function() wp = nil; if tracking == "waypoint" then tracking = nil end end
C_Map.CanSetUserWaypointOnMap = function() return true end
C_SuperTrack = {
    IsSuperTrackingUserWaypoint = function() return tracking == "waypoint" end,
    IsSuperTrackingAnything = function() return tracking ~= nil end,
    SetSuperTrackedUserWaypoint = function(on) tracking = on and "waypoint" or nil end,
    GetSuperTrackedQuestID = function() return type(tracking) == "number" and tracking or 0 end,
    SetSuperTrackedQuestID = function(id) tracking = id ~= 0 and id or nil end,
}
C_QuestLog = C_QuestLog or {}
C_QuestLog.GetLogIndexForQuestID = function(id) return id == 4242 and 3 or nil end
WorldMapFrame = { IsShown = function() return mapShown end, HookScript = function(_, _, fn) hide = fn end }
C_Timer = C_Timer or {}
C_Timer.After = function(_, fn) fn() end
UnitName = function() return "Test", "Pinner" end
MapzerothRebuildDB = MapzerothRebuildDB or {}
addon.Options:Set("routePin", true)

local function near(a, b, tol) return math.abs(a - b) < (tol or 1e-3) end

-- A walk along a road: north 0.1 (170 yd) from the start to a corner due west of the target, then east 0.1 (250 yd).
local target = addon.World:GetNode("TAXI_2")
local realExpand, realRoadData, realSample = addon.RoadNet.Expand, addon.RoadData, N.Sample
addon.RoadData = addon.RoadData or {}
local start = { mapID = target.mapID, x = target.x - 0.1, y = target.y + 0.1 }
local corner = { mapID = target.mapID, x = target.x - 0.1, y = target.y }
addon.RoadNet.Expand = function(_, path) return { path[1], corner, path[2] } end
local here
N.Sample = function() return here end
local function player(dx, dy) here = { mapID = target.mapID, x = target.x + dx, y = target.y + dy, now = 0 }; return here end
local function walk()
    local s = { method = "walk", fromID = "YOU", nodeID = "TAXI_2", seconds = 60, text = "walk" }
    s.path = { start, target }
    return s
end
local function at() local x, y = wp.position:GetXY(); return wp.uiMapID, x, y end

-- PinSpot: 60 yd up the road from the start; round the corner; the road's end at most; off the road, the walk's end.
N:Start({ name = "Test" }, { steps = { walk() } })
N:Update(player(-0.1, 0.1))
local map, x, y, index = N:PinSpot(here, 60)
check(map == target.mapID and index == 1 and near(x, start.x) and near(y, start.y - 60 / 1700),
    "60 yd up the road from the start: " .. tostring(x) .. ", " .. tostring(y))
map, x, y = N:PinSpot(player(-0.1, 0.01), 60)
check(near(x, corner.x + 43 / 2500, 1e-4) and near(y, corner.y), "17 yd before the corner: 43 yd past it, round it: " .. x)
map, x, y = N:PinSpot(player(-0.01, 0), 60)
check(near(x, target.x) and near(y, target.y), "near the end: the end, not past it")
map, x, y = N:PinSpot(player(0.3, 0.3), 60)
check(near(x, target.x) and near(y, target.y), "well off the road: the walk's end")

-- The pin: set at the first update, tracked in place of the quest; stays while the player walks toward it; moves on
-- once they're near it.
tracking = 4242
player(-0.1, 0.1)
RP:OnTrip(N:Update(here))
check(wp and tracking == "waypoint", "a pin is set and tracked")
local _, _, py = at()
check(near(py, start.y - 60 / 1700), "the pin is 60 yd up the road")
check(addon:GetWaypoint() == nil, "our pin isn't Your Waypoint")
check(RP:HeldQuest() == 4242, "the quest that was tracked is still the one followed")
local before = sets
RP:OnTrip(N:Update(player(-0.1, 0.1 - 20 / 1700)))       -- 20 yd on: 40 from the pin
check(sets == before, "walking toward the pin leaves it")
RP:OnTrip(N:Update(player(-0.1, 0.1 - 45 / 1700)))       -- 15 yd from it
_, _, py = at()
check(sets == before + 1 and near(py, start.y - 105 / 1700), "near the pin it moves 60 yd on: " .. py)

-- The game drops a reached pin: it's set again.
wp, tracking = nil, nil
RP:OnTrip(N:Update(here))
check(wp ~= nil and tracking == "waypoint", "a pin the game dropped is set again and tracked")

-- The world map open: nothing changes until it closes.
mapShown = true
before = sets
RP:OnTrip(N:Update(player(-0.1, 0.1 - 100 / 1700)))
check(sets == before, "nothing is set while the map is open")
mapShown = false

-- Stopped: the pin comes down and the quest is tracked again.
N:Stop()
RP:OnTrip(nil)
check(wp == nil and tracking == 4242, "stopping takes the pin down and tracks the quest again")
check(RP:HeldQuest() == nil, "no quest held once the trip is over")

-- The player's own waypoint, there before the trip: left alone.
local theirs = UiMapPoint.CreateFromCoordinates(target.mapID, 0.9, 0.9)
wp, tracking = theirs, "waypoint"
N:Start({ name = "Test" }, { steps = { walk() } })
RP:OnTrip(N:Update(player(-0.1, 0.1)))
check(wp == theirs, "the player's own waypoint wins")
N:Stop()
RP:OnTrip(nil)
check(wp == theirs, "and is still there after the trip")

-- One set during the trip: the pin stops for the rest of it.
wp, tracking = nil, nil
N:Start({ name = "Test" }, { steps = { walk() } })
RP:OnTrip(N:Update(player(-0.1, 0.1)))
check(wp and wp ~= theirs, "pinned")
wp = theirs
RP:OnTrip(N:Update(player(-0.1, 0.1 - 45 / 1700)))
check(wp == theirs, "a waypoint the player set meanwhile isn't moved")
check(addon:GetWaypoint() ~= nil, "and is Your Waypoint again")
N:Stop()
RP:OnTrip(nil)
check(wp == theirs, "nor cleared at the end")

-- A trip to the player's waypoint: the pin takes its place, and puts it back if the trip is stopped short.
local dest = addon:GetWaypoint()
N:Start({ name = "Test", dest = dest }, { steps = { walk() } })
RP:OnTrip(N:Update(player(-0.1, 0.1)))
check(wp ~= theirs and addon:GetWaypoint() == nil, "the pin replaces the waypoint the trip goes to")
N:Stop()
RP:OnTrip(nil)
local _, wx, wy = at()
check(near(wx, 0.9) and near(wy, 0.9), "stopped short: the player's waypoint is back")

-- Stopped by the player (Navigator:Stop calls ClearWaypoint): the pin goes and the waypoint isn't put back.
wp, tracking = theirs, "waypoint"
N:Start({ name = "Test", dest = dest }, { steps = { walk() } })
RP:OnTrip(N:Update(player(-0.1, 0.1)))
check(wp and wp ~= theirs, "pinned in its place")
N:Stop()
RP:ClearWaypoint(dest)
RP:OnTrip(nil)
check(wp == nil, "stopped by the player: neither the pin nor their waypoint is left")

-- The same with the map open the whole trip: the waypoint and the tracked quest both wait for it to close.
wp, tracking, mapShown = theirs, 4242, true
N:Start({ name = "Test", dest = dest }, { steps = { walk() } })
RP:OnTrip(N:Update(player(-0.1, 0.1)))
N:Stop()
RP:ClearWaypoint(dest)
RP:OnTrip(nil)
check(wp == theirs, "nothing is cleared while the map is open")
mapShown = false
hide()
check(wp == nil and tracking == 4242, "the map closed: the waypoint goes, the quest stays tracked")

-- Arrived: the pin just comes down.
wp, tracking = nil, nil
N:Start({ name = "Test" }, { steps = { walk() } })
RP:OnTrip(N:Update(player(-0.1, 0.1)))
local m = N:Update(player(0, 0))
check(m.finished, "the trip got there")
RP:OnTrip(m)
check(wp == nil, "arriving takes the pin down")
N:Stop()
RP:OnTrip(nil)

-- Setting off: no pin.
addon.Options:Set("routePin", false)
N:Start({ name = "Test" }, { steps = { walk() } })
RP:OnTrip(N:Update(player(-0.1, 0.1)))
check(wp == nil, "with the setting off there's no pin")
N:Stop()
RP:OnTrip(nil)

-- A pin left on the map from before a /reload comes down after login.
MapzerothRebuildDB.routePins = { [addon:CharacterKey()] = { map = target.mapID, x = 0.4, y = 0.4 } }
wp = UiMapPoint.CreateFromCoordinates(target.mapID, 0.4, 0.4)
check(addon:GetWaypoint() == nil, "a remembered pin of ours isn't Your Waypoint either")
RP:Init()
check(wp == nil and not MapzerothRebuildDB.routePins[addon:CharacterKey()], "a leftover pin is taken down after login")

addon.RoadNet.Expand, addon.RoadData, N.Sample = realExpand, realRoadData, realSample
