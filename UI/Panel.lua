local addonName, addon = ...

-- The panel docked to the World Map: a search box, a list of matching places, and, once one
-- is chosen, its route as a list of steps with the total time. Nothing is priced until a
-- destination is chosen, so searching costs nothing; Start hands the route to the navigator
-- (UI/Navigator.lua), which follows it. This is the first slice of the design's docked panel
-- (boards E1 and E2); lines drawn on the map and the pop-out window come later.
--
-- All styling goes through addon.Theme. This file lays things out and moves data into them.
-- Frames are built on first use, never at load, so the file loads anywhere.

local Panel = {}
addon.Panel = Panel

local L = addon.L
local Theme = addon.Theme
local Journey = addon.Journey

local WIDTH, HEIGHT, PAD = 330, 500, 16
local INNER = WIDTH - 2 * PAD
local LIST_TOP = 86
local ROW_H = 38
local ROWS = math.floor((HEIGHT - PAD - LIST_TOP) / ROW_H)   -- as many result rows as the panel has room for
local TOP_CHECK_SECONDS = 1     -- how often the open window looks for changed waypoints (TomTom has no event for it)
local INDENT = 14                         -- how far an item of an accordion section sits in from its heading
local STEP_H, STEPS = 30, 9               -- STEPS rows at most; fewer show when the route's notes take room (layoutSteps)
local SPLIT_TOP = LIST_TOP + 72           -- the bar of how the time splits by way of travel, under the total
local HINT_TOP = LIST_TOP + 84            -- the route's notes, under that
local STEPS_TOP = LIST_TOP + 86           -- where the steps start, or lower if there are notes
local BADGE = 20                          -- a tour stop's numbered disc (themes with stopBadges)
local STEPS_BOTTOM = HEIGHT - PAD - 28    -- and where they must end: above Start and the "more" note
local PASTE_ROWS = 6                      -- list rows the open paste box takes, under "Multi-stop Route"
local STOPS_TOP = LIST_TOP + 78           -- the stop picker's ticked rows (Panel:PickStops) start here
local STOP_H = 26
local STOP_ROWS = math.floor((HEIGHT - PAD - 30 - STOPS_TOP) / STOP_H)   -- as many as fit above its Route button

local ui                                  -- the widgets, once built
local state = {
    floatShown = false,   -- popped out: the window is open (it opens and closes on its own, not with the map)
    entries = {}, results = {}, offset = 0, selected = 0,
    view = "list", entry = nil, plan = nil, ctx = nil,
    sections = {}, open = {}, priced = false, session = nil, waypoint = nil,     -- the accordion, and whether it has been priced
    pinned = false,       -- a trip is being followed: reopening the map shows its route, not the search page
    stepOffset = 0,       -- how many of the route's steps are scrolled past, when it has more than fit
    stepRows = STEPS,     -- how many step rows fit under the route's notes (layoutSteps)
    stepsTop = STEPS_TOP, -- and where the first of them starts
    docked = true,         -- beside the map (Reanchor), or free-floating where the player dragged it
    dockedHidden = false,  -- docked, and the player hid the panel (the map opens without it)
    detached = false,      -- docked, but the map is closed and the panel is up on its own (Toggle)
}

local function isDocked()
    if ui then return state.docked end
    return addon.Options:Get("docked")
end

-- Docked, whether the player has hidden the panel; kept in the settings, so the map still opens without it after a
-- reload or the next login.
local function setDockedHidden(hidden)
    state.dockedHidden = hidden
    addon.Options:Store("dockedHidden", hidden)
end

-- ---------------------------------------------------------------------------------------
-- Building

-- A row with a marker bar and a name; `withTime` adds a time on the right (route steps), in the text style it names
-- ("accent" for true).
local function makeRow(parent, top, index, height, withTime)
    local row = Theme:Row(parent, INNER, height)
    row:SetPoint("TOPLEFT", PAD, -(top + (index - 1) * height))
    row.name = Theme:Text(row, "body")
    row.name:SetPoint("TOPLEFT", 14, -5)
    row.name:SetWidth(INNER - 14 - (withTime and 68 or 8))
    row.name:SetWordWrap(false)
    if withTime then
        row.eta = Theme:Text(row, withTime == true and "accent" or withTime)
        row.eta:SetPoint("RIGHT", -6, 0)
        row.eta:SetJustifyH("RIGHT")
    end
    return row
end

