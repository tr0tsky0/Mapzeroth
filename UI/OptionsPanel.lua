local addonName, addon = ...

-- The settings page, in the game's own Settings window (Game Menu > Options > AddOns >
-- Mapzeroth, or /mapzeroth settings): how long a loading screen counts for in a route, the size of
-- our windows, the theme, whether the route is drawn on the map and on the minimap, icons or colour bars beside route steps. The page is built from our own themed widgets and handed to the
-- game as a canvas, so it follows the theme like everything else. What the settings mean and
-- how they are kept is Options.lua's; this file only draws them.
--
-- The main page is in sections (planning routes, on foot, starting one, following one, the look), one short row per
-- setting with what it does in its tooltip. Pages under it: "Picker", a checkbox
-- for each pick the picker can offer above its places (Sections:PickChoices); and "About", the version, the Discord invite and the author's other addons.

local OptionsPanel = {}
addon.OptionsPanel = OptionsPanel

local L = addon.L
local Theme = addon.Theme
local Options = addon.Options

local PAD = 20
local START_HEIGHT = 400       -- a page's height until its rows are laid out (it scrolls when the window is shorter)
local widgets = {}
local menuHost                  -- where the dropdowns' lists go: outside the scrolled part, so they aren't clipped

-- One option per row: its label on the left and its control (a dropdown or a slider, all one width) at the right-hand
-- edge. What the setting does is the row's tooltip, shown over the label or the control, so the page stays short.
local CONTROL_WIDTH = 150
local START_WIDTH = 600             -- the page's width until it has been laid out
local texts = {}                    -- page texts that wrap to the page's width (the Picker and About pages): { hint = fontstring }

local function textWidth(pageWidth)
    return math.max(160, pageWidth - 2 * PAD)
end

local function fitTexts(pageWidth)
    for _, t in ipairs(texts) do t.hint:SetWidth(textWidth(pageWidth)) end
end

local function showTip(owner, row)
    if row.tip then Theme:ShowTooltip(owner, { { row.label, "title" }, { row.tip, "dim" } }) end
end

-- A row's label at `top`, and a mouse area across the row that shows its tooltip. Returns the row:
-- { title = fontstring, area = frame, label, tip }. Hook a control's own hover with tipOn.
local function optionRow(parent, top, label, description)
    local row = { label = label, tip = description }
    row.title = Theme:Text(parent, "body")
    row.title:SetPoint("TOPLEFT", PAD, -(top + 5))
    row.title:SetText(label)
    local area = CreateFrame("Frame", nil, parent)
    area:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD, -top)
    area:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -(PAD + CONTROL_WIDTH + 8), -top)
    area:SetHeight(24)
    area:EnableMouse(true)
    area:SetScript("OnEnter", function(self) showTip(self, row) end)
    area:SetScript("OnLeave", function(self) Theme:HideTooltip(self) end)
    row.area = area
    return row
end

local function tipOn(frame, row)
    frame:HookScript("OnEnter", function(self) showTip(self, row) end)
    frame:HookScript("OnLeave", function(self) Theme:HideTooltip(self) end)
end

-- A dropdown at the right of a row (made by optionRow at `top`), its tooltip the row's. Returns the dropdown, with
-- .row on it.
local function placeDropdown(parent, top, row, dropdown)
    dropdown.button:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -PAD, -top)
    tipOn(dropdown.button, row)
    dropdown.row = row
    return dropdown
end

-- An on/off setting.
local function toggleRow(parent, top, key, label, description)
    local row = optionRow(parent, top, label, description)
    local choices = { { id = true, label = L["OPT_ON"] }, { id = false, label = L["OPT_OFF"] } }
    local dropdown = Theme:Dropdown(parent, CONTROL_WIDTH, choices, function(id) Options:Set(key, id) end, menuHost)
    dropdown.key = key
    return placeDropdown(parent, top, row, dropdown)
end

