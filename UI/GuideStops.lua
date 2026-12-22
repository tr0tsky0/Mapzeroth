local addonName, addon = ...

-- The guided tour's stops (UI/Guide.lua says what each field means), in the order a new player meets things: how to
-- open the window, searching, the picks, a route, the trip window, the map, quests, quick search, routes with several
-- stops, the settings. The panel is opened for the stops that show it and put back as it was when the tour ends; the
-- route shown is the nearest innkeeper's, planned but not started, and the trip window is only a preview.

local Guide = addon.Guide
local L = addon.L

local Panel = addon.Panel

local function panelFrame()
    local frame = Panel:GetFrame()
    return frame and frame:IsVisible() and frame or nil
end

-- The panel on screen (opened by the tour if need be, and put away again at the end). False if it can't be.
local function panelUp(ctx)
    if panelFrame() then return true end
    if InCombatLockdown() then return false end
    local mapOpen = WorldMapFrame and WorldMapFrame:IsShown()
    if not Panel:Toggle() then return false end
    if not ctx.panelOpened then
        ctx.panelOpened = true
        Guide.Undo(ctx, function()
            -- Opened on its own and the map opened since: it went beside the map, where the player now expects it.
            if not mapOpen and WorldMapFrame and WorldMapFrame:IsShown() then return end
            if panelFrame() then Panel:Toggle() end
        end)
    end
    return true
end

-- The route the tour showed goes back to the list at the end (not a trip the player started meanwhile). Queued after
-- the panel's own undo, so it runs before the panel is put away.
local function routeBack(ctx)
    if ctx.routeBack then return end
    ctx.routeBack = true
    Guide.Undo(ctx, function()
        local state = Panel:GetState()
        if state.view == "route" and not state.pinned and Panel.widgets then
            Panel:Query(Panel.widgets.search:GetText())
        end
    end)
end

-- The picks with nothing typed, Nearest open.
local function showPicks(ctx)
    if not panelUp(ctx) then return false end
    local w, state = Panel.widgets, Panel:GetState()
    if state.view == "edit" then Panel:CloseEditor() end
    if w.search:GetText() ~= "" then w.search:SetText("") end
    Panel:Query("")
    if state.open and not state.open.nearest then
        for _, section in ipairs(state.sections or {}) do
            if section.id == "nearest" then Panel:ToggleSection("nearest") end
        end
    end
    return true
end