local function build(parent)
    ui = {}
    Panel.widgets = ui                          -- for tests
    local frame = Theme:Panel(parent, "MapzerothRebuildPanel")
    frame:SetSize(WIDTH, HEIGHT)
    -- Stay in the map's strata (a child inherits it) and just sit above the map's own frames.
    frame:SetFrameLevel((parent:GetFrameLevel() or 1) + 20)
    frame:EnableMouse(true)                -- a click here must not reach the map underneath
    frame:EnableMouseWheel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnMouseWheel", function(_, delta) Panel:Scroll(-delta) end)
    -- Only free-floating (state.docked == false) actually moves: docked, a drag on the title
    -- bar is a no-op rather than fighting Reanchor's next map-open/resize repositioning.
    frame:SetScript("OnDragStart", function(self) if not state.docked or state.detached then self:StartMoving() end end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if not state.docked or state.detached then Panel:SavePosition() end
    end)
    ui.frame = frame
    -- TomTom says nothing when its waypoints change: look once a second, only while the window is on screen (docked,
    -- it hides with the map).
    ui.startTicker = function()
        if ui.ticker or not (C_Timer and C_Timer.NewTicker) then return end
        ui.ticker = C_Timer.NewTicker(TOP_CHECK_SECONDS, function() Panel:RefreshTop() end)
    end
    frame:HookScript("OnShow", ui.startTicker)
    frame:HookScript("OnHide", function()
        if ui.ticker then ui.ticker:Cancel() end
        ui.ticker = nil
    end)

    ui.title = Theme:Text(frame, "title")
    ui.title:SetPoint("TOPLEFT", PAD, -PAD)
    ui.title:SetText(L["PANEL_TITLE"])

    -- Beside the map there's often another addon docked to its other side (WorldQuestList and
    -- the like) or the map's own tab row above it, with nowhere to move out of the way to --
    -- this lets the player drag the panel free of them instead.
    ui.pop = Theme:Button(frame, "", 64, 18)
    ui.pop:SetPoint("TOPRIGHT", -PAD, -PAD + 3)
    ui.pop:SetScript("OnClick", function() Panel:SetDocked(not state.docked) end)

    ui.search = Theme:EditBox(frame, INNER, 30)
    ui.search:SetPoint("TOPLEFT", PAD, -46)
    ui.hint = Theme:Text(ui.search, "dim")
    ui.hint:SetPoint("LEFT", 10, 0)
    ui.hint:SetText(L["SEARCH_HINT"])
    -- The client also fires OnTextChanged when the box is first shown, with the text unchanged: that one must not
    -- query, or a route asked for as the window first opens (API, quest arrow, waypoint prompt) is replaced by the list.
    local lastText = ""
    local function textChanged(self)
        local text = self:GetText()
        ui.hint:SetShown(text == "")
        ui.clear:SetShown(text ~= "")
        if text == lastText and state.view == "route" then return end
        lastText = text
        Panel:Query(text)
    end
    -- An X at the right end to empty the box (shown only when there is something to clear).
    ui.clear = Theme:Button(ui.search, "x", 22, 22)
    ui.clear:SetPoint("RIGHT", -4, 0)
    ui.clear:Hide()
    ui.clear:SetScript("OnClick", function()
        ui.search:SetText("")
        textChanged(ui.search)
        ui.search:SetFocus()
    end)
    ui.search:SetTextInsets(8, 32, 0, 0)               -- typing stops short of the X
    ui.search:SetScript("OnTextChanged", textChanged)
    ui.search:SetScript("OnEnterPressed", function() Panel:Choose(state.selected) end)
    ui.search:SetScript("OnEscapePressed", function() Panel:Escape() end)
    ui.search:SetScript("OnArrowPressed", function(_, key)
        if key == "DOWN" then Panel:Move(1) elseif key == "UP" then Panel:Move(-1) end
    end)

    ui.status = Theme:Text(frame, "dim")
    ui.status:SetPoint("TOPLEFT", PAD, -LIST_TOP)
    ui.status:SetWidth(INNER)
    ui.status:SetWordWrap(true)

    -- The results list.
    ui.rows = {}
    for i = 1, ROWS do
        local row = makeRow(frame, LIST_TOP, i, ROW_H, true)
        row.sub = Theme:Text(row, "small")
        row.sub:SetPoint("BOTTOMLEFT", 14, 5)
        row.sub:SetWidth(INNER - 14 - 8)
        row.sub:SetWordWrap(false)
        row:SetScript("OnClick", function(self)
            -- Shift-click (the game's chat-link click): the place goes into chat instead (ChatShare.lua).
            local chatLink = IsModifiedClick and IsModifiedClick("CHATLINK") or (IsShiftKeyDown and IsShiftKeyDown())
            if chatLink and addon.ChatShare:Share(state.results[self.index]) then return end
            Panel:Choose(self.index)
        end)
        row:HookScript("OnEnter", function(self) Panel:ShowRowTooltip(self) end)
        row:HookScript("OnLeave", function(self) Theme:HideTooltip(self) end)
        -- A saved route's pen, at the row's right: its editor, without planning it first.
        row.editRoute = Theme:IconButton(row, 20, "edit", L["ROUTE_EDIT"])
        row.editRoute:SetPoint("RIGHT", -8, 0)
        row.editRoute:SetScript("OnClick", function()
            local entry = row.index and state.results[row.index]
            if entry and entry.routeID then Panel:OpenEditor(entry.routeID) end
        end)
        row.editRoute:Hide()
        ui.rows[i] = row
    end

    -- The paste box: opened in the list under "Multi-stop Route" (Panel:TogglePaste), over the rows it takes.
    ui.paste = CreateFrame("Frame", nil, frame)
    ui.paste:SetSize(INNER - INDENT, PASTE_ROWS * ROW_H)
    ui.paste:Hide()
    ui.pasteArea = Theme:TextArea(ui.paste, INNER - INDENT, PASTE_ROWS * ROW_H - 40)
    ui.pasteArea:SetPoint("TOPLEFT", 0, -2)
    ui.pasteHint = Theme:Text(ui.pasteArea, "dim")
    ui.pasteHint:SetPoint("TOPLEFT", 10, -8)
    ui.pasteHint:SetWidth(INNER - INDENT - 20)
    ui.pasteHint:SetWordWrap(true)
    ui.pasteHint:SetText(L["PASTE_PROMPT"])
    local edit = ui.pasteArea.edit
    edit:SetScript("OnTextChanged", function(self)
        ui.pasteHint:SetShown(self:GetText() == "")
        ui.pasteStatus:SetText("")
        ui.pasteInOrder:Show()
    end)
    edit:SetScript("OnEscapePressed", function() Panel:TogglePaste(false) end)
    ui.pasteGo = Theme:Button(ui.paste, L["PASTE_ROUTE"], 80, 24, true)
    ui.pasteGo:SetPoint("BOTTOMRIGHT", 0, 6)
    ui.pasteGo:SetScript("OnClick", function() Panel:RoutePasted(edit:GetText()) end)
    ui.pasteCancel = Theme:Button(ui.paste, L["PASTE_CANCEL"], 80, 24)
    ui.pasteCancel:SetPoint("RIGHT", ui.pasteGo, "LEFT", -8, 0)
    ui.pasteCancel:SetScript("OnClick", function() Panel:TogglePaste(false) end)
    ui.pasteStatus = Theme:Text(ui.paste, "warn")
    ui.pasteStatus:SetPoint("BOTTOMLEFT", 2, 10)
    ui.pasteStatus:SetWidth(INNER - INDENT - 180)
    ui.pasteStatus:SetWordWrap(true)
    -- The tour's order, chosen before it is planned (the route view has the same box, Panel:SetTourInOrder). Where the
    -- status goes: a status hides it until the text is changed.
    ui.pasteInOrder = Theme:Checkbox(ui.paste, L["ROUTE_IN_ORDER"], function(on) Panel:SetTourInOrder(on) end)
    ui.pasteInOrder:SetPoint("LEFT", ui.paste, "BOTTOMLEFT", 2, 18)

    -- The route view.
    ui.back = Theme:Button(frame, L["ROUTE_BACK"], 70, 22)
    ui.back:SetPoint("TOPLEFT", PAD, -LIST_TOP)
    ui.back:SetScript("OnClick", function() Panel:Query(ui.search:GetText()) end)

    -- One way or a round trip (there and back to here): a pair that works like radio buttons, beside Back.
    ui.roundTrip = Theme:Checkbox(frame, L["ROUTE_ROUND_TRIP"], function() Panel:SetRoundTrip(true) end)
    ui.roundTrip:SetPoint("TOPRIGHT", -PAD, -LIST_TOP)
    ui.oneWay = Theme:Checkbox(frame, L["ROUTE_ONE_WAY"], function() Panel:SetRoundTrip(false) end)
    ui.oneWay:SetPoint("TOPRIGHT", ui.roundTrip, "TOPLEFT", -12, 0)

    -- Safest or fastest walking (Options:WalkMode), a pair on the total's line where neither ticked is Auto (by level
    -- in each zone, the default): unticking the ticked one goes back to Auto, as the options page's third choice.
    -- Only where there are roads and blocked ground to walk round (Forever).
    ui.fastest = Theme:Checkbox(frame, L["ROUTE_FASTEST"], function(on) Panel:SetRouteMode(on and "fastest" or "auto") end)
    ui.fastest:SetPoint("TOPRIGHT", -PAD, -(LIST_TOP + 52))
    ui.safest = Theme:Checkbox(frame, L["ROUTE_SAFEST"], function(on) Panel:SetRouteMode(on and "safest" or "auto") end)
    ui.safest:SetPoint("TOPRIGHT", ui.fastest, "TOPLEFT", -12, 0)
    ui.fastest:Hide()
    ui.safest:Hide()

    -- A tour's own button, where the trip choice is for other routes (a tour has none): Edit for a saved route, Save
    -- for one pasted or from TomTom.
    ui.routeEdit = Theme:Button(frame, L["ROUTE_EDIT"], 70, 22)
    ui.routeEdit:SetPoint("TOPRIGHT", -PAD, -LIST_TOP)
    ui.routeEdit:SetScript("OnClick", function() Panel:OpenEditor() end)
    ui.routeEdit:Hide()

    -- A tour's stops in the order given, or in the quickest order (MultiRoute.lua): beside its Edit or Save.
    ui.inOrder = Theme:Checkbox(frame, L["ROUTE_IN_ORDER"], function(on) Panel:SetTourInOrder(on) end)
    ui.inOrder:SetPoint("RIGHT", ui.routeEdit, "LEFT", -12, 0)
    ui.inOrder:Hide()

    -- The route editor (Panel:OpenEditor): a saved route's name and its stops as /way lines.
    local editorHeight = HEIGHT - LIST_TOP - PAD
    ui.editor = CreateFrame("Frame", nil, frame)
    ui.editor:SetSize(INNER, editorHeight)
    ui.editor:SetPoint("TOPLEFT", PAD, -LIST_TOP)
    ui.editor:Hide()
    ui.editTitle = Theme:Text(ui.editor, "title")
    ui.editTitle:SetPoint("TOPLEFT", 0, 0)
    ui.editName = Theme:EditBox(ui.editor, INNER, 28)
    ui.editName:SetPoint("TOPLEFT", 0, -28)
    ui.editNameHint = Theme:Text(ui.editName, "dim")
    ui.editNameHint:SetPoint("LEFT", 10, 0)
    ui.editNameHint:SetText(L["EDIT_NAME_HINT"])
    ui.editName:SetScript("OnTextChanged", function(self) ui.editNameHint:SetShown(self:GetText() == "") end)
    ui.editName:SetScript("OnEscapePressed", function() Panel:CloseEditor() end)
    ui.editName:SetScript("OnTabPressed", function() ui.editArea.edit:SetFocus() end)
    ui.editArea = Theme:TextArea(ui.editor, INNER, editorHeight - 28 - 36 - 72)
    ui.editArea:SetPoint("TOPLEFT", 0, -(28 + 36))
    ui.editHint = Theme:Text(ui.editArea, "dim")
    ui.editHint:SetPoint("TOPLEFT", 10, -8)
    ui.editHint:SetWidth(INNER - 20)
    ui.editHint:SetWordWrap(true)
    ui.editHint:SetText(L["PASTE_PROMPT"])
    ui.editArea.edit:SetScript("OnTextChanged", function(self, typed)
        ui.editHint:SetShown(self:GetText() == "")
        if typed then ui.editStatus:SetText("") end      -- not for the text the editor opens with, which may have a note
    end)
    ui.editArea.edit:SetScript("OnEscapePressed", function() Panel:CloseEditor() end)
    ui.editStatus = Theme:Text(ui.editor, "warn")
    ui.editStatus:SetPoint("BOTTOMLEFT", 0, 40)
    ui.editStatus:SetWidth(INNER)
    ui.editStatus:SetWordWrap(true)
    ui.editSave = Theme:Button(ui.editor, L["EDIT_SAVE"], 80, 24, true)
    ui.editSave:SetPoint("BOTTOMRIGHT", 0, 0)
    ui.editSave:SetScript("OnClick", function() Panel:SaveEditor() end)
    ui.editCancel = Theme:Button(ui.editor, L["PASTE_CANCEL"], 80, 24)
    ui.editCancel:SetPoint("RIGHT", ui.editSave, "LEFT", -8, 0)
    ui.editCancel:SetScript("OnClick", function() Panel:CloseEditor() end)
    ui.editDelete = Theme:Button(ui.editor, L["EDIT_DELETE"], 80, 24)
    ui.editDelete:SetPoint("BOTTOMLEFT", 0, 0)
    ui.editDelete:SetScript("OnClick", function() Panel:DeleteEditor() end)

    -- The stop picker (Panel:PickStops): a tour's stops, each ticked or not, before it is planned. Back (the route
    -- view's) goes to the list; All/None at the right ticks every stop or none; Route plans the ticked ones.
    ui.stopsAll = Theme:Button(frame, L["STOPS_NONE"], 70, 22)
    ui.stopsAll:SetPoint("TOPRIGHT", -PAD, -LIST_TOP)
    ui.stopsAll:SetScript("OnClick", function() Panel:SetAllStops(not Panel:AllStopsOn()) end)
    ui.stopsInOrder = Theme:Checkbox(frame, L["ROUTE_IN_ORDER"], function(on) Panel:SetTourInOrder(on) end)
    ui.stopsInOrder:SetPoint("RIGHT", ui.stopsAll, "LEFT", -12, 0)
    ui.stopsTitle = Theme:Text(frame, "title")
    ui.stopsTitle:SetPoint("TOPLEFT", PAD, -(LIST_TOP + 30))
    ui.stopsTitle:SetWidth(INNER)
    ui.stopsTitle:SetWordWrap(false)
    ui.stopsHint = Theme:Text(frame, "dim")
    ui.stopsHint:SetPoint("TOPLEFT", PAD, -(LIST_TOP + 54))
    ui.stopsHint:SetWidth(INNER)
    ui.stopsHint:SetWordWrap(false)
    ui.stopsHint:SetText(L["STOPS_HINT"])
    ui.stopRows = {}
    for i = 1, STOP_ROWS do
        local check = Theme:Checkbox(frame, "", function() Panel:ToggleStop(i) end)
        check:SetPoint("TOPLEFT", PAD + 4, -(STOPS_TOP + (i - 1) * STOP_H))
        check:SetSize(INNER - 4, STOP_H - 4)
        check.label:SetWidth(INNER - 4 - 30 - 110)
        check.label:SetWordWrap(false)
        check.zone = Theme:Text(check, "small")
        check.zone:SetPoint("RIGHT", -4, 0)
        check.zone:SetWidth(106)
        check.zone:SetJustifyH("RIGHT")
        check.zone:SetWordWrap(false)
        ui.stopRows[i] = check
    end
    ui.stopsMore = Theme:Text(frame, "dim")
    ui.stopsMore:SetPoint("BOTTOMLEFT", PAD + 4, PAD + 4)
    ui.stopsGo = Theme:Button(frame, "", 100, 22, true)
    ui.stopsGo:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    ui.stopsGo:SetScript("OnClick", function() Panel:RouteStops() end)

    ui.routeTitle = Theme:Text(frame, "title")
    ui.routeTitle:SetPoint("TOPLEFT", PAD, -(LIST_TOP + 30))
    ui.routeTitle:SetWidth(INNER)
    ui.routeTitle:SetWordWrap(false)

    ui.routeTotal = Theme:Text(frame, "accent")
    ui.routeTotal:SetPoint("TOPLEFT", PAD, -(LIST_TOP + 54))

    ui.split = Theme:SplitBar(frame, INNER, 4)
    ui.split:SetPoint("TOPLEFT", PAD, -SPLIT_TOP)

    ui.routeHint = Theme:Text(frame, "warn")
    ui.routeHint:SetPoint("TOPLEFT", PAD, -HINT_TOP)
    ui.routeHint:SetWidth(INNER)
    ui.routeHint:SetWordWrap(true)

    ui.steps = {}
    for i = 1, STEPS do
        local row = makeRow(frame, STEPS_TOP, i, STEP_H, "time")
        row:EnableMouse(false)
        row.badge = Theme:Badge(row, BADGE)
        row.badge:SetPoint("LEFT", 2, 0)
        row.badge:Hide()
        row.name:ClearAllPoints()
        row.name:SetPoint("LEFT", 14, 0)
        row.name:SetWidth(INNER - 14 - 60)
        row.name:SetWordWrap(true)
        row.name:SetMaxLines(2)
        ui.steps[i] = row
    end
    ui.more = Theme:Text(frame, "dim")
    ui.more:SetPoint("BOTTOMLEFT", PAD + 14, PAD + 4)      -- beside Start, never under it

    ui.start = Theme:Button(frame, L["ROUTE_START"], 90, 22, true)
    ui.start:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    ui.start:SetScript("OnClick", function() Panel:StartRoute() end)
    -- On a trip, where Start was: put the navigator window away, or bring it back.
    ui.navToggle = Theme:Button(frame, "", 120, 22)
    ui.navToggle:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    ui.navToggle:SetScript("OnClick", function()
        addon.Navigator:ToggleWindow()
        Panel:ShowNavToggle()
    end)
    ui.navToggle:Hide()
    -- And Stop beside it: with the navigator put away, the trip can still be ended here.
    ui.navStop = Theme:Button(frame, L["NAV_STOP"], 70, 22)
    ui.navStop:SetPoint("RIGHT", ui.navToggle, "LEFT", -8, 0)
    ui.navStop:SetScript("OnClick", function() addon.Navigator:Stop() end)
    ui.navStop:Hide()

    Panel:ApplyScale()
    state.dockedHidden = addon.Options:Get("dockedHidden")
    Panel:SetDocked(addon.Options:Get("docked"), true)
    if frame:IsVisible() then ui.startTicker() end      -- made on screen: no OnShow for that
end

-- ---------------------------------------------------------------------------------------
-- Showing things

local function showStopsWidgets(show)
    for _, widget in ipairs({ ui.stopsAll, ui.stopsInOrder, ui.stopsTitle, ui.stopsHint, ui.stopsMore, ui.stopsGo }) do
        widget:SetShown(show)
    end
    if not show then
        for _, row in ipairs(ui.stopRows) do row:Hide() end
    end
end

local function hideList()
    for _, row in ipairs(ui.rows) do row:Hide() end
    ui.paste:Hide()
    ui.editor:Hide()
    showStopsWidgets(false)
end

local function showRouteWidgets(show)
    for _, widget in ipairs({ ui.back, ui.routeTitle, ui.routeTotal, ui.split, ui.routeHint, ui.start, ui.more }) do
        widget:SetShown(show)
    end
    -- The route on show is drawn on the map once it is planned, started or not (none while it is being planned).
    addon.RouteLines:Preview(show and state.plan or nil)
    if not show then
        ui.navToggle:Hide()
        ui.navStop:Hide()
        for _, row in ipairs(ui.steps) do row:Hide() end
        ui.oneWay:Hide()
        ui.roundTrip:Hide()
        ui.safest:Hide()
        ui.fastest:Hide()
        ui.routeEdit:Hide()
        ui.inOrder:Hide()
        ui.editor:Hide()
        showStopsWidgets(false)
    end
end

-- Whether a destination can be a round trip: anything but a tour (which has its own stops).
function Panel.CanRoundTrip(entry)
    return entry ~= nil and not entry.stops and not entry.action
end