-- A label and a slider bound to one numeric setting, with its value just left of the slider.
local function sliderRow(parent, top, key, label, description, formatValue)
    local row = optionRow(parent, top, label, description)
    local slider = Theme:Slider(parent, CONTROL_WIDTH)
    slider:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -PAD, -(top + 7))
    local min, max, step = Options:Range(key)
    slider:SetMinMaxValues(min, max)
    slider:SetValueStep(step)
    tipOn(slider, row)

    local value = Theme:Text(parent, "accent")
    value:SetPoint("RIGHT", slider, "LEFT", -10, 0)
    slider:SetScript("OnValueChanged", function(_, raw)
        local kept = Options:Set(key, raw) or raw
        value:SetText(formatValue(kept))
    end)
    return { slider = slider, value = value, format = formatValue, key = key, row = row }
end

-- A themed panel filling `frame`, holding a page `height` tall that scrolls inside it, with a scroll bar at its right
-- when it doesn't fit. Returns the panel, the page to lay things out on, fit() (call it as the page is shown), and
-- { frame, bar, fit } for tests.
local function scrolledPage(frame, height)
    local panel = Theme:Panel(frame, nil)
    panel:SetPoint("TOPLEFT", 8, -8)
    panel:SetPoint("BOTTOMRIGHT", -8, 8)

    local scroll = CreateFrame("ScrollFrame", nil, panel)
    scroll:SetPoint("TOPLEFT", 12, -12)             -- inside Classic's frame border as well as Modern Dark's line
    scroll:SetPoint("BOTTOMRIGHT", -32, 12)
    local box = CreateFrame("Frame", nil, scroll)
    box:SetSize(START_WIDTH, height)
    scroll:SetScrollChild(box)

    local bar = Theme:Slider(panel, 100, true)
    bar:SetPoint("TOPRIGHT", -16, -16)
    bar:SetPoint("BOTTOMRIGHT", -16, 16)
    bar:SetValueStep(1)
    bar:SetScript("OnValueChanged", function(_, value)
        scroll:SetVerticalScroll(value)
        for _, w in pairs(widgets) do if w.menu then w.menu:Hide() end end     -- a list open under a moved button
    end)
    local function fit()
        local width = scroll:GetWidth()
        if width and width > 0 then
            box:SetWidth(width)
            fitTexts(width)
        end
        local range = math.max(0, height - (scroll:GetHeight() or height))
        bar:SetMinMaxValues(0, range)
        bar:SetShown(range > 0)
        if (bar:GetValue() or 0) > range then bar:SetValue(range) end
    end
    scroll:SetScript("OnSizeChanged", fit)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta)
        bar:SetValue((bar:GetValue() or 0) - delta * 40)
    end)
    -- For a page laid out row by row: its height once the last row is placed.
    local function setHeight(h)
        height = h
        box:SetHeight(h)
    end
    return panel, box, fit, { frame = scroll, bar = bar, fit = fit, setHeight = setHeight }
end

local TOGGLE_ROW = 32               -- how tall a row is (a dropdown or a slider beside its label)
local SLIDER_ROW = TOGGLE_ROW
local HEADING_ROW = 36              -- a section's heading, above its first row
local FIRST_ROW = 64                -- where a page's rows start, under its title

-- A section heading at `top`, as a page lays out its rows. Returns how much room it takes.
local function heading(parent, top, text)
    local fs = Theme:Text(parent, "accent")
    fs:SetPoint("TOPLEFT", PAD, -top)
    fs:SetText(text)
    return HEADING_ROW
end

-- A page's title, at its top.
local function pageTitle(box, text)
    local title = Theme:Text(box, "title")
    title:SetPoint("TOPLEFT", PAD, -(PAD - 8))
    title:SetText(text)
end

