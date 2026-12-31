-- /way without TomTom (Way.lua): taken only when no one else has it, and a typed line starts a route there.

local Way, Panel = addon.Way, addon.Panel
SlashCmdList = SlashCmdList or {}

TomTom = {}
check(Way:Register() == false and SlashCmdList["MAPZEROTHWAY"] == nil, "TomTom loaded: /way stays its")
TomTom = nil
SLASH_OTHERADDON2 = "/Way"
check(Way:Register() == false, "another addon's /way, any case: left alone")
SLASH_OTHERADDON2 = nil
check(Way:Register() == true and SLASH_MAPZEROTHWAY1 == "/way" and SlashCmdList["MAPZEROTHWAY"], "no one has /way: ours")

local calls, said, timers = {}, {}, {}
local realRoute, realPrint, realTimer, realMap, realByName = Panel.RouteToPoints, print, C_Timer, C_Map, addon.MapByName
Panel.RouteToPoints = function(_, name, points, start) calls[#calls + 1] = { name = name, points = points, start = start } end
print = function(text) said[#said + 1] = text end
C_Timer = { After = function(_, f) timers[#timers + 1] = f end }
C_Map = { GetBestMapForUnit = function() return 1411 end,
          GetMapInfo = function(id) return { name = id == 1411 and "Durotar" or "Elsewhere" } end }
addon.MapByName = function(_, name) return name == "The Barrens" and 1413 or nil end
local function frame() local due = timers; timers = {}; for _, f in ipairs(due) do f() end end

SlashCmdList["MAPZEROTHWAY"]("43.8 28.8 Zunta"); frame()
check(calls[1] and calls[1].start and calls[1].name == "Zunta", "a point here, named: routed and started")
check(calls[1].points[1].mapID == 1411 and math.abs(calls[1].points[1].x - 0.438) < 1e-9, "on the player's map")
Way:Command("The Barrens 50, 60"); frame()
check(calls[2].points[1].mapID == 1413 and calls[2].name == "Elsewhere 50.0, 60.0", "a named zone; unnamed points read as coordinates")
Way:Command("#1413 1 2"); Way:Command("3 4 Second"); frame()
check(#calls == 3 and #calls[3].points == 2 and calls[3].name == addon.L["TOUR_STOPS"]:format(2), "a macro's lines: one route")

for _, line in ipairs({ "", "reset", "Nowhere 1 2", "143 28" }) do Way:Command(line) end
frame()
check(#calls == 3 and #said == 4 and said[1] == addon.L["WAY_UNREAD"], "what can't be read is said, not routed")

Panel.RouteToPoints, print, C_Timer, C_Map, addon.MapByName = realRoute, realPrint, realTimer, realMap, realByName
SLASH_MAPZEROTHWAY1, SlashCmdList["MAPZEROTHWAY"] = nil, nil