-- The one way / round trip choice: shown for a route that can be either, until its trip is being followed.
local function showTripChoice()
    local shown = state.view == "route" and Panel.CanRoundTrip(state.entry) and not state.pinned
    local round = addon.Options:Get("roundTrip")
    ui.oneWay:SetShown(shown)
    ui.roundTrip:SetShown(shown)
    ui.oneWay:SetChecked(not round)
    ui.roundTrip:SetChecked(round)
    -- Fastest / Safest: the road router's (Blocked.lua) or the ground router's road preference (a release has only it)
    local NG = addon.NavGround
    local modes = state.view == "route" and not state.pinned
        and (addon.RoadBlocked ~= nil or (NG ~= nil and NG:Active()))
    local walk = addon.Options:WalkMode()
    ui.safest:SetShown(modes)
    ui.fastest:SetShown(modes)
    ui.safest:SetChecked(walk == "safest")
    ui.fastest:SetChecked(walk == "fastest")
    local entry = state.entry
    local tour = state.view == "route" and entry ~= nil and entry.stops ~= nil and not state.pinned
    ui.routeEdit:SetShown(tour)
    if tour then ui.routeEdit.label:SetText(L[entry.routeID and "ROUTE_EDIT" or "ROUTE_SAVE"]) end
    ui.inOrder:SetShown(tour and not entry.holiday)                -- a holiday's list is in no order of its own
    ui.inOrder:SetChecked(tour and entry.inOrder)
    Panel:ShowNavToggle()
end

-- The navigator button: on the trip's route only, saying what a click does.
function Panel:ShowNavToggle()
    local shown = state.view == "route" and state.pinned and addon.Navigation:IsActive()
    ui.navToggle:SetShown(shown)
    ui.navStop:SetShown(shown)
    if shown then ui.navToggle.label:SetText(L[addon.Navigator:IsAway() and "NAV_SHOW_WINDOW" or "NAV_HIDE_WINDOW"]) end
end

-- Chosen on the route: one way or a round trip, kept for the next route, and this one planned again that way.
function Panel:SetRoundTrip(round)
    local changed = addon.Options:Get("roundTrip") ~= round
    addon.Options:Set("roundTrip", round)
    if changed and state.view == "route" and state.entry and not state.pinned then
        self:ShowRoute(state.entry)
    else
        showTripChoice()
    end
end

-- Whether a tour keeps its stops in the order given: a saved route's own choice, else the last one made (holiday
-- routes never: their lists are in no order of their own).
local function tourInOrder(entry)
    if entry.holiday then return false end
    local route = entry.routeID and addon.MultiRoute:FindRoute(entry.routeID)
    if route and route.inOrder ~= nil then return route.inOrder end
    return addon.Options:Get("tourInOrder")
end

-- Chosen on a tour's route, on the paste box or on the stop picker: its stops in the order given or the quickest order,
-- kept for the next tour (and by a saved route, for itself). A route on show is planned again that way.
function Panel:SetTourInOrder(on)
    on = on and true or false
    addon.Options:Set("tourInOrder", on)
    local entry = state.view == "route" and state.entry or nil       -- the paste box shows over the list, not a route
    local routeID = state.view == "stops" and state.stops and state.stops.routeID or entry and entry.routeID
    local route = routeID and addon.MultiRoute:FindRoute(routeID)
    if route then route.inOrder = on end
    if not (entry and entry.stops) then return end
    local changed = entry.inOrder ~= on
    entry.inOrder = on
    if changed and state.view == "route" and not state.pinned then
        self:ShowRoute(entry)
    else
        showTripChoice()
    end
end

-- Chosen on the route or the options page: "auto" (by level in each zone), "safest" (keeps to roads) or "fastest"
-- (straight across open ground), kept for the next route, and this one planned again that way.
function Panel:SetRouteMode(mode)
    local changed = addon.Options:WalkMode() ~= mode
    addon.Options:SetWalkMode(mode)
    if changed and state.view == "route" and state.entry and not state.pinned then
        self:ShowRoute(state.entry)
    else
        showTripChoice()
    end
end