-- The hooks the game's Settings window calls on a canvas page. onShow (optional): more to do as the page is shown.
local function settingsHooks(frame, fit, onShow)
    frame.OnCommit = function() end
    frame.OnDefault = function()
        Options:Reset()
        OptionsPanel:Sync()
    end
    frame.OnRefresh = function() OptionsPanel:Sync() end
    frame:SetScript("OnShow", function()
        fit()
        OptionsPanel:Sync()
        if onShow then onShow() end
    end)
end

local CHECK_ROW = 28                -- how far apart the picker page's checkboxes sit

-- The "Picker" page: a heading, what it does, and a checkbox per pick.
function OptionsPanel:BuildPicks()
    local frame = CreateFrame("Frame", "MapzerothRebuildOptionsPicks", UIParent)
    frame:Hide()                                      -- a new frame is shown, and OnShow (which fits it) only runs on a change
    frame.name = L["OPT_PICKS_TITLE"]
    frame.parent = L["OPT_TITLE"]                     -- older clients' options window files it under ours by this
    self.picksFrame = frame

    local faction = UnitFactionGroup and UnitFactionGroup("player")
    local class = UnitClass and select(2, UnitClass("player"))
    local choices = addon.Sections:PickChoices(class, faction, addon:GetTomTomPoints() ~= nil)
    local top = 84                                    -- where the first checkbox goes, under the heading and the text
    local _, box, fit, scroll = scrolledPage(frame, top + #choices * CHECK_ROW + PAD)
    widgets.picksScroll = scroll

    local title = Theme:Text(box, "title")
    title:SetPoint("TOPLEFT", PAD, -(PAD - 8))
    title:SetText(L["OPT_PICKS_TITLE"])
    local hint = Theme:Text(box, "dim")
    hint:SetPoint("TOPLEFT", PAD, -44)
    hint:SetWidth(textWidth(START_WIDTH))
    hint:SetWordWrap(true)
    hint:SetText(L["OPT_PICKS_DESC"])
    texts[#texts + 1] = { hint = hint }

    widgets.picks = {}
    for i, choice in ipairs(choices) do
        local check = Theme:Checkbox(box, choice.label, function(on) Options:SetShowsPick(choice.key, on) end)
        check:SetPoint("TOPLEFT", PAD, -(top + (i - 1) * CHECK_ROW))
        check.key = choice.key
        widgets.picks[#widgets.picks + 1] = check
    end

    settingsHooks(frame, fit)
    return frame
end

local ABOUT_TOP = 164               -- where the first of the other addons goes, under the version, Discord and heading
local ABOUT_ROW = 84                -- and how far apart they sit: name, what it does, its address to copy
local LINK_WIDTH = 440               -- room for the longest address (grey-quests-matter) in the theme's font

local function metadata(field)
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    return get and get(addonName, field)
end

-- An address in a box, to select and copy (the game can't open links), not edit. It starts empty: the page fills it
-- when first shown (see BuildAbout).
local function linkBox(parent, url)
    local edit = Theme:EditBox(parent, LINK_WIDTH, 28)
    edit.url = url
    edit:SetScript("OnTextChanged", function(self, byUser)
        if byUser then
            self:SetText(url)
            self:HighlightText()
        end
    end)
    edit:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    edit:SetScript("OnEditFocusLost", function(self) self:HighlightText(0, 0) end)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    edit:SetScript("OnKeyUp", function(self, key)
        if key == "C" and IsControlKeyDown and IsControlKeyDown() then self:ClearFocus() end
    end)
    return edit
end

-- The "About" page: the version, the Discord invite, and the author's other addons for this client with their
-- CurseForge addresses (the list is the shared AboutPage.lua's, the same in all of them).
function OptionsPanel:BuildAbout()
    local frame = CreateFrame("Frame", "MapzerothRebuildOptionsAbout", UIParent)
    frame:Hide()                                      -- a new frame is shown, and OnShow (which fills it) only runs on a change
    frame.name = L["OPT_ABOUT_TITLE"]
    frame.parent = L["OPT_TITLE"]                     -- older clients' options window files it under ours by this
    self.aboutFrame = frame

    local others = addon.OtherAddons and addon.OtherAddons() or {}
    local _, box, fit, scroll = scrolledPage(frame, ABOUT_TOP + #others * ABOUT_ROW + PAD)
    widgets.aboutScroll = scroll
    local author = metadata("Author") or "tr0tsky"

    local title = Theme:Text(box, "title")
    title:SetPoint("TOPLEFT", PAD, -(PAD - 8))
    title:SetText(L["OPT_TITLE"])
    widgets.aboutVersion = Theme:Text(box, "body")
    widgets.aboutVersion:SetPoint("TOPLEFT", PAD, -44)
    widgets.aboutVersion:SetText(L["OPT_ABOUT_VERSION"]:format(metadata("Version") or "?", author))
    -- The guided tour (UI/Guide.lua), which starts once this window is closed.
    widgets.tour = Theme:Button(box, L["OPT_ABOUT_TOUR"], 130, 24)
    widgets.tour:SetPoint("LEFT", widgets.aboutVersion, "RIGHT", 16, 0)
    widgets.tourHint = Theme:Text(box, "dim")
    widgets.tourHint:SetPoint("LEFT", widgets.tour, "RIGHT", 10, 0)
    widgets.tourHint:SetText(L["OPT_ABOUT_TOUR_HINT"])
    widgets.tourHint:Hide()
    widgets.tour:SetScript("OnClick", function()
        addon.Guide:StartFromSettings(function() widgets.tourHint:Hide() end)
        widgets.tourHint:SetShown(addon.Guide.afterSettings == true)
    end)

    local ask = Theme:Text(box, "body")
    ask:SetPoint("TOPLEFT", PAD, -84)
    ask:SetText(L["OPT_ABOUT_ASK"])
    widgets.discord = Theme:BrandButton(box, "discord", "Discord", 24)
    widgets.discord:SetPoint("LEFT", ask, "RIGHT", 12, 0)
    widgets.discord:SetScript("OnClick", function() addon.LinkPopup:Show(L["DISCORD_TITLE"], addon.DISCORD_URL) end)

    widgets.others = {}
    if #others > 0 then
        local more = Theme:Text(box, "accent")
        more:SetPoint("TOPLEFT", PAD, -132)
        more:SetText(L["OPT_ABOUT_MORE"]:format(author))
    end
    for i, other in ipairs(others) do
        local top = ABOUT_TOP + (i - 1) * ABOUT_ROW
        local row = { id = other.id }
        row.name = Theme:Text(box, "body")
        row.name:SetPoint("TOPLEFT", PAD, -top)
        row.name:SetText(other.title)
        if other.installed then
            row.installed = Theme:Text(box, "accent")
            row.installed:SetPoint("LEFT", row.name, "RIGHT", 10, 0)
            row.installed:SetText(L["OPT_ABOUT_INSTALLED"])
        end
        row.notes = Theme:Text(box, "dim")
        row.notes:SetPoint("TOPLEFT", PAD, -(top + 20))
        row.notes:SetWidth(textWidth(START_WIDTH))
        row.notes:SetWordWrap(true)
        row.notes:SetText(L["ABOUT_NOTES_" .. other.id:upper()])
        texts[#texts + 1] = { hint = row.notes }
        row.link = linkBox(box, other.url)
        row.link:SetPoint("TOPLEFT", PAD, -(top + 42))
        widgets.others[#widgets.others + 1] = row
    end

    -- The page is built hidden at login, and an edit box given its text before it has ever been shown sits scrolled
    -- to the end of it, blank. So the addresses go in once the page is on screen.
    settingsHooks(frame, fit, function()
        for _, row in ipairs(widgets.others) do
            if row.link:GetText() ~= row.link.url then
                row.link:SetText(row.link.url)
                row.link:SetCursorPosition(0)
            end
        end
    end)
    return frame
end

function OptionsPanel:Build()
    local frame = CreateFrame("Frame", "MapzerothRebuildOptions", UIParent)
    frame:Hide()                                      -- a new frame is shown, and OnShow (which fits it) only runs on a change
    frame.name = L["OPT_TITLE"]
    self.frame = frame

    local panel, box, fit, scroll = scrolledPage(frame, START_HEIGHT)
    menuHost = panel
    widgets.scroll = scroll
    pageTitle(box, L["OPT_TITLE"])

    -- The settings in their sections, top to bottom. Each row is drawn at y and returns how tall it is; a new
    -- setting goes into the section it belongs to.
    local function dropdownRow(y, key, label, description, choices)
        local row = optionRow(box, y, label, description)
        local dropdown = Theme:Dropdown(box, CONTROL_WIDTH, choices, function(id) Options:Set(key, id) end, menuHost)
        return placeDropdown(box, y, row, dropdown)
    end
    local themes = {}
    for _, id in ipairs(Theme:List()) do themes[#themes + 1] = { id = id, label = Theme:Label(id) } end
    local sections = {
        { L["OPT_SECTION_PLANNING"], {
            function(y)
                widgets.tax = sliderRow(box, y, "loadingScreenTax", L["OPT_TAX"], L["OPT_TAX_DESC"],
                    function(v) return L["OPT_SECONDS"]:format(v) end)
                return SLIDER_ROW
            end,
            function(y)
                widgets.cooldown = sliderRow(box, y, "maxCooldown", L["OPT_MAX_COOLDOWN"], L["OPT_MAX_COOLDOWN_DESC"],
                    function(v)
                        local _, top = Options:Range("maxCooldown")
                        return (v >= top and L["OPT_HOURS_PLUS"] or L["OPT_HOURS"]):format(v)
                    end)
                return SLIDER_ROW
            end,
            function(y)
                if not addon:HasReagentAbilities() then return 0 end      -- Forever: mage teleports use up a rune
                widgets.reagentSaving = sliderRow(box, y, "reagentSaving", L["OPT_REAGENT_SAVING"], L["OPT_REAGENT_SAVING_DESC"],
                    function(v)
                        if v < 60 then return L["OPT_SECONDS"]:format(v) end
                        return L["TIME_MINUTES"]:format(math.floor(v / 60), v % 60)
                    end)
                return SLIDER_ROW
            end,
            function(y)
                widgets.cooldownSaving = sliderRow(box, y, "cooldownSaving", L["OPT_COOLDOWN_SAVING"], L["OPT_COOLDOWN_SAVING_DESC"],
                    function(v)
                        if v < 60 then return L["OPT_SECONDS"]:format(v) end
                        return L["TIME_MINUTES"]:format(math.floor(v / 60), v % 60)
                    end)
                return SLIDER_ROW
            end,
            function(y)
                widgets.avoidTram = toggleRow(box, y, "avoidTram", L["OPT_AVOID_TRAM"], L["OPT_AVOID_TRAM_DESC"])
                return TOGGLE_ROW
            end,
            function(y)
                widgets.assumeFlights = toggleRow(box, y, "assumeFlightsFound", L["OPT_ASSUME_FLIGHTS"], L["OPT_ASSUME_FLIGHTS_DESC"])
                return TOGGLE_ROW
            end,
        } },
        { L["OPT_SECTION_WALKING"], forever = true, {
            function(y)
                if addon.RULESET ~= "forever" then return 0 end         -- roads or open ground: Forever's walk data
                local row = optionRow(box, y, L["OPT_WALK"], L["OPT_WALK_DESC"])
                -- Options:SetWalkMode through the panel, which plans a route it's showing again that way.
                widgets.walk = placeDropdown(box, y, row, Theme:Dropdown(box, CONTROL_WIDTH, {
                    { id = "auto", label = L["OPT_DROPS_AUTO"] }, { id = "safest", label = L["ROUTE_SAFEST"] },
                    { id = "fastest", label = L["ROUTE_FASTEST"] } }, function(id) addon.Panel:SetRouteMode(id) end, menuHost))
                return TOGGLE_ROW
            end,
            function(y)
                if addon.RULESET ~= "forever" then return 0 end         -- drops off ledges: Forever's walk data
                widgets.drops = dropdownRow(y, "groundDrops", L["OPT_DROPS"], L["OPT_DROPS_DESC"], {
                    { id = "auto", label = L["OPT_DROPS_AUTO"] }, { id = "safe", label = L["OPT_DROPS_SAFE"] },
                    { id = "some", label = L["OPT_DROPS_SOME"] }, { id = "trust", label = L["OPT_DROPS_TRUST"] } })
                return TOGGLE_ROW
            end,
            function(y)
                if addon.RULESET ~= "forever" then return 0 end         -- steep ground: Forever's walk data
                widgets.rough = dropdownRow(y, "groundRough", L["OPT_ROUGH"], L["OPT_ROUGH_DESC"], {
                    { id = "any", label = L["OPT_ROUGH_ANY"] }, { id = "some", label = L["OPT_ROUGH_SOME"] },
                    { id = "little", label = L["OPT_ROUGH_LITTLE"] } })
                return TOGGLE_ROW
            end,
        } },
        { L["OPT_SECTION_START"], {
            function(y)
                widgets.waypointRoute = dropdownRow(y, "waypointRoute", L["OPT_ASK_WAYPOINT"], L["OPT_ASK_WAYPOINT_DESC"], {
                    { id = "off", label = L["OPT_AUTO_OFF"] }, { id = "ask", label = L["OPT_AUTO_ASK"] },
                    { id = "on", label = L["OPT_AUTO_ON"] } })
                return TOGGLE_ROW
            end,
            function(y)
                widgets.questRoute = toggleRow(box, y, "questTrackerRoute", L["OPT_QUEST_ROUTE"], L["OPT_QUEST_ROUTE_DESC"])
                return TOGGLE_ROW
            end,
            function(y)
                widgets.autoQuest = dropdownRow(y, "autoQuestRoute", L["OPT_AUTO_QUEST"], L["OPT_AUTO_QUEST_DESC"], {
                    { id = "off", label = L["OPT_AUTO_OFF"] }, { id = "ask", label = L["OPT_AUTO_ASK"] },
                    { id = "on", label = L["OPT_AUTO_ON"] } })
                return TOGGLE_ROW
            end,
            function(y)
                widgets.corpse = toggleRow(box, y, "routeToCorpse", L["OPT_CORPSE"], L["OPT_CORPSE_DESC"])
                return TOGGLE_ROW
            end,
            function(y)
                widgets.corpseWith = dropdownRow(y, "corpseWith", L["OPT_CORPSE_WITH"], L["OPT_CORPSE_WITH_DESC"], {
                    { id = "ask", label = L["OPT_AUTO_ASK"] }, { id = "mapzeroth", label = L["CORPSE_MAPZEROTH"] },
                    { id = "tomtom", label = L["CORPSE_TOMTOM"] }, { id = "both", label = L["CORPSE_BOTH"] } })
                return TOGGLE_ROW
            end,
        } },
        { L["OPT_SECTION_FOLLOWING"], {
            function(y)
                widgets.showNavigator = toggleRow(box, y, "showNavigator", L["OPT_SHOW_NAVIGATOR"], L["OPT_SHOW_NAVIGATOR_DESC"])
                return TOGGLE_ROW
            end,
            function(y)
                widgets.routeMap = toggleRow(box, y, "showRouteOnMap", L["OPT_ROUTE_MAP"], L["OPT_ROUTE_MAP_DESC"])
                return TOGGLE_ROW
            end,
            function(y)
                widgets.routeMinimap = toggleRow(box, y, "showRouteOnMinimap", L["OPT_ROUTE_MINIMAP"], L["OPT_ROUTE_MINIMAP_DESC"])
                if not (addon.MinimapLines and addon.MinimapLines:IsAvailable()) then
                    widgets.routeMinimap.row.tip = L["OPT_MINIMAP_UNAVAILABLE"]        -- it can't be done here: say so
                    Theme:SetTextStyle(widgets.routeMinimap.row.title, "dim")
                    widgets.routeMinimap.button:Disable()
                end
                return TOGGLE_ROW
            end,
            function(y)
                if addon.RULESET ~= "forever" then return 0 end         -- swim and climb: the ground router's lines
                widgets.travelColors = toggleRow(box, y, "travelColors", L["OPT_TRAVEL_COLORS"], L["OPT_TRAVEL_COLORS_DESC"])
                return TOGGLE_ROW
            end,
            function(y)
                widgets.dropTomTom = toggleRow(box, y, "dropRemovedTomTom", L["OPT_DROP_TOMTOM"], L["OPT_DROP_TOMTOM_DESC"])
                return TOGGLE_ROW
            end,
        } },
        { L["OPT_SECTION_LOOK"], {
            function(y)
                -- Through Theme:Set, not Options: the theme worn can differ from the one saved (Theme:Init), so a pick of
                -- the saved one must still change it and mark it chosen.
                local row = optionRow(box, y, L["OPT_THEME"], L["OPT_THEME_DESC"])
                widgets.theme = placeDropdown(box, y, row,
                    Theme:Dropdown(box, CONTROL_WIDTH, themes, function(id) Theme:Set(id) end, menuHost))
                return TOGGLE_ROW
            end,
            function(y)
                widgets.scale = sliderRow(box, y, "scale", L["OPT_SCALE"], L["OPT_SCALE_DESC"],
                    function(v) return L["OPT_PERCENT"]:format(math.floor(v * 100 + 0.5)) end)
                return SLIDER_ROW
            end,
            function(y)
                widgets.stepMarkers = dropdownRow(y, "stepMarkers", L["OPT_STEP_MARKERS"], L["OPT_STEP_MARKERS_DESC"],
                    { { id = "icon", label = L["OPT_MARKERS_ICON"] }, { id = "chip", label = L["OPT_MARKERS_CHIP"] } })
                return TOGGLE_ROW
            end,
            function(y)
                widgets.units = dropdownRow(y, "units", L["OPT_UNITS"], L["OPT_UNITS_DESC"],
                    { { id = "yards", label = L["OPT_UNITS_YARDS"] }, { id = "metres", label = L["OPT_UNITS_METRES"] } })
                return TOGGLE_ROW
            end,
            function(y)
                widgets.hideMinimap = toggleRow(box, y, "hideMinimapButton", L["OPT_HIDE_MINIMAP"], L["OPT_HIDE_MINIMAP_DESC"])
                return TOGGLE_ROW
            end,
            function(y)
                widgets.hideMapButton = toggleRow(box, y, "hideMapButton", L["OPT_HIDE_MAP_BUTTON"], L["OPT_HIDE_MAP_BUTTON_DESC"])
                return TOGGLE_ROW
            end,
        } },
    }
    local y = FIRST_ROW
    for _, section in ipairs(sections) do
        if not (section.forever and addon.RULESET ~= "forever") then          -- On foot: Forever's walk data only
            y = y + heading(box, y, section[1])
            for _, row in ipairs(section[2]) do y = y + row(y) end
        end
    end
    scroll.setHeight(y + PAD)

    settingsHooks(frame, fit)

    self.widgets = widgets
    return frame
end

-- Show the current settings in the controls.
function OptionsPanel:Sync()
    if not self.frame then return end
    widgets.tax.slider:SetValue(Options:Get("loadingScreenTax"))
    widgets.tax.value:SetText(widgets.tax.format(Options:Get("loadingScreenTax")))
    widgets.cooldown.slider:SetValue(Options:Get("maxCooldown"))
    widgets.cooldown.value:SetText(widgets.cooldown.format(Options:Get("maxCooldown")))
    if widgets.reagentSaving then
        widgets.reagentSaving.slider:SetValue(Options:Get("reagentSaving"))
        widgets.reagentSaving.value:SetText(widgets.reagentSaving.format(Options:Get("reagentSaving")))
    end
    widgets.scale.slider:SetValue(Options:Get("scale"))
    widgets.scale.value:SetText(widgets.scale.format(Options:Get("scale")))
    widgets.theme:SetValue(Theme:Current() and Theme:Current().id or Options:Get("theme"))
    widgets.routeMap:SetValue(Options:Get("showRouteOnMap"))
    widgets.routeMinimap:SetValue(Options:Get("showRouteOnMinimap"))
    widgets.cooldownSaving.slider:SetValue(Options:Get("cooldownSaving"))
    widgets.cooldownSaving.value:SetText(widgets.cooldownSaving.format(Options:Get("cooldownSaving")))
    widgets.avoidTram:SetValue(Options:Get("avoidTram"))
    if widgets.walk then widgets.walk:SetValue(Options:WalkMode()) end
    if widgets.drops then widgets.drops:SetValue(Options:Get("groundDrops")) end
    if widgets.rough then widgets.rough:SetValue(Options:Get("groundRough")) end
    widgets.assumeFlights:SetValue(Options:Get("assumeFlightsFound"))
    widgets.stepMarkers:SetValue(Options:Get("stepMarkers"))
    widgets.units:SetValue(Options:Get("units"))
    widgets.hideMinimap:SetValue(Options:Get("hideMinimapButton"))
    widgets.hideMapButton:SetValue(Options:Get("hideMapButton"))
    widgets.dropTomTom:SetValue(Options:Get("dropRemovedTomTom"))
    if widgets.travelColors then widgets.travelColors:SetValue(Options:Get("travelColors")) end
    widgets.showNavigator:SetValue(Options:Get("showNavigator"))
    widgets.waypointRoute:SetValue(Options:Get("waypointRoute"))
    widgets.questRoute:SetValue(Options:Get("questTrackerRoute"))
    widgets.autoQuest:SetValue(Options:Get("autoQuestRoute"))
    widgets.corpse:SetValue(Options:Get("routeToCorpse"))
    widgets.corpseWith:SetValue(Options:Get("corpseWith"))
    for _, check in ipairs(widgets.picks or {}) do check:SetChecked(Options:ShowsPick(check.key)) end
end

-- Add the page to the game's Settings window (once).
function OptionsPanel:Register()
    if self.registered then return true end
    if not self.frame then self:Build() end
    if not self.picksFrame then self:BuildPicks() end
    if not self.aboutFrame then self:BuildAbout() end
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        self.category = Settings.RegisterCanvasLayoutCategory(self.frame, self.frame.name)
        if Settings.RegisterCanvasLayoutSubcategory then
            self.picksCategory = Settings.RegisterCanvasLayoutSubcategory(self.category, self.picksFrame, self.picksFrame.name)
            self.aboutCategory = Settings.RegisterCanvasLayoutSubcategory(self.category, self.aboutFrame, self.aboutFrame.name)
        end
        Settings.RegisterAddOnCategory(self.category)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(self.frame)            -- older clients
        InterfaceOptions_AddCategory(self.picksFrame)
        InterfaceOptions_AddCategory(self.aboutFrame)
    else
        return false
    end
    self.registered = true
    return true
end

-- False, and "combat" when that's why: the game's settings window can't be opened by an addon in combat.
function OptionsPanel:Open()
    if InCombatLockdown and InCombatLockdown() then return false, "combat" end
    if not self:Register() then return false end
    if Settings and Settings.OpenToCategory and self.category then
        Settings.OpenToCategory(self.category:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(self.frame)
    end
    return true
end
