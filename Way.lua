local addonName, addon = ...

-- "/way 43.8 28.8 Zunta" and "/way Durotar 43.8 28.8": a route there, started at once, for players without TomTom. The
-- lines read as pasted ones do (MultiRoute.ParseWay); with no map named, the point is on the one the player is on.
-- /way is only taken when no one else has it: TomTom, or any addon that registered it first, keeps it.

local Way = {}
addon.Way = Way

local L = addon.L

local pending       -- the points typed this frame: a macro's /way lines come one call each, and make one route

local function taken()
    if type(TomTom) == "table" then return true end
    if hash_SlashCmdList and hash_SlashCmdList["/WAY"] then return true end
    for key, value in pairs(_G) do
        if type(key) == "string" and type(value) == "string" and key:find("^SLASH_.-%d+$") and value:lower() == "/way" then
            return true
        end
    end
    return false
end

-- A point's name when the line gave none: its zone and coordinates.
local function spotName(point)
    local info = C_Map.GetMapInfo and C_Map.GetMapInfo(point.mapID)
    local at = ("%.1f, %.1f"):format(point.x * 100, point.y * 100)
    return info and info.name and (info.name .. " " .. at) or at
end

local function route()
    local points = pending
    pending = nil
    local name = #points == 1 and points[1].name or L["TOUR_STOPS"]:format(#points)
    addon.Panel:RouteToPoints(name, points, true)
end

function Way:Command(msg)
    local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local points, bad = addon.MultiRoute.ParseWay(msg, here, function(name) return addon:MapByName(name) end)
    local point = points[1]
    if not point or #bad > 0 or point.x > 1 or point.y > 1 then
        print(L["WAY_UNREAD"])
        return
    end
    point.name = point.name or spotName(point)
    local first = not pending
    pending = pending or {}
    pending[#pending + 1] = point
    if first then
        if C_Timer and C_Timer.After then C_Timer.After(0, route) else route() end
    end
end

-- Called once every addon has had its turn to register. True when /way is ours.
function Way:Register()
    if taken() then return false end
    SLASH_MAPZEROTHWAY1 = "/way"
    SlashCmdList["MAPZEROTHWAY"] = function(msg) Way:Command(msg) end
    return true
end
