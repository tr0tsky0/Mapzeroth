local addonName, addon = ...

-- Quick search: a bare box that comes up on a key (Bindings.xml: the game's Key Bindings, under AddOns > Mapzeroth),
-- or /mz find. Typing searches every place (Search.lua, as the panel's own box does; equal matches in the player's zone
-- first), the best few drop down under it,
-- and Enter or Route goes to the one picked: the panel plans it and the trip starts, as for a map waypoint
-- (Panel:RouteToEntry). Up/Down (or Tab/Shift-Tab) move the pick, a click picks a row, a double-click routes it,
-- Escape (or the key again) closes it.
--
-- Built on first use; all styling goes through addon.Theme.

local QuickSearch = {}
addon.QuickSearch = QuickSearch

local L = addon.L
local Theme = addon.Theme

local WIDTH, PAD = 380, 10
local INNER = WIDTH - 2 * PAD
local BOX_H, BUTTON_W, GAP = 30, 70, 6
local ROW_H, ROWS = 36, 8
local LIST_TOP = PAD + BOX_H + GAP

local ui
local state = { entries = {}, results = {}, selected = 0 }    -- .zone: the player's, whose places list first

-- The zone the player is in, by the name the places carry (Destinations: GetZoneName of the node's map), or nil
-- (in an instance, say). A spot over a city on its zone's map counts as the city, as for routing (GetPlayerStart).
local function playerZone()
    local start = addon:GetPlayerStart()
    local mapID = start and start.mapID or (C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"))
    return mapID and addon:GetZoneName(mapID) or nil
end

-- Whether `key` (an OnKeyDown key, with the modifiers held now) is one the player bound to the quick search. While the
-- box has the cursor the game runs no key bindings, so the box itself watches for the key to close on it again.
local MODIFIERS = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true,
    LMETA = true, RMETA = true }
local function isOwnKey(key)
    if not (key and GetBindingKey) or MODIFIERS[key] then return false end
    local chord = ((IsAltKeyDown and IsAltKeyDown()) and "ALT-" or "")
        .. ((IsControlKeyDown and IsControlKeyDown()) and "CTRL-" or "")
        .. ((IsShiftKeyDown and IsShiftKeyDown()) and "SHIFT-" or "")
        .. ((IsMetaKeyDown and IsMetaKeyDown()) and "META-" or "") .. key
    for _, bound in ipairs({ GetBindingKey("MAPZEROTH_QUICKSEARCH") }) do
        if bound == chord then return true end
    end
    return false
end

local function layout()
    local shown = math.min(#state.results, ROWS)
    local height = LIST_TOP + PAD
    if shown > 0 then
        height = height + shown * ROW_H
    elseif ui.status:IsShown() then
        height = height + 20
    else
        height = PAD + BOX_H + PAD
    end
    ui.frame:SetHeight(height)
end

local function build()
    ui = {}
    QuickSearch.widgets = ui                        -- for tests
    local frame = Theme:Panel(UIParent, "MapzerothQuickSearch")
    frame:SetWidth(WIDTH)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -140)
    frame:SetFrameStrata("DIALOG")
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)
    frame:SetClampedToScreen(true)
    frame:SetScript("OnMouseWheel", function(_, delta) QuickSearch:Move(-delta) end)
    frame:HookScript("OnHide", function() if ui.search then ui.search:ClearFocus() end end)
    frame:Hide()
    ui.frame = frame
    -- The game's own Escape closes it too, when the box has lost the cursor (a click elsewhere).
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "MapzerothQuickSearch") end

    ui.search = Theme:EditBox(frame, INNER - BUTTON_W - GAP, BOX_H)
    ui.search:SetPoint("TOPLEFT", PAD, -PAD)
    ui.hint = Theme:Text(ui.search, "dim")
    ui.hint:SetPoint("LEFT", 10, 0)
    ui.hint:SetText(L["SEARCH_HINT"])
    ui.search:SetScript("OnTextChanged", function(self)
        local text = self:GetText()
        ui.hint:SetShown(text == "")
        QuickSearch:Query(text)
    end)
    ui.search:SetScript("OnEnterPressed", function() QuickSearch:Route() end)
    ui.search:SetScript("OnEscapePressed", function() QuickSearch:Hide() end)
    ui.search:SetScript("OnArrowPressed", function(_, key)
        if key == "DOWN" then QuickSearch:Move(1) elseif key == "UP" then QuickSearch:Move(-1) end
    end)
    ui.search:SetScript("OnKeyDown", function(_, key)
        if isOwnKey(key) then QuickSearch:Hide() end
    end)
    ui.search:SetScript("OnTabPressed", function()
        QuickSearch:Move((IsShiftKeyDown and IsShiftKeyDown()) and -1 or 1)
    end)

    ui.route = Theme:Button(frame, L["PASTE_ROUTE"], BUTTON_W, BOX_H, true)
    ui.route:SetPoint("TOPRIGHT", -PAD, -PAD)
    ui.route:SetScript("OnClick", function() QuickSearch:Route() end)

    ui.status = Theme:Text(frame, "dim")
    ui.status:SetPoint("TOPLEFT", PAD + 4, -LIST_TOP)
    ui.status:SetText(L["NO_RESULTS"])
    ui.status:Hide()

    ui.rows = {}
    for i = 1, ROWS do
        local row = Theme:Row(frame, INNER, ROW_H)
        row:SetPoint("TOPLEFT", PAD, -(LIST_TOP + (i - 1) * ROW_H))
        row.name = Theme:Text(row, "body")
        row.name:SetPoint("TOPLEFT", 14, -4)
        row.name:SetWidth(INNER - 22)
        row.name:SetWordWrap(false)
        row.sub = Theme:Text(row, "small")
        row.sub:SetPoint("BOTTOMLEFT", 14, 4)
        row.sub:SetWidth(INNER - 22)
        row.sub:SetWordWrap(false)
        row:SetScript("OnClick", function(self) QuickSearch:Select(self.index) end)
        row:SetScript("OnDoubleClick", function(self)
            QuickSearch:Select(self.index)
            QuickSearch:Route()
        end)
        row:Hide()
        ui.rows[i] = row
    end
