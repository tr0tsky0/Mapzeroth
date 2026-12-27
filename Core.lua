local addonName, addon = ...

-- The addon's shared table, for the development tools addon (MapzerothDataTools). It is not part of this
-- addon: it reads what the engine knows through this global and owns every command that reports on it.
-- Nothing here writes to the chat window on its own.
MapzerothAddon = addon

local L = addon.L

-- Where the player stands: mapID, x, y (0-1 on that map), or nil.
local function playerPosition()
    local mapID = C_Map.GetBestMapForUnit("player")
    local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return nil end
    local x, y = pos:GetXY()
    return mapID, x, y
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("HEARTHSTONE_BOUND")
frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
frame:RegisterEvent("TAXIMAP_OPENED")
frame:RegisterEvent("TAXIMAP_CLOSED")
frame:RegisterEvent("FACTION_STANDING_CHANGED")
frame:RegisterEvent("SPELLS_CHANGED")
frame:RegisterEvent("UI_INFO_MESSAGE")
pcall(frame.RegisterEvent, frame, "PLAYER_MOUNT_DISPLAY_CHANGED")
pcall(frame.RegisterEvent, frame, "USER_WAYPOINT_UPDATED")
pcall(frame.RegisterEvent, frame, "SUPER_TRACKING_CHANGED")
frame:RegisterEvent("QUEST_LOG_UPDATE")
pcall(frame.RegisterEvent, frame, "QUEST_POI_UPDATE")
pcall(frame.RegisterEvent, frame, "CALENDAR_UPDATE_EVENT_LIST")
frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        -- The world map may load after us; attach the panel when it does.
        if (...) == "Blizzard_WorldMap" then addon.Panel:Init() end
        return
    elseif event == "TAXIMAP_OPENED" then
        addon.FlightKnowledge:OnTaxiMapOpened()
        addon.TaxiMark:OnOpened()
        return
    elseif event == "TAXIMAP_CLOSED" then
        addon.TaxiMark:Hide()
        return
    elseif event == "FACTION_STANDING_CHANGED" then
        -- A standing tier crossing can change vendor/flight discounts; see FlightKnowledge's
        -- own doc comment for why this forgets rather than tries to guess which one changed.
        addon.FlightKnowledge:OnFactionChanged()
        return
    elseif event == "PLAYER_MOUNT_DISPLAY_CHANGED" then
        -- Mounted (or off): the run speed reads the mount's a moment after the event, so look then.
        if C_Timer and C_Timer.After then C_Timer.After(1, function() addon:NoteRidingSpeed() end) end
        return
    elseif event == "SPELLS_CHANGED" then
        -- Frequent Flier unlocked (or gone): fares learned on the other side of it are off by half.
        addon.FlightKnowledge:OnSpellsChanged()
        return
    elseif event == "USER_WAYPOINT_UPDATED" or event == "SUPER_TRACKING_CHANGED" then
        addon.Panel:OnWaypointChanged()
        addon.WaypointPrompt:OnWaypointChanged()
        if event == "SUPER_TRACKING_CHANGED" then addon.WaypointPrompt:OnQuestChanged() end
        return
    elseif event == "QUEST_LOG_UPDATE" or event == "QUEST_POI_UPDATE" then
        if event == "QUEST_LOG_UPDATE" then addon.Panel:OnQuestLogUpdate() end
        addon.WaypointPrompt:OnQuestSpotChanged()
        return
    elseif event == "CALENDAR_UPDATE_EVENT_LIST" then
        -- The calendar has loaded (or changed): what holidays are on can be asked now. The first answer can come after
        -- the panel was filled without it: the panel shows the holiday routes then.
        local first = not addon.calendarReady
        addon.calendarReady = true
        addon:ResetHolidayCache()
        if first then addon.Panel:OnCalendarReady() end
        return
    elseif event == "UI_INFO_MESSAGE" then
        -- "New flight path discovered": we aren't told which, so forget the "not found"s.
        local _, message = ...
        if ERR_NEWTAXIPATH and message == ERR_NEWTAXIPATH then
            addon.FlightKnowledge:ForgetNotFound()
        end
        return
    end
    if event == "HEARTHSTONE_BOUND" then
        -- You bind at an inn, so this is where the inn is.
        local mapID, x, y = playerPosition()
        if mapID then addon:SaveBind(mapID, x, y, GetBindLocation and GetBindLocation() or nil) end
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        -- Make Camp (Vulpera) pitches the camp where the player stands: Return to Camp goes back here.
        local _, _, spellID = ...
        if addon:IsMakeCamp(spellID) then
            local mapID, x, y = playerPosition()
            if mapID then addon:SaveCamp(mapID, x, y) end
        end
        return
    end
    if event == "PLAYER_LOGIN" then
        -- Holiday portals need the calendar, which answers nothing until it has been opened once.
        addon:RequestCalendar()
        addon.World:Build()
        addon.FlightKnowledge:Load()
        addon.Theme:Init(addon.Options:Default("theme"))
        addon.OptionsPanel:Register()
        addon.Panel:Init()
        addon.MinimapButton:Init()
        addon.MinimapButton:SyncCompartment()
        addon.RoutePin:Init()
        -- /way, a frame on: an addon that registers it while logging in gets it first (Way.lua).
        if C_Timer and C_Timer.After then
            C_Timer.After(0, function() addon.Way:Register() end)
        else
            addon.Way:Register()
        end
        -- Which flight was chosen: the navigator wants to know where it goes (a post-hook: it changes nothing).
        if type(TakeTaxiNode) == "function" and not addon.takeTaxiHooked then
            addon.takeTaxiHooked = true
            hooksecurefunc("TakeTaxiNode", function(slot)
                local stops, from = addon.FlightKnowledge:StopsForSlot(slot)
                addon.Navigation:OnTakeTaxi(stops, GetTime(), from)
            end)
        end
    end
end)

-- What a player can type. (Development commands are MapzerothDataTools' /mzr.)
SLASH_MAPZEROTH1 = "/mapzeroth"
SLASH_MAPZEROTH2 = "/mz"
SlashCmdList["MAPZEROTH"] = function(msg)
    local cmd = msg:match("^(%S+)")
    if cmd == "settings" then
        local ok, why = addon.OptionsPanel:Open()
        if not ok then print(L[why == "combat" and "CMD_SETTINGS_COMBAT" or "CMD_NO_SETTINGS"]) end
    elseif cmd == "find" then
        addon.QuickSearch:Show(msg:match("^%S+%s+(.-)%s*$"))
    elseif cmd == "tour" then
        addon.Guide:StartTour()                 -- from where a fight paused it, else from the start
    elseif cmd == "news" then
        addon.Guide:ShowNews()
    elseif cmd == "report" then
        addon.Report:Open()                     -- not in CMD_HELP: given out by hand when someone meets a strange route
    elseif cmd == nil or cmd == "ui" then
        addon.Panel:Toggle()
    else
        print(L["CMD_HELP"])
    end
end