-- The second line of a result: "Trainer - Stormwind - One-Handed Swords, Staves" (the weapons a search matched,
-- else all it teaches), or "City - Stormwind City". Under a heading of the accordion the kind is already said,
-- so a city or town shows just its zone. A pick has none: it is one line (where it goes is chosen with its route).
local function subtitle(entry)
    if entry.action then return entry.sub or "" end          -- a saved route: how many stops
    if entry.pick then return "" end
    if entry.inSection then
        -- Older content mixes cities, dungeons and raids in one list: say which this is.
        local kind = entry.expansion and (entry.raid and "KIND_raid" or entry.group == "instance" and "KIND_dungeon"
            or entry.kind and "KIND_" .. entry.kind)
        if kind and addon:HasString(kind) then
            return entry.zone and (L[kind] .. " - " .. entry.zone) or L[kind]
        end
        -- A dungeon or raid listed by level says its levels: the group finder's range, or the least it allows.
        if entry.minLevel then
            local level = entry.maxLevel and L["SUB_LEVEL_RANGE"]:format(entry.minLevel, entry.maxLevel)
                or L["SUB_MIN_LEVEL"]:format(entry.minLevel)
            return entry.zone and (level .. " - " .. entry.zone) or level
        end
        return entry.zone or ""
    end
    local text = addon:HasString("GROUP_" .. entry.group) and L["GROUP_" .. entry.group] or L["GROUP_other"]
    if entry.group == "place" and entry.kind and addon:HasString("KIND_" .. entry.kind) then
        text = L["KIND_" .. entry.kind]                     -- "City" or "Town", not "Town or city"
    elseif entry.group == "book" or entry.group == "rankquest" then
        -- Where a profession's next rank comes from: "Fishing Quest", "Cooking Book", as its Nearest pick is named.
        local node = addon.World:GetNode(entry.nodeID)
        local profession = node and addon:GetTrainerTypeName(node.trainer)
        if profession then text = L[entry.group == "book" and "PICK_PROF_BOOK" or "PICK_PROF_QUEST"]:format(profession) end
    end
    if entry.zone then text = text .. " - " .. entry.zone end
    local detail = entry.detailHit
    if not detail and entry.details then
        local names = {}
        for _, d in ipairs(entry.details) do names[#names + 1] = d.text end
        detail = table.concat(names, ", ")
    end
    if detail and detail ~= "" then text = text .. " - " .. detail end
    return text
end

-- The travel time on the right of a row: only for the items of an opened section (priced then). A search
-- result shows none, even for a place that was priced when its section was opened; its route is worked out
-- when it is chosen.
function Panel.EtaText(entry)
    if entry.inSection and not entry.pick and entry.eta then return Journey:FormatTime(entry.eta) end
    return ""
end

-- Fills the list rows from state.results, starting at state.offset. A row is a search result, a section
-- heading of the accordion, or one of a section's items (shown with its travel time once priced).
function Panel:Render()
    local pasteAt                                     -- the list row the paste box's first spacer is in
    for i = 1, ROWS do
        local row, entry = ui.rows[i], state.results[state.offset + i]
        if entry and entry.spacer then
            row:Hide()
            local before = state.results[state.offset + i - 1]
            if not (before and before.spacer) then pasteAt = i end
        elseif entry then
            row.index = state.offset + i
            -- An item of a section sits in from its heading: the marker, the name and the line under it together.
            local indent = entry.header and INDENT * (entry.depth or 0)
                or (entry.pick or entry.inSection) and INDENT * (entry.depth or 1) or 0
            row.marker:ClearAllPoints()
            row.marker:SetPoint("LEFT", 4 + indent, 0)
            row.name:ClearAllPoints()
            if entry.pick then
                row.name:SetPoint("LEFT", 14 + indent, 0)          -- one line: in the middle of the row
            else
                row.name:SetPoint("TOPLEFT", 14 + indent, -5)
            end
            row.name:SetWidth(INNER - 14 - 76 - indent)
            row.sub:ClearAllPoints()
            row.sub:SetPoint("BOTTOMLEFT", 14 + indent, 5)
            row.sub:SetWidth(INNER - 14 - 8 - indent)
            if entry.header then
                row.name:SetText((entry.open and "- " or "+ ") .. entry.name)
                row.sub:SetText(L["SECTION_COUNT"]:format(entry.count))
                row.eta:SetText("")
                row.markerGroup = "place"
            else
                row.name:SetText(entry.name)
                row.sub:SetText(subtitle(entry))
                row.eta:SetText(Panel.EtaText(entry))
                row.markerGroup = entry.group
            end
            row.markerMethod, row.markerSource = nil, nil
            row.editRoute:SetShown(entry.action == "route")
            Theme:Restyle(row)
            row:SetSelected(row.index == state.selected)
            row:Show()
        else
            row:Hide()
        end
    end
    -- Only all of it or none: scrolled part way out of the list, the box waits until it's back.
    if pasteAt and pasteAt + PASTE_ROWS - 1 <= ROWS then
        ui.paste:ClearAllPoints()
        ui.paste:SetPoint("TOPLEFT", PAD + INDENT, -(LIST_TOP + (pasteAt - 1) * ROW_H))
        ui.paste:Show()
    else
        ui.paste:Hide()
    end
end

-- ---------------------------------------------------------------------------------------
-- The tooltip on a trainer (what it can do for this player)

local MAX_ABILITIES = 10               -- a class trainer's abilities listed by name; the rest are counted

local function professionLines(info, lines)
    if info.has then
        lines[#lines + 1] = { L["TIP_PROF_YOUR_RANK"]:format(info.rank > 0 and L["PROF_RANK_" .. info.rank] or "-"), "body" }
    else
        lines[#lines + 1] = { L["TIP_PROF_NOT_KNOWN"], "dim" }
    end
    local any = false
    for _, npc in ipairs(info.npcs) do
        local text
        if npc.specialty then
            text = L["TIP_PROF_SPECIALTY"]
        elseif npc.top then
            text = L["TIP_PROF_TRAINER"]:format(L["PROF_RANK_" .. npc.top], npc.cap or 75 * npc.top)
        else
            text = L["TIP_PROF_UNKNOWN"]
        end
        any = any or npc.useful
        lines[#lines + 1] = { text, (info.has and npc.useful and not npc.specialty) and "good" or "dim" }
    end
    if info.has and not any then lines[#lines + 1] = { L["TIP_NOTHING_NEW"], "warn" } end
end

local function weaponLines(info, lines)
    if #info.learnable == 0 then
        lines[#lines + 1] = { L["TIP_NOTHING_NEW"], "warn" }
        return
    end
    lines[#lines + 1] = { L["TIP_WEAPON_LEARN"], "body" }
    for _, spellID in ipairs(info.learnable) do
        lines[#lines + 1] = { "  " .. (addon:GetSkillName(spellID) or ("#" .. spellID)), "good" }
    end
end

-- Money as the client writes it (with coin icons), else "1g 24s", leaving out the units that are zero.
local function money(copper)
    local format = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString or GetMoneyString
    if format then return format(copper) end
    local parts = {}
    for _, unit in ipairs({ { 10000, "g" }, { 100, "s" }, { 1, "c" } }) do
        local n = math.floor(copper / unit[1])
        if unit[1] < 10000 then n = n % 100 end
        if n > 0 then parts[#parts + 1] = n .. unit[2] end
    end
    return #parts > 0 and table.concat(parts, " ") or "0c"
end

local function classLines(status, lines)
    local learnable = status.learnable
    if #learnable == 0 then
        lines[#lines + 1] = { L["TIP_NOTHING_NEW"], "warn" }
    else
        lines[#lines + 1] = { L["TIP_CLASS_LEARN"]:format(#learnable), "body" }
        for i = 1, math.min(#learnable, MAX_ABILITIES) do
            local spell = learnable[i]
            lines[#lines + 1] = { "  " .. (addon.ClassTraining:Label(spell[1]) or ("#" .. spell[1])), "good" }
        end
        if #learnable > MAX_ABILITIES then
            lines[#lines + 1] = { "  " .. L["TIP_MORE"]:format(#learnable - MAX_ABILITIES), "dim" }
        end
        if status.cost > 0 then lines[#lines + 1] = { L["TIP_CLASS_COST"]:format(money(status.cost)), "body" } end
    end
    if status.nextLevel then lines[#lines + 1] = { L["TIP_CLASS_NEXT"]:format(status.nextLevel), "dim" } end
end

-- A trainer pick before a route has chosen which of its places to go to: what all of them together offer. A profession
-- says the player's rank (each trainer's own tiers are for the route's trainer); weapon masters, every weapon one of
-- them can teach this player. Nil for a class pick (it describes itself, every trainer teaching the same).
local function anyTrainerLines(entry, ctx, info)
    if info.kind == "profession" then
        local lines = { { entry.name, "title" } }
        if info.has then
            lines[#lines + 1] = { L["TIP_PROF_YOUR_RANK"]:format(info.rank > 0 and L["PROF_RANK_" .. info.rank] or "-"), "body" }
        else
            lines[#lines + 1] = { L["TIP_PROF_NOT_KNOWN"], "dim" }
        end
        return lines
    end
    if info.kind == "weapon" then
        local learnable, seen = {}, {}
        for _, id in ipairs(entry.nodeIDs or {}) do
            local each = addon.Trainers:Describe(addon.World:GetNode(id), ctx)
            for _, spellID in ipairs(each and each.learnable or {}) do
                if not seen[spellID] then
                    seen[spellID] = true
                    learnable[#learnable + 1] = spellID
                end
            end
        end
        table.sort(learnable)
        local lines = { { entry.name, "title" } }
        weaponLines({ learnable = learnable }, lines)
        if #learnable > 0 then lines[2][1] = L["TIP_WEAPON_LEARN_ANY"] end
        return lines
    end
end

local function trainerLines(entry, ctx)
    local nodeID = entry.pick and entry.nearest or entry.nodeID
    local node = nodeID and addon.World:GetNode(nodeID)
    if not node and entry.pick and entry.nodeIDs then node = addon.World:GetNode(entry.nodeIDs[1]) end
    local info = node and addon.Trainers:Describe(node, ctx)
    if not info then return nil end
    if entry.pick and not entry.nearest and info.kind ~= "class" then return anyTrainerLines(entry, ctx, info) end
    if info.kind == "class" and not info.own then return nil end      -- another class's
    local lines = { { entry.pick and entry.where or entry.name, "title" } }
    if info.otherFaction then
        -- The client's name for the faction ("Horde"), where it has one.
        local faction = _G["FACTION_" .. info.otherFaction:upper()] or info.otherFaction
        lines[#lines + 1] = { L["TIP_OTHER_FACTION"]:format(faction), "warn" }
        return lines
    end
    local status = info.kind == "class" and addon.ClassTraining:Status(ctx)
    if info.kind == "class" and not status then return nil end       -- no data (Modern)
    if info.kind == "profession" then
        professionLines(info, lines)
        -- A trainer inside a dungeon (Annora in Uldaman): the route ends at the door.
        local dungeon = node.inside and addon:GetNodeName(node.inside)
        if dungeon then lines[#lines + 1] = { L["TIP_INSIDE_DUNGEON"]:format(dungeon), "warn" } end
    elseif info.kind == "weapon" then
        weaponLines(info, lines)
    else
        classLines(status, lines)
    end
    return lines
end

-- The tooltip's lines for a row of the picker, or nil: trainers (what they can do for this player), ley lines and
-- convergences (only where one can be), and tours. A pick has no place chosen until it is routed, so a trainer pick
-- describes what its trainers offer between them; every class trainer of yours teaches the same anyway.
function Panel.TooltipLines(entry, ctx)
    if not entry or entry.header then return nil end
    if entry.action == "tomtom" or entry.action == "paste" then
        return { { entry.name, "title" }, { L[entry.action == "tomtom" and "TIP_TOUR_TOMTOM" or "TIP_TOUR_PASTE"], "body" } }
    elseif entry.action == "sllcm" then
        return { { entry.name, "title" }, { L["TIP_NEEDS_SLLCM"]:format(addon.SLLCM_NAME), "body" } }
    elseif entry.group == "leyline" or entry.group == "convergence" then
        return { { entry.pick and entry.where or entry.name, "title" },
                 { L[entry.group == "leyline" and "TIP_LEYLINE" or "TIP_CONVERGENCE"], "body" } }
    elseif entry.group == "trainer" then
        return trainerLines(entry, ctx)
    elseif entry.group == "book" or entry.group == "rankquest" then
        -- Where a profession's next rank comes from when no trainer teaches it. A pick's profession is its places'.
        local node = addon.World:GetNode(entry.nodeID)
        local profession = node and addon:GetTrainerTypeName(node.trainer)
        if not profession then return nil end
        return { { entry.name, "title" },
                 { L[entry.group == "book" and "TIP_PROF_BOOK" or "TIP_PROF_QUEST"]:format(profession), "body" } }
    end
end

function Panel:ShowRowTooltip(row)
    local entry = row.index and state.results[row.index]
    local lines = Panel.TooltipLines(entry, addon:GetPlayerContext())      -- fresh: what they know may have changed
    if lines and addon.ChatShare:CanShare(entry) then lines[#lines + 1] = { L["TIP_CHAT_SHARE"], "dim" } end
    if lines then Theme:ShowTooltip(row, lines) end
end

local function setStatus(text)
    ui.status:SetText(text or "")
    ui.status:SetShown(text ~= nil and text ~= "")
end

-- Without Skyborne Leyline & Convergence Marker the ley line pick points to it (LeyNodes:PickMode): choosing it offers
-- the address to copy, and a way to stop being shown it (the row goes).
function Panel:ShowSllcmLink()
    addon.LinkPopup:Show(addon.SLLCM_NAME, addon.SLLCM_URL, function()
        addon.Options:Set("hideSllcmHint", true)
        state.topKey = nil                      -- the top picks are built again, without the row
        Panel:RefreshTop()
    end)
end

-- A section's heading and, when it is open, the sections inside it and its items, each a step further in.
-- An item is a copy of its entry (taken once the section is priced), so the same place can sit in two
-- sections at different depths.
-- One item's row, `depth` steps in: a copy of it. inSection: it sits under a heading.
local function addItemRows(rows, item, depth, inSection)
    local row = {}
    for k, v in pairs(item) do row[k] = v end
    row.inSection, row.depth = inSection, depth
    rows[#rows + 1] = row
    -- The open paste box takes rows of its own under its pick (Panel:Render puts it over them).
    if item.action == "paste" and state.pasteOpen then
        for _ = 1, PASTE_ROWS do rows[#rows + 1] = { spacer = true } end
    end
end

local function addSectionRows(rows, section, depth)
    local open = state.open[section.id] == true
    rows[#rows + 1] = { header = true, id = section.id, name = section.title, open = open,
        count = addon.Sections:Count(section), depth = depth }
    if not open then return end
    for _, child in ipairs(section.children or {}) do addSectionRows(rows, child, depth + 1) end
    for _, item in ipairs(section.items) do addItemRows(rows, item, depth + 1, true) end
end

-- What to offer before anything is typed: the top picks, then the accordion (Sections.lua). There is no "Home": the
-- hearthstone is one step of a route, and anyone can click it themselves.
function Panel:ShowMenu(selectID)
    local rows = {}
    for _, item in ipairs(state.sections and state.sections.top or {}) do addItemRows(rows, item, 0) end
    for _, section in ipairs(state.sections or {}) do addSectionRows(rows, section, 0) end
    state.results = rows
    state.selected = #rows > 0 and 1 or 0
    for i, row in ipairs(rows) do
        if row.header and row.id == selectID then state.selected = i end
    end
    local keep = state.selected
    if keep <= state.offset then state.offset = math.max(0, keep - 1) end
    if keep > state.offset + ROWS then state.offset = keep - ROWS end
    self:Render()
end

-- The times need where the player is and a search over the whole map, so it happens when a section of places is first
-- opened, never for the window itself (picks have no time until one is routed).
function Panel:PriceSections()
    if state.priced then return end
    local start = addon:GetPlayerStart()
    state.ctx = addon:GetPlayerContext()         -- fresh, as a route's is: money and cooldowns move on
    local session = start and Journey:Build(state.ctx, start, state.waypoint and { state.waypoint } or nil)
    if session then
        addon.Sections:Price(state.sections, session)
        state.session = session
    end
    state.priced = true
end

function Panel:ToggleSection(id)
    state.open[id] = not state.open[id]
    if state.open[id] and addon.Sections:NeedsPricing(state.sections, id) then self:PriceSections() end
    self:ShowMenu(id)
end

-- What the panel shows, counted: a tour still being planned when the player goes elsewhere (back, the editor, another
-- route) isn't put on the panel, or started, once it's done.
local function moveOn()
    state.onReady = nil
    state.shown = (state.shown or 0) + 1
    return state.shown
end

-- What was typed changed (or "go back to the list"): show matching places.
function Panel:Query(text)
    if not ui then return end
    moveOn()
    state.view = "list"
    state.pinned = false
    showRouteWidgets(false)
    text = text or ""
    if text == "" then
        state.offset = 0
        self:ShowMenu()
        if #state.results == 0 then setStatus(L["SEARCH_EMPTY"]) else setStatus(nil) end
        return
    end
    for _, entry in ipairs(state.entries) do entry.inSection = nil end
    state.results = addon.Search:Query(state.entries, text, 60)
    state.offset, state.selected = 0, (#state.results > 0) and 1 or 0
    self:Render()
    if #state.results > 0 then setStatus(nil) else setStatus(L["NO_RESULTS"]) end
end

function Panel:Move(delta)
    if state.view ~= "list" or #state.results == 0 then return end
    local n = math.max(1, math.min(#state.results, state.selected + delta))
    while state.results[n] and state.results[n].spacer do n = n + (delta > 0 and 1 or -1) end
    n = math.max(1, math.min(#state.results, n))
    state.selected = n
    if n <= state.offset then state.offset = n - 1 end
    if n > state.offset + ROWS then state.offset = n - ROWS end
    self:Render()
end

function Panel:Scroll(delta)
    if state.view == "route" and state.plan then
        local max = math.max(0, #(state.plan.shown or state.plan.steps) - state.stepRows)
        state.stepOffset = math.max(0, math.min(max, state.stepOffset + delta))
        self:RenderSteps()
        return
    end
    if state.view == "stops" and state.stops then
        local max = math.max(0, #state.stops.points - STOP_ROWS)
        state.stops.offset = math.max(0, math.min(max, state.stops.offset + delta))
        self:RenderStops()
        return
    end
    if state.view ~= "list" then return end
    local max = math.max(0, #state.results - ROWS)
    state.offset = math.max(0, math.min(max, state.offset + delta))
    self:Render()
end

-- The route to a destination, worked out now, from where the player is now. A tour (entry.stops) takes many searches:
-- it is planned over several frames (MultiRoute:Run), saying so meanwhile. onReady(plan) (optional) is called once the
-- route is on the panel (plan nil when there is none). again: the same route, for new answers (GroundReady).
function Panel:ShowRoute(entry, onReady, again)
    if not again and addon.NavGround and addon.NavGround.RouteShown then addon.NavGround:RouteShown() end
    -- The same route planned again while still being planned (a choice changed, the ground router's answers in): whoever
    -- asked for it is told of this one instead.
    if not onReady and entry == state.entry then onReady = state.onReady end
    local shown = moveOn()
    state.onReady = onReady
    state.pinned = false                          -- not the trip being followed (if any), until it's started
    if entry.stops and entry.inOrder == nil then entry.inOrder = tourInOrder(entry) end
    state.view, state.entry, state.plan, state.planned = "route", entry, nil, nil
    hideList()
    showRouteWidgets(true)
    showTripChoice()
    setStatus(nil)
    ui.routeTitle:SetText(entry.name)
    ui.routeTotal:SetText("")
    ui.split:SetParts({})
    ui.routeHint:SetText("")
    ui.more:SetText("")
    for _, row in ipairs(ui.steps) do row:Hide() end
    ui.start:SetShown(false)

    local ctx = addon:GetPlayerContext()
    state.ctx = ctx
    local start = addon:GetPlayerStart()
    local session = start and Journey:Build(ctx, start, Journey:ExtrasOf(entry), Journey:TripOnly(entry))
    ui.status:ClearAllPoints()
    ui.status:SetPoint("TOPLEFT", PAD, -(LIST_TOP + 74))
    if not session then
        setStatus(L["NOWHERE"])
        state.onReady = nil
        if onReady then onReady(nil) end
        return
    end
    local function show(plan, why)
        if state.shown ~= shown then return end          -- the player moved on while it was planned
        state.onReady = nil
        if plan then plan.holiday = entry.holiday end     -- the map and minimap draw a holiday route in its look
        state.plan = plan
        setStatus(nil)
        if not plan then
            -- No route: say so, and when only a flight this character may not have found is in the way, which.
            local reason = Journey:HintText(why)
            setStatus(reason and (L["ROUTE_NONE"] .. "\n\n" .. reason) or L["ROUTE_NONE"])
        else
            self:DisplayPlan(entry, plan)
        end
        if onReady then onReady(plan) end
    end
    if entry.stops then
        setStatus(L["ROUTE_PLANNING"])
        addon.MultiRoute:Run(function(yield) return Journey:PlanEntry(session, entry, yield) end, show)
    elseif self.CanRoundTrip(entry) and addon.Options:Get("roundTrip") then
        -- The way there and back, to whichever of its places makes that quickest: what is followed is that entry.
        local plan, trip = Journey:PlanRoundTrip(session, entry)
        state.planned = trip
        show(plan)
    else
        show(Journey:PlanEntry(session, entry))
    end
end

-- Draw a plan's route: the total, the hint, and its steps (the one being followed is marked).
-- The steps start under the route's notes (the hints can wrap to several lines), and as many rows show as fit
-- between there and the bottom; the rest are scrolled to.
local function layoutSteps()
    local hint = ui.routeHint:GetText()
    local height = (hint and hint ~= "" and ui.routeHint:GetStringHeight()) or 0
    local top = height > 0 and HINT_TOP + math.ceil(height) + 8 or STEPS_TOP
    state.stepsTop = top
    state.stepRows = math.max(1, math.min(STEPS, math.floor((STEPS_BOTTOM - top) / STEP_H)))
    for i, row in ipairs(ui.steps) do
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", PAD, -(top + (i - 1) * STEP_H))
    end
end

-- How a plan's time (both ways of a round trip) splits between ways of travelling: { { style, share }, ... }, the
-- biggest first, for the bar under the total.
function Panel.SplitShares(plan)
    local seconds, total = {}, 0
    local function add(steps)
        for _, step in ipairs(steps or {}) do
            local style = addon:Method(step.method).style or "default"
            local s = step.seconds or 0
            seconds[style] = (seconds[style] or 0) + s
            total = total + s
        end
    end
    add(plan.steps)
    if plan.back then add(plan.back.steps) end
    local shares = {}
    if total <= 0 then return shares end
    for style, s in pairs(seconds) do
        if s > 0 then shares[#shares + 1] = { style = style, share = s / total } end
    end
    table.sort(shares, function(a, b) return a.share > b.share end)
    return shares
end

-- "You're already here": a trip of a few seconds that is only moving yourself (walking or flying). A quick one that
-- equips, uses or casts something (a 10 s teleport item) still has something to do, so it shows its time.
local function alreadyThere(plan)
    if plan.cost >= 20 then return false end
    for _, step in ipairs(plan.steps or {}) do
        if step.method ~= "walk" and step.method ~= "fly" then return false end
    end
    return true
end
Panel.AlreadyThere = alreadyThere

-- The route's total line: its time (a round trip's both ways, a tour's stop count), and its fares, except with legs,
-- whose line is long enough already (they head the notes below, for all of them).
function Panel.TotalText(plan, legs)
    local total = alreadyThere(plan) and L["ROUTE_ALREADY"] or L["ROUTE_TOTAL"]:format(Journey:FormatTime(plan.cost))
    if legs then
        if plan.back then
            total = L["ROUTE_ROUND_TOTAL"]:format(Journey:FormatTime(plan.cost), Journey:FormatTime(plan.back.cost),
                Journey:FormatTime(plan.cost + plan.back.cost))
        elseif #legs > 1 then                         -- a tour of one stop (another addon's single point) keeps the plain total
            total = L["ROUTE_TOUR_TOTAL"]:format(#legs, Journey:FormatTime(plan.cost))
        end
    end
    local fare = (plan.fare or 0) + (plan.back and plan.back.fare or 0)
    if fare > 0 and not legs then total = total .. " - " .. L["ROUTE_FARES"]:format(Journey:FormatMoney(fare)) end
    return total
end

-- A walk step was timed again by its drawn line (MapRoute.GroundDrawn), `delta` seconds: the route shown, if the step
-- is one of its own, takes the new total.
function Panel:StepRetimed(step, delta)
    local plan = state.plan
    if state.view ~= "route" or not plan or not ui or not ui.routeTotal then return end
    for _, way in ipairs({ plan, plan.back }) do                 -- there, and a round trip's way back
        for _, own in ipairs(way.steps) do
            if own == step then
                way.cost = way.cost + delta
                ui.routeTotal:SetText(Panel.TotalText(plan, Journey:Legs(plan)))
                self:RenderSteps()
                return
            end
        end
    end
end

-- The ground router has answers it didn't have when the route shown was planned (a continent's data in, walk prices):
-- planned again, unless it's the trip being followed (Navigator:Refine has that) or a pinned one.
function Panel:GroundReady()
    if state.view ~= "route" or not state.entry or state.pinned or not ui or not ui.frame:IsShown() then return end
    if addon.Navigation and addon.Navigation.IsActive and addon.Navigation:IsActive() then return end
    if addon.NavGround and addon.NavGround.Trace then addon.NavGround.Trace("panel", "route planned again") end
    self:ShowRoute(state.entry, nil, true)
end

-- The ground router has nothing more on its way: the route shown no longer says it's still being planned.
function Panel:GroundSettled()
    if state.view == "route" and state.plan and ui and state.settling then self:RenderHints() end
end

function Panel:DisplayPlan(entry, plan)
    state.view, state.entry, state.plan, state.stepOffset = "route", entry, plan, 0
    state.followedRow = nil                       -- shown afresh: the current step is scrolled to
    hideList()
    showRouteWidgets(true)
    showTripChoice()
    setStatus(nil)
    ui.routeTitle:SetText(entry.name)
    -- A plan with legs (a round trip's way there and back, a tour's stops: Journey:Legs) lists each leg under its
    -- heading, if it has one (the navigator follows them all: Navigation:Start). rowOf maps the navigator's step number
    -- to its row in that list.
    plan.shown, plan.rowOf = nil, nil
    local legs = Journey:Legs(plan)
    ui.routeTotal:SetText(Panel.TotalText(plan, legs))
    if legs then
        plan.shown, plan.rowOf = {}, {}
        local index = 0
        for _, leg in ipairs(legs) do
            if leg.heading then
                -- times are on the steps only; a tour stop's number and name are kept apart too, for a badge
                plan.shown[#plan.shown + 1] = { heading = true, text = leg.heading, name = leg.name,
                                                number = leg.stop and leg.stop.number }
            end
            for _, step in ipairs(leg.steps) do
                index = index + 1
                plan.shown[#plan.shown + 1] = step
                plan.rowOf[index] = #plan.shown
            end
        end
    end
    ui.split:SetParts(Panel.SplitShares(plan))
    self:RenderHints()
    ui.start:SetShown(#plan.steps > 0 and not state.pinned and not plan.unaffordable)
    self:RenderSteps()
end

-- Why a walk on the plan has no line (NavGround:LineProblem), in words, or nil. Missing data is said before a way not found.
local function lineNote(plan)
    local NG, noline = addon.NavGround, nil
    if not NG then return nil end
    for _, way in ipairs({ plan, plan.back }) do
        for _, step in ipairs(way.steps or {}) do
            local why, title = NG:LineProblem(step)
            if why == "missing" then return L["ROUTE_GROUND_MISSING"]:format(title) end
            noline = noline or why
        end
    end
    return noline and L["ROUTE_NO_LINE"] or nil
end

-- A walk's line, or the data for it, came to nothing since the route was put up (NavGround).
function Panel:LinesFailed()
    if state.view ~= "route" or not state.plan or not ui then return end
    self:RenderHints()
    self:RenderSteps()
end

-- The notes under the total, and the steps below them.
function Panel:RenderHints()
    local entry, plan = state.entry, state.plan
    local legs = Journey:Legs(plan)
    local fare = (plan.fare or 0) + (plan.back and plan.back.fare or 0)
    local fareNote = fare > 0 and L["ROUTE_FARES"]:format(Journey:FormatMoney(fare)) or nil
    -- Each may be nil, so not ipairs over one table (it would stop at the first nil: a route with no fare note lost
    -- its flight hint that way).
    local hints = {}
    local function add(text) if text then hints[#hints + 1] = text end end
    -- Walk times still being worked out: the way may yet change, so nobody should set off for its flight master.
    local NG = addon.NavGround
    state.settling = not state.pinned and NG and NG.Settling and NG:Active() and NG:Settling() or false
    if state.settling then add(L["ROUTE_PLANNING"]) end
    if legs then add(fareNote) end
    add(lineNote(plan))
    if plan.dropped and #plan.dropped > 0 then add(L["ROUTE_TOUR_DROPPED"]:format(table.concat(plan.dropped, ", "))) end
    if entry.unread and entry.unread > 0 then add(L["ROUTE_TOUR_UNREAD"]:format(entry.unread)) end
    add(Journey:FareText(plan))
    add(Journey:HintText(plan.hint))
    add(Journey:AssumedText(plan))
    ui.routeHint:SetText(table.concat(hints, "\n"))
    layoutSteps()
end

-- Draw the STEPS-tall window of the route's steps starting at state.stepOffset (mouse wheel
-- moves it; more than fit is never lost, just scrolled to, like the search results list).
function Panel:RenderSteps()
    local plan = state.plan
    local list = plan.shown or plan.steps
    -- A theme with stopBadges numbers a tour's stops in a disc and sets their steps in under them.
    local badges = Theme:Has("stopBadges") and plan.shown ~= nil
    for i = 1, STEPS do
        local row, step = ui.steps[i], i <= state.stepRows and list[state.stepOffset + i]
        if step then
            local time = step.heading and "" or Journey:FormatTime(step.seconds)
            local badge = badges and step.heading and step.number
            row.name:SetText(badge and step.name or step.text)
            row.eta:SetText(step.approx and L["TIME_ABOUT"]:format(time) or time)
            row.eta.mzMethod = not step.heading and step.method or nil
            Theme:Restyle(row.eta)
            row.markerMethod, row.markerSource = step.method, step.source or step.iconSource
            row.markerGroup = step.heading and "place" or nil
            Theme:Restyle(row)
            local indent = badges and not step.heading and BADGE - 4 or 0
            row:SetIndent(indent)
            row.badge:SetShown(badge and true or false)
            if badge then
                row.badge:SetNumber(step.number)
                row.marker:Hide()
            end
            -- An icon is wider than the chip, and a badge wider still: the text moves over for them.
            local left = (badge and BADGE + 10) or (row.iconShown and 28 or 14) + indent
            row.name:ClearAllPoints()
            row.name:SetPoint("LEFT", left, 0)
            row.name:SetWidth(INNER - left - 60)
            row:Show()
        else
            row:Hide()
        end
    end
    -- Say when steps are out of sight, above or below: a route can be longer than the list, and the
    -- first step scrolled away was easy to miss.
    local above, below = state.stepOffset, #list - state.stepOffset - state.stepRows
    local notes = {}
    if above > 0 then notes[#notes + 1] = L["ROUTE_MORE_ABOVE"]:format(above) end
    if below > 0 then notes[#notes + 1] = L["ROUTE_MORE_BELOW"]:format(below) end
    ui.more:SetText(table.concat(notes, "   "))
    self:MarkCurrentStep()
end

-- Highlight the step the trip is on (only while this route is the one being followed). When that step changes (the
-- trip moved on, or the route was just put on the panel) it is scrolled into view if it is out of sight; otherwise
-- the list stays where the player scrolled it.
function Panel:MarkCurrentStep()
    if not ui then return end
    local model = state.pinned and addon.Navigation:Model()
    local current = model and not model.finished and model.index
    -- With legs, the headings take rows of their own: the navigator's step is further down the list.
    if current and state.plan and state.plan.rowOf then current = state.plan.rowOf[current] or current end
    local moved = current ~= state.followedRow
    state.followedRow = current
    if moved and current and (current <= state.stepOffset or current > state.stepOffset + state.stepRows) then
        state.stepOffset = math.max(0, math.min(#(state.plan.shown or state.plan.steps) - state.stepRows, current - 1))
        self:RenderSteps()                  -- marks the row again, as not moved
    else
        for i, row in ipairs(ui.steps) do
            row:SetSelected(current == state.stepOffset + i)
        end
    end
    -- The trip moved on: a theme that can draws the eye to the step's row.
    if moved and current then Theme:Pulse(ui.steps[current - state.stepOffset]) end
end

-- The navigator's word on the trip, each update: move the highlight along, and when the trip
-- has ended (stopped, or arrived) go back to the search page.
function Panel:OnTripUpdate(model)
    if not ui then return end
    if not model or model.finished then
        if state.pinned then
            state.pinned = false
            self:Query(ui.search:GetText())
        end
        return
    end
    if state.pinned and state.view == "route" then self:MarkCurrentStep() end
end

-- The trip was planned again (a flight went somewhere the route didn't): show the new route.
function Panel:OnRerouted(entry, plan)
    if state.pinned then self:DisplayPlan(entry, plan) end
end

function Panel:Choose(index)
    local entry = state.results[index]
    if not entry then return end
    if entry.spacer then return end
    state.selected = index                    -- a clicked row is the one Enter picks from then on
    if entry.header then
        self:ToggleSection(entry.id)
    elseif entry.action == "paste" then
        self:TogglePaste()
    elseif entry.action == "sllcm" then
        self:Render()                         -- the list stays up: the row picked now shows it
        self:ShowSllcmLink()
    elseif entry.action == "tomtom" then
        self:PickStops(L["TOUR_TOMTOM"], addon:GetTomTomPoints() or {}, nil, true)
    elseif entry.action == "holidayroute" then
        self:RouteTour(entry.name, entry.points, nil, nil, entry.holiday)   -- not a saved route: its view offers Save
    elseif entry.action == "route" then
        local route = addon.MultiRoute:FindRoute(entry.routeID)
        if route then self:PickStops(route.name, addon.MultiRoute:RoutePoints(route), route.id) end
    else
        self:ShowRoute(entry)
    end
end

-- Opens or closes the paste box under "Multi-stop Route" (open: true, false, or nil to flip it). Opened, the
-- list scrolls so all of it shows and the cursor goes in it; what was pasted stays for the next time.
function Panel:TogglePaste(open)
    if open == nil then open = not state.pasteOpen end
    state.pasteOpen = open or nil
    self:ShowMenu()
    if open then
        for i, entry in ipairs(state.results) do
            if entry.action == "paste" then
                state.selected = i
                local last = i + PASTE_ROWS
                if i <= state.offset then state.offset = i - 1 end
                if last > state.offset + ROWS then state.offset = last - ROWS end
                break
            end
        end
        self:Render()
        ui.pasteStatus:SetText("")
        ui.pasteInOrder:SetChecked(addon.Options:Get("tourInOrder"))
        ui.pasteInOrder:Show()
        ui.pasteArea.edit:SetFocus()
    else
        ui.pasteArea.edit:ClearFocus()
    end
end

-- Route plans the tour through what was pasted (MultiRoute.ParseWay): the player's own map stands in for lines that
-- name none. With no coordinates in it, the box says so and stays open.
function Panel:RoutePasted(text)
    local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local points, bad, lines = addon.MultiRoute.ParseWay(text, here, function(name) return addon:MapByName(name) end)
    if #points == 0 then
        ui.pasteStatus:SetText(L["PASTE_NONE"])
        ui.pasteInOrder:Hide()
        return
    end
    state.pasteOpen = nil
    ui.pasteArea.edit:ClearFocus()
    self:RouteTour(L["TOUR_PASTED"], points, #bad, nil, nil, nil, lines)
end

-- A tour through points ({ mapID, x, y, name }: pasted /way lines, TomTom's waypoints, a saved route), planned and
-- shown like any route. unread: how many pasted lines couldn't be read (a note under the route says so). routeID: the
-- saved route it is (its route view then offers Edit, not Save). tomtom: TomTom's waypoints (a trip of them can drop
-- the stops deleted in TomTom: Navigator:CheckTomTom). lines: the points with the unread lines among them (ParseWay),
-- for the editor to keep.
function Panel:RouteTour(name, points, unread, routeID, holiday, tomtom, lines)
    local entry = addon.MultiRoute:Entry(name, points, holiday ~= nil)    -- a holiday's stops are in the past
    entry.unread, entry.routeID, entry.holiday = unread, routeID, holiday     -- holiday: drawn in its look (Theme)
    entry.tomtom, entry.lines = tomtom or nil, lines
    self:ShowRoute(entry)
end

-- ---------------------------------------------------------------------------------------
-- The stop picker: a tour's stops (TomTom's waypoints, a saved route), all ticked to start with, so some can be left
-- out this time without deleting them. Only this once: the saved route and TomTom's waypoints stay as they are. A tour
-- of one stop has nothing to pick, and is planned straight away.

-- A stop's zone, for the right of its row ("" when the client doesn't know the map).
local function zoneName(mapID)
    local info = mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    return info and info.name or ""
end

function Panel:PickStops(name, points, routeID, tomtom)
    if #points <= 1 then return self:RouteTour(name, points, nil, routeID, nil, tomtom) end
    local on = {}
    for i = 1, #points do on[i] = true end
    state.stops = { name = name, points = points, routeID = routeID, tomtom = tomtom, on = on, offset = 0 }
    moveOn()
    state.view, state.entry, state.plan = "stops", nil, nil
    hideList()
    showRouteWidgets(false)
    setStatus(nil)
    ui.back:Show()
    showStopsWidgets(true)
    ui.stopsTitle:SetText(name)
    ui.stopsInOrder:SetChecked(tourInOrder({ routeID = routeID }))
    self:RenderStops()
end

function Panel:AllStopsOn()
    for _, on in ipairs(state.stops and state.stops.on or {}) do
        if not on then return false end
    end
    return true
end

-- How many stops are ticked.
local function stopsTicked()
    local n = 0
    for _, on in ipairs(state.stops.on) do if on then n = n + 1 end end
    return n
end

function Panel:RenderStops()
    local stops = state.stops
    if not stops then return end
    for i, row in ipairs(ui.stopRows) do
        local k = stops.offset + i
        local point = stops.points[k]
        if point then
            row.label:SetText(point.name or L["ROUTE_STOP_UNNAMED"]:format(k))
            row.zone:SetText(zoneName(point.mapID))
            row:SetChecked(stops.on[k])
            row:Show()
        else
            row:Hide()
        end
    end
    local below = #stops.points - stops.offset - STOP_ROWS
    local notes = {}
    if stops.offset > 0 then notes[#notes + 1] = L["ROUTE_MORE_ABOVE"]:format(stops.offset) end
    if below > 0 then notes[#notes + 1] = L["ROUTE_MORE_BELOW"]:format(below) end
    ui.stopsMore:SetText(table.concat(notes, "   "))
    local ticked = stopsTicked()
    ui.stopsAll.label:SetText(L[self:AllStopsOn() and "STOPS_NONE" or "STOPS_ALL"])
    ui.stopsGo.label:SetText(L["STOPS_ROUTE"]:format(ticked))
    if ticked > 0 then ui.stopsGo:Enable() else ui.stopsGo:Disable() end
end

-- The i-th row (of those showing) was clicked: its tick has flipped.
function Panel:ToggleStop(i)
    local stops = state.stops
    if not stops then return end
    local k = stops.offset + i
    if stops.points[k] then stops.on[k] = not stops.on[k] end
    self:RenderStops()
end

function Panel:SetAllStops(on)
    local stops = state.stops
    if not stops then return end
    for k in ipairs(stops.points) do stops.on[k] = on and true or false end
    self:RenderStops()
end

-- Plans the tour through the ticked stops. A saved route stays itself (its view offers Edit, which edits all of it).
function Panel:RouteStops()
    local stops = state.stops
    if not stops then return end
    local points = {}
    for k, point in ipairs(stops.points) do
        if stops.on[k] then points[#points + 1] = point end
    end
    if #points == 0 then return end
    state.stops = nil
    showStopsWidgets(false)
    self:RouteTour(stops.name, points, nil, stops.routeID, nil, stops.tomtom)
end

-- ---------------------------------------------------------------------------------------
-- Saved routes (MultiRoute.lua): the editor, opened from a tour's route view.

-- The Routes section again, after a route was saved or deleted (the rest of the list, and what is open, stay).
function Panel:RefreshRoutes()
    local sections = state.sections
    if not sections then return end
    for i = #sections, 1, -1 do
        if sections[i].id == "routes" then table.remove(sections, i) end
    end
    local routes = addon.Sections:Routes()
    if routes then
        local at = 1
        for i, section in ipairs(sections) do
            if section.id == "nearest" or section.id == "holiday_routes" then at = i + 1 end
        end
        table.insert(sections, at, routes)
    end
end

-- The editor: for routeID, a saved route straight from the list (its pen); else for the tour on the panel, a saved
-- route's name and lines as saved, or a pasted or TomTom tour's, to save it as a new route. Opened from the list, Save
-- and Cancel go back to the list; from a route, to the route.
function Panel:OpenEditor(routeID)
    local entry = not routeID and state.entry or nil
    if not routeID and not (entry and entry.stops) then return end
    routeID = routeID or entry.routeID
    local route = routeID and addon.MultiRoute:FindRoute(routeID)
    if not (route or entry) then return end
    state.editing = { routeID = route and route.id, entry = entry, plan = entry and state.plan }
    moveOn()
    state.view = "edit"
    hideList()
    showRouteWidgets(false)
    setStatus(nil)
    ui.editTitle:SetText(L[route and "EDIT_TITLE" or "EDIT_TITLE_NEW"])
    ui.editName:SetText(route and route.name or entry.name or "")
    local way = route and route.way or addon.MultiRoute.WayText(entry.lines or entry.points or {})
    ui.editArea.edit:SetText(way)
    ui.editArea.scroll:SetVerticalScroll(0)
    local _, bad = addon.MultiRoute.ParseWay(way)
    ui.editStatus:SetText(#bad > 0 and L["EDIT_UNREAD"]:format(#bad) or "")
    ui.editDelete:SetShown(route ~= nil)
    ui.editDelete.label:SetText(L["EDIT_DELETE"])
    state.confirmDelete = nil
    ui.editor:Show()
    ui.editName:SetFocus()
end

-- Back to the route the editor was opened from, unchanged.
function Panel:CloseEditor()
    local editing = state.editing
    state.editing, state.confirmDelete = nil, nil
    ui.editName:ClearFocus()
    ui.editArea.edit:ClearFocus()
    ui.editor:Hide()
    if editing and editing.entry and editing.plan then
        self:DisplayPlan(editing.entry, editing.plan)
    elseif editing and editing.entry then
        self:ShowRoute(editing.entry)
    else
        self:Query(ui.search:GetText())            -- opened from the list: back to it
    end
end

-- Saves what is in the editor (a new route, or over the one being edited) and plans it, unless it was opened from a
-- planned tour and its stops are as they were (only the name changed): then that plan stays, as there's nothing new
-- to plan. The lines are saved as read, each with its map, so a line that named none (the player's map) or a zone by
-- name is the same wherever it is used. Lines that couldn't be read are kept too, marked (MultiRoute.WayText).
function Panel:SaveEditor()
    local editing = state.editing
    if not editing then return end
    local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local points, bad, lines = addon.MultiRoute.ParseWay(ui.editArea.edit:GetText(), here, function(name) return addon:MapByName(name) end)
    if #points == 0 then
        ui.editStatus:SetText(L["PASTE_NONE"])
        return
    end
    local name = (ui.editName:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then name = L["ROUTE_UNNAMED"] end
    local id = addon.MultiRoute:SaveRoute(editing.routeID, name, addon.MultiRoute.WayText(lines))
    local saved = addon.MultiRoute:FindRoute(id)
    if saved and editing.entry and editing.entry.inOrder ~= nil then saved.inOrder = editing.entry.inOrder end
    state.editing, state.confirmDelete = nil, nil
    ui.editName:ClearFocus()
    ui.editArea.edit:ClearFocus()
    self:RefreshRoutes()
    local way = addon.MultiRoute.WayText(points)
    if editing.entry and editing.plan and #bad == 0 and way == addon.MultiRoute.WayText(editing.entry.points or {}) then
        ui.editor:Hide()
        editing.entry.name, editing.entry.routeID = name, id
        self:DisplayPlan(editing.entry, editing.plan)  -- the same stops: the plan it had
    elseif editing.entry then
        self:RouteTour(name, points, #bad, id, nil, nil, lines)      -- saved from a route: planned again as saved
    else
        ui.editor:Hide()
        self:Query(ui.search:GetText())            -- edited from the list: back to it
    end
end

-- Deletes the route being edited, on the second press (the first asks), and goes back to the list.
function Panel:DeleteEditor()
    local editing = state.editing
    if not (editing and editing.routeID) then return end
    if not state.confirmDelete then
        state.confirmDelete = true
        ui.editDelete.label:SetText(L["EDIT_DELETE_CONFIRM"])
        return
    end
    addon.MultiRoute:DeleteRoute(editing.routeID)
    state.editing, state.confirmDelete = nil, nil
    ui.editName:ClearFocus()
    ui.editArea.edit:ClearFocus()
    ui.editor:Hide()
    self:RefreshRoutes()
    self:Query(ui.search:GetText())
end

-- Begin following the route on screen: the navigator takes over.
function Panel:StartRoute()
    if not (state.plan and state.entry and #state.plan.steps > 0) then return end
    addon.Navigation:Start(state.planned or state.entry, state.plan)
    addon.WaypointPrompt:OnTripStarted(state.entry)     -- a quest's trip goes on to its next spot
    state.pinned = true
    ui.search:ClearFocus()              -- or the keys to walk off with type into the box, and drop the route
    ui.start:SetShown(false)
    showTripChoice()
    self:MarkCurrentStep()
    addon.Navigator:Show()              -- first: with nowhere saved, the navigator is placed under the panel
    self:ShowNavToggle()                -- the window may start put away (the setting)
    self:PutAway()                      -- standing on its own, the panel goes; the navigator follows the trip now
end

function Panel:Escape()
    if state.view == "edit" then
        self:CloseEditor()
    elseif state.view == "route" or state.view == "stops" then
        self:Query(ui.search:GetText())
    elseif ui.search:GetText() ~= "" then
        ui.search:SetText("")
    else
        ui.search:ClearFocus()
    end
end

-- The size setting (Options): our windows scale with it.
function Panel:ApplyScale()
    if ui then ui.frame:SetScale(addon.Options:Get("scale")) end
end

-- ---------------------------------------------------------------------------------------
-- Attaching to the map

-- Beside the map when there is room on screen, otherwise inside its right edge. A no-op while
-- free-floating (state.docked == false): RestorePosition/dragging own the frame's point then.
-- How far past the map frame's right edge its own chrome reaches: on retail the Quests / Events /
-- Map Legend tabs hang off the side of the quest panel, outside WorldMapFrame's rectangle, so a
-- panel anchored to the frame's edge sits under them. 0 when none are there (Forever, or the
-- quest panel closed).
local function mapChromeOverhang(map)
    local mapRight = map:GetRight()
    local overhang = 0
    local questMap = QuestMapFrame
    if mapRight and questMap then
        for _, name in ipairs({ "QuestsTab", "EventsTab", "MapLegendTab" }) do
            local tab = questMap[name]
            local right = tab and tab.IsShown and tab:IsShown() and tab:GetRight()
            if right and right - mapRight > overhang then overhang = right - mapRight end
        end
    end
    return overhang
end

-- Other frames hanging off the map's right edge: another addon's panel docked there (Spoken: Places' Place Story),
-- its side tab, the game's own tabs. No list of names: whatever is shown against that edge is read off the screen,
-- as Spoken finds side tabs, and ours docks past the right-most of them rather than over them. Looked for among the
-- map's children (and its border's and quest log's) and the screen's (an addon's panel can stand on UIParent beside
-- the map, as Spoken's does under the gamepad UI).
local EDGE_IN, EDGE_OUT = 16, 40          -- how far a frame's left edge may sit inside / past the map's right edge

-- Each frame is watched once seen, so ours moves when one opens, closes or collapses: every child of the map's own
-- frames (few, and a tab can show without its parent doing so), and on the screen only those found at the edge.
local watched = setmetatable({}, { __mode = "k" })
local reanchorPending = false
local function reanchorSoon()
    if reanchorPending or not (C_Timer and C_Timer.After) then return end
    reanchorPending = true
    C_Timer.After(0, function()
        reanchorPending = false
        if ui and ui.frame:IsShown() then Panel:Reanchor() end
    end)
end
local function watch(f)
    if watched[f] or not f.HookScript then return end
    watched[f] = true
    f:HookScript("OnShow", reanchorSoon)
    f:HookScript("OnHide", reanchorSoon)
end

-- In screen units, so frames of different scales compare.
local function screenRect(f)
    local left, right, top, bottom = f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom()
    if not (left and right and top and bottom) then return end
    local s = f:GetEffectiveScale() or 1
    return left * s, right * s, top * s, bottom * s
end

-- Whether `f` is placed from ours, however indirectly (an addon docked past us): anchoring to it would be a loop.
local function hangsFrom(f, target)
    local seen = {}
    local function walk(region, depth)
        if region == target then return true end
        if not region or depth > 12 or seen[region] or not region.GetNumPoints then return false end
        if region.IsForbidden and region:IsForbidden() then return false end
        seen[region] = true
        for i = 1, region:GetNumPoints() or 0 do
            local _, rel = region:GetPoint(i)
            if rel and walk(rel, depth + 1) then return true end
        end
        return walk(region.GetParent and region:GetParent() or nil, depth + 1)
    end
    return walk(f, 0)
end

-- The right-most frame shown against the map's right edge: the frame, and its right edge in screen units.
local function mapNeighbour(map)
    local _, mapRight, mapTop, mapBottom = screenRect(map)
    if not mapRight then return end
    local best, bestRight
    -- onScreen: one of the screen's frames, which counts only when it is placed from the map (Spoken's panel is). Other
    -- screen frames can stand near the map's edge without being docked to it: one pushed the panel far off the map on
    -- Forever, with or without Daylight UI (2026-11-19, which frame wasn't found).
    local function consider(f, watchAll, onScreen)
        if f == ui.frame or type(f) ~= "table" or not f.IsVisible then return end
        -- A forbidden frame (the game's own secure dialogs, such as Communities') can't be touched at all by addon
        -- code: even IsVisible on one is an error. IsForbidden is the one call it allows.
        if f.IsForbidden and f:IsForbidden() then return end
        if watchAll then watch(f) end
        if not f:IsVisible() then return end
        -- Not our own windows (the navigator may be left beside the map), nor tooltips and menus passing by.
        local name = f.GetName and f:GetName()
        if name and name:find("^MapzerothRebuild") then return end
        if (f.GetObjectType and f:GetObjectType() == "GameTooltip")
            or (f.GetFrameStrata and f:GetFrameStrata() == "TOOLTIP") then return end
        local left, right, top, bottom = screenRect(f)
        -- Against the map's edge (a little gap, or tucked a little under it), level with the map, reaching past it.
        if left and left >= mapRight - EDGE_IN and left <= mapRight + EDGE_OUT and right > mapRight + 4
            and top > mapBottom and bottom < mapTop and (not bestRight or right > bestRight)
            and not hangsFrom(f, ui.frame) and not (onScreen and not hangsFrom(f, map)) then
            watch(f)
            best, bestRight = f, right
        end
    end
    for _, parent in ipairs({ map, map.BorderFrame or false, map.MiniBorderFrame or false, QuestMapFrame or false }) do
        if type(parent) == "table" and parent.GetChildren then
            for _, child in ipairs({ parent:GetChildren() }) do pcall(consider, child, true) end
        end
    end
    -- Each under pcall: whatever another frame does, opening the map never errors over it.
    for _, child in ipairs({ UIParent:GetChildren() }) do pcall(consider, child, false, true) end
    return best, bestRight
end

local STRATA_ORDER = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6,
                       FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }

-- The strata and level the docked panel draws at: the map's, just above the map's own frames. Inside the map's edge it
-- also covers the map's quest panel, which a client can draw above the map itself (WoW: Forever's is HIGH over the
-- map's MEDIUM, and a narrow screen like the Steam Deck's 1280 has no room beside the map): then it goes above that.
local function dockedLayer(map, inside)
    local strata, level = map:GetFrameStrata() or "HIGH", (map:GetFrameLevel() or 1) + 20
    local questMap = inside and QuestMapFrame
    local questStrata = questMap and questMap.GetFrameStrata and questMap:GetFrameStrata()
    if questStrata and (STRATA_ORDER[questStrata] or 0) >= (STRATA_ORDER[strata] or 0) then
        level = math.max(questStrata == strata and level or 0, (questMap:GetFrameLevel() or 1) + 20)
        strata = questStrata
    end
    return strata, level
end

function Panel:Reanchor()
    if not state.docked or state.detached then return end
    local frame, map = ui.frame, WorldMapFrame
    frame:ClearAllPoints()
    local overhang = mapChromeOverhang(map)
    local neighbour, neighbourRight = mapNeighbour(map)
    Panel.dockNeighbour = neighbour                     -- what it last docked past, for the dev tools
    local scale = frame:GetEffectiveScale() or 1
    local screenRight = (UIParent:GetRight() or 0) * (UIParent:GetEffectiveScale() or 1)
    if neighbour then
        if (screenRight - neighbourRight) / scale >= WIDTH + 4 then
            frame:SetPoint("TOP", map, "TOP", 0, 0)
            -- The game refuses an anchor that loops back to us (an addon that started docking past ours the same
            -- frame): then the map's edge, as with no neighbour.
            if pcall(frame.SetPoint, frame, "LEFT", neighbour, "RIGHT", 2, 0) then
                local strata, level = dockedLayer(map, false)
                frame:SetFrameStrata(strata)
                frame:SetFrameLevel(level)
                return
            end
            frame:ClearAllPoints()
        else
            overhang = math.huge                        -- no room past it: inside the map's edge, as below
        end
    end
    local room = (UIParent:GetRight() or 0) - (map:GetRight() or 0) - overhang
    local inside = room < WIDTH + 4
    if inside then
        frame:SetPoint("TOPRIGHT", map, "TOPRIGHT", -8, -68)
    else
        frame:SetPoint("TOPLEFT", map, "TOPRIGHT", 2 + overhang, 0)
    end
    local strata, level = dockedLayer(map, inside)
    frame:SetFrameStrata(strata)
    frame:SetFrameLevel(level)
end

-- Where a free-floating panel was left, read back by RestorePosition. Account-wide, same as
-- every other Options-backed setting.
function Panel:SavePosition()
    local left, top = ui.frame:GetLeft(), ui.frame:GetTop()
    if not (left and top) then return end
    MapzerothRebuildDB = MapzerothRebuildDB or {}
    MapzerothRebuildDB.panelPos = { x = left, y = top }
end

-- TOPLEFT anchored to UIParent's BOTTOMLEFT so saved x/y (from GetLeft/GetTop, screen-space
-- already) land back exactly where they were, whatever the panel happened to be docked beside
-- when it was popped out.
function Panel:RestorePosition(current)
    local frame = ui.frame
    frame:ClearAllPoints()
    local saved = MapzerothRebuildDB and MapzerothRebuildDB.panelPos
    if saved then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
        return
    end
    if not current then
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)        -- never placed, and nowhere it was: the middle
        return
    end
    -- First time popping out, nothing saved yet: stay exactly where it currently is (`current`,
    -- in screen units), not a jump to some default spot.
    local scale = frame:GetEffectiveScale() or 1
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", current.x / scale, current.y / scale)
end

-- Hang the panel on the map: its child, in the map's strata, above the map's own frames.
local function attachToMap()
    local frame, map = ui.frame, WorldMapFrame
    frame:SetParent(map)
    frame:SetFrameStrata(map:GetFrameStrata() or "HIGH")
    frame:SetFrameLevel((map:GetFrameLevel() or 1) + 20)
end

-- Stand it on the screen instead, off the map: popped out, or docked with the map closed.
local function attachToScreen()
    ui.frame:SetParent(UIParent)
    ui.frame:SetFrameStrata("HIGH")
    ui.frame:SetFrameLevel(20)
end

-- Put the panel away if it is up on its own: popped out, or docked and stood up with the map closed. Beside the open
-- map it stays (it goes when the map does). Reopening it shows the trip in progress, if there is one (ShowContent).
function Panel:PutAway()
    if not ui then return end
    if not state.docked then
        state.floatShown = false
        ui.frame:Hide()
    elseif state.detached then
        state.detached = false
        ui.frame:Hide()
        if WorldMapFrame then attachToMap() end
    end
end

-- Toggle between docked (beside the map, Reanchor decides where) and free-floating (the player
-- drags it; RestorePosition puts it back where they left it). The button in the corner calls
-- this; so does build() (`initial`), to apply whatever was last saved. Docked, the panel is the map's child and
-- comes and goes with it; free-floating it belongs to the screen and is opened and closed on its own
-- (Toggle: /mz and the minimap button).
function Panel:SetDocked(docked, initial)
    docked = docked and true or false
    state.docked = docked
    addon.Options:Set("docked", docked)
    if not ui then return end
    ui.pop.label:SetText(docked and L["PANEL_POPOUT"] or L["PANEL_DOCK"])
    local frame, map = ui.frame, WorldMapFrame
    state.detached = false
    if docked and map then
        attachToMap()
        frame:SetShown(not state.dockedHidden)       -- it shows when the map does
        self:Reanchor()
        if not initial and map:IsShown() and not state.dockedHidden then self:ShowContent() end
    elseif not docked then
        -- Where it is on screen now, worked out before it changes parent (and so scale).
        local left, top, from = frame:GetLeft(), frame:GetTop(), frame:GetEffectiveScale()
        attachToScreen()
        if not initial then state.floatShown = true end               -- popped out just now: it stays up
        self:RestorePosition(left and top and from and { x = left * from, y = top * from })
        frame:SetShown(state.floatShown)
    end
end

-- What the top picks depend on: the map waypoint, the quest followed and how many TomTom waypoints there are, as a
-- string that changes when any does, and the three themselves.
local function topKey()
    local waypoint, tomtom, quest = addon:GetWaypoint(), addon:GetTomTomPoints(), addon:GetQuestTarget()
    local key = (waypoint and waypoint.id or "-") .. "|" .. (tomtom and #tomtom or "-") .. "|" .. (quest and quest.id or "-")
    return key, waypoint, tomtom, quest
end

-- Re-read the player and the world when the map opens: who they are, and the places to offer.
function Panel:Refresh()
    addon:RequestCalendar()                      -- not answered yet: ask again (the answer refreshes us, OnCalendarReady)
    state.ctx = addon:GetPlayerContext()
    state.entries = addon.Destinations:Build(state.ctx)
    -- A new window: the sections start closed, and are priced from where the player is when one of places is opened.
    local waypoint, tomtom, quest
    state.topKey, waypoint, tomtom, quest = topKey()
    state.waypoint = waypoint
    state.sections = addon.Sections:Build(state.entries, state.ctx, state.waypoint, tomtom and #tomtom, quest)
    state.open, state.priced, state.session = {}, false, nil
    state.pasteOpen = nil
end

-- The map waypoint or TomTom's waypoints changed: the picks at the top change with them. The sections are built again
-- and the open ones stay open (priced again if they show times, since the waypoint is part of that search). On the list,
-- it shows at once; on a route or a search, the list is up to date when it is gone back to.
function Panel:RefreshTop()
    if not state.ctx then return end             -- never filled yet (the map not opened): Refresh builds it all then
    local key, waypoint, tomtom, quest = topKey()
    if key == state.topKey then return end
    state.topKey, state.waypoint = key, waypoint
    state.sections = addon.Sections:Build(state.entries, state.ctx, waypoint, tomtom and #tomtom, quest)
    state.priced, state.session = false, nil
    for id, open in pairs(state.open) do
        if open and addon.Sections:NeedsPricing(state.sections, id) then
            self:PriceSections()
            break
        end
    end
    if ui and ui.frame:IsShown() and state.view == "list" and ui.search:GetText() == "" then self:ShowMenu() end
end

-- Whether the window is on screen. Docked it is the map's child, so it stays "shown" while the map is closed.
local function onScreen()
    return ui and ui.frame:IsVisible() and true or false
end

-- A route asked for from outside the window (a quest's arrow, a map waypoint, the quick search, another addon) is
-- started once it is planned. When there is none, the window says so, but it may not be on screen: docked to a closed
-- map it stays "shown" and unseen, so the player saw nothing at all (Feathermoon, 2026-12-08). Then the screen's error
-- line says it.
local function startPlanned(plan)
    if plan then
        Panel:StartRoute()
    elseif not onScreen() and UIErrorsFrame then
        UIErrorsFrame:AddMessage(L["ROUTE_NONE"], 1, 0.1, 0.1)
    end
end

-- The player set or cleared their map waypoint, or followed another quest. Only while the window is up: a closed one
-- is filled afresh when it opens (Refresh), and pricing an open section here plans routes no one sees (the quest
-- followed changes on every accept and turn-in, in the middle of questing).
function Panel:OnWaypointChanged()
    if onScreen() then self:RefreshTop() end
end

-- The answer to the question on a new map waypoint (UI/WaypointPrompt.lua): the window comes up with the route to it,
-- and the trip starts when there is one (when there isn't, the window says why). False when there is no waypoint.
function Panel:RouteToWaypoint()
    local waypoint = addon:GetWaypoint()
    if not waypoint then return false end
    if not (ui and ui.frame:IsShown()) then self:Toggle() end      -- not up: Toggle brings it up
    self:ShowRoute(addon.Sections.WaypointPick(waypoint), startPlanned)
    return true
end

-- A click on a quest's route arrow (UI/DaylightPlugin.lua): the window comes up with the route to that quest's spot
-- and the trip starts, as for a map waypoint. False when the quest has no spot we can place.
function Panel:RouteToQuest(questID)
    local quest = addon:GetQuestTarget(questID)
    if not quest then return false end
    if not (ui and ui.frame:IsShown()) then self:Toggle() end
    self:ShowRoute(addon.Sections.QuestPick(quest), startPlanned)
    return true
end

-- Released as a ghost (UI/Corpse.lua): the window comes up with the walk back to the corpse and the trip starts.
-- False when there is no corpse we can place.
function Panel:RouteToCorpse()
    local corpse = addon:GetCorpseTarget()
    if not corpse then return false end
    if not (ui and ui.frame:IsShown()) then self:Toggle() end
    self:ShowRoute(addon.Sections.CorpsePick(corpse), startPlanned)
    return true
end

-- A place picked in the quick search (UI/QuickSearch.lua): the window comes up with the route to it and the trip starts,
-- as for a map waypoint (when there's no route, the window says why).
function Panel:RouteToEntry(entry)
    if not entry then return false end
    if not (ui and ui.frame:IsShown()) then self:Toggle() end
    self:ShowRoute(entry, startPlanned)
    return true
end

-- Another addon's points (MapzerothAPI.RouteTo, API.lua): the window comes up with the route through them, in the
-- quickest order, as for pasted /way lines. start: the trip starts once it is planned; otherwise it waits for Start.
function Panel:RouteToPoints(name, points, start, onArrive, inOrder)
    -- Waiting for Start, it has to be seen: docked, the window stays "shown" with the map closed (onScreen).
    if not (ui and ui.frame:IsShown()) or (not start and not onScreen()) then self:Toggle() end
    local entry = addon.MultiRoute:Entry(name, points)
    entry.onArrive = onArrive                         -- called by Navigation when this trip ends there
    entry.inOrder = inOrder and true or false         -- the caller's choice, not the player's last one (API.lua)
    self:ShowRoute(entry, start and startPlanned or nil)
end

-- The quest log changed (an objective done can move the quest's spot): only looked at while the window is up, since
-- opening it reads everything afresh.
function Panel:OnQuestLogUpdate()
    if onScreen() then self:RefreshTop() end
end

-- The calendar answered for the first time: holidays can be on now. The open picker lists their routes straight away;
-- anywhere else, the next window has them.
function Panel:OnCalendarReady()
    if ui and ui.frame:IsShown() and state.view == "list" and ui.search:GetText() == "" then
        self:Refresh()
        self:Query("")
    end
end

-- What the window shows when it opens: fresh places, and the trip in progress if there is one, else the search page.
function Panel:ShowContent()
    self:Refresh()
    if state.pinned and state.plan and addon.Navigation:IsActive() then
        self:DisplayPlan(state.entry, state.plan)       -- the trip in progress, not the search page
    else
        self:Query(ui.search:GetText())
    end
end

-- Docked, the panel opens with the map. Popped out it doesn't (the map opening is none of its business).
function Panel:OnMapShown()
    if not WorldMapFrame or not isDocked() then return end
    if not ui then build(WorldMapFrame) end
    if not state.docked then return end
    if state.detached then
        state.detached = false                        -- the map is open now: the panel goes back beside it, and stays up
        setDockedHidden(false)
        attachToMap()
    end
    self:Reanchor()
    reanchorSoon()                                    -- again once other addons have laid out their frames beside it
    ui.frame:SetShown(not state.dockedHidden)
    if not state.dockedHidden then self:ShowContent() end
end

-- The plan on show (or being followed) and its entry, for the report (Report.lua).
function Panel:ShownPlan()
    return state.plan, state.entry
end

-- The window's on/off: /mz and the minimap button. Our code never opens or closes the map: from addon code that
-- taints it, and the game then blocks its own later calls (the map key in combat). So, docked with the map open,
-- it shows or hides the panel beside the map; docked with the map closed, the panel stands on its own (at
-- its popped-out position) until the map opens and it goes back beside it; popped out, it is the panel alone.
-- Returns whether the panel is up now.
function Panel:Toggle()
    if isDocked() then
        local map = WorldMapFrame
        if map and map:IsShown() then
            if not ui then self:OnMapShown() end
            setDockedHidden(not state.dockedHidden)
            ui.frame:SetShown(not state.dockedHidden)
            if not state.dockedHidden then self:ShowContent() end
            return not state.dockedHidden
        end
        if not ui then build(map or UIParent) end
        if state.detached then
            self:PutAway()
            return false
        end
        state.detached = true
        setDockedHidden(false)                                 -- asked for, so it is not "hidden" any more
        attachToScreen()
        self:RestorePosition()
        ui.frame:Show()
        self:ShowContent()
        return true
    end
    if not ui then build(UIParent) end
    state.floatShown = not (ui.frame:IsShown() and state.floatShown)
    ui.frame:SetShown(state.floatShown)
    if state.floatShown then self:ShowContent() end
    return state.floatShown
end

-- A route on show is planned again with a setting just changed (not the trip being followed).
local function replanShown()
    if state.view == "route" and state.entry and not state.pinned then Panel:ShowRoute(state.entry) end
end

-- The same for a slider, once it has rested: it changes its setting at every step of a drag.
local SLIDER_REST = 0.4                       -- seconds
local slid = 0
local function replanAfterSlide()
    if not (C_Timer and C_Timer.After) then return replanShown() end
    slid = slid + 1
    local this = slid
    C_Timer.After(SLIDER_REST, function() if this == slid then replanShown() end end)
end

local REPLAN = { groundRough = replanShown, groundDrops = replanShown, avoidTram = replanShown, assumeFlightsFound = replanShown,
                 loadingScreenTax = replanAfterSlide, maxCooldown = replanAfterSlide, cooldownSaving = replanAfterSlide,
                 reagentSaving = replanAfterSlide }

-- Hooks the panel to the map opening. Returns false if the map isn't loaded yet.
function Panel:Init()
    if self.inited then return true end
    if not WorldMapFrame then return false end
    self.inited = true
    addon.Options:OnChange(function(key)
        if key == "scale" then Panel:ApplyScale() end
        -- A route on show is planned again with the new choice, as Fastest and Safest do.
        if REPLAN[key] then REPLAN[key]() end
        -- Icons or chips beside the steps (and a theme's icons) change how the steps are laid out.
        if (key == "stepMarkers" or key == "theme") and ui and state.view == "route" and state.plan then
            Panel:RenderSteps()
        end
        -- A pick turned on or off on the settings page: the open picker lists it, or doesn't, straight away.
        if key:find("^showPick_") and ui and ui.frame:IsShown() and state.view == "list" and ui.search:GetText() == "" then
            Panel:Refresh()
            Panel:Query("")
        end
    end)
    WorldMapFrame:HookScript("OnShow", function() Panel:OnMapShown() end)
    addon.RouteLines:Init()
    addon.MapButton:Init()
    WorldMapFrame:HookScript("OnSizeChanged", function()
        if ui and ui.frame:IsShown() then Panel:Reanchor() end
    end)
    if WorldMapFrame:IsShown() then self:OnMapShown() end
    return true
end

function Panel:GetState() return state end
Panel.Subtitle = subtitle                 -- for the quick search (UI/QuickSearch.lua) and tests
function Panel:StatusText() return ui and ui.status:IsShown() and ui.status:GetText() or nil end
function Panel:GetFrame() return ui and ui.frame end