end

-- The rows show a window of ROWS results around the pick (state.offset keeps it in view).
function QuickSearch:Render()
    local offset = state.offset or 0
    for i = 1, ROWS do
        local row, entry = ui.rows[i], state.results[offset + i]
        if entry then
            row.index = offset + i
            row.name:SetText(entry.name)
            row.sub:SetText(addon.Panel.Subtitle(entry))
            row.markerGroup = entry.group
            Theme:Restyle(row)
            row:SetSelected(row.index == state.selected)
            row:Show()
        else
            row.index = nil
            row:Hide()
        end
    end
    ui.route:SetEnabled(state.selected > 0)
    layout()
end

function QuickSearch:Query(text)
    if not ui then return end
    text = text or ""
    state.results = text ~= "" and addon.Search:Query(state.entries, text, 40, state.zone) or {}
    state.selected = #state.results > 0 and 1 or 0
    state.offset = 0
    ui.status:SetShown(text ~= "" and #state.results == 0)
    self:Render()
end

function QuickSearch:Select(index)
    if not (index and state.results[index]) then return end
    state.selected = index
    local offset = state.offset or 0
    if index <= offset then offset = index - 1 end
    if index > offset + ROWS then offset = index - ROWS end
    state.offset = offset
    self:Render()
end

-- delta: +1 down, -1 up; it stops at either end.
function QuickSearch:Move(delta)
    if #state.results == 0 then return end
    self:Select(math.max(1, math.min(#state.results, state.selected + delta)))
end

-- Route to the picked place: the box goes, and the panel plans it and starts the trip.
function QuickSearch:Route()
    local entry = state.results[state.selected]
    if not entry then return false end
    self:Hide()
    addon.Panel:RouteToEntry(entry)
    return true
end

-- Brings the box up empty (or with `text` in it), with the cursor in it. The places are read afresh each time: who the
-- player is (faction, level, trainers) decides which there are. fromKey: opened by the key binding, whose own key press
-- would otherwise be typed into the box (the binding runs on key down, the character comes after), so the cursor goes
-- in next frame.
function QuickSearch:Show(text, fromKey)
    if not ui then build() end
    state.entries = addon.Destinations:Build(addon:GetPlayerContext())
    state.zone = playerZone()
    ui.frame:SetScale(addon.Options:Get("scale"))
    ui.frame:Show()
    ui.search:SetText(text or "")
    ui.hint:SetShown((text or "") == "")
    self:Query(text or "")
    if fromKey and C_Timer and C_Timer.After then
        C_Timer.After(0, function() if ui.frame:IsShown() then ui.search:SetFocus() end end)
    else
        ui.search:SetFocus()
    end
end

function QuickSearch:Hide()
    if ui then ui.frame:Hide() end
end

function QuickSearch:IsShown()
    return ui and ui.frame:IsShown() or false
end

-- The key binding's action: open it, or close it when it is up.
function QuickSearch:Toggle()
    if self:IsShown() then self:Hide() else self:Show(nil, true) end
end

function QuickSearch:GetState() return state end

-- What the game's Key Bindings window shows (Bindings.xml names them), and what the key calls. Retail's AddOns
-- category draws a binding header as a blank gap with no text, so the name carries the addon's name itself.
BINDING_HEADER_MAPZEROTH = "Mapzeroth"
BINDING_NAME_MAPZEROTH_QUICKSEARCH = "Mapzeroth: " .. L["BINDING_QUICKSEARCH"]
function MapzerothQuickSearch_Toggle()
    QuickSearch:Toggle()
end