local function shownRows(test)
    local out = {}
    local state = Panel:GetState()
    for _, row in ipairs(Panel.widgets and Panel.widgets.rows or {}) do
        local entry = row.index and state.results[row.index]
        if row:IsVisible() and (not test or (entry and test(entry))) then out[#out + 1] = row end
    end
    return unpack(out)
end

-- A pick of the panel's picker by its key (Sections.lua), wherever it is filed.
local function findPick(sections, key)
    if not sections then return nil end
    for _, item in ipairs(sections.top or {}) do
        if item.key == key then return item end
    end
    local function walk(list)
        for _, section in ipairs(list) do
            for _, item in ipairs(section.items or {}) do
                if item.pick and item.key == key then return item end
            end
            local found = section.children and walk(section.children)
            if found then return found end
        end
    end
    return walk(sections)
end
Guide.FindPick = findPick           -- for tests

Guide:Add("welcome", {
    order = 10,
    title = L["GUIDE_WELCOME_TITLE"],
    text = L["GUIDE_WELCOME_TEXT"],
})

-- The minimap button, or the map's when that one's hidden.
local function openButton()
    local mini = addon.MinimapButton and addon.MinimapButton.button
    if mini and mini:IsVisible() then return mini end
    local map = addon.MapButton and addon.MapButton.button
    if map and map:IsVisible() then return map end
end

Guide:Add("open", {
    order = 20,
    title = L["GUIDE_OPEN_TITLE"],
    text = function() return L[openButton() and "GUIDE_OPEN_TEXT" or "GUIDE_OPEN_NOBUTTON"] end,
    part = openButton,
})

Guide:Add("search", {
    order = 30,
    title = L["GUIDE_SEARCH_TITLE"],
    text = L["GUIDE_SEARCH_TEXT"],
    enter = showPicks,
    part = function() return Panel.widgets and Panel.widgets.search end,
})

Guide:Add("picks", {
    order = 40,
    title = L["GUIDE_PICKS_TITLE"],
    text = L["GUIDE_PICKS_TEXT"],
    enter = showPicks,
    part = function() return shownRows() end,
})

Guide:Add("route", {
    order = 50,
    title = L["GUIDE_ROUTE_TITLE"],
    text = function()
        local text = L["GUIDE_ROUTE_TEXT"]
        if addon.RULESET == "forever" then text = text .. " " .. L["GUIDE_ROUTE_FOREVER"] end
        return text
    end,
    enter = function(ctx)
        if not panelUp(ctx) then return end
        local state = Panel:GetState()
        if state.view == "route" and state.plan then return end         -- their own route: shown as it is
        local entry = findPick(state.sections, "inn") or findPick(state.sections, "flight")
        if entry then
            routeBack(ctx)
            Panel:ShowRoute(entry)
        end
    end,
    part = panelFrame,
})

-- With a trip on, its own window; else a preview of the route's first step.
local function tripWindow()
    local w = addon.Navigator.widgets
    if w then return w.frame, w.mini end           -- whichever is shown (the arrow on its own: Navigator:SetSmall)
end

Guide:Add("trip", {
    order = 60,
    title = L["GUIDE_TRIP_TITLE"],
    text = L["GUIDE_TRIP_TEXT"],
    look = true,
    enter = function(ctx)
        if addon.Navigation:IsActive() then return end
        local state = Panel:GetState()
        if state.plan then ctx.preview = addon.Navigator:Preview(state.plan, state.entry and state.entry.name) end
    end,
    leave = function(ctx)
        if ctx.preview then
            ctx.preview = nil
            addon.Navigator:EndPreview()
        end
    end,
    part = tripWindow,
})

Guide:Add("map", {
    order = 70,
    title = L["GUIDE_MAP_TITLE"],
    text = L["GUIDE_MAP_TEXT"],
    wait = L["GUIDE_MAP_WAIT"],
    part = function()
        if not (WorldMapFrame and WorldMapFrame:IsVisible()) then return nil end
        return WorldMapFrame, panelFrame()
    end,
})

-- With Daylight UI's quest tracker, quests are routed from its right-click menu instead of our arrow.
local function daylightQuests()
    local plugin = addon.DaylightPlugin
    return plugin ~= nil and plugin.QuestMenuInUse ~= nil and plugin.QuestMenuInUse()
end

Guide:Add("quests", {
    order = 80,
    title = L["GUIDE_QUESTS_TITLE"],
    text = function()
        if daylightQuests() then return L["GUIDE_QUESTS_DAYLIGHT"]:format(L["QUEST_ROUTE_MENU"]) end
        return L["GUIDE_QUESTS_TEXT"]
    end,
    look = true,
    part = function()
        if daylightQuests() then return nil end
        return addon.QuestArrow and addon.QuestArrow.First and addon.QuestArrow.First()
    end,
})

Guide:Add("quick", {
    order = 90,
    title = L["GUIDE_QUICK_TITLE"],
    text = L["GUIDE_QUICK_TEXT"],
})

Guide:Add("stops", {
    order = 100,
    title = L["GUIDE_STOPS_TITLE"],
    text = L["GUIDE_STOPS_TEXT"],
    enter = showPicks,
    part = function() return shownRows(function(entry) return entry.action == "paste" end) end,
})

Guide:Add("settings", {
    order = 110,
    title = L["GUIDE_SETTINGS_TITLE"],
    text = L["GUIDE_SETTINGS_TEXT"],
})
