-- The panel and the themes, driven with stand-ins for WoW's frames. This catches typos, nil
-- errors and broken logic in the layout and skin code; whether the client draws it well is
-- only something the game can tell us.
useTestDistances()
addon.World:Build()

-- A frame that remembers the little state we read back and ignores every other call.
local function mock(isFontString)
    local obj = { _shown = true, _text = "", _scripts = {}, _hooks = {}, _isFontString = isFontString }
    return setmetatable(obj, { __index = function(_, key)
        if key:sub(1, 1) == "_" or key:sub(1, 2) == "mz" then return nil end     -- our own fields, unset until set
        local special = {
            -- What the client enforces: a label needs a font before it can show text.
            SetFontObject = function(self, font)
                if font == nil then error("SetFontObject: no such font", 2) end
                self._font = font
            end,
            SetText = function(self, v)
                if self._isFontString and not self._font then error("FontString:SetText(): Font not set", 2) end
                self._text = v
            end,
            GetText = function(self) return self._text end,
            Show = function(self) self._shown = true end,
            Hide = function(self) self._shown = false end,
            SetShown = function(self, v) self._shown = v and true or false end,
            IsShown = function(self) return self._shown end,
            -- Shown, and its parent too (the docked panel is the map's child: closing the map hides it).
            IsVisible = function(self)
                local p = rawget(self, "_parent")
                return self._shown and (p == nil or p:IsVisible()) or false
            end,
            SetScript = function(self, name, fn) self._scripts[name] = fn end,
            HookScript = function(self, name, fn)
                local before = self._hooks[name]
                self._hooks[name] = before and function(...) before(...); fn(...) end or fn
            end,
            SetAttribute = function(self, k, v) self._attrs = self._attrs or {}; self._attrs[k] = v end,
            SetAtlas = function(self, a) self._atlas = a end,
            SetValue = function(self, v) self._value = v end,
            SetScale = function(self, v) self._scale = v end,
            SetRotation = function(self, v) self._rotation = v end,
            SetTexture = function(self, v) self._texture = v end,
            SetThumbTexture = function(self, a) self._thumb = mock() end,
            GetThumbTexture = function(self) return self._thumb end,
            GetRight = function() return 1000 end,
            GetFrameLevel = function() return 5 end,
            CreateFontString = function() return mock(true) end,
            CreateTexture = function() return mock() end,
            CreateAnimationGroup = function() return mock() end,
            CreateAnimation = function() return mock() end,
            SetPoint = function(self, point, rel) self._anchor = rel end,
            SetParent = function(self, p) self._parent = p end,
            GetParent = function(self) return self._parent end,
            GetSize = function(self) return self._w or 16, self._h or 16 end,
            SetSize = function(self, w, h) self._w, self._h = w, h end,
            -- The client wants an asset here (nil is an error), and has a texture only once set.
            SetNormalTexture = function(self, a) if a == nil then error("Usage: self:SetNormalTexture(asset)", 2) end self._normal = mock() end,
            SetPushedTexture = function(self, a) if a == nil then error("Usage: self:SetPushedTexture(asset)", 2) end self._pushed = mock() end,
            SetHighlightTexture = function(self, a) if a == nil then error("Usage: self:SetHighlightTexture(asset)", 2) end self._highlight = mock() end,
            GetNormalTexture = function(self) return self._normal end,
            GetPushedTexture = function(self) return self._pushed end,
            GetHighlightTexture = function(self) return self._highlight end,
        }
        return special[key] or function() end
    end })
end
CreateFrame = function() return mock() end
-- The font objects the themes name (the client defines these).
GameFontNormal, GameFontNormalLarge, GameFontHighlight, GameFontHighlightSmall = {}, {}, {}, {}
WorldMapFrame = mock()
WorldMapFrame._shown = false
InCombatLockdown = function() return false end
GetTime = function() return 100 end
UnitOnTaxi = function() return false end
UIParent = mock()

-- The client bits the panel reads.
local maps = {
    [1453] = { name = "Stormwind City", mapType = 3, parentMapID = 1415 },
    [1429] = { name = "Elwynn Forest", mapType = 3, parentMapID = 1415 },
    [1455] = { name = "Ironforge", mapType = 3, parentMapID = 1415 },
    [1426] = { name = "Dun Morogh", mapType = 3, parentMapID = 1415 },
    [1415] = { name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 },
    [947] = { name = "Azeroth", mapType = 1, parentMapID = 0 },
}
C_Map = {
    GetMapInfo = function(id) return maps[id] end,
    GetBestMapForUnit = function() return 1453 end,
    GetPlayerMapPosition = function() return { GetXY = function() return 0.60, 0.60 end } end,
}
Enum = { UIMapType = { Continent = 2 } }
C_TaxiMap = { GetTaxiNodesForMap = function(id)
    if id == 1415 then
        return { { nodeID = 2, name = "Stormwind, Elwynn" }, { nodeID = 6, name = "Ironforge, Dun Morogh" } }
    end
    return {}
end }
LOCALIZED_CLASS_NAMES_MALE = { DRUID = "Druid", MAGE = "Mage", WARRIOR = "Warrior", HUNTER = "Hunter",
    PALADIN = "Paladin", PRIEST = "Priest", ROGUE = "Rogue", SHAMAN = "Shaman", WARLOCK = "Warlock" }
local skillNames = { [201] = "One-Handed Swords", [202] = "Two-Handed Swords", [227] = "Staves" }
C_Spell = { GetSpellInfo = function(id) return { name = skillNames[id] or ("Profession " .. id) } end }
addon:ClearNodeNameCache()

-- The player has read Stormwind's flight window: Ironforge is found.
addon.FlightKnowledge:Reset()
addon.FlightKnowledge:Record({ { nodeID = 2, state = 0 }, { nodeID = 6, state = 1 } }, makeCtx({}))

-- Themes: both are registered and both skin what we build.
local Theme = addon.Theme
check(#Theme:List() == 3, "three themes ship: " .. table.concat(Theme:List(), ","))
Theme:Init("moderndark")
check(Theme:Current().id == "moderndark", "Modern Dark is the default")

-- The panel attaches to the map.
check(addon.Panel:Init() == true, "the panel attaches when the map exists")
check(WorldMapFrame._hooks.OnShow, "and hooks the map opening")
WorldMapFrame._hooks.OnShow()
local state = addon.Panel:GetState()
check(#state.entries > 100, "opening the map loads the destinations: " .. #state.entries)
check(state.ctx ~= nil, "and reads who the player is (nothing is priced yet)")
check(state.view == "list", "and starts on the list")

-- Typing searches.
addon.Panel:Query("iron")
check(#state.results > 0 and state.results[1].name:lower():find("iron", 1, true), "typing 'iron' finds Ironforge places")
check(state.selected == 1, "the first result is selected")
addon.Panel:Move(1)
check(state.selected == 2, "the arrow keys move the selection")
addon.Panel:Move(-5)
check(state.selected == 1, "and stop at the top")
addon.Panel:Query("sword")
check(#state.results > 0 and state.results[1].detailHit and state.results[1].detailHit:find("Swords"),
    "typing a weapon finds the trainers that teach it, and says which: " .. tostring(state.results[1] and state.results[1].detailHit))
check(addon.Panel:StatusText() == nil, "no \"nothing matches\" message while there are results")
addon.Panel:Query("zzzzqq")
check(#state.results == 0 and state.selected == 0, "nothing matches nonsense")
check(addon.Panel:StatusText() == "Nothing matches.", "and then it says so: " .. tostring(addon.Panel:StatusText()))
addon.Panel:Query("iron")
check(addon.Panel:StatusText() == nil, "and the message goes away when there are results again")
addon.Panel:Query("")
check(state.view == "list", "an empty box shows the accordion")

-- An X at the right end of the search box clears it, and only shows when there is something to clear.
local box = addon.Panel.widgets
check(box.clear and not box.clear._shown, "the clear button is hidden while the box is empty")
box.search:SetText("iron")
box.search._scripts.OnTextChanged(box.search)
check(box.clear._shown and not box.hint._shown, "typing shows it")
box.clear._scripts.OnClick()
check(box.search:GetText() == "" and not box.clear._shown and box.hint._shown, "clicking it empties the box and hides it again")
check(state.view == "list" and #state.results >= 1 and not state.results[1].inSection and (state.results[1].header or state.results[1].pick), "and the search goes back to the picks and sections")

-- The pop-out button: docked by default, and toggling it flips state, the Options setting and
-- the button's own label. (This mock frame has no real geometry -- GetLeft/GetTop return
-- nothing -- so SavePosition's "nothing to save yet" guard is what's under test here, not the
-- actual screen position, which only the game can tell us.)
check(state.docked == true, "docked by default")
check(box.pop.label:GetText() == "Pop out", "the button offers to pop out while docked")
box.pop._scripts.OnClick()
check(state.docked == false and addon.Options:Get("docked") == false, "clicking it undocks")
check(box.pop.label:GetText() == "Dock", "and now offers to dock again")
box.pop._scripts.OnClick()
check(state.docked == true and addon.Options:Get("docked") == true, "clicking it again re-docks")
check(box.pop.label:GetText() == "Pop out", "and the label flips back")

-- Docked inside the map's edge (no room beside it), the panel covers the map's quest panel, which WoW: Forever draws in
-- HIGH over the map's MEDIUM: it goes above the quest panel there, and stays in the map's strata beside the map.
do
    local frame = addon.Panel:GetFrame()
    frame.SetFrameStrata = function(self, s) self._strata = s end
    frame.SetFrameLevel = function(self, l) self._level = l end
    WorldMapFrame.GetFrameStrata = function() return "MEDIUM" end
    WorldMapFrame.GetFrameLevel = function() return 1 end
    QuestMapFrame = {}                                           -- Forever's: no Quests / Events tabs hanging off it
    QuestMapFrame.GetFrameStrata = function() return "HIGH" end
    QuestMapFrame.GetFrameLevel = function() return 2 end
    addon.Panel:Reanchor()                                       -- the mocks' screen and map both end at 1000: no room
    check(frame._strata == "HIGH" and frame._level == 22, "inside the map, above Forever's quest panel: "
          .. tostring(frame._strata) .. " " .. tostring(frame._level))
    UIParent.GetRight = function() return 2000 end              -- room beside the map
    addon.Panel:Reanchor()
    check(frame._strata == "MEDIUM" and frame._level == 21, "beside the map, the map's strata: "
          .. tostring(frame._strata) .. " " .. tostring(frame._level))
    QuestMapFrame.GetFrameStrata = function() return "MEDIUM" end   -- a quest panel in the map's own strata
    UIParent.GetRight = nil
    addon.Panel:Reanchor()
    check(frame._strata == "MEDIUM" and frame._level == 22, "a quest panel in the map's strata: just above it")
    QuestMapFrame, WorldMapFrame.GetFrameStrata, WorldMapFrame.GetFrameLevel = nil, nil, nil
    frame.SetFrameStrata, frame.SetFrameLevel = nil, nil
end

-- Choosing a result shows its route.
addon.Panel:Query("ironforge flight")
local flightMaster
for i, r in ipairs(state.results) do if r.group == "flight" then flightMaster = i end end
check(flightMaster, "the Ironforge flight master is a result")
addon.Panel:Choose(flightMaster)
check(state.view == "route" and state.plan, "choosing it plans the trip")
check(#state.plan.steps >= 2 and state.plan.steps[#state.plan.steps].method == "taxi", "walk to the flight master, then fly")
check(state.plan.cost > 0, "with a time")
-- A walk that can't be drawn: the route says why, and the navigator that its arrow points straight there.
do
    local NG, walk = addon.NavGround, nil
    for _, step in ipairs(state.plan.steps) do walk = walk or step.method == "walk" and step end
    local real, why = NG.LineProblem, nil
    NG.LineProblem = function(_, step) if step.method == "walk" then return why, "Ground data" end end
    local hint = addon.Panel.widgets.routeHint
    why = "missing"
    addon.Panel:LinesFailed()
    check(walk and hint:GetText():find(addon.L["ROUTE_GROUND_MISSING"]:format("Ground data"), 1, true), "missing data is named under the total: " .. hint:GetText())
    why = "noline"
    addon.Panel:LinesFailed()
    check(hint:GetText():find(addon.L["ROUTE_NO_LINE"], 1, true) and not hint:GetText():find("Ground data", 1, true), "or that no way was found")
    addon.Navigation:Start(state.entry, state.plan)
    addon.Navigator:Show()
    local model = { kind = "walk", step = walk, index = 1, total = 1, remaining = 60, distance = 300, heading = 0 }
    addon.Navigator:Render(model)
    check(addon.Navigator.widgets.note:GetText() == addon.L["NAV_NO_LINE"], "the navigator says so beside the arrow")
    why = nil
    addon.Navigator:Render(model)
    check(addon.Navigator.widgets.note:GetText() == "", "and nothing once there's a line")
    addon.Navigator:Stop()
    NG.LineProblem = real
    addon.Panel:Query("ironforge flight")
    for i, r in ipairs(state.results) do if r.group == "flight" then addon.Panel:Choose(i) end end
end
-- Enter in the search box after a click picks what was clicked, not the first result.
if #state.results < 2 then addon.Panel:Query("iron") end
do
    local second = state.results[2]
    addon.Panel:Choose(2)
    check(state.entry == second, "the second result is on the panel")
    local search = addon.Panel.widgets.search
    search._scripts.OnEnterPressed(search)
    check(state.entry == second and state.view == "route", "Enter after a click plans what was clicked again: " .. tostring(state.entry.name))
    end
-- The planning sliders plan the route shown again, once they have rested; a switch does at once.
do
    local real, timers, plans, realShow = C_Timer, {}, 0, addon.Panel.ShowRoute
    C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    addon.Panel.ShowRoute = function(...) plans = plans + 1 return realShow(...) end
    for _, v in ipairs({ 2, 3, 4 }) do addon.Options:Set("maxCooldown", v) end
    addon.Options:Set("loadingScreenTax", 1)
    addon.Options:Set("cooldownSaving", 0)
    check(plans == 0, "nothing is planned while a slider moves")
    for i = 1, #timers do timers[i]() end
    check(plans == 1, "and once when it rests: " .. plans)
    addon.Options:Set("assumeFlightsFound", not addon.Options:Get("assumeFlightsFound"))
    check(plans == 2, "a switch plans it at once")
    addon.Panel:Query("iron")
    addon.Options:Set("maxCooldown", 5)
    timers[#timers]()
    check(plans == 2, "not with the list up")
    C_Timer, addon.Panel.ShowRoute = real, realShow
    for _, key in ipairs({ "maxCooldown", "loadingScreenTax", "cooldownSaving", "assumeFlightsFound" }) do
        addon.Options:Set(key, addon.Options:Default(key))
    end
    addon.Panel:Query("ironforge flight")
    for i, r in ipairs(state.results) do if r.group == "flight" then addon.Panel:Choose(i) end end
end

-- Each step shows an icon of how it travels by default, or the colour chip if the player prefers it.
do
    local last = box.steps[#state.plan.steps]
    check(last.iconShown and last.icon._shown and not last.marker._shown, "a step shows an icon, not a chip, by default")
    check(tostring(last.icon._texture):find("Interface\\Minimap\\Tracking\\FlightMaster", 1, true), "a flight's is the flight master's boot: " .. tostring(last.icon._texture))
    check(tostring(box.steps[1].icon._texture):find("Sprint", 1, true), "walking's is Sprint: " .. tostring(box.steps[1].icon._texture))
    addon.Options:Set("stepMarkers", "chip")
    check(not last.iconShown and not last.icon._shown and last.marker._shown, "the setting brings the chips back, live")
    addon.Options:Set("stepMarkers", "icon")
    check(last.icon._shown, "and the icons again")
    local realLookup = GetFileIDFromPath
    GetFileIDFromPath = function(path) if path:find("FlightMaster", 1, true) then return nil end return 1 end
    Theme:Set("classic")                             -- a theme not yet asked about, so the lookup runs again
    addon.Panel:RenderSteps()
    check(tostring(last.icon._texture):find("RavenForm", 1, true), "a client without an icon gets the next candidate: " .. tostring(last.icon._texture))
    GetFileIDFromPath = function() return nil end
    check(Theme:StepIcon("tram") == nil, "and none at all when the client has none of them")
    GetFileIDFromPath = realLookup
    local realItem = C_Item
    C_Item = { GetItemIconByID = function(id) return id == 6948 and 134414 or nil end }
    check(Theme:StepIcon("hearthstone", { itemID = 6948 }) == 134414, "a step using an item shows that item's own icon")
    C_Item = realItem
    Theme:Set("moderndark")
    local realFaction = UnitFactionGroup
    UnitFactionGroup = function() return "Horde" end
    check(tostring(Theme:StepIcon("fly")):find("Wyvern", 1, true), "the Horde flies wyverns: " .. tostring(Theme:StepIcon("fly")))
    check(tostring(Theme:StepIcon("taxi")):find("FlightMaster", 1, true), "but takes the same flight master's boot")
    UnitFactionGroup = realFaction
    check(tostring(Theme:StepIcon("fly")):find("Gryphon", 1, true), "the Alliance's gryphons: " .. tostring(Theme:StepIcon("fly")))
end

-- A flight hint shows on a route with no fare note: from Sentinel Hill (found) to Booty Bay (not found), walking,
-- "you haven't found Booty Bay's flight master" (the hints were read with ipairs, which stopped at the missing fare
-- note and dropped the rest).
do
    local FK = addon.FlightKnowledge
    local realMap, realPos = C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition
    FK:Reset()
    FK:Record({ { nodeID = 4, state = 0 }, { nodeID = 2, state = 1 }, { nodeID = 19, state = 2 } }, addon:GetPlayerContext())
    local assume = addon.Options:Get("assumeFlightsFound")
    addon.Options:Set("assumeFlightsFound", false)
    C_Map.GetBestMapForUnit = function() return 1436 end
    C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.565, 0.526 end } end
    addon.Panel:ShowRoute({ name = "Booty Bay", nodeID = "TOWN_BOOTY_BAY", nodeIDs = { "TOWN_BOOTY_BAY" }, group = "place" })
    check(state.plan and state.plan.hint and state.plan.fare == 0, "a walking route with an unfound-flight hint and no fare")
    check(box.routeHint._text and box.routeHint._text:find("Unlock it", 1, true), "the panel shows the hint: " .. tostring(box.routeHint._text))
    addon.Options:Set("assumeFlightsFound", assume)
    FK:Reset()
    C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition = realMap, realPos
end

-- A route with more steps than fit scrolls into view instead of losing the rest (previously
-- there was no way to see past the "+N" hint: reported after a real 8-step route), and the panel
-- says how many are out of sight, above as well as below (a scrolled-away first step was missed).
local function fakeStep(i) return { method = "walk", seconds = 10, text = "Step " .. i, approx = false } end
local longSteps = {}
for i = 1, 12 do longSteps[i] = fakeStep(i) end
local LAST = #box.steps                       -- how many rows the list has
addon.Panel:DisplayPlan({ name = "Somewhere far" }, { steps = longSteps, cost = 90 })
check(box.steps[1].name._text == "Step 1" and box.steps[LAST].name._text == "Step " .. LAST, "the first " .. LAST .. " show")
-- The bar of how the time splits is the route's own: planning another clears it (seen: the last route's stayed up).
check(box.split.parts[1]._shown and box.split.styles[1] == "foot", "the bar shows the route's time, all on foot")
do
    local realStart = addon.GetPlayerStart
    addon.GetPlayerStart = function() return nil end          -- planning gets no further than starting
    addon.Panel:ShowRoute({ name = "Somewhere else" })
    check(not box.split.parts[1]._shown and box.split.styles[1] == nil, "planning another route empties it")
    addon.GetPlayerStart = realStart
end
addon.Panel:DisplayPlan({ name = "Somewhere far" }, { steps = longSteps, cost = 90 })
check(box.more._text == ("%d more below"):format(#longSteps - LAST), "and how many are hidden below: " .. tostring(box.more._text))
addon.Panel:Scroll(1)
check(box.steps[1].name._text == "Step 2" and box.steps[LAST].name._text == "Step " .. (LAST + 1), "the wheel moves the window: " .. box.steps[1].name._text)
check(box.more._text == ("1 more above   %d more below"):format(#longSteps - LAST - 1), "the hidden counts follow, both ways: " .. tostring(box.more._text))
addon.Panel:Scroll(1000)
check(box.steps[LAST].name._text == "Step " .. #longSteps and box.more._text == ("%d more above"):format(#longSteps - LAST),
    "scrolling clamps at the end, with only what is above left to hint: " .. tostring(box.more._text))
addon.Panel:Scroll(-1000)
check(box.steps[1].name._text == "Step 1", "and clamps back at the start")

-- A step the player has reached that's scrolled out of sight is scrolled back into view.
state.pinned = true
local realModel = addon.Navigation.Model
addon.Navigation.Model = function() return { index = #longSteps, finished = false } end
addon.Panel:MarkCurrentStep()
check(box.steps[LAST].name._text == "Step " .. #longSteps and box.steps[LAST].sel._shown, "the current step scrolls into view and is marked: " .. box.steps[LAST].name._text)
-- But only when it changes: the player scrolling away from it isn't pulled back while the trip stays on that step.
addon.Panel:Scroll(-1000)
addon.Panel:OnTripUpdate({ index = #longSteps, finished = false })
check(box.steps[1].name._text == "Step 1", "scrolled up by hand, the list stays there: " .. box.steps[1].name._text)
addon.Navigation.Model = function() return { index = 2, finished = false } end
addon.Panel:OnTripUpdate({ index = 2, finished = false })
addon.Panel:Scroll(1000)
check(box.steps[LAST].name._text == "Step " .. #longSteps, "and can be scrolled to the end past the current step: " .. box.steps[LAST].name._text)
addon.Navigation.Model = function() return { index = 3, finished = false } end
addon.Panel:OnTripUpdate({ index = 3, finished = false })
check(box.steps[1].name._text == "Step 3", "the trip moving on to a step out of sight scrolls to it again: " .. box.steps[1].name._text)
addon.Navigation.Model = realModel
state.pinned = false

-- A round trip shows the way back after the way there, under a heading, and totals both; the navigator's steps
-- (plan.steps) stay the way there.
local there, back = { fakeStep(1), fakeStep(2) }, { fakeStep(3) }
addon.Panel:DisplayPlan({ name = "Nearest (round trip)" }, { steps = there, cost = 20, back = { cost = 10, steps = back } })
check(box.steps[1].name._text == "Step 1" and box.steps[2].name._text == "Step 2", "a round trip starts with the way there")
check(box.steps[3].name._text == addon.L["ROUTE_BACK_HEADING"] and box.steps[3].eta._text == "", "then a heading for the way back, with no time")
check(box.steps[4].name._text == "Step 3" and not box.steps[5]._shown, "then the way back")
check(box.routeTotal._text:find(addon.L["ROUTE_ROUND_TOTAL"]:format("20s", "10s", "30s"), 1, true), "and the total there, back, and both: " .. tostring(box.routeTotal._text))
check(#state.plan.steps == 2, "the plan's own steps are only the way there")
-- A round trip's fares (both ways) are in the notes, not on the already long total line.
addon.Panel:DisplayPlan({ name = "Nearest (round trip)" }, { steps = there, cost = 20, fare = 100, back = { cost = 10, steps = back, fare = 250 } })
check(not box.routeTotal._text:find(addon.L["ROUTE_FARES"]:format(addon.Journey:FormatMoney(350)), 1, true) and box.routeHint._text:find(addon.L["ROUTE_FARES"]:format(addon.Journey:FormatMoney(350)), 1, true),
    "the fares for both ways head the notes: " .. tostring(box.routeHint._text))
-- The navigator counts the way back straight on from the way there; the list has the heading between them.
state.pinned = true
local realModel2 = addon.Navigation.Model
addon.Navigation.Model = function() return { index = 3, finished = false } end
addon.Panel:MarkCurrentStep()
check(box.steps[4].sel._shown and not box.steps[3].sel._shown, "the first step of the way back is marked below the heading")
addon.Navigation.Model = realModel2
state.pinned = false

-- A long hint (several wrapped lines) pushes the steps down instead of printing over them, and fewer rows show;
-- the rest are scrolled to as usual.
for _, row in ipairs(box.steps) do
    row.SetPoint = function(self, _, _, y) self._top = -y end
end
addon.Panel:DisplayPlan({ name = "Somewhere far" }, { steps = longSteps, cost = 90 })
check(state.stepRows == LAST, "no hint: every row")
local plainTop = box.steps[1]._top
local realFareText = addon.Journey.FareText
addon.Journey.FareText = function() return "a hint long enough to wrap onto several lines" end
box.routeHint.GetStringHeight = function() return 80 end
addon.Panel:DisplayPlan({ name = "Somewhere far" }, { steps = longSteps, cost = 90 })
local top = box.steps[1]._top
check(top >= 86 + 74 + 80, "the steps start under the hint: " .. tostring(top))
check(top > plainTop and state.stepRows < LAST, "lower than usual, with fewer rows: " .. state.stepRows)
check(box.steps[state.stepRows]._top + 30 <= 500 - 16 - 28, "and still above Start")
check(not box.steps[state.stepRows + 1]._shown, "the rows that don't fit are hidden")
check(box.more._text == ("%d more below"):format(#longSteps - state.stepRows), "and counted: " .. tostring(box.more._text))
addon.Panel:Scroll(1000)
check(box.steps[state.stepRows].name._text == "Step " .. #longSteps, "scrolling reaches the last step with fewer rows")
box.routeHint.GetStringHeight = nil
-- Walk times still on their way: the route says it's being planned until they're in, or nothing more is coming.
do
    local NG = addon.NavGround
    local active, settling = NG.Active, NG.Settling
    local coming = true
    NG.Active = function() return true end
    NG.Settling = function() return coming end
    addon.Panel:RenderHints()
    check(box.routeHint._text:find(addon.L["ROUTE_PLANNING"], 1, true), "still planning: " .. tostring(box.routeHint._text))
    coming = false
    addon.Panel:GroundSettled()
    check(not box.routeHint._text:find(addon.L["ROUTE_PLANNING"], 1, true), "settled: " .. tostring(box.routeHint._text))
    NG.Active, NG.Settling = active, settling
end
addon.Journey.FareText = realFareText

-- Escape goes back, then clears, then leaves the box.
addon.Panel:Escape()
check(state.view == "list", "Escape returns to the list")

-- Scrolling stays in range.
addon.Panel:Query("e")
addon.Panel:Scroll(1000)
check(state.offset <= math.max(0, #state.results - 8), "scrolling stops at the end")
addon.Panel:Scroll(-1000)
check(state.offset == 0, "and at the start")

-- Switching theme re-skins everything, and every widget has a skin.
local before = Theme:Current().id
local other = before == "classic" and "moderndark" or "classic"
Theme:Set(other)
check(Theme:Current().id == other, "switching changes theme: " .. Theme:Current().id)
addon.Panel:Query("iron")
addon.Panel:Choose(1)
Theme:Set(before)
check(Theme:Current().id == before, "and switches back")
local count, missing = Theme:Audit()
check(count > 30 and missing == 0, "every widget is themed: " .. count .. " widgets, " .. missing .. " without a skin")
check(Theme:Set("classic") and Theme:Set("moderndark") and not Theme:Set("nope"), "themes are set by id")

-- Colours come from the theme, never the panel.
local r, g, b = Theme:Color("accent")
check(r > 0.5 and g > 0.5 and b < 0.5, "Modern Dark's accent is brass")
Theme:Set("classic")
r, g, b = Theme:Color("accent")
check(r == 1 and math.abs(g - 0.82) < 0.01 and b == 0, "Classic's accent is Blizzard gold")
Theme:Set("moderndark")

-- Toggling hides and shows.
-- /mz and the minimap button toggle the window: docked, that is the map (the panel goes with it).
-- Our code never opens or closes the map (that taints it): docked, it shows or hides the panel beside the open map,
-- or, with the map closed, stands the panel up on its own until the map opens.
local mapWasShown = WorldMapFrame:IsShown()
ToggleWorldMap = function() error("our code must not toggle the map") end
check(not mapWasShown, "the map starts closed here")
check(addon.Panel:Toggle() == true and state.detached and addon.Panel:GetFrame():IsShown(), "docked with the map closed, toggling stands the panel up by itself")
check(not WorldMapFrame:IsShown(), "and the map stays closed")
check(addon.Panel:Toggle() == false and not state.detached and not addon.Panel:GetFrame():IsShown(), "toggling again puts it away")
addon.Panel:Toggle()
WorldMapFrame._shown = true
WorldMapFrame._hooks.OnShow()
check(not state.detached and addon.Panel:GetFrame():IsShown(), "opening the map takes it back beside the map")
check(addon.Panel:Toggle() == false and not addon.Panel:GetFrame():IsShown() and state.dockedHidden, "with the map open, toggling hides the panel")
check(addon.Options:Get("dockedHidden") == true, "and the hidden panel is saved, so the next login opens the map without it")
check(addon.Panel:Toggle() == true and addon.Panel:GetFrame():IsShown() and not state.dockedHidden, "and shows it again")
check(addon.Options:Get("dockedHidden") == false, "showing it again saves that too")
-- Hidden beside the open map, then the map closed and the panel stood up by itself: opening the map docks it, and keeps it up.
addon.Panel:Toggle()
check(state.dockedHidden, "hidden beside the map")
WorldMapFrame._shown = false
check(addon.Panel:Toggle() == true and state.detached and not state.dockedHidden, "standing it up by itself clears the hidden flag")
state.dockedHidden = true                                  -- as if it had been hidden again some other way
WorldMapFrame._shown = true
WorldMapFrame._hooks.OnShow()
check(not state.detached and addon.Panel:GetFrame():IsShown(), "a panel that was up when the map opened docks and shows, whatever it was before")
WorldMapFrame._shown = false
-- Popped out, it is the panel alone: the map neither opens nor closes it.
addon.Panel:SetDocked(false)
local frame = addon.Panel:GetFrame()
check(frame:IsShown() and state.floatShown, "popping out leaves the window up")
check(addon.Panel:Toggle() == false and not frame:IsShown() and WorldMapFrame:IsShown() == mapWasShown, "popped out, toggling closes the panel and leaves the map be")
WorldMapFrame._hooks.OnShow()
check(not frame:IsShown(), "opening the map doesn't bring a popped-out panel back")
check(addon.Panel:Toggle() == true and frame:IsShown(), "toggling opens it again")
addon.Panel:SetDocked(true)
check(frame:IsShown(), "docking it again shows it with the map")

-- The minimap button.
Minimap = mock()
GetCursorPosition = function() return 0, 0 end
check(addon.MinimapButton:Init() == true and addon.MinimapButton.button, "the minimap button is built")
local mb = addon.MinimapButton
mb.button._parent = Minimap
mb:SyncRing()
check(mb.button.ring:IsShown(), "on the minimap the button has its ring")
mb.button._parent = mock()
mb:SyncRing()
check(not mb.button.ring:IsShown(), "gathered into another addon's bar, the ring goes")
mb.button._parent = Minimap
mb:SyncRing()
check(mb:GetAngle() == 215, "it starts at the default angle")
local x, y = mb.Offset(0, 70, 70, "ROUND")
check(math.abs(x - 75) < 1e-9 and math.abs(y) < 1e-9, "at 0 degrees it sits on the right rim")
x, y = mb.Offset(90, 70, 70, "ROUND")
check(math.abs(x) < 1e-9 and math.abs(y - 75) < 1e-9, "and at 90 on the top")
x, y = mb.Offset(45, 70, 70, "SQUARE")
check(x <= 75 and y <= 75 and x > 60, "a square minimap keeps it within the box")
mb:SetAngle(-90)
check(mb:GetAngle() == 270 and MapzerothRebuildDB.minimapButton.angle == 270, "an angle is kept in the saved variables, 0 to 360")
addon.Panel:SetDocked(false)
addon.Panel:Toggle()                                    -- closed
local open = frame:IsShown()
mb.button._scripts.OnClick(mb.button, "LeftButton")
check(frame:IsShown() ~= open, "left-click toggles the window")
local opened = 0
local realOpen = addon.OptionsPanel.Open
addon.OptionsPanel.Open = function() opened = opened + 1 return true end
mb.button._scripts.OnClick(mb.button, "RightButton")
addon.OptionsPanel.Open = realOpen
check(opened == 1, "right-click opens the settings")
-- The addon compartment lists us only while the button is hidden, so the two never show at once.
local redraws = 0
AddonCompartmentFrame = {
    registeredAddons = {},
    RegisterAddon = function(self, info) table.insert(self.registeredAddons, info) end,
    UpdateDisplay = function() redraws = redraws + 1 end,
}
table.insert(AddonCompartmentFrame.registeredAddons, { text = "Someone else" })
local function inCompartment()
    for _, info in ipairs(AddonCompartmentFrame.registeredAddons) do
        if info.text == addon.L["PANEL_TITLE"] then return true end
    end
    return false
end
mb:SyncCompartment()
check(addon.Options:Get("hideMinimapButton") == false and mb.button:IsShown(), "the button shows by default")
check(not inCompartment(), "and the compartment doesn't list us then")
addon.Options:Set("hideMinimapButton", true)
check(not mb.button:IsShown(), "the Hide Minimap Button setting hides it")
check(inCompartment() and #AddonCompartmentFrame.registeredAddons == 2, "and lists us in the compartment instead")
addon.Options:Set("hideMinimapButton", false)
check(mb.button:IsShown(), "and turning it off brings it back")
check(not inCompartment() and #AddonCompartmentFrame.registeredAddons == 1 and redraws == 1,
    "and takes us out of the compartment, leaving the others")
AddonCompartmentFrame = nil
addon.Panel:SetDocked(true)

-- The map button: built with the panel, shown unless hidden, and its clicks are the minimap button's.
local mapButton = addon.MapButton
check(mapButton.button, "the map button is built when the panel attaches to the map")
check(mapButton.button:IsShown(), "and shows by default")
addon.Options:Set("hideMapButton", true)
check(not mapButton.button:IsShown(), "the Hide Map Button setting hides it")
addon.Options:Set("hideMapButton", false)
check(mapButton.button:IsShown(), "and turning it off brings it back")
do
    local toggles, settings = 0, 0
    local realToggle, realOpen = addon.Panel.Toggle, addon.OptionsPanel.Open
    addon.Panel.Toggle = function() toggles = toggles + 1 end
    addon.OptionsPanel.Open = function() settings = settings + 1 return true end
    mapButton.button._scripts.OnClick(mapButton.button, "LeftButton")
    mapButton.button._scripts.OnClick(mapButton.button, "RightButton")
    addon.Panel.Toggle, addon.OptionsPanel.Open = realToggle, realOpen
    check(toggles == 1 and settings == 1, "left-click shows or hides the panel, right-click opens the settings")
end
-- Where it goes: a rectangle in screen units, top-left of the canvas at (100, 800).
do
    local function rect(l, t, w, h, extra)
        local f = { IsVisible = function() return true end, GetEffectiveScale = function() return 1 end,
            GetLeft = function() return l end, GetTop = function() return t end,
            GetRight = function() return l + w end, GetBottom = function() return t - h end,
            GetWidth = function() return w end, GetNumPoints = function() return 0 end }
        for k, v in pairs(extra or {}) do f[k] = v end
        return f
    end
    local canvas, own = rect(100, 800, 1000, 700), rect(0, 0, 31, 31)
    local Slot = mapButton.Slot
    local x, y = Slot(canvas, {}, own)
    check(x == 6 and y == -6, "an empty corner: ours sits in it")
    local other = rect(106, 794, 24, 24)                          -- another addon's round button in the corner
    x, y = Slot(canvas, { other, canvas, own }, own)
    check(math.abs(x - (118 - 15.5 - 100)) < 1e-9 and y == -(800 - 770 + 2), "under another's button, centred on it: " .. x .. "," .. y)
    local second = rect(108, 766, 20, 20)                         -- one stacked under that
    x, y = Slot(canvas, { second, other }, own)
    check(y == -(800 - 746 + 2), "under the lowest of a stack")
    local dropdown = rect(102, 800, 160, 30)                      -- the floor dropdown: wide, so ours keeps the inset
    x, y = Slot(canvas, { dropdown }, own)
    check(x == 6 and y == -32, "under the floor dropdown, at the corner's inset")
    check(select(2, Slot(canvas, { rect(600, 790, 24, 24), rect(104, 400, 24, 24) }, own)) == -6,
        "buttons away from the corner don't count")
    local hidden = rect(106, 794, 24, 24, { IsVisible = function() return false end })
    check(select(2, Slot(canvas, { hidden }, own)) == -6, "nor hidden ones")
    local follower = rect(106, 794, 24, 24, { GetNumPoints = function() return 1 end, GetPoint = function() return "TOP", own end })
    check(select(2, Slot(canvas, { follower }, own)) == -6, "nor one stacked under ours: no leapfrogging")
    local broken = rect(106, 794, 24, 24, { GetLeft = function() error("forbidden") end })
    check(select(2, Slot(canvas, { broken, other }, own)) == -32, "a frame that errors is skipped")
end

-- Shift-click on a place: it goes into chat (ChatShare.lua), and the route isn't opened.
addon.Panel:Query("ironforge flight")
do
    local shared
    local realShare, realModified = addon.ChatShare.Share, IsModifiedClick
    addon.ChatShare.Share = function(_, entry) shared = entry; return true end
    IsModifiedClick = function(kind) return kind == "CHATLINK" end
    local row
    for _, r in ipairs(addon.Panel.widgets.rows) do
        local entry = state.results[r.index or 0]
        if entry and entry.group == "flight" then row = r break end
    end
    row._scripts.OnClick(row)
    check(shared and shared.group == "flight" and state.view == "list", "shift-click shares the place and stays on the list")
    addon.ChatShare.Share, IsModifiedClick = realShare, realModified
end

-- Route view: no waypoint, a Start button, and choosing does the pricing.
addon.Panel:Query("ironforge flight")
local fm
for i, r in ipairs(state.results) do if r.group == "flight" then fm = i end end
addon.Panel:Choose(fm)
check(state.plan and #state.plan.steps > 0, "choosing plans it now, from where the player stands")

-- Start hands the trip to the navigator, which follows it.
check(not addon.Navigation:IsActive(), "no trip until Start")
addon.Panel:StartRoute()
check(addon.Navigation:IsActive(), "Start begins following the route")
local w = addon.Navigator.widgets
check(w and w.frame._shown, "and the navigator appears")
addon.Navigator:Tick()
local model = addon.Navigation:Model()
check(model and model.step and model.total == #state.plan.steps, "a tick reads the player and produces the current step")
check(w.step._text == model.step.text, "the navigator shows the step: " .. tostring(w.step._text))
check(w.count._text == "Step 1 of " .. model.total or w.count._text:find("Step"), "and where in the trip: " .. tostring(w.count._text))

-- The trip runs on its own clock, so the window can be put away from the panel's button and the trip goes on.
local toggle = addon.Panel.widgets.navToggle
check(toggle._shown and toggle.label._text == addon.L["NAV_HIDE_WINDOW"], "on the trip the panel offers to hide the navigator")
check(w.events._scripts.OnUpdate == addon.Navigator.OnUpdate, "the trip's clock is running")
toggle._scripts.OnClick(toggle)
check(not w.frame._shown and addon.Navigation:IsActive(), "hidden, the trip goes on without its window")
check(toggle.label._text == addon.L["NAV_SHOW_WINDOW"], "and the button offers it back")
local ticks, realTick = 0, addon.Navigator.Tick
addon.Navigator.Tick = function(...) ticks = ticks + 1; return realTick(...) end
w.events._scripts.OnUpdate(w.events, 1)
addon.Navigator.Tick = realTick
check(ticks == 1, "the hidden trip still ticks")
toggle._scripts.OnClick(toggle)
check(w.frame._shown and toggle.label._text == addon.L["NAV_HIDE_WINDOW"], "a second click brings it back")
-- The setting off: a trip starts with the window away (still followed on the map), and the button brings it up.
addon.Options:Set("showNavigator", false)
addon.Navigator:Show()
check(not w.frame._shown and addon.Navigator:IsAway(), "with the setting off a trip starts without its window")
addon.Panel:ShowNavToggle()
check(toggle.label._text == addon.L["NAV_SHOW_WINDOW"], "and the panel offers to show it")
addon.Navigator:ToggleWindow()
check(w.frame._shown, "which brings it up")
addon.Options:Set("showNavigator", true)
check(addon.Panel.widgets.navStop._shown, "on the trip the panel has a Stop too")

-- The trip window: under the panel until the player has moved it, then wherever they left it (kept in the saved
-- variables). (The mock frames have no geometry, so give the two frames some and record where the window is put.)
local nav = addon.Navigator.widgets.frame
local panelFrame = addon.Panel:GetFrame()
local placed
nav.SetPoint = function(self, ...) placed = { ... } end
nav.ClearAllPoints = function() placed = nil end
nav.GetEffectiveScale = function() return 1 end
panelFrame.GetLeft = function() return 400 end
panelFrame.GetBottom = function() return 300 end
panelFrame.GetEffectiveScale = function() return 1 end
MapzerothRebuildDB = MapzerothRebuildDB or {}
MapzerothRebuildDB.navPos = nil
addon.Navigator:Show()
check(placed and placed[1] == "TOPLEFT" and placed[2] == UIParent and placed[3] == "BOTTOMLEFT" and placed[4] == 400 and placed[5] == 296,
    "with nowhere saved it sits just under the panel: " .. tostring(placed and placed[4]) .. ", " .. tostring(placed and placed[5]))
panelFrame.GetEffectiveScale = function() return 0.5 end
addon.Navigator:Show()
check(placed[4] == 200 and placed[5] == 146, "allowing for the panel's scale being different: " .. tostring(placed[4]) .. ", " .. tostring(placed[5]))

nav.GetLeft = function() return 50 end
nav.GetTop = function() return 700 end
nav._scripts.OnDragStop(nav)
check(MapzerothRebuildDB.navPos and MapzerothRebuildDB.navPos.x == 50 and MapzerothRebuildDB.navPos.y == 700, "dragging it saves where it was left")
panelFrame.GetLeft = function() return 900 end             -- the panel has moved elsewhere since
addon.Navigator:Show()
check(placed[4] == 50 and placed[5] == 700, "and from then on it goes there, not under the panel")
MapzerothRebuildDB.navPos = nil

-- Arrived: the window stays up a few seconds, then clears the trip by itself.
local clock = 100
GetTime = function() return clock end
addon.Navigation:Start({ name = "Somewhere" }, { steps = { { method = "walk", fromID = "YOU", nodeID = "TAXI_4", seconds = 5, text = "Walk" } } })
addon.Navigator:Show()
local arrivedModel = { finished = true, total = 1, destination = "Somewhere" }
addon.Navigator:Render(arrivedModel)
check(addon.Navigator.widgets.frame._shown and addon.Navigation:IsActive(), "on arrival the window stays up")
clock = 104
addon.Navigator:Render(arrivedModel)
check(addon.Navigator.widgets.frame._shown and addon.Navigation:IsActive(), "still there a moment later")
clock = 105.5
addon.Navigator:Render(arrivedModel)
check(not addon.Navigator.widgets.frame._shown and not addon.Navigation:IsActive(), "and after five seconds it clears itself")
check(addon.Navigator.widgets.events._scripts.OnUpdate == nil, "with no trip the clock stops")
clock = 200
addon.Navigation:Start({ name = "Again" }, { steps = { { method = "walk", fromID = "YOU", nodeID = "TAXI_4", seconds = 5, text = "Walk" } } })
addon.Navigator:Show()
addon.Navigator:Render(arrivedModel)
check(addon.Navigator.widgets.frame._shown, "a new trip gets its own five seconds")
addon.Navigator:Stop()
GetTime = function() return 100 end

-- An item-use step shows a button set up to use the item (the hearthstone).
local usePlan = { steps = { { method = "hearthstone", fromID = "YOU", nodeID = "TAXI_4", seconds = 25,
    source = { itemID = 6948 }, text = "Use your Hearthstone" } } }
addon.Navigation:Start({ name = "Home" }, usePlan)
addon.Navigator:Show()
check(w.use._attrs and w.use._attrs.type == "item" and w.use._attrs.item == "item:6948", "the button uses the hearthstone item")
check(w.use._shown and not w.bar._shown, "a button, no bar, for an item")
addon.Navigation:Start({ name = "Away" }, { steps = { { method = "teleport", fromID = "YOU", nodeID = "TAXI_4", seconds = 20,
    source = { spellID = 18960 }, text = "Teleport" } } })
addon.Navigator:Show()
check(w.use._attrs.type == "spell" and w.use._attrs.spell == 18960, "a spell step casts the spell")

-- In combat the button isn't reconfigured (secure attributes can't change then).
InCombatLockdown = function() return true end
addon.Navigation:Start({ name = "X" }, usePlan)
addon.Navigator:Show()
check(w.use._attrs.spell == 18960 and w.status._text == "Can't be used in combat", "in combat it leaves the button alone and says so")

-- The window holds a secure button, so in combat the game blocks showing, hiding, placing and scaling it, as here.
local nav = w.frame
for _, name in ipairs({ "Show", "Hide", "SetShown", "ClearAllPoints", "SetScale", "StartMoving" }) do
    local plain = getmetatable(nav).__index(nav, name)
    rawset(nav, name, function(self, ...)
        if InCombatLockdown() then error("ADDON_ACTION_BLOCKED: " .. name, 2) end
        return plain(self, ...)
    end)
end
rawset(nav, "SetAlpha", function(self, a) self._alpha = a end)
addon.Navigator:Stop()
check(nav._shown and nav._alpha ~= 0 and w.step._text == "Closes when combat ends",
    "Stop in combat leaves the window up, never invisible, saying it closes after combat: " .. tostring(w.step._text))
addon.Navigator:ApplyScale()
nav._scripts.OnDragStart(nav)
addon.Navigation:Start({ name = "X" }, usePlan)
addon.Navigator:Show()
check(w.step._text ~= "Closes when combat ends", "a trip started in the same fight shows its step again")
addon.Navigator:ToggleWindow()
check(nav._shown and w.step._text == "Closes when combat ends", "put away in combat: the notice")
addon.Navigator:Tick()
check(w.step._text == "Closes when combat ends", "and the trip's updates leave the notice up")
addon.Navigator:ToggleWindow()
addon.Navigator:Stop()
InCombatLockdown = function() return false end
w.events._scripts.OnEvent(w.events, "PLAYER_REGEN_ENABLED")
check(not nav._shown, "once combat ends it is hidden for real")
InCombatLockdown = function() return true end
addon.Navigation:Start({ name = "X" }, usePlan)
addon.Navigator:Show()
check(not nav._shown, "a trip started in combat with the window hidden waits")
InCombatLockdown = function() return false end
w.events._scripts.OnEvent(w.events, "PLAYER_REGEN_ENABLED")
check(nav._shown and nav._scale ~= nil, "and shows (placed and scaled) once combat ends")

-- A flight shows a bar once flying; arriving shows the end message.
addon.Navigation:Start({ name = "Ironforge" }, { steps = { { method = "taxi", fromID = "TAXI_2", nodeID = "TAXI_6", seconds = 200, text = "Fly" } } })
addon.Navigator:Show()
check(not w.bar._shown, "no bar while waiting to take off")
UnitOnTaxi = function() return true end
addon.Navigator:Tick()
check(w.bar._shown, "a bar once the taxi has left")
UnitOnTaxi = function() return false end
local ironforge = addon.World:GetNode("TAXI_6")
C_Map.GetBestMapForUnit = function() return ironforge.mapID end
C_Map.GetPlayerMapPosition = function() return { GetXY = function() return ironforge.x, ironforge.y end } end
addon.Navigator:Tick()
check(w.step._text == "Destination reached", "landing at the destination ends the trip: " .. tostring(w.step._text))
addon.Navigator:Stop()
check(not addon.Navigation:IsActive() and not w.frame._shown, "Stop clears the trip and closes the navigator")

-- Minimized: on foot the arrow stands in for the window; a step with nothing to point at brings the window back.
local facing = 0
GetPlayerFacing = function() return facing end
C_Map.GetBestMapForUnit = function() return 1453 end
C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.60, 0.60 end } end
local walkPlan = function() return { steps = { { method = "walk", fromID = "YOU", nodeID = "TAXI_2", seconds = 60, text = "Walk" },
    { method = "hearthstone", fromID = "TAXI_2", nodeID = "TAXI_6", seconds = 25, source = { itemID = 6948 }, text = "Use" } } } end
addon.Navigation:Start({ name = "Ironforge" }, walkPlan())
addon.Navigator:Show()
check(nav._shown and w.arrow._shown and w.minimize._shown and not w.mini._shown, "on foot the window has its arrow and a minimize button")
w.minimize._scripts.OnClick(w.minimize)
check(w.mini._shown and not nav._shown, "minimized, only the arrow is left")
check(w.miniArrow._rotation == w.arrow._rotation, "pointing the same way")
facing = 1
addon.Navigator:Point()
check(w.miniArrow._rotation == w.arrow._rotation and w.miniArrow._rotation ~= nil, "and turning with the player between updates")
check(not w.restore._shown, "its button is out of sight")
check(#w.minimize.bars == 1 and #w.restore.bars == 2, "a minus and a plus, drawn in the theme's colour")
local painted
rawset(w.restore.bars[1], "SetVertexColor", function(_, r, g, b) painted = { r, g, b } end)
for _, id in ipairs({ "cartographer", "moderndark" }) do
    Theme:Set(id)
    local r, g, b = Theme:Color("accent")
    check(painted[1] == r and painted[2] == g and painted[3] == b, "repainted with the theme: " .. id)
end
local over = true
rawset(w.mini, "IsMouseOver", function() return over end)
addon.Navigator.OnUpdate(w.events, 0.1)
check(w.restore._shown, "until the cursor is near")
IsMouselooking = function() return true end
addon.Navigator.OnUpdate(w.events, 0.1)
check(not w.restore._shown, "but not while it steers the camera")
IsMouselooking = nil
addon.Navigator:Skip()
check(nav._shown and w.use._shown and not w.mini._shown and not w.minimize._shown, "a hearthstone step brings the window back, with its button")
-- A new trip starts minimized, in combat too (the arrow isn't protected); the window waits for the fight to end.
addon.Navigator:Stop()
check(not nav._shown and not w.mini._shown, "Stop clears both")
InCombatLockdown = function() return true end
addon.Navigation:Start({ name = "Ironforge" }, walkPlan())
addon.Navigator:Show()
check(w.mini._shown and not nav._shown, "minimized is remembered, and the arrow shows in combat")
w.restore._scripts.OnClick(w.restore)
check(not w.mini._shown and not nav._shown, "restored in combat: the window can't show yet")
InCombatLockdown = function() return false end
w.events._scripts.OnEvent(w.events, "PLAYER_REGEN_ENABLED")
check(nav._shown and not w.mini._shown, "and does once it ends")
InCombatLockdown = function() return true end
w.minimize._scripts.OnClick(w.minimize)
check(w.mini._shown and nav._shown and w.step._text == "Walk", "minimized in combat: the arrow at once, the window still working")
InCombatLockdown = function() return false end
addon.Navigator:Tick()
check(w.mini._shown and not nav._shown, "until the first update after the fight")
addon.Navigator:ToggleWindow()
check(not w.mini._shown and not nav._shown, "Hide navigator hides the arrow too")
addon.Navigator:ToggleWindow()
check(w.mini._shown and not nav._shown, "and Show navigator brings the arrow back, still minimized")
-- Dragged by its button: kept from the middle of the screen, whatever the scale; letting go isn't a click.
rawset(UIParent, "GetCenter", function() return 500, 400 end)
rawset(w.mini, "GetCenter", function() return 520, 430 end)
w.restore._scripts.OnMouseDown(w.restore)
w.restore._scripts.OnDragStart(w.restore)
w.restore._scripts.OnDragStop(w.restore)
w.restore._scripts.OnClick(w.restore)
local at, scale = MapzerothRebuildDB.navArrowPos, addon.Options:Get("scale")
check(at and at.x == 520 * scale - 500 and at.y == 430 * scale - 400, "dragging the arrow saves its place")
check(w.mini._shown and MapzerothRebuildDB.navSmall, "without bringing the window back")
w.restore._scripts.OnMouseDown(w.restore)
w.restore._scripts.OnClick(w.restore)
check(nav._shown and not w.mini._shown and not MapzerothRebuildDB.navSmall, "a click does")
addon.Navigator:Stop()
MapzerothRebuildDB.navArrowPos = nil
GetPlayerFacing = nil

-- Classic reads the quest log's own background from the game.
QuestScrollFrame = { Background = { GetAtlas = function() return "questlog-background" end } }
Theme:Set("classic")
local panelFrame = addon.Panel:GetFrame()
check(panelFrame.mzFill._atlas == "questlog-background", "Classic's panel uses the quest log's background: " .. tostring(panelFrame.mzFill._atlas))
QuestScrollFrame = nil
Theme:Set("moderndark")

-- A started route stays on screen: closing and reopening the map shows it again, and the search
-- page only comes back when the trip ends, or the player goes back or searches.
C_Map.GetBestMapForUnit = function() return 1453 end
C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.60, 0.60 end } end
local function startTrip()
    addon.Panel:Query("ironforge flight")
    local index
    for i, r in ipairs(state.results) do if r.group == "flight" then index = i end end
    addon.Panel:Choose(index)
    addon.Panel:StartRoute()
end

startTrip()
check(state.pinned and addon.Navigation:IsActive(), "starting pins the route")
local tripEntry, tripPlan = state.entry, state.plan
WorldMapFrame._hooks.OnShow()                      -- the map closed and opened again
check(state.view == "route" and state.entry == tripEntry and state.plan == tripPlan,
    "reopening the map shows the same route, not the search page")
addon.Navigator:Tick()
check(state.view == "route" and state.pinned, "and it stays while the trip is followed")

-- Going back leaves it; the trip carries on in the navigator, but the panel shows the search page.
addon.Panel:Escape()
check(state.view == "list" and not state.pinned and addon.Navigation:IsActive(), "Back returns to the search page; the trip continues")
WorldMapFrame._hooks.OnShow()
check(state.view == "list", "and it stays there when the map is reopened")

-- Started from a panel up on its own, the panel goes (the navigator is enough), and reopening it shows the trip.
addon.Navigator:Stop()
do
    local frame = addon.Panel:GetFrame()
    local mapShown = WorldMapFrame._shown
    WorldMapFrame._shown = false
    addon.Panel:SetDocked(false)
    check(frame:IsShown(), "popped out, the panel is up")
    startTrip()
    check(not frame:IsShown() and not state.floatShown and addon.Navigation:IsActive(),
        "popped out, Start puts the panel away and the trip goes on")
    tripEntry, tripPlan = state.entry, state.plan
    check(addon.Panel:Toggle() == true and frame:IsShown() and state.view == "route" and state.entry == tripEntry
        and state.plan == tripPlan and state.pinned, "opening it again shows the route in progress, not the search page")
    addon.Panel:Toggle()
    addon.Navigator:Stop()

    -- Docked, but stood up by itself with the map closed: the same.
    addon.Panel:SetDocked(true)
    check(addon.Panel:Toggle() == true and state.detached, "docked with the map closed, the panel stands up by itself")
    startTrip()
    check(not frame:IsShown() and not state.detached and addon.Navigation:IsActive(), "and Start puts it away too")
    tripEntry, tripPlan = state.entry, state.plan
    check(addon.Panel:Toggle() == true and state.view == "route" and state.entry == tripEntry and state.plan == tripPlan,
        "opening it again shows the route in progress")
    addon.Panel:Toggle()
    addon.Navigator:Stop()

    -- Beside the open map it stays: it goes when the map does.
    WorldMapFrame._shown = true
    WorldMapFrame._hooks.OnShow()
    startTrip()
    check(frame:IsShown() and addon.Navigation:IsActive(), "beside the open map, Start leaves the panel up")
    addon.Navigator:Stop()
    WorldMapFrame._shown = mapShown
end

-- Stop returns to the search page, and a search does too.
startTrip()
addon.Navigator:Stop()
check(state.view == "list" and not state.pinned and not addon.Navigation:IsActive(), "Stop ends the trip and shows the search page")
startTrip()
addon.Panel:Query("storm")
check(state.view == "list" and not state.pinned, "searching something else leaves the route")

-- Arriving returns to the search page too.
startTrip()
addon.Panel:OnTripUpdate({ finished = true })
check(state.view == "list" and not state.pinned, "arriving at the destination shows the search page")
WorldMapFrame._hooks.OnShow()
check(state.view == "list", "and reopening the map keeps it there")
addon.Navigator:Stop()

-- A flight to the wrong place: the navigator says where it goes, then plans again on landing.
startTrip()
local oldPlan = state.plan
addon.Navigation:OnTakeTaxi({ "TAXI_8" }, 100)
UnitOnTaxi = function() return true end
addon.Navigator:Tick()
local nav = addon.Navigator.widgets
check(nav.step._text:find("Flying to") and not nav.bar._shown, "flying off the route: the window says where, with no bar: " .. tostring(nav.step._text))
UnitOnTaxi = function() return false end
addon.Navigator:Tick()
check(addon.Navigation:IsActive() and nav.count._text == "Route updated", "on landing the route is planned again and says so: " .. tostring(nav.count._text))
check(state.pinned and state.plan ~= oldPlan and state.plan and #state.plan.steps > 0, "the panel shows the new route")
addon.Navigator:Stop()

-- Knowing where the ticket leaves from, the route is planned again at take-off, with that flight as its first step
-- (Stormwind > Ironforge > Thelsamar on a trip to Ironforge's flight master), so the time left counts it.
startTrip()
oldPlan = state.plan
addon.Navigation:OnTakeTaxi({ "TAXI_6", "TAXI_8" }, GetTime(), "TAXI_2")
UnitOnTaxi = function() return true end
addon.Navigator:Tick()
local first = state.plan and state.plan.steps[1]
check(state.plan ~= oldPlan and first and first.method == "taxi" and first.fromID == "TAXI_2" and first.nodeID == "TAXI_8",
    "taking off off the route plans again at once, starting with that flight: " .. tostring(first and first.nodeID))
check(first and first.via and #first.via == 1, "the flight names the stop it passes through")
local model = addon.Navigation:Model()
check(model and not model.offRoute and model.index == 1 and model.phase == "flying", "the new route is followed in the air at once")
check(nav.count._text == "Route updated", "and says so: " .. tostring(nav.count._text))
local after = 0
for i = 2, #state.plan.steps do after = after + state.plan.steps[i].seconds end
check(model and math.abs(model.remaining - (first.seconds + after)) < 1, "the time left is the flight plus the way on from its landing: " .. tostring(model and model.remaining))
check(#state.plan.steps > 1, "and the way on goes from Thelsamar back to Ironforge")
UnitOnTaxi = function() return false end
addon.Navigator:Stop()

-- The skip button moves the trip on to the next step, wherever the player is.
startTrip()
check(nav.skip._shown, "on the ground the skip button shows")
local stepBefore = addon.Navigation:Model().index
nav.skip._scripts.OnClick()
check(addon.Navigation:Model().index == stepBefore + 1 or addon.Navigation:Model().finished,
    "clicking it moves on a step: " .. tostring(addon.Navigation:Model().index))
check(nav.count._text == ("Step %d of %d"):format(addon.Navigation:Model().index, addon.Navigation:Model().total) or addon.Navigation:Model().finished,
    "and the window shows it at once: " .. tostring(nav.count._text))
addon.Navigator:Stop()

-- The recalculate button plans the rest of the trip again from where the player is, to the same place.
startTrip()
oldPlan = state.plan
local entryBefore = state.entry
check(nav.recalc._shown, "on the ground the recalculate button shows")
nav.recalc._scripts.OnClick()
check(addon.Navigation:IsActive() and nav.count._text == "Route updated", "clicking it plans again and says so: " .. tostring(nav.count._text))
local recalcEntry = state.entry
check(state.pinned and recalcEntry == entryBefore and state.plan ~= oldPlan and #state.plan.steps > 0, "the panel shows the new route to the same place")
UnitOnTaxi = function() return true end
addon.Navigation:Start(state.entry, { steps = { { method = "taxi", fromID = "TAXI_2", nodeID = "TAXI_6", seconds = 200, text = "Fly" } } })
addon.Navigator:Tick()
check(not nav.recalc._shown, "in the air it is hidden")
check(not nav.skip._shown, "and so is the skip button")
UnitOnTaxi = function() return false end
addon.Navigator:Stop()

-- Before anything is typed: an accordion of sections, closed, and nothing priced until one is opened.
maps[1416] = { name = "Alterac Mountains", mapType = 3, parentMapID = 1415 }
maps[1431] = { name = "Duskwood", mapType = 3, parentMapID = 1415 }
maps[1433] = { name = "Redridge Mountains", mapType = 3, parentMapID = 1415 }
addon:ClearNodeNameCache()
WorldMapFrame._hooks.OnShow()
addon.Panel:Query("")
local function headerIndex(id)
    for i, row in ipairs(state.results) do if row.header and row.id == id then return i end end
end
local function pickNamed(name)
    for _, row in ipairs(state.results) do if row.pick and row.name == name then return row end end
end
check(#state.results >= 2, "the empty window shows the accordion's sections")
-- The list fills the panel down to its bottom margin (no big empty area under it while scrolling), without spilling out.
local rowCount = #addon.Panel.widgets.rows
local listBottom = 86 + rowCount * 38
check(listBottom <= 500 - 16 and 500 - 16 - listBottom < 38, "the list fills the panel: " .. rowCount .. " rows end at " .. listBottom)
for _, row in ipairs(state.results) do
    check((row.header and not row.open) or (row.pick and row.action and row.depth == 0),
        "only top tour picks and closed headings: " .. tostring(row.name))
end
check(state.results[1].action == "paste" and state.results[2].header, "the paste pick sits on top, above the headings")
check(not state.priced, "nothing is priced just for opening the window when no top pick wants a time")
-- Hovering a row shows a tooltip for a trainer (Panel.TooltipLines, tests/test_trainer_tooltip.lua); a heading has none.
local tipLines
GameTooltip = { SetOwner = function() end, AddLine = function(_, text) tipLines = (tipLines or 0) + 1 end,
    Show = function() end, Hide = function() end, IsOwned = function() return true end }
local firstRow = addon.Panel.widgets.rows[1]
check(firstRow._hooks.OnEnter and firstRow._hooks.OnLeave, "rows show a tooltip on hover")
firstRow._hooks.OnEnter(firstRow)
firstRow._hooks.OnLeave(firstRow)
check(tipLines and tipLines >= 2, "the paste pick explains itself")
tipLines = nil
local headingRow = addon.Panel.widgets.rows[2]
headingRow._hooks.OnEnter(headingRow)
check(tipLines == nil, "a section heading has no tooltip")
GameTooltip = nil

-- Opening a section prices it, from where the player stands, and lists its items with their times.
local cities = headerIndex("cities")
check(cities, "there is a Cities section")
addon.Panel:Choose(cities)
check(state.priced and state.open.cities and state.results[cities].open, "opening Cities opens it and prices it")
local shown, timed = 0, 0
for _, row in ipairs(state.results) do
    if row.inSection then shown = shown + 1; if row.eta then timed = timed + 1 end end
end
check(shown >= 2 and timed >= 1, "its cities are listed with travel times: " .. shown .. " listed, " .. timed .. " timed")
local firstCity
for _, row in ipairs(state.results) do if row.inSection then firstCity = firstCity or row end end
check(addon.Panel.Subtitle(firstCity) == (firstCity.zone or ""), "under Cities a city says just its zone: " .. tostring(addon.Panel.Subtitle(firstCity)))
local asResult = {}
for k, v in pairs(firstCity) do asResult[k] = v end
asResult.inSection = nil
check(addon.Panel.EtaText(firstCity) ~= "" or firstCity.eta == nil, "an item of an open section shows its time")
check(addon.Panel.EtaText(asResult) == "", "but the same place as a search result shows none, though it was priced")
check(addon.Panel.Subtitle(asResult):find("^City %- ") or addon.Panel.Subtitle(asResult):find("^Town %- "),
    "in a search result it says what it is: " .. addon.Panel.Subtitle(asResult))
-- A book or rank quest found by search says whose it is, not its group's key: "Fishing Quest - Dustwallow Marsh"
-- (the profession is the client's name for it).
local fishing = addon:GetTrainerTypeName("FISHING")
check(addon.Panel.Subtitle({ group = "rankquest", nodeID = "RANKQUEST_FISHING_12919", zone = "Dustwallow Marsh" })
    == fishing .. " Quest - Dustwallow Marsh", "Nat Pagle's search line: "
    .. addon.Panel.Subtitle({ group = "rankquest", nodeID = "RANKQUEST_FISHING_12919", zone = "Dustwallow Marsh" }))
check(addon.Panel.Subtitle({ group = "book", nodeID = "BOOK_FISHING_2626" }) == fishing .. " Book",
    "Old Man Heming's search line: " .. addon.Panel.Subtitle({ group = "book", nodeID = "BOOK_FISHING_2626" }))
check(not addon.Panel.Subtitle({ group = "nosuchgroup" }):find("GROUP_"), "an unnamed group never shows its key")
addon.Panel:Choose(cities)
check(not state.open.cities, "choosing the heading again closes it")

-- A section can hold sections (Modern's "Older content"): opening it shows its inner headings, a step in,
-- and opening one of those shows its places, a step further.
local function place(name) return { name = name, nodeID = "N_" .. name, nodeIDs = { "N_" .. name }, group = "place", kind = "city", zone = "Z" } end
local savedSections, savedOpen = state.sections, state.open
state.sections = { { id = "older", title = "Older", items = {}, children = {
    { id = "expansion5", title = "Pandaria", items = { place("Shrine") } },
    { id = "expansion4", title = "Cataclysm", items = {} },
} } }
state.open = {}
addon.Panel:Query("")
check(#state.results == 1 and state.results[1].count == 1, "a closed parent is one heading counting the places inside")
addon.Panel:Choose(1)
check(#state.results == 3 and state.results[2].header and state.results[2].depth == 1, "opened, its inner headings show, a step in")
addon.Panel:Choose(2)
check(#state.results == 4 and state.results[3].inSection and state.results[3].depth == 2 and state.results[3].name == "Shrine",
    "and opening one shows its places a step further in")
state.sections, state.open = savedSections, savedOpen
addon.Panel:Query("")


-- A character who can't read ley lines has no such pick; a Skyborne does, on top, timed as the window opens.
local nearest = headerIndex("nearest")
check(nearest and state.results[nearest].name == addon.L["SECTION_NEAREST"], "there is a Nearest section")
addon.Panel:Choose(nearest)
local inner = headerIndex("nearest_trainers")
check(inner and state.results[inner].depth == 1 and state.results[inner].name == addon.L["SECTION_NEAREST_TRAINERS"]
    and headerIndex("nearest_vendors") and headerIndex("nearest_other"), "opened, it holds Trainers, Vendors and Other a step in")
addon.Panel:Choose(inner)
check(not pickNamed("Nearest Ley Line"), "no ley line pick for a character who can't read them")
local classRow = pickNamed("Class Trainer")
check(classRow and classRow.depth == 2, "but their class trainer is there, under Trainers")
addon.Panel:Choose(headerIndex("nearest"))
IsPlayerSpell = function(id) return id == 1259705 end       -- Read Ley Line: a Skyborne
SLLCM_GetNodes = function() return {} end                    -- with SLLCM loaded: its nodes are the pick's places
WorldMapFrame._hooks.OnShow()
addon.Panel:Query("")
local leyline = pickNamed("Nearest Ley Line")
check(leyline and leyline.group == "leyline" and not leyline.action and leyline.depth == 0,
    "a Skyborne is offered the nearest ley line on top")
check(not state.priced and leyline.eta == nil, "with no time, so opening the window searched no routes")
SLLCM_GetNodes = nil
IsPlayerSpell = function() return false end

-- A waypoint set on the map is the first pick, on top, and the list follows it being set or cleared (with the map
-- open: the docked window is on screen only then).
WorldMapFrame._shown = true
C_Map.HasUserWaypoint = function() return true end
C_Map.GetUserWaypoint = function() return { uiMapID = 1453, position = { GetXY = function() return 0.4, 0.3 end } } end
addon.Panel:OnWaypointChanged()
local way = pickNamed("Your Waypoint")
check(way and way.dest and way.dest.mapID == 1453 and state.results[1] == way, "a waypoint is the very first row")
C_Map.HasUserWaypoint = function() return false end
addon.Panel:OnWaypointChanged()
check(not pickNamed("Your Waypoint"), "clearing it removes the pick")
C_Map.HasUserWaypoint, C_Map.GetUserWaypoint = nil, nil

-- Set while a route is showing (or a search typed), the waypoint is on the list when it is gone back to; sections that
-- were open stay open.
do
    addon.Panel:Query("")
    addon.Panel:Choose(headerIndex("nearest"))
    check(state.open.nearest, "a section is open")
    addon.Panel:ShowRoute({ name = "Booty Bay", nodeID = "TOWN_BOOTY_BAY" })
    C_Map.HasUserWaypoint = function() return true end
    C_Map.GetUserWaypoint = function() return { uiMapID = 1453, position = { GetXY = function() return 0.4, 0.3 end } } end
    addon.Panel:OnWaypointChanged()
    check(state.view == "route", "the route stays up")
    addon.Panel:Query("")
    check(pickNamed("Your Waypoint") and state.open.nearest, "back on the list: the waypoint is there, and the section still open")

    -- TomTom gives no event: the window looks once a second (RefreshTop), and the pick appears.
    TomTom = { waypoints = { [1453] = { a = { 1453, 0.5, 0.5, title = "A" }, b = { 1453, 0.6, 0.6, title = "B" } } } }
    addon.Panel:RefreshTop()
    check(pickNamed("Your TomTom Waypoints (2)"), "TomTom's waypoints show without reopening the map")
    TomTom.waypoints[1453].c = { 1453, 0.7, 0.7, title = "C" }
    addon.Panel:RefreshTop()
    check(pickNamed("Your TomTom Waypoints (3)"), "and the count follows them")
    TomTom = nil

    -- A waypoint set with the continent map showing is placed on the zone under it.
    local realMapInfo, realWorld, realMapPos, realAt = C_Map.GetMapInfo, C_Map.GetWorldPosFromMapPos, C_Map.GetMapPosFromWorldPos, C_Map.GetMapInfoAtPosition
    C_Map.GetWorldPosFromMapPos = function(id, v) return 0, CreateVector2D(v.x, v.y) end
    C_Map.GetMapPosFromWorldPos = function(_, w, id) return nil, CreateVector2D(w.x, w.y) end
    C_Map.GetMapInfoAtPosition = function(id) if id == 1415 then return { mapID = 1453 } end end
    C_Map.GetUserWaypoint = function() return { uiMapID = 1415, position = { GetXY = function() return 0.41, 0.31 end } } end
    addon.Panel:OnWaypointChanged()
    local placed = pickNamed("Your Waypoint")
    check(placed and placed.dest.mapID == 1453, "a continent-map waypoint lands on the zone under it: " .. tostring(placed and placed.dest.mapID))
    C_Map.GetWorldPosFromMapPos, C_Map.GetMapPosFromWorldPos, C_Map.GetMapInfoAtPosition = realWorld, realMapPos, realAt
    C_Map.HasUserWaypoint, C_Map.GetUserWaypoint = function() return false end, nil
    addon.Panel:OnWaypointChanged()
    C_Map.HasUserWaypoint = nil
    addon.Panel:Query("")
    addon.Panel:Choose(headerIndex("nearest"))          -- closed again, as the tests below expect
end

-- With the window closed, a new waypoint (or quest followed) plans nothing: the window is filled afresh when it opens.
do
    addon.Panel:Query("")
    addon.Panel:Choose(headerIndex("nearest"))
    check(state.open.nearest, "a section is open before the window closes")
    local frame = addon.Panel:GetFrame()
    frame:Hide()
    local built, realBuild = 0, addon.Journey.Build
    addon.Journey.Build = function(...) built = built + 1 return realBuild(...) end
    local keyBefore = state.topKey
    C_Map.HasUserWaypoint = function() return true end
    C_Map.GetUserWaypoint = function() return { uiMapID = 1453, position = { GetXY = function() return 0.45, 0.35 end } } end
    addon.Panel:OnWaypointChanged()
    check(built == 0 and state.topKey == keyBefore, "a closed window searches no routes for a new waypoint: " .. built)
    -- Docked, the window stays "shown" when the map closes (it is the map's child): that is closed too.
    frame:Show()
    local parent = frame._parent
    frame._parent = WorldMapFrame
    WorldMapFrame._shown = false
    addon.Panel:OnWaypointChanged()
    addon.Panel:OnQuestLogUpdate()
    check(built == 0 and state.topKey == keyBefore, "nor does a docked one with the map closed: " .. built)
    WorldMapFrame._shown, frame._parent = true, parent
    addon.Journey.Build = realBuild
    C_Map.HasUserWaypoint, C_Map.GetUserWaypoint = nil, nil
    frame:Show()

    -- TomTom's waypoints are looked at once a second only while the window is on screen.
    local realTimer, tickers = C_Timer, {}
    C_Timer = { NewTicker = function(secs, fn)
        local t = { fn = fn, Cancel = function(self) self.cancelled = true end }
        tickers[#tickers + 1] = t
        return t
    end }
    frame._hooks.OnShow()
    frame._hooks.OnShow()
    check(#tickers == 1 and not tickers[1].cancelled, "on screen: one ticker, however often it shows")
    frame._hooks.OnHide()
    check(tickers[1].cancelled, "off screen: it stops")
    frame._hooks.OnShow()
    check(#tickers == 2 and not tickers[2].cancelled, "and starts again when the window comes back")
    frame._hooks.OnHide()
    C_Timer = realTimer
    addon.Panel:Query("")
    if state.open.nearest then addon.Panel:Choose(headerIndex("nearest")) end
end

-- Picks are one line with no time; chosen, the route is one way or a round trip, as picked on the route itself.
do
    addon.Panel:Query("")
    addon.Panel:Choose(headerIndex("nearest"))
    if not state.open.nearest_trainers then addon.Panel:Choose(headerIndex("nearest_trainers")) end
    local idx
    for i, row in ipairs(state.results) do if row.name == "Class Trainer" then idx = i end end
    local row = state.results[idx]
    check(row and addon.Panel.Subtitle(row) == "" and addon.Panel.EtaText(row) == "", "a pick is one line, with no time")
    addon.Options:Set("roundTrip", false)
    addon.Panel:Choose(idx)
    local w = addon.Panel.widgets
    check(state.view == "route" and w.oneWay._shown and w.roundTrip._shown, "its route offers one way or a round trip")
    check(w.oneWay:GetChecked() and not w.roundTrip:GetChecked() and state.plan and not state.plan.back, "one way to start with")
    w.roundTrip._scripts.OnClick(w.roundTrip)
    check(addon.Options:Get("roundTrip") and w.roundTrip:GetChecked() and not w.oneWay:GetChecked(), "ticking round trip swaps the choice")
    check(state.plan and state.plan.back and state.planned and #state.planned.nodeIDs == 1 and state.planned.backBanned,
        "and plans there and back, to one place, with the abilities each way leaves alone")
    local planned = state.plan
    w.roundTrip._scripts.OnClick(w.roundTrip)
    check(w.roundTrip:GetChecked() and state.plan == planned, "ticking the chosen one again keeps it, without planning again")
    w.oneWay._scripts.OnClick(w.oneWay)
    check(not addon.Options:Get("roundTrip") and state.plan and not state.plan.back and state.planned == nil, "and back to one way")
    -- Forever: safest or fastest walking, a pair where neither ticked is Auto (by level, the default).
    check(w.safest._shown and w.fastest._shown and not w.safest:GetChecked() and not w.fastest:GetChecked()
        and addon.Options:WalkMode() == "auto", "Forever: the route offers safest or fastest, Auto (neither) to start with")
    w.fastest._scripts.OnClick(w.fastest)
    check(addon.Options:Get("routeMode") == "fastest" and addon.Options:WalkMode() == "fastest" and w.fastest:GetChecked()
        and not w.safest:GetChecked() and state.plan, "ticking fastest picks it and plans again")
    w.safest._scripts.OnClick(w.safest)
    check(addon.Options:Get("routeMode") == "safest" and addon.Options:WalkMode() == "safest" and w.safest:GetChecked()
        and not w.fastest:GetChecked(), "ticking safest swaps the choice")
    w.safest._scripts.OnClick(w.safest)
    check(addon.Options:WalkMode() == "auto" and not w.safest:GetChecked() and not w.fastest:GetChecked(),
        "unticking it goes back to Auto")
    addon.Panel:Query("")
    check(not w.oneWay._shown and not w.roundTrip._shown and not w.safest._shown, "the choice goes with the route")
end

-- Searching still works, and lists everything.
addon.Panel:Query("storm")
check(#state.results > 0 and not state.results[1].header, "typing searches as before")
WorldMapFrame._hooks.OnShow()

-- The route is drawn on the world map's canvas, follows the step the trip is on, and is taken down when the
-- route is left. (Frames here record what they are asked to draw.)
local drawn = {}
local realCreateFrame = CreateFrame
CreateFrame = function()
    local f = mock()
    f.GetWidth = function() return 1000 end
    f.GetHeight = function() return 500 end
    f.GetEffectiveScale = function() return 1 end
    f.SetFrameLevel = function(self, level) self._level = level end
    f.CreateLine = function()
        local line = mock()
        line.SetStartPoint = function(self, _, _, x, y) self._from = { x, y } end
        line.SetEndPoint = function(self, _, _, x, y) self._to = { x, y } end
        line.SetThickness = function(self, t) self._thickness = t end
        line.SetVertexColor = function(self, r, g, b, a) self._alpha = a end
        line.SetTexture = function(self, file, wrapH) self._texture, self._wrap = file, wrapH end
        line.SetTexCoord = function(self, left, right) self._u = { left, right } end
        drawn[#drawn + 1] = line
        return line
    end
    return f
end
WorldMapFrame.GetCanvas = function() return mock() end
WorldMapFrame.GetMapID = function() return 1453 end
WorldMapFrame._shown = true
local RouteLines = addon.RouteLines
local function shown()
    local n = 0
    for _, line in ipairs(drawn) do if line._shown then n = n + 1 end end
    return n
end
C_Map.GetBestMapForUnit = function() return 1453 end
C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.60, 0.60 end } end
WorldMapFrame._hooks.OnShow()
-- Looking at a route (chosen and priced) draws nothing: only a trip that has been started does.
addon.Panel:Query("ironforge flight")
local previewIndex
for i, r in ipairs(state.results) do if r.group == "flight" then previewIndex = i end end
addon.Panel:Choose(previewIndex)
check(state.view == "route" and state.plan and shown() > 0 and RouteLines.state.badgesUsed >= 1, "a route that is planned but not started is drawn on the map")
check(addon.MinimapLines.state.plan == nil, "but not on the minimap: that is for the trip being followed")
addon.Panel:Query("")
check(shown() == 0 and RouteLines.state.badgesUsed == 0, "leaving it for the search page takes it down")
addon.Panel:Query("ironforge flight")
addon.Panel:Choose(previewIndex)
check(shown() > 0, "and choosing it again draws it again")
startTrip()
check(shown() > 0 and RouteLines.state.linesUsed * 2 == shown() and RouteLines.state.casingsUsed == RouteLines.state.linesUsed,
    "started, a route is drawn as lines, each on a dark casing: " .. shown())
local tiled, runs = true, 0
for _, line in ipairs(drawn) do
    if line._shown then
        runs = runs + 1
        if not (line._texture and line._texture:find("Media\\Line", 1, true) and line._wrap == "REPEAT" and line._u and line._u[2] > line._u[1]) then
            tiled = false
        end
    end
end
check(tiled, "each a run with its dots or dashes tiled along it from a Media/Line picture")
check(runs <= 2 * 200, "a few runs, not one per dot: " .. runs)
check(RouteLines.state.badgesUsed >= 1, "with a marker for the end (and a small square at each step that starts on the map): " .. RouteLines.state.badgesUsed)

-- The markers stand on a frame over the canvas, pinned to it: the canvas' zoom moves them but doesn't size them
-- (on the canvas they were sized for the zoom of the last redraw, and flashed huge on OpenMap's jumping zoom).
do
    local saved = {}
    for _, k in ipairs({ "frame", "top", "badges", "badgesUsed", "beacon", "beaconAnchor" }) do saved[k] = RouteLines.state[k] end
    local realCreate, realCanvas = CreateFrame, WorldMapFrame.GetCanvas
    local holder = mock()
    holder.GetEffectiveScale = function() return 1 end
    local canvasFrame = mock()
    canvasFrame._parent = holder
    local zoom = 4
    CreateFrame = function(kind, name, parent)
        local f = realCreate(kind, name, parent)
        f._parent = parent
        f.GetEffectiveScale = function(self)
            if self._parent == canvasFrame then return zoom end
            return self._parent and self._parent.GetEffectiveScale and self._parent:GetEffectiveScale() or 1
        end
        f.SetScale = function(self, s) self._scale = s end
        return f
    end
    WorldMapFrame.GetCanvas = function() return canvasFrame end
    RouteLines.state.frame, RouteLines.state.top, RouteLines.state.badges, RouteLines.state.badgesUsed = nil, nil, {}, 0
    RouteLines.state.beacon, RouteLines.state.beaconAnchor = nil, nil
    local wasShown, wasOn = WorldMapFrame._shown, addon.Options:Get("showRouteOnMap")
    WorldMapFrame._shown = true
    addon.Options:Set("showRouteOnMap", true)
    addon.Panel:Query("ironforge flight")
    addon.Panel:Choose(previewIndex)
    RouteLines:Preview(state.plan)
    RouteLines.state.error = nil
    RouteLines:Redraw()
    local top = RouteLines.state.top
    check(top and top ~= RouteLines.state.frame and top._parent == holder, "the markers' frame is over the canvas, on the scroll frame: "
        .. tostring(RouteLines.state.error))
    local badge = RouteLines.state.badges[1]
    check(badge and badge._parent == top and badge._shown, "a marker is on it: " .. RouteLines.state.badgesUsed .. " " .. tostring(state.plan) .. " " .. tostring(badge and badge._parent))
    local before = badge and badge._scale
    zoom = 0.5
    RouteLines:Redraw()
    check(badge and badge._scale == before, "its size doesn't follow the canvas zoom: " .. tostring(before) .. " then " .. tostring(badge and badge._scale))
    addon.Panel:Query("")
    RouteLines:Preview(nil)
    WorldMapFrame._shown = wasShown
    addon.Options:Set("showRouteOnMap", wasOn)
    CreateFrame, WorldMapFrame.GetCanvas = realCreate, realCanvas
    for k, v in pairs(saved) do RouteLines.state[k] = v end
end
local inside = true
for _, line in ipairs(drawn) do
    if line._shown and not (line._from[1] >= 0 and line._from[1] <= 1000 and line._from[2] <= 0 and line._from[2] >= -500) then inside = false end
end
check(inside, "all of it on the canvas")
local faded = 0
for _, line in ipairs(drawn) do if line._shown and line._alpha and line._alpha < 1 and line._alpha > 0.2 then faded = faded + 1 end end
RouteLines:SetCurrent(2)
check(shown() > 0, "moving on to the next step redraws it")
check(RouteLines.state.error == nil, "drawn without an error: " .. tostring(RouteLines.state.error))
RouteLines:SetCurrent(1)                       -- the trip's one step (a flight: dashes)
check(#RouteLines.state.marching > 0 and RouteLines.state.frame._scripts.OnUpdate == RouteLines.March,
      "the step being followed marches: " .. #RouteLines.state.marching)
check(RouteLines.state.beacon and RouteLines.state.beacon._shown, "with a beacon where it ends")
local march = RouteLines.state.marching[1]
RouteLines.March(nil, 0.5)
check(march[1]._u[1] < march[2], "its pattern moves on toward the end")
addon.Theme.motionOff = function() return true end
RouteLines:Redraw()
check(#RouteLines.state.marching == 0 and RouteLines.state.frame._scripts.OnUpdate == nil and RouteLines.state.beacon._shown,
      "with motion off it stands still, the beacon still shown")
addon.Theme.motionOff = nil
-- The trip moves on with the map closed: opening it again on the same map (no map change) draws the route.
WorldMapFrame._shown = false
RouteLines:SetCurrent(2)
WorldMapFrame._shown = true
WorldMapFrame._hooks.OnShow()
check(shown() > 0, "opening the map draws the step the trip moved on to while it was closed")
-- Walking the step being followed takes the part behind the player off the map (the canvas is 1000 x 500).
do
    local tripPlan, tripStep = RouteLines.state.plan, RouteLines.state.current
    local realPos = C_Map.GetPlayerMapPosition
    local walkPlan = { steps = { { method = "walk", seconds = 60, text = "Walk",
        path = { { mapID = 1453, x = 0.5, y = 0.5 }, { mapID = 1453, x = 0.5, y = 0.4 } } } } }
    local function start()
        local first
        for _, line in ipairs(drawn) do
            if line._shown and line._from and (not first or line._from[2] < first) then first = line._from[2] end
        end
        return first
    end
    C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end
    RouteLines:Follow(walkPlan, 1)
    check(start() and math.abs(start() + 250) < 1, "at the start of a walk the whole step is drawn: " .. tostring(start()))
    C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.45 end } end
    local pulse, stops, playing = RouteLines.state.beacon.pulse, 0, true
    pulse.IsPlaying = function() return playing end
    pulse.Play = function() playing = true end
    pulse.Stop = function() stops, playing = stops + 1, false end
    RouteLines:Follow(walkPlan, 1)              -- the navigator's next update: the same step
    check(start() and math.abs(start() + 225) < 1, "half way along, it starts where the player is: " .. tostring(start()))
    check(RouteLines.state.beacon._shown and stops == 0, "the beacon carries on without starting its swell again")
    -- Those redraws, and a zoom's, reuse the plan's pieces on this map rather than working them out again.
    local worked, realPieces = 0, addon.MapRoute.Pieces
    addon.MapRoute.Pieces = function(...) worked = worked + 1 return realPieces(...) end
    RouteLines:Follow(walkPlan, 1)
    RouteLines:Redraw(true)
    check(worked == 0, "the same plan on the same map: its pieces are kept: " .. worked)
    RouteLines:Follow(tripPlan, tripStep)
    check(worked == 1, "another plan: worked out afresh: " .. worked)
    addon.MapRoute.Pieces = realPieces
    RouteLines:Follow(walkPlan, 1)
    C_Map.GetPlayerMapPosition = realPos
    RouteLines:Follow(tripPlan, tripStep)
end
-- OpenMap stitches every zone into one map over Blizzard's: the route goes above its art, and a point on the zone
-- beside the one underneath is placed through its API rather than left out.
do
    local tripPlan, tripStep = RouteLines.state.plan, RouteLines.state.current
    local realWorld = C_Map.GetWorldPosFromMapPos
    C_Map.GetWorldPosFromMapPos = function(_, v) return 0, CreateVector2D(v.x, v.y) end
    local stitched, asked, callbacks = true, 0, {}
    OpenMapAPI = { major = 1, version = 4, IsStitched = function() return stitched end,
        ArtTopLevel = function() return 2100 end,
        CanvasFromWorldPos = function(_, x, y) asked = asked + 1 return x, y end,
        RegisterCallback = function(owner, event, fn) callbacks[event] = fn end }
    local plan = { steps = { { method = "taxi", seconds = 60, text = "Fly",
        path = { { mapID = 1453, x = 0.5, y = 0.5 }, { mapID = 1429, x = 0.9, y = 0.2 } } } } }
    RouteLines:Follow(plan, 1)
    check(asked > 0 and shown() > 0, "stitched, a step onto the next zone is drawn: " .. asked .. ", " .. shown())
    check(RouteLines.state.frame._level == 2102, "above OpenMap's art: " .. tostring(RouteLines.state.frame._level))
    check(callbacks.OpenMap_StitchedChanged, "and told when OpenMap stops or starts stitching")
    stitched = false
    callbacks.OpenMap_StitchedChanged("OpenMap_StitchedChanged", false)
    check(shown() == 0 and RouteLines.state.frame._level < 2100, "Blizzard's map again: placed as before (that zone is off this map)")
    OpenMapAPI, C_Map.GetWorldPosFromMapPos = nil, realWorld
    RouteLines:Follow(tripPlan, tripStep)
end
addon.Options:Set("showRouteOnMap", false)
check(shown() == 0, "switched off in the settings, the route leaves the map")
addon.Options:Set("showRouteOnMap", true)
check(shown() > 0, "and comes back when it is switched on")
-- The map's own art (its detail layers and explored-area overlays) hides anything under it, so the route goes just above.
local art = {}
art[{ GetFrameLevel = function() return 7 end }] = true
art[{ GetFrameLevel = function() return 12 end }] = true
WorldMapFrame.detailLayerPool = { EnumerateActive = function() return pairs(art) end }
WorldMapFrame.pinPools = {
    MapExplorationPinTemplate = { EnumerateActive = function() return pairs({ [{ GetFrameLevel = function() return 20 end }] = true }) end },
    QuestPinTemplate = { EnumerateActive = function() return pairs({ [{ GetFrameLevel = function() return 500 end }] = true }) end },
}
RouteLines:Redraw()
check(RouteLines.state.frame._level == 21, "above the highest art layer (the exploration overlays) but not above the points of interest: " .. tostring(RouteLines.state.frame._level))
WorldMapFrame.detailLayerPool, WorldMapFrame.pinPools = nil, nil
addon.Panel:Query("storm")
check(shown() > 0, "going back to the search page doesn't take it down: the trip goes on")
addon.Navigator:Stop()
check(shown() == 0 and RouteLines.state.badgesUsed == 0, "stopping the trip takes the lines down")

-- A failure while drawing never reaches the map.
startTrip()
check(shown() > 0, "drawn again for a new route")
WorldMapFrame.GetMapID = function() error("the map isn't ready") end
local ok = pcall(function() RouteLines:Redraw() end)
check(ok and shown() == 0 and RouteLines.state.error, "an error while drawing is caught and leaves it undrawn: " .. tostring(RouteLines.state.error))
WorldMapFrame.GetMapID = function() return 1453 end
-- A continent or the world map shows far more ground: lines and markers are drawn smaller there.
local realInfo = C_Map.GetMapInfo
C_Map.GetMapInfo = function(id) return ({ [1453] = { mapType = 3 }, [13] = { mapType = 2 }, [947] = { mapType = 1 } })[id] end
check(RouteLines.ShrinkFor(1453) == 1 and RouteLines.ShrinkFor(13) < 1 and RouteLines.ShrinkFor(947) < RouteLines.ShrinkFor(13)
    and RouteLines.ShrinkFor(99999) == 1, "full size on a zone, smaller on a continent, smallest on the world map")
check(RouteLines.PICTURE.step[1]:find("^Interface\\AddOns\\[^\\]+\\Media\\Step$") ~= nil,
    "the marker pictures' paths have their backslashes: " .. RouteLines.PICTURE.step[1])
check(select(2, RouteLines.ShrinkFor(947)) and not select(2, RouteLines.ShrinkFor(13)), "and the world map's lines have no casing")
-- A holiday route (plan.holiday): its stops and last stop are the holiday's picture, its lines the holiday's colours.
do
    local function tex() return { SetTexture = function(self, p) self.path = p end, ClearAllPoints = function() end,
        SetAllPoints = function() end, SetVertexColor = function(self, r, g, b) self.rgb = { r, g, b } end } end
    local function dressed(kind, holiday)
        local badge = { fill = tex(), ring = tex(), SetSize = function(self, w) self.size = w end }
        RouteLines.StyleBadge(badge, { kind = kind, step = 1, x = 0, y = 0 }, nil, holiday)
        return badge
    end
    check(dressed("stop").fill.path:find("Stop$") and dressed("stop", "hallows_end").fill.path:find("Bucket$")
        and dressed("dest", "hallows_end").ring.path:find("BucketEdge$"), "a Hallow's End route's stops are buckets")
    check(dressed("step", "hallows_end").fill.path:find("Step$"), "its step dots stay dots")
    check(dressed("stop", "no_such_holiday").fill.path:find("Stop$"), "a holiday with no picture of its own keeps the square")
    local plain, orange = { addon.Theme:MapColor("foot") }, { addon.Theme:MapColor("foot", "hallows_end") }
    check(plain[1] ~= orange[1] or plain[2] ~= orange[2], "and its lines are the holiday's colour")
    check(select(1, addon.Theme:MapColor("ability", "hallows_end")) == select(1, addon.Theme:MapColor("ability")),
        "teleports keep the theme's colour")
end
C_Map.GetMapInfo = realInfo
addon.Navigator:Stop()
CreateFrame = realCreateFrame

-- The main window has no theme button any more: the theme is a setting.
check(addon.Panel.UpdateThemeLabel == nil, "the panel has no theme button to update")

-- The settings page: registered with the game's Settings window, showing and changing the settings.
local registeredFrame, openedID
local subPages = {}                 -- name -> { parent, frame }, for each page filed under ours
Settings = {
    RegisterCanvasLayoutCategory = function(frame, name) registeredFrame = frame; return { GetID = function() return 42 end } end,
    RegisterCanvasLayoutSubcategory = function(parent, frame, name) subPages[name] = { parent = parent, frame = frame } end,
    RegisterAddOnCategory = function() end,
    OpenToCategory = function(id) openedID = id end,
}
local Options = addon.Options
Options:Reset()
check(addon.OptionsPanel:Register() and registeredFrame.name == "Mapzeroth", "the page registers with the Settings window as Mapzeroth")
local pw = addon.OptionsPanel.widgets
addon.OptionsPanel:Sync()
check(pw.tax.slider._value == 10 and pw.tax.value._text == "10 s", "it shows the loading screen time: " .. tostring(pw.tax.value._text))
check(pw.scale.slider._value == 1 and pw.scale.value._text == "100%", "and the scale: " .. tostring(pw.scale.value._text))
check(pw.theme.button.label._text:find("Modern Dark", 1, true), "and the theme: " .. tostring(pw.theme.button.label._text))
check(pw.assumeFlights.button.label._text:find("Off", 1, true), "on Forever, flight points aren't assumed found by default: " .. tostring(pw.assumeFlights.button.label._text))
pw.assumeFlights:Select(true)
check(Options:Get("assumeFlightsFound") == true and pw.assumeFlights.button.label._text:find("On", 1, true), "and the dropdown turns it on")
pw.assumeFlights:Select(false)

-- The main page is in sections, each row under the last; no ley line sharing page since SLLCM 1.7.3.
check(next(subPages) ~= nil and subPages["Ley line sharing"] == nil and addon.OptionsPanel.sharingFrame == nil,
      "no Ley line sharing page")
check(pw.showNavigator and pw.dropTomTom and pw.hideMinimap, "every main-page setting is built")
-- Forever's mage teleports use up a rune: the least saving to spend one, beside the longest cooldown.
check(pw.reagentSaving and pw.reagentSaving.value._text == "2m 00s", "Forever: the reagent saving row shows 2 minutes: "
    .. tostring(pw.reagentSaving and pw.reagentSaving.value._text))
check(pw.reagentSaving.format(45) == "45 s" and pw.reagentSaving.format(300) == "5m 00s", "under a minute in seconds, else minutes")

-- A disabled dropdown row loses its arrow and stays shut.
local row = pw.assumeFlights
check(row.button.label._text:find("  v$") ~= nil, "a dropdown row has its arrow: " .. tostring(row.button.label._text))
row:SetEnabled(false)
check(row.disabled and not row.button.label._text:find("  v$") and not row.menu._shown, "a disabled dropdown loses its arrow and stays shut")
row:SetEnabled(true)
check(row.button.label._text:find("  v$") ~= nil, "and gets it back")

-- The "About" page, filed under ours: the Discord button (Discord's colours and logo in any theme) offers the invite to
-- copy, nothing to dismiss; then the author's other addons for this client (the shared AboutPage.lua's list), each
-- with what it does and its address to copy.
do
    local about = subPages[addon.L["OPT_ABOUT_TITLE"]]
    check(about and about.parent:GetID() == 42 and about.frame == addon.OptionsPanel.aboutFrame, "an About page is registered under Mapzeroth's")
    check(pw.discord.label:GetText() == "Discord" and pw.discord.logo._texture:find("Media\\Discord", 1, true), "a Discord button with its logo")
    pw.discord._scripts.OnClick()
    check(addon.LinkPopup:IsShown() and addon.LinkPopup.widgets.box:GetText() == "https://discord.gg/KkcnJPQQ5M", "the Discord button offers the invite")
    check(addon.LinkPopup.widgets.title:GetText() == "Mapzeroth on Discord" and not addon.LinkPopup.widgets.hide._shown, "under its own title, no \"don't show again\"")
    addon.LinkPopup:Hide()

    local ids = {}
    for _, row in ipairs(pw.others) do ids[#ids + 1] = row.id end
    check(table.concat(ids, ",") == "sllcm,greyquestsmatter", "on Forever it lists SLLCM and Grey Quests Matter, not itself: " .. table.concat(ids, ","))
    local sllcm = pw.others[1]
    check((sllcm.link:GetText() or "") == "", "the address boxes stay empty until the page is shown")
    about.frame._scripts.OnShow()
    check(sllcm.notes:GetText() == addon.L["ABOUT_NOTES_SLLCM"] and sllcm.link:GetText() == "https://www.curseforge.com/wow/addons/sllcm",
        "with what it does and its CurseForge address")
    sllcm.link._scripts.OnTextChanged(sllcm.link, true)
    check(sllcm.link:GetText() == "https://www.curseforge.com/wow/addons/sllcm", "which can't be edited")
end

-- The page scrolls when the Settings window is shorter than the settings, and doesn't when they fit.
do
    local sc = pw.scroll
    sc.frame.GetHeight = function() return 500 end
    sc.frame.GetWidth = function() return 700 end
    local lo, hi
    sc.bar.SetMinMaxValues = function(_, a, b) lo, hi = a, b end
    sc.fit()
    check(lo == 0 and hi and hi > 0 and sc.bar._shown, "a short window gets a scroll bar: " .. tostring(hi))
    sc.frame.GetHeight = function() return 4000 end
    sc.fit()
    check(hi == 0 and not sc.bar._shown, "a tall one doesn't")
    check(pw.stepMarkers.menu._shown == false, "and the dropdown lists start closed")
end

pw.tax.slider._scripts.OnValueChanged(pw.tax.slider, 15, true)
check(Options:Get("loadingScreenTax") == 15 and pw.tax.value._text == "15 s", "moving the loading screen slider changes the setting")
pw.scale.slider._scripts.OnValueChanged(pw.scale.slider, 1.2, true)
check(math.abs(Options:Get("scale") - 1.2) < 1e-9 and pw.scale.value._text == "120%", "moving the scale slider changes it")
check(math.abs(addon.Panel:GetFrame()._scale - 1.2) < 1e-9, "the panel resizes with it")
check(math.abs(addon.Navigator.widgets.frame._scale - 1.2) < 1e-9, "and so does the trip window")

pw.theme:Select("classic")
check(Theme:Current().id == "classic" and Options:Get("theme") == "classic", "choosing a theme in the dropdown applies it")
check(pw.theme.menu._shown == false, "and closes the list")

registeredFrame.OnDefault()
check(Options:Get("loadingScreenTax") == 10 and Options:Get("scale") == 1 and Theme:Current().id == "moderndark", "the Defaults button restores everything")
check(pw.tax.value._text == "10 s", "and the page shows it")
check(addon.OptionsPanel:Open() and openedID == 42, "/mapzeroth settings opens the page")

-- The "Picker" page, filed under ours: a checkbox per pick, ticked until turned off.
do
    local picks = subPages[addon.L["OPT_PICKS_TITLE"]]
    local subFrame = picks and picks.frame
    check(picks and picks.parent:GetID() == 42 and subFrame.name == addon.L["OPT_PICKS_TITLE"],
        "a Picker page is registered under Mapzeroth's")
    local checks = {}
    for _, c in ipairs(pw.picks) do checks[c.key] = c end
    check(checks.waypoint and checks.class and checks.paste and checks.weapon, "it has a checkbox for the picks")
    check(checks.class:GetChecked() and checks.class.tick._shown, "each starts ticked")
    checks.class._scripts.OnClick(checks.class)
    check(not Options:ShowsPick("class") and not checks.class.tick._shown, "clicking one turns that pick off")
    subFrame.OnDefault()
    check(Options:ShowsPick("class") and checks.class:GetChecked(), "and Defaults turns it back on")
end

-- Two on/off settings: the route on the map and on the minimap.
check(pw.routeMap.button.label._text:find("On", 1, true) and pw.routeMinimap.button.label._text:find("On", 1, true), "both route settings show On by default")
pw.routeMap:Select(false)
check(Options:Get("showRouteOnMap") == false and pw.routeMap.button.label._text:find("Off", 1, true), "choosing Off for the map turns it off")
pw.routeMinimap:Select(false)
check(Options:Get("showRouteOnMinimap") == false, "and the same for the minimap")
registeredFrame.OnDefault()
check(Options:Get("showRouteOnMap") == true and Options:Get("showRouteOnMinimap") == true and pw.routeMap.button.label._text:find("On", 1, true),
    "the Defaults button turns both back on")
check(pw.routeMinimap.row.tip ~= "This client's minimap can't show the route." or not addon.MinimapLines:IsAvailable(),
    "the minimap row only says it can't when the client can't")
Options:Reset()
-- What a setting does is its row's tooltip, not text on the page: hovering the label or the control shows it.
do
    local shown = {}
    GameTooltip = { SetOwner = function() end, AddLine = function(_, text) shown[#shown + 1] = text end,
                    Show = function() end, Hide = function() end, IsOwned = function() return true end }
    local row = pw.avoidTram.row
    row.area._scripts.OnEnter(row.area)
    check(shown[1] == addon.L["OPT_AVOID_TRAM"] and shown[2] == addon.L["OPT_AVOID_TRAM_DESC"], "hovering a row's label shows what it does")
    shown = {}
    pw.tax.slider._hooks.OnEnter(pw.tax.slider)
    check(shown[2] == addon.L["OPT_TAX_DESC"], "and so does hovering a slider")
    GameTooltip = nil
end

-- On foot the navigator shows an arrow that turns to the destination.
addon.Navigation:Start({ name = "Stormwind" }, { steps = { { method = "walk", fromID = "YOU", nodeID = "TAXI_2", seconds = 60, text = "Walk to the flight master" } } })
local target = addon.World:GetNode("TAXI_2")
C_Map.GetBestMapForUnit = function() return target.mapID end
C_Map.GetPlayerMapPosition = function() return { GetXY = function() return target.x, target.y + 0.1 end } end
GetPlayerFacing = function() return math.pi / 2 end          -- facing west, the flight master is north of the player
addon.Navigator:Show()
local nw = addon.Navigator.widgets
check(nw.arrow._shown and math.abs(nw.arrow._rotation + math.pi / 2) < 1e-6, "the arrow points 90 degrees to the right: " .. tostring(nw.arrow._rotation))
check(nw.arrow._texture and nw.arrow._texture:find("Media\\Arrow", 1, true), "and uses our own arrow picture: " .. tostring(nw.arrow._texture))
-- Between updates the arrow turns (and the yards count down) as the player does, without moving the trip on.
GetPlayerFacing = function() return 0 end                    -- now facing north, straight at it
addon.Navigator:Point()
check(math.abs(nw.arrow._rotation) < 1e-6, "turning to face it points the arrow straight ahead, between updates: " .. tostring(nw.arrow._rotation))
check(nw.status._text and nw.status._text:find("%d"), "and the distance is shown: " .. tostring(nw.status._text))
GetPlayerFacing = nil
addon.Navigator:Tick()
check(not nw.arrow._shown, "without a facing there is no arrow")
addon.Navigator:Stop()

-- Finding 13: every method has one entry in addon.METHODS, and every theme colours every style it can give.
do
    local styles = {}
    for method, m in pairs(addon.METHODS) do
        check(m.kind and m.style and m.screens, "method " .. method .. " has a kind, a style and a screen count")
        styles[m.style] = true
    end
    check(addon:Method("nonsense") == addon.METHODS.walk, "an unknown method is taken as walk")
    local saved = Theme:Current().id
    for _, id in ipairs(Theme:List()) do
        Theme:Set(id)
        for style in pairs(styles) do
            check(Theme:Current().styles[style], id .. " has a colour for style " .. style)
        end
        local r, g, b = Theme:MethodColor("zeppelin")
        local r2, g2, b2 = Theme:StyleColor("boat")
        check(r == r2 and g == g2 and b == b2, id .. ": a zeppelin takes the boat colour")
    end
    Theme:Set(saved)
end

-- Without Skyborne Ley Line & Convergence Marker, a Skyborne's ley line row points to it: choosing it offers the
-- address to copy, and "Don't show this again" takes the row away. With SLLCM it is the pick.
do
    local realSpell = IsPlayerSpell
    IsPlayerSpell = function(id) return id == 1259705 end
    addon.Options:Set("hideSllcmHint", false)
    WorldMapFrame._hooks.OnShow()
    addon.Panel:Query("")
    local row = pickNamed("Nearest Ley Line")
    check(row and row.action == "sllcm", "without SLLCM the row points to it")
    local lines = addon.Panel.TooltipLines(row, addon:GetPlayerContext())
    check(lines and lines[2][1]:find("Skyborne Ley Line & Convergence Marker", 1, true), "its tooltip says it needs the addon: " .. tostring(lines and lines[2][1]))
    local function rowIndex()
        for i, r in ipairs(state.results) do if r.pick and r.name == "Nearest Ley Line" then return i end end
    end
    addon.Panel:Choose(rowIndex())
    local popup = addon.LinkPopup.widgets
    check(addon.LinkPopup:IsShown() and popup.box:GetText() == "https://www.curseforge.com/wow/addons/sllcm", "choosing it offers the address to copy")
    check(popup.title:GetText() == "Skyborne Ley Line & Convergence Marker" and popup.hide:IsShown(), "under the addon's name, with a way to dismiss it")
    check(state.view == "list", "and doesn't plan a route")
    popup.box._scripts.OnTextChanged(popup.box, true)
    check(popup.box:GetText() == "https://www.curseforge.com/wow/addons/sllcm", "the address can't be edited")
    popup.close._scripts.OnClick()
    check(not addon.LinkPopup:IsShown() and pickNamed("Nearest Ley Line") and not addon.Options:Get("hideSllcmHint"), "Close puts it away and the row stays")
    addon.Panel:Choose(rowIndex())
    popup.hide._scripts.OnClick()
    check(not addon.LinkPopup:IsShown() and addon.Options:Get("hideSllcmHint") == true, "Don't show again closes it and saves that")
    check(not pickNamed("Nearest Ley Line"), "and the row goes from the list at once")
    WorldMapFrame._hooks.OnShow()
    addon.Panel:Query("")
    check(not pickNamed("Nearest Ley Line"), "and stays away")
    addon.LeyNodes.forceHint = true
    WorldMapFrame._hooks.OnShow()
    addon.Panel:Query("")
    check(pickNamed("Nearest Ley Line") and pickNamed("Nearest Ley Line").action == "sllcm", "unless the dev switch asks for it")
    addon.LeyNodes.forceHint = nil
    addon.Options:Set("hideSllcmHint", false)
    IsPlayerSpell = realSpell
    WorldMapFrame._hooks.OnShow()
    addon.Panel:Query("")
end

-- Tours from the panel (MultiRoute.lua): the last pick opens a box in the list to paste /way lines into, and Route plans the
-- quickest way through them on the panel; with TomTom loaded and waypoints set, a pick routes through those.
do
    maps[1429] = maps[1429] or { name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }
    C_Map.GetBestMapForUnit = function() return 1429 end
    C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.65 end } end
    local state = addon.Panel:GetState()
    local function pickRow(action)
        addon.Panel:Refresh()
        addon.Panel:Query("")
        local function find()
            for i, entry in ipairs(state.results) do if entry.action == action then return i end end
        end
        return find()
    end

    local paste = pickRow("paste")
    check(paste and state.results[paste].name == addon.L["PICK_PASTE"], "the pick to paste coordinates is listed")
    local box = addon.Panel.widgets
    check(not box.paste._shown, "the paste box is closed until the pick is chosen")
    addon.Panel:Choose(paste)
    check(box.paste._shown, "choosing it opens the box in the list, under the pick")
    local spacers = 0
    for i = paste + 1, #state.results do if state.results[i].spacer then spacers = spacers + 1 else break end end
    check(spacers > 0 and state.results[paste + spacers + 1] and not state.results[paste + spacers + 1].spacer,
        "the box takes rows of its own, and the rest of the list follows it")
    addon.Panel:Choose(paste)
    check(not box.paste._shown, "choosing the pick again closes it")
    addon.Panel:Choose(paste)

    addon.Panel:RoutePasted("nothing to see here")
    check(box.paste._shown and box.pasteStatus:GetText() == addon.L["PASTE_NONE"], "text with no coordinates says so and the box stays open")
    check(not box.pasteInOrder._shown, "the status takes the In Order box's place")
    box.pasteArea.edit._scripts.OnTextChanged(box.pasteArea.edit)
    check(box.pasteInOrder._shown and not box.pasteInOrder:GetChecked(), "until the text changes; unticked to start with")
    box.pasteInOrder._scripts.OnClick(box.pasteInOrder)
    check(addon.Options:Get("tourInOrder") == true, "ticking In Order on the paste box is kept for the tour")

    addon.Panel:RoutePasted("/way #1429 41.7 65.6 Goldshire Inn\n/way Elwynn Forest 24.2 74.0 Westbrook\n/way 84 69 Eastvale\nnot a line")
    check(not box.paste._shown and state.view == "route", "Route plans the tour on the panel")
    check(state.entry and state.entry.stops and #state.entry.stops == 3, "and the tour's three stops are on the panel (a zone's name and the player's own map read too)")
    check(state.plan and state.plan.legs and #state.plan.legs + #state.plan.dropped == 3, "planned, every stop a leg or named as unreachable")
    check(addon.Panel.widgets.routeTotal._text:find(addon.L["ROUTE_TOUR_TOTAL"]:format(#state.plan.legs, ""):sub(1, 6), 1, true),
        "the total counts the stops: " .. tostring(addon.Panel.widgets.routeTotal._text))
    check(addon.Panel.widgets.routeHint._text:find(addon.L["ROUTE_TOUR_UNREAD"]:format(1), 1, true), "and the unreadable line is mentioned: " .. tostring(addon.Panel.widgets.routeHint._text))
    check(state.entry.inOrder == true and box.inOrder._shown and box.inOrder:GetChecked(), "planned in order the first time, the route's box ticked")
    local inOrder = true
    for i, leg in ipairs(state.plan.legs) do if leg.stop ~= state.entry.stops[i] then inOrder = false end end
    check(inOrder, "its legs follow the stops as pasted")
    addon.Panel:SetTourInOrder(false)
    check(state.entry.inOrder == false and addon.Options:Get("tourInOrder") == false and state.plan, "unticked on the route: planned again in the quickest order")
    addon.Panel:Query("")
    check(not box.paste._shown, "back on the list, the box is closed again")

    -- TomTom: no pick without waypoints, one with them.
    TomTom = { waypoints = {} }
    check(not pickRow("tomtom"), "TomTom with no waypoints has no pick")
    TomTom = { waypoints = { [1429] = {
        a = { 1429, 0.417, 0.656, title = "Goldshire Inn" },
        b = { 1429, 0.84, 0.69, title = "Eastvale" },
    } } }
    local tomtom = pickRow("tomtom")
    check(tomtom and state.results[tomtom].name == addon.L["PICK_TOMTOM"]:format(2), "with two waypoints, a pick for them")
    addon.Panel:Choose(tomtom)
    check(state.view == "stops" and state.stops and #state.stops.points == 2 and not state.plan,
        "choosing it lists the waypoints to pick from, nothing planned yet")
    check(box.stopsInOrder._shown and not box.stopsInOrder:GetChecked(), "with the In Order box, before anything is planned")
    check(box.stopRows[1]._shown and box.stopRows[2]._shown and not box.stopRows[3]._shown
        and box.stopRows[1]:GetChecked() and box.stopRows[2]:GetChecked(), "one ticked row each")
    check(box.stopsGo.label:GetText() == addon.L["STOPS_ROUTE"]:format(2) and box.stopsAll.label:GetText() == addon.L["STOPS_NONE"],
        "Route counts them, and the toggle offers None")
    addon.Panel:SetAllStops(false)
    check(not box.stopRows[1]:GetChecked() and box.stopsGo.label:GetText() == addon.L["STOPS_ROUTE"]:format(0)
        and box.stopsAll.label:GetText() == addon.L["STOPS_ALL"], "None unticks them all; the toggle offers All")
    check(box.stopsGo.mzDisabled, "and Route is disabled, faded by the theme")
    addon.Panel:RouteStops()
    check(state.view == "stops" and not state.plan, "with none ticked, Route does nothing")
    addon.Panel:SetAllStops(true)
    check(not box.stopsGo.mzDisabled, "ticked again, Route is enabled")
    box.stopRows[2]._scripts.OnClick(box.stopRows[2])
    check(not box.stopRows[2]:GetChecked() and box.stopsGo.label:GetText() == addon.L["STOPS_ROUTE"]:format(1)
        and box.stopsAll.label:GetText() == addon.L["STOPS_ALL"], "clicking a row unticks it")
    addon.Panel:RouteStops()
    check(state.plan and state.plan.legs and #state.plan.legs == 1 and state.entry.name == addon.L["TOUR_TOMTOM"]
        and state.entry.stops[1].name == "Goldshire Inn" and state.entry.tomtom, "Route plans only the ticked one")
    check(not box.stopRows[1]._shown and not box.stopsGo._shown, "and the picker is gone")
    addon.Panel:Choose(tomtom)
    addon.Panel:RouteStops()
    check(state.plan and #state.plan.legs == 2, "chosen again, all are ticked again: the way through both")
    -- Following it: a waypoint deleted in TomTom stays on the route, unless the setting says to drop it. (Two stops
    -- away from the player, who stands at Goldshire: a stop where they are is reached at once.)
    TomTom = { waypoints = { [1429] = {
        b = { 1429, 0.84, 0.69, title = "Eastvale" },
        c = { 1429, 0.242, 0.74, title = "Westbrook" },
    } } }
    addon.Panel:Choose(pickRow("tomtom"))
    addon.Panel:RouteStops()
    addon.Panel:StartRoute()
    check(addon.Navigation:IsActive() and #addon.Navigation:CurrentPlan().legs == 2, "the tour through both is being followed")
    local first = addon.Navigation:CurrentPlan().legs[1].stop.name
    local other = first == "Eastvale" and "Westbrook" or "Eastvale"
    TomTom.waypoints[1429][first == "Eastvale" and "b" or "c"] = nil
    addon.Navigator:CheckTomTom()
    check(#addon.Navigation:CurrentPlan().legs == 2, "setting off (the default): the deleted waypoint stays on the route")
    addon.Options:Set("dropRemovedTomTom", true)
    addon.Navigator.widgets.tomtomAt = nil
    addon.Navigator:CheckTomTom()
    local plan = addon.Navigation:CurrentPlan()
    check(plan and #plan.legs == 1 and plan.legs[1].stop.name == other,
        "setting on: the stop it was heading for is dropped and the rest planned again")
    TomTom.waypoints[1429] = {}
    addon.Navigator.widgets.tomtomAt = nil
    addon.Navigator:CheckTomTom()
    check(not addon.Navigation:IsActive(), "every waypoint deleted: the trip ends")
    addon.Options:Set("dropRemovedTomTom", false)
    TomTom = { waypoints = { [1429] = {
        a = { 1429, 0.417, 0.656, title = "Goldshire Inn" },
        b = { 1429, 0.84, 0.69, title = "Eastvale" },
    } } }
    addon.Panel:Query("")

    addon.Panel:Choose(pickRow("tomtom"))
    addon.Panel:Escape()
    check(state.view == "list" and not box.stopsGo._shown, "Escape on the picker goes back to the list")
    TomTom = { waypoints = { [1429] = { a = { 1429, 0.417, 0.656, title = "Goldshire Inn" } } } }
    addon.Panel:Choose(pickRow("tomtom"))
    check(state.view == "route" and state.plan and #state.plan.legs == 1, "a single waypoint has nothing to pick: planned straight away")
    TomTom = nil
end

-- Saved routes (MultiRoute.lua): a pasted tour can be saved, a saved one listed under Routes, edited and deleted, all in
-- the panel. Forever ships no starters, so there are no routes until one is saved.
do
    MapzerothRebuildDB = MapzerothRebuildDB or {}
    MapzerothRebuildDB.routes, MapzerothRebuildDB.routesSeeded, MapzerothRebuildDB.nextRouteID = nil, nil, nil
    C_Map.GetBestMapForUnit = function() return 1429 end
    C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.65 end } end
    local state, box = addon.Panel:GetState(), addon.Panel.widgets
    local function sectionRow(id)
        addon.Panel:Query("")
        for i, entry in ipairs(state.results) do if entry.header and entry.id == id then return i end end
    end
    local function routeRows()
        local found = {}
        for _, entry in ipairs(state.results) do if entry.action == "route" then found[#found + 1] = entry end end
        return found
    end
    addon.Panel:Refresh()
    check(not sectionRow("routes"), "no routes section before any is saved")

    -- A pasted tour offers Save; the editor opens filled in.
    addon.Panel:RoutePasted("/way #1429 41.7 65.6 Goldshire Inn\n/way Elwynn Forest 84 69 Eastvale")
    check(box.routeEdit._shown and box.routeEdit.label:GetText() == addon.L["ROUTE_SAVE"], "a pasted tour's route offers Save")
    check(not box.oneWay._shown, "and no trip choice")
    addon.Panel:OpenEditor()
    check(state.view == "edit" and box.editor._shown and not box.editDelete._shown, "the editor opens, with nothing to delete yet")
    check(box.editArea.edit:GetText() == "/way #1429 41.7 65.6 Goldshire Inn\n/way #1429 84 69 Eastvale",
        "its stops as /way lines, each with its map: " .. box.editArea.edit:GetText())
    box.editArea.edit:SetText("")
    addon.Panel:SaveEditor()
    check(state.view == "edit" and box.editStatus:GetText() == addon.L["PASTE_NONE"], "no stops: not saved, and it says why")
    box.editArea.edit:SetText("/way #1429 41.7 65.6 Goldshire Inn\n/way #1429 84 69 Eastvale")
    box.editName:SetText("  Elwynn loop  ")
    local plannedBefore = state.plan
    addon.Panel:SaveEditor()
    check(plannedBefore and state.plan == plannedBefore, "the stops are as they were: the plan it had stays, not planned again")
    check(#MapzerothRebuildDB.routes == 1 and MapzerothRebuildDB.routes[1].name == "Elwynn loop", "Save keeps it, the name trimmed")
    check(state.view == "route" and state.entry.routeID == MapzerothRebuildDB.routes[1].id and box.routeEdit.label:GetText() == addon.L["ROUTE_EDIT"],
        "and plans it: a saved route's view offers Edit")

    -- Listed under Routes; chosen, it is planned.
    local header = sectionRow("routes")
    check(header, "a routes section once one is saved")
    addon.Panel:Choose(header)
    local rows = routeRows()
    check(#rows == 1 and rows[1].name == "Elwynn loop" and rows[1].sub == addon.L["TOUR_STOPS"]:format(2), "listed by name, with its stops")
    for i, entry in ipairs(state.results) do if entry.action == "route" then addon.Panel:Choose(i) break end end
    check(state.view == "stops" and #state.stops.points == 2 and state.stops.routeID == MapzerothRebuildDB.routes[1].id,
        "choosing it lists its stops to pick from")
    addon.Panel:RouteStops()
    check(state.view == "route" and state.entry.stops and #state.entry.stops == 2 and state.entry.routeID == MapzerothRebuildDB.routes[1].id,
        "Route plans the tour, still that saved route")

    -- Edit: change the name and stops; Cancel leaves it as it was.
    addon.Panel:OpenEditor()
    check(box.editName:GetText() == "Elwynn loop" and box.editDelete._shown, "editing shows its name, and Delete")
    box.editName:SetText("Changed")
    addon.Panel:CloseEditor()
    check(state.view == "route" and MapzerothRebuildDB.routes[1].name == "Elwynn loop", "Cancel goes back to the route, unchanged")
    addon.Panel:OpenEditor()
    box.editName:SetText("Three stops")
    box.editArea.edit:SetText("/way #1429 41.7 65.6 Goldshire Inn\n/way #1429 84 69 Eastvale\n/way #1429 24.2 74.0 Westbrook")
    addon.Panel:SaveEditor()
    check(#MapzerothRebuildDB.routes == 1 and MapzerothRebuildDB.routes[1].name == "Three stops" and #state.entry.stops == 3,
        "Save changes it in place, and plans it again (its stops changed)")

    -- The pen on a saved route's row opens its editor from the list, without planning it; Save and Cancel go back there.
    local function routeRowIndex()
        sectionRow("routes")
        if not state.open.routes then addon.Panel:ToggleSection("routes") end
        for i, entry in ipairs(state.results) do if entry.action == "route" then return i end end
    end
    local i = routeRowIndex()
    addon.Panel:Render()
    local penRow, otherPen
    for r = 1, #box.rows do
        local entry = state.results[box.rows[r].index or 0]
        if entry and entry.action == "route" then penRow = box.rows[r] elseif entry and box.rows[r].editRoute._shown then otherPen = true end
    end
    check(penRow and penRow.editRoute._shown and not otherPen, "a pen on the saved route's row, and on no other")
    state.plan = nil
    penRow.editRoute._scripts.OnClick()
    check(state.view == "edit" and box.editName:GetText() == "Three stops" and box.editDelete._shown and state.plan == nil,
        "the pen opens the editor, nothing planned")
    addon.Panel:CloseEditor()
    check(state.view == "list", "Cancel goes back to the list")
    addon.Panel:OpenEditor(state.results[routeRowIndex()].routeID)
    box.editName:SetText("Renamed")
    addon.Panel:SaveEditor()
    check(state.view == "list" and MapzerothRebuildDB.routes[1].name == "Renamed", "Save keeps the change and goes back to the list")
    local renamed
    for _, entry in ipairs(state.results) do if entry.action == "route" then renamed = entry.name end end
    check(renamed == "Renamed", "where it is listed by its new name: " .. tostring(renamed))

    -- A line that can't be read is kept, marked, and the editor says so when it's opened again.
    addon.Panel:OpenEditor(state.results[routeRowIndex()].routeID)
    check(box.editStatus:GetText() == "", "nothing unread: no note")
    box.editArea.edit:SetText("/way #1429 41.7 65.6 Goldshire Inn\n/way #1429 north\n/way #1429 84 69 Eastvale")
    addon.Panel:SaveEditor()
    check(MapzerothRebuildDB.routes[1].way == "/way #1429 41.7 65.6 Goldshire Inn\n? /way #1429 north\n/way #1429 84 69 Eastvale",
        "saved with the unread line in its place: " .. MapzerothRebuildDB.routes[1].way)
    check(#addon.MultiRoute:RoutePoints(MapzerothRebuildDB.routes[1]) == 2, "which isn't a stop")
    addon.Panel:OpenEditor(state.results[routeRowIndex()].routeID)
    check(box.editStatus:GetText() == addon.L["EDIT_UNREAD"]:format(1), "the editor names it: " .. tostring(box.editStatus:GetText()))
    box.editArea.edit._scripts.OnTextChanged(box.editArea.edit, true)
    check(box.editStatus:GetText() == "", "until something is typed")
    addon.Panel:CloseEditor()
    addon.Panel:RoutePasted("/way #1429 41.7 65.6 Goldshire Inn\nnorth of there\n/way #1429 84 69 Eastvale")
    addon.Panel:OpenEditor()
    check(box.editArea.edit:GetText():find("\n? north of there\n", 1, true), "a pasted tour's unread line is in the editor too")
    addon.Panel:CloseEditor()

    -- Delete asks once more, then it's gone.
    addon.Panel:OpenEditor(state.results[routeRowIndex()].routeID)
    addon.Panel:DeleteEditor()
    check(#MapzerothRebuildDB.routes == 1 and box.editDelete.label:GetText() == addon.L["EDIT_DELETE_CONFIRM"], "the first Delete asks")
    addon.Panel:DeleteEditor()
    check(#MapzerothRebuildDB.routes == 0 and state.view == "list" and not sectionRow("routes"), "the second deletes it, and Routes goes")
    MapzerothRebuildDB.routes, MapzerothRebuildDB.routesSeeded, MapzerothRebuildDB.nextRouteID = nil, nil, nil
end

-- The flight master's map: a ring round the route's next flight point, on the game's own node button (classic) or pin
-- (retail), placed a moment after the window opens and gone when it closes.
do
    local TM, Nav, FK = addon.TaxiMark, addon.Navigation, addon.FlightKnowledge
    local timers = {}
    C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    local function runTimers()
        local due = timers
        timers = {}
        for _, fn in ipairs(due) do fn() end
    end
    local windowNodes = FK.WindowNodes
    local nodes = { { nodeID = 2, state = 0, slotIndex = 1 }, { nodeID = 6, state = 1, slotIndex = 3 } }
    FK.WindowNodes = function() return nodes end
    local routeMap = mock()
    TaxiButton3 = mock()
    TaxiButton3._parent = routeMap

    TM:OnOpened()
    check(#timers == 0, "no trip: nothing to mark")

    Nav:Start({ name = "Ironforge" }, { steps = {
        { method = "walk", fromID = "YOU", nodeID = "TAXI_2", seconds = 60 },
        { method = "taxi", fromID = "TAXI_2", nodeID = "TAXI_6", seconds = 200 },
    } })
    TM:OnOpened()
    runTimers()
    local mark = TM.Mark()
    check(mark and mark:IsShown() and mark._anchor == TaxiButton3 and mark._parent == routeMap,
        "the ring sits on Ironforge's button, in the window's route map")
    check(mark._w >= 26 and mark._w <= 52, "and is sized round the button: " .. tostring(mark._w))
    TM:Hide()
    check(not mark:IsShown(), "closing the window takes it away")

    TM:OnOpened()
    TM:Hide()
    runTimers()
    check(not mark:IsShown(), "a window closed before the ring was placed stays without one")

    nodes[2].state = 2
    TM:OnOpened()
    check(#timers == 0, "a flight point that can't be flown to from here isn't marked")
    nodes[2].state = 1

    -- Retail's flight map: the ring goes on the node's pin.
    local pin = mock()
    pin.taxiNodeData = { nodeID = 6, slotIndex = 3 }
    pin._parent = mock()
    FlightMapFrame = mock()
    FlightMapFrame.EnumeratePinsByTemplate = function()
        local done = false
        return function() if not done then done = true return pin end end
    end
    TM:OnOpened()
    runTimers()
    check(mark:IsShown() and mark._anchor == pin and mark._parent == pin._parent, "on the retail map it sits on the pin")
    TM:Hide()

    FlightMapFrame, TaxiButton3, C_Timer = nil, nil, nil
    FK.WindowNodes = windowNodes
    Nav:Stop()
end

-- A new map waypoint brings up the question (UI/WaypointPrompt.lua): not the one already set at login, once per
-- waypoint, never while the trip goes there, and not at all once turned off.
do
    local WP, Nav = addon.WaypointPrompt, addon.Navigation
    Nav:Stop()
    local spot = { 0.4, 0.3 }
    C_Map.HasUserWaypoint = function() return spot ~= nil end
    C_Map.GetUserWaypoint = function()
        return spot and { uiMapID = 1453, position = { GetXY = function() return spot[1], spot[2] end } }
    end
    WP:Settle()
    WP:OnWaypointChanged()
    check(not WP:IsShown(), "the waypoint there at login isn't asked about")
    spot = { 0.5, 0.5 }
    WP:OnWaypointChanged()
    check(WP:IsShown(), "a new one is")
    check(WP.widgets.text:GetText():find(addon:GetZoneName(1453), 1, true), "naming its zone")
    WP:Answer("later")
    WP:OnWaypointChanged()
    check(not WP:IsShown(), "Not Now: that waypoint isn't asked about again")
    spot = { 0.6, 0.6 }
    WP:OnWaypointChanged()
    check(WP:IsShown(), "the next one is")
    local mapShown = WorldMapFrame._shown
    WorldMapFrame._shown = false
    spot = { 0.62, 0.62 }
    WP:OnWaypointChanged()
    check(WP.widgets.frame._anchor == UIParent, "with the map closed it sits near the top of the screen")
    WorldMapFrame._shown = true
    spot = { 0.63, 0.63 }
    WP:OnWaypointChanged()
    check(WP.widgets.frame._anchor == WorldMapFrame, "with the map open, under it")
    -- A map near the bottom of the screen: no room under it, so the prompt goes over it.
    local frame, point = WP.widgets.frame, nil
    local realSetPoint = frame.SetPoint
    frame.SetPoint = function(self, p, rel) point = p; self._anchor = rel end
    frame.GetHeight = function() return 120 end
    WorldMapFrame.GetEffectiveScale = function() return 1 end
    WorldMapFrame.GetBottom = function() return 400 end
    spot = { 0.64, 0.64 }
    WP:OnWaypointChanged()
    check(point == "TOP" and frame._anchor == WorldMapFrame, "room below the map: under it")
    WorldMapFrame.GetBottom = function() return 60 end
    spot = { 0.65, 0.65 }
    WP:OnWaypointChanged()
    check(point == "BOTTOM" and frame._anchor == WorldMapFrame, "no room below: above it")
    frame.SetPoint, frame.GetHeight = realSetPoint, nil
    WorldMapFrame.GetBottom, WorldMapFrame.GetEffectiveScale = nil, nil
    WorldMapFrame._shown = mapShown
    spot = nil
    WP:OnWaypointChanged()
    check(not WP:IsShown(), "clearing it takes the question away")

    spot = { 0.45, 0.35 }
    WP:OnWaypointChanged()
    WP:Answer("route")
    check(state.view == "route" and state.entry and state.entry.dest and state.entry.dest.mapID == 1453,
        "Route: the window shows the route to it")
    check(Nav:IsActive(), "and the trip starts")
    spot = nil
    WP:OnWaypointChanged()
    spot = { 0.45, 0.35 }                                -- set again (a pin link to the same spot): new to the prompt
    WP:OnWaypointChanged()
    check(not WP:IsShown(), "no question about where the trip is going")
    Nav:Stop()

    spot = { 0.7, 0.7 }
    WP:OnWaypointChanged()
    WP:Answer("never")
    check(Options:Get("waypointRoute") == "off", "Don't Ask Again turns the setting off")
    spot = { 0.71, 0.71 }
    WP:OnWaypointChanged()
    check(not WP:IsShown() and not Nav:IsActive(), "and nothing is asked or routed then")
    Options:Set("waypointRoute", "on")
    spot = { 0.72, 0.72 }
    WP:OnWaypointChanged()
    check(not WP:IsShown() and Nav:IsActive() and state.entry.dest and math.abs(state.entry.dest.x - 0.72) < 1e-6,
        "on: the route starts without asking")
    spot = { 0.73, 0.73 }                                -- moved again while on the way: the route goes to the new one
    WP:OnWaypointChanged()
    check(not WP:IsShown() and Nav:IsActive() and math.abs(state.entry.dest.x - 0.73) < 1e-6, "on: each new waypoint is routed to")
    Nav:Stop()
    Options:Set("waypointRoute", "ask")
    check(addon.OptionsPanel.widgets.waypointRoute, "the settings page has the choice")

    -- The old boolean askWaypointRoute (before 2026-12-10): false reads as "off", true as "ask", until set again.
    local settings = MapzerothRebuildDB.settings
    settings.waypointRoute = nil
    settings.askWaypointRoute = false
    check(Options:Get("waypointRoute") == "off", "an old Off stays off")
    settings.askWaypointRoute = true
    check(Options:Get("waypointRoute") == "ask", "an old On asks, as it did")
    settings.askWaypointRoute = false
    Options:Set("waypointRoute", "on")
    check(Options:Get("waypointRoute") == "on", "set again, the new setting wins")
    settings.askWaypointRoute = nil
    Options:Set("waypointRoute", "ask")

    spot = nil
    WP:OnWaypointChanged()
    addon.Panel:OnWaypointChanged()
    C_Map.HasUserWaypoint, C_Map.GetUserWaypoint = nil, nil
end

-- A trip to the map waypoint takes the waypoint with it when the player stops it (UI/RoutePin.lua, ClearWaypoint): only
-- the one it was going to, only with the map closed, and not when the trip is replaced or has no route to go on with.
do
    local Nav, Navigator = addon.Navigation, addon.Navigator
    local spot, clears = { 0.45, 0.35 }, 0
    local mapShown, realHook, realTimer = WorldMapFrame._shown, WorldMapFrame.HookScript, C_Timer
    local realClear, onHide = C_Map.ClearUserWaypoint, nil
    C_Map.HasUserWaypoint = function() return spot ~= nil end
    C_Map.GetUserWaypoint = function()
        return spot and { uiMapID = 1453, position = { GetXY = function() return spot[1], spot[2] end } }
    end
    C_Map.ClearUserWaypoint = function() spot = nil; clears = clears + 1 end
    WorldMapFrame.HookScript = function(_, script, fn) if script == "OnHide" then onHide = fn end end
    local function go()
        spot = { 0.45, 0.35 }
        addon.Panel:RouteToWaypoint()
        check(Nav:IsActive(), "a trip to the waypoint starts")
    end

    WorldMapFrame._shown = false
    go()
    Navigator:Stop()
    check(spot == nil and clears == 1, "Stop clears the waypoint the trip was going to")

    go()
    spot = { 0.6, 0.6 }
    Navigator:Stop()
    check(spot ~= nil and clears == 1, "one set somewhere else meanwhile stays")

    go()
    addon.Panel:ShowRoute({ name = "Booty Bay", nodeID = "TOWN_BOOTY_BAY" })
    addon.Panel:StartRoute()
    check(spot ~= nil and clears == 1, "another trip started over it: the waypoint stays")
    Navigator:Stop()
    check(spot ~= nil and clears == 1, "and stopping a trip to somewhere else leaves it")

    go()
    Navigator:Recalculate()
    check(Nav:IsActive() and spot ~= nil and clears == 1, "planned again: it stays")
    local realPlan = addon.Journey.PlanFromHere
    addon.Journey.PlanFromHere = function() return nil end
    local entry, returnTo = Nav:ReplanTarget()
    Navigator:Replan(entry, returnTo)
    addon.Journey.PlanFromHere = realPlan
    check(not Nav:IsActive() and spot ~= nil and clears == 1, "no route to go on with: the trip ends, the waypoint stays")

    WorldMapFrame._shown = true
    go()
    Navigator:Stop()
    check(spot ~= nil and clears == 1 and onHide, "with the map open it waits")
    addon.Panel:RouteToWaypoint()
    C_Timer = { After = function(_, fn) fn() end }
    WorldMapFrame._shown = false
    onHide()
    check(spot ~= nil and clears == 1, "on the way there again by the time it closes: it stays")
    WorldMapFrame._shown = true
    Navigator:Stop()
    WorldMapFrame._shown = false
    onHide()
    check(spot == nil and clears == 2, "the map closed: it goes")

    C_Timer, WorldMapFrame.HookScript, WorldMapFrame._shown = realTimer, realHook, mapShown
    C_Map.ClearUserWaypoint = realClear
    addon.WaypointPrompt:OnWaypointChanged()
    addon.Panel:OnWaypointChanged()
    C_Map.HasUserWaypoint, C_Map.GetUserWaypoint = nil, nil
end

-- A quest newly followed in the tracker (autoQuestRoute): off by default; "ask" brings up the question about it, "on"
-- starts the route; never the quest already followed at login, nor one the trip goes to.
do
    local WP, Nav = addon.WaypointPrompt, addon.Navigation
    Nav:Stop()
    local followed = 0
    local q125 = { 0.55, 0.45 }                           -- where quest 125's marker is (moved when an objective is done)
    local realTrack, realLog, realUiMap = C_SuperTrack, C_QuestLog, GetQuestUiMapID
    C_SuperTrack = { GetSuperTrackedQuestID = function() return followed end }
    C_QuestLog = setmetatable({
        GetQuestsOnMap = function() return { { questID = 123, x = 0.45, y = 0.35 }, { questID = 124, x = 0.5, y = 0.4 },
                                              { questID = 125, x = q125[1], y = q125[2] } } end,
        GetTitleForQuestID = function(id) return "Quest " .. id end,
        IsQuestFlaggedCompleted = function() return false end,
    }, { __index = realLog })
    GetQuestUiMapID = function() return 1453 end
    followed = 123
    WP:Settle()
    check(Options:Get("autoQuestRoute") == "off", "off by default")
    followed = 124
    WP:OnQuestChanged()
    check(not WP:IsShown(), "off: nothing happens")
    Options:Set("autoQuestRoute", "ask")
    WP:OnQuestChanged()
    check(not WP:IsShown(), "the same quest isn't asked about once the setting changes")
    followed = 125
    WP:OnQuestChanged()
    check(WP:IsQuestShown() and WP.widgets.text:GetText():find("Quest 125", 1, true), "ask: the question names the quest")
    WP:OnWaypointChanged()
    check(WP:IsQuestShown(), "a waypoint event that changes nothing leaves it up")
    WP:Answer("route")
    check(state.view == "route" and state.entry.dest and state.entry.dest.questID == 125, "Route: the route to it")
    check(Nav:IsActive(), "and the trip starts")
    followed = 0
    WP:OnQuestChanged()
    followed = 125
    WP:OnQuestChanged()
    check(not WP:IsShown(), "no question about the quest the trip goes to")
    Nav:Stop()
    followed = 123
    WP:OnQuestChanged()
    WP:Answer("never")
    check(Options:Get("autoQuestRoute") == "off", "Don't Ask Again turns it off")
    Options:Set("autoQuestRoute", "on")
    followed = 124
    WP:OnQuestChanged()
    check(not WP:IsShown() and Nav:IsActive() and state.entry.dest.questID == 124, "on: the route starts without asking")
    Nav:Stop()
    Options:Set("autoQuestRoute", "bogus")
    check(Options:Get("autoQuestRoute") == "off", "a value it doesn't know is the default")
    check(addon.OptionsPanel.widgets.autoQuest, "the settings page has the choice")

    -- A quest clicked on the map, and another addon drops a map waypoint on its marker: one question, not two, and
    -- none when the route to the quest is already on its way.
    local spot
    C_Map.HasUserWaypoint = function() return spot ~= nil end
    C_Map.GetUserWaypoint = function()
        return spot and { uiMapID = 1453, position = { GetXY = function() return spot[1], spot[2] end } }
    end
    Options:Set("waypointRoute", "ask")
    Options:Set("autoQuestRoute", "ask")
    followed = 0
    WP:Settle()
    followed = 125
    WP:OnQuestChanged()
    check(WP:IsQuestShown(), "ask: the quest's question")
    spot = { 0.552, 0.451 }                               -- on the marker, a few yards off its pin
    WP:OnWaypointChanged()
    check(WP:IsQuestShown(), "a waypoint on the quest's marker asks nothing more")
    followed = 0                                          -- the waypoint takes over the game's arrow
    WP:OnWaypointChanged()
    WP:OnQuestChanged()
    check(WP:IsQuestShown(), "and the quest's question stays up")
    WP:Answer("later")
    spot = nil
    WP:OnWaypointChanged()

    spot = { 0.5, 0.4 }                                   -- the waypoint first this time, then the quest under it
    WP:OnWaypointChanged()
    check(WP:IsShown() and not WP:IsQuestShown(), "a waypoint on its own is asked about")
    followed = 124
    WP:OnQuestChanged()
    check(WP:IsShown() and not WP:IsQuestShown(), "the quest at that spot asks nothing more")
    WP:Answer("later")

    Options:Set("autoQuestRoute", "on")
    spot, followed = nil, 0
    WP:OnWaypointChanged()
    WP:OnQuestChanged()
    followed = 125
    WP:OnQuestChanged()
    check(Nav:IsActive() and state.entry.dest.questID == 125, "on: the route to the quest starts")
    spot = { 0.551, 0.449 }
    WP:OnWaypointChanged()
    check(not WP:IsShown(), "and the waypoint on its marker isn't asked about")
    spot = { 0.7, 0.7 }
    WP:OnWaypointChanged()
    check(WP:IsShown(), "a waypoint somewhere else still is")
    WP:Answer("later")
    Nav:Stop()
    spot, followed = { 0.5, 0.4 }, 0
    WP:OnWaypointChanged()
    WP:OnQuestChanged()
    check(WP:IsShown() and not WP:IsQuestShown(), "a waypoint asked about")
    followed = 124
    WP:OnQuestChanged()
    check(not WP:IsShown() and Nav:IsActive() and state.entry.dest.questID == 124,
        "on: the quest under it is routed to, and that question goes")
    Nav:Stop()
    spot = nil
    WP:OnWaypointChanged()
    C_Map.HasUserWaypoint, C_Map.GetUserWaypoint = nil, nil

    -- A quest routed to is followed on: its marker moving (the objective done, the hand-in next) routes to the new
    -- spot, after the trip got there or on the way; not once another quest is tracked, nor after Stop on the way.
    local function arrive()
        for i = 1, 40 do
            local entry = Nav:ReplanTarget()
            if not entry then break end
            local d = entry.dest
            Nav:Update({ mapID = d.mapID, x = d.x, y = d.y, now = i * 30 })
        end
    end
    local function destX() local e = Nav:ReplanTarget(); return e and e.dest and e.dest.x end
    Options:Set("autoQuestRoute", "on")
    followed = 0
    WP:OnQuestChanged()
    followed = 125
    WP:OnQuestChanged()
    check(Nav:IsActive() and destX() and math.abs(destX() - 0.55) < 1e-6, "follow: the route to the quest")
    arrive()
    check(Nav:ReplanTarget() == nil, "follow: got there")
    WP:OnQuestSpotChanged()
    check(Nav:ReplanTarget() == nil, "follow: a quest log change that moves nothing plans nothing")
    q125[1], q125[2] = 0.40, 0.60                         -- 10/10: hand in somewhere else
    WP:OnQuestSpotChanged()
    check(destX() and math.abs(destX() - 0.40) < 1e-6, "follow: the marker moved, on to the hand-in")
    q125[1], q125[2] = 0.42, 0.62                         -- moved again while on the way
    WP:OnQuestSpotChanged()
    check(destX() and math.abs(destX() - 0.42) < 1e-6, "follow: and on the way too")
    addon.Navigator:Stop()                                -- the player stops it on the way
    q125[1], q125[2] = 0.30, 0.30
    WP:OnQuestSpotChanged()
    check(not Nav:IsActive(), "follow: stopped on the way, it isn't followed on")
    -- Arrived (the trip ends on its own, Navigator:Stop after it lingers), then another quest is tracked.
    Options:Set("autoQuestRoute", "ask")
    followed = 0
    WP:OnQuestChanged()
    followed = 125
    WP:OnQuestChanged()
    WP:Answer("route")
    check(Nav:IsActive(), "follow: routed from the question")
    arrive()
    addon.Navigator:Stop()
    q125[1], q125[2] = 0.35, 0.65
    WP:OnQuestSpotChanged()
    check(destX() and math.abs(destX() - 0.35) < 1e-6, "follow: after the window closed on arriving, still followed")
    arrive()
    -- The pick dropped for a moment as the step changes (none tracked), then the same quest again: still followed on.
    followed = 0
    WP:OnQuestChanged()
    q125[1], q125[2] = 0.45, 0.55
    WP:OnQuestSpotChanged()
    check(Nav:ReplanTarget() == nil, "follow: nothing picked just now, it waits")
    followed = 125
    WP:OnQuestChanged()
    check(destX() and math.abs(destX() - 0.45) < 1e-6, "follow: picked again, on to its new spot")
    arrive()
    followed = 0
    WP:OnQuestChanged()
    followed = 125
    WP:OnQuestChanged()
    check(Nav:ReplanTarget() == nil and not WP:IsShown(), "follow: picked again where it already was: nothing new")
    Options:Set("autoQuestRoute", "off")
    followed = 124
    WP:OnQuestChanged()
    q125[1], q125[2] = 0.55, 0.45
    WP:OnQuestSpotChanged()
    check(Nav:ReplanTarget() == nil, "follow: another quest tracked, it isn't followed on")
    -- Another trip started instead (a place picked in the panel): that ends it too.
    followed = 125
    WP:OnTripStarted({ dest = { questID = 125, mapID = 1453, x = 0.55, y = 0.45 } })
    WP:OnTripStarted({ dest = { mapID = 1453, x = 0.1, y = 0.1 } })
    q125[1], q125[2] = 0.40, 0.60
    WP:OnQuestSpotChanged()
    check(Nav:ReplanTarget() == nil, "follow: another trip started, it isn't followed on")
    Nav:Stop()
    q125[1], q125[2] = 0.55, 0.45
    Options:Set("autoQuestRoute", "off")

    -- A chain (seen in game, quests 1243 -> 1244): the quest followed on is handed in at its NPC, the pick goes, and the
    -- next quest is picked before the game has a spot for it. The setting decides, as for any quest picked: "on" waits
    -- for the spot, then routes; "ask" asks then; "off" does nothing (a player's report, 2026-12-28).
    local inLog, q126 = {}, nil
    local onMap = C_QuestLog.GetQuestsOnMap
    C_QuestLog.GetLogIndexForQuestID = function(id) return inLog[id] and 1 or nil end
    C_QuestLog.IsQuestFlaggedCompleted = function(id) return id == 125 and not inLog[125] end
    C_QuestLog.GetQuestsOnMap = function()
        local list = onMap()
        if q126 then list[#list + 1] = { questID = 126, x = q126[1], y = q126[2] } end
        return list
    end
    -- Routed to 125 and there, 125 handed in, then 126 picked with no spot yet. `late`: 126 is picked before the log
    -- drops 125.
    local function chain(mode, late)
        Nav:Stop()
        inLog, q126 = { [125] = true }, nil
        Options:Set("autoQuestRoute", "on")
        followed = 0
        WP:OnQuestChanged()
        followed = 125
        WP:OnQuestChanged()
        check(Nav:IsActive(), "chain: routed to the first quest")
        arrive()
        addon.Navigator:Stop()
        Options:Set("autoQuestRoute", mode)
        inLog[125], inLog[126] = nil, true                -- handed in
        if not late then
            followed = 0
            WP:OnQuestChanged()
            WP:OnQuestSpotChanged()
        end
        followed = 126                                    -- the next one, accepted: no spot yet
        WP:OnQuestChanged()
    end
    for _, late in ipairs({ false, true }) do
        chain("on", late)
        check(not Nav:IsActive() and select(2, WP:Following()) ~= nil, "chain, on: the next quest waits for its spot")
        q126 = { 0.2, 0.3 }
        WP:OnQuestSpotChanged()
        check(destX() and math.abs(destX() - 0.2) < 1e-6, "chain, on: its spot came, routed there")
        check(WP:Following() and WP:Following().questID == 126, "chain, on: and that one is followed on in turn")
        chain("off", late)
        check(WP:Following() == nil and select(2, WP:Following()) == nil, "chain, off: nothing waits")
        q126 = { 0.2, 0.3 }
        WP:OnQuestSpotChanged()
        check(not Nav:IsActive() and not WP:IsShown(), "chain, off: the next quest isn't routed to")
        chain("ask", late)
        q126 = { 0.2, 0.3 }
        WP:OnQuestSpotChanged()
        check(not Nav:IsActive() and WP:IsQuestShown(), "chain, ask: the next quest is asked about, not routed to")
        WP:Answer("later")
    end
    Nav:Stop()
    Options:Set("autoQuestRoute", "off")
    C_QuestLog.GetQuestsOnMap = onMap

    C_SuperTrack, C_QuestLog, GetQuestUiMapID = realTrack, realLog, realUiMap
    WP:Settle()
end

-- Back to the corpse (UI/Corpse.lua): with routeToCorpse on, releasing routes the ghost to where it died, walking
-- only; coming back to life ends that trip. Not in an instance.
do
    local Corpse, Nav = addon.Corpse, addon.Navigation
    Nav:Stop()
    local realTimer, realPos = C_Timer, C_Map.GetPlayerMapPosition
    C_Timer = { After = function(_, fn) fn() end }
    local ghost = false
    UnitIsGhost = function() return ghost end
    C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.45, 0.35 end } end
    Corpse:OnDead()
    C_Map.GetPlayerMapPosition = realPos                     -- the ghost is back at the graveyard
    ghost = true
    Corpse:OnReleased()
    check(not Nav:IsActive(), "off by default: nothing")
    check(addon.OptionsPanel.widgets.corpse, "the settings page has the switch")
    Options:Set("routeToCorpse", true)
    Corpse:OnReleased()
    check(Nav:IsActive() and state.entry.dest.corpse and math.abs(state.entry.dest.x - 0.45) < 1e-3,
        "released: the route to where it died")
    for _, step in ipairs(state.plan and state.plan.steps or {}) do
        check(step.method == "walk", "a ghost walks: " .. tostring(step.method))
    end
    Corpse:OnAlive()
    check(not Nav:IsActive(), "alive again: the run back is over")
    -- Dying on the way somewhere: the run back replaces that trip, and coming back to life takes it up again.
    ghost = false
    addon.Panel:Query("ironforge flight")
    for i, r in ipairs(state.results) do if r.group == "flight" then addon.Panel:Choose(i); break end end
    addon.Panel:StartRoute()
    local away = Nav:IsActive() and Nav:ReplanTarget()
    check(away and not (away.dest and away.dest.corpse), "on the way to Ironforge's flight master")
    C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.45, 0.35 end } end
    Corpse:OnDead()
    C_Map.GetPlayerMapPosition = realPos
    ghost = true
    Corpse:OnReleased()
    check(Nav:ReplanTarget().dest and Nav:ReplanTarget().dest.corpse, "released: the run back instead")
    ghost = false
    Corpse:OnAlive()
    check(Nav:IsActive() and Nav:ReplanTarget().nodeID == away.nodeID, "alive again: back on the way there")
    Corpse:OnAlive()
    check(Nav:IsActive() and Nav:ReplanTarget().nodeID == away.nodeID, "and a second alive leaves that trip alone")
    -- The usual way: the run back gets to the corpse (that trip over) before the player comes back to life.
    C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.45, 0.35 end } end
    Corpse:OnDead()
    C_Map.GetPlayerMapPosition = realPos
    ghost = true
    Corpse:OnReleased()
    addon.Navigator:Stop()
    ghost = false
    Corpse:OnAlive()
    check(Nav:IsActive() and Nav:ReplanTarget().nodeID == away.nodeID, "got there first: still back on the way")
    -- The trip taken up again has its clock, and its own arrival still to come (the run back's had been noted).
    local nav = addon.Navigator.widgets
    check(nav.events._scripts.OnUpdate, "and the window goes on updating")
    check(nav.arrivedAt == nil, "with no arrival noted")
    addon.Navigator:Stop()
    ghost = true
    IsInInstance = function() return true end
    Corpse:OnDead()
    Corpse:OnReleased()
    check(not Nav:IsActive(), "not from a dungeon")
    IsInInstance, UnitIsGhost, C_Timer = nil, nil, realTimer
    Options:Set("routeToCorpse", false)
end

-- With TomTom loaded (corpseWith): "ask" asks on release and keeps the answer; "tomtom" sets a TomTom waypoint (unless
-- TomTom's own corpse arrow is on) and no route; "both" does both; coming back to life takes our waypoint away.
do
    local Corpse, Nav, WP = addon.Corpse, addon.Navigation, addon.WaypointPrompt
    Nav:Stop()
    local realTimer, realPos = C_Timer, C_Map.GetPlayerMapPosition
    C_Timer = { After = function(_, fn) fn() end }
    local ghost = true
    UnitIsGhost = function() return ghost end
    local added, removed = {}, {}
    TomTom = { profile = { general = { corpse_arrow = false } },
        AddWaypoint = function(_, m, x, y, opts) added[#added + 1] = { m, x, y, opts }; return "uid" .. #added end,
        RemoveWaypoint = function(_, uid) removed[#removed + 1] = uid end }
    local function die()
        C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.45, 0.35 end } end
        Corpse:OnDead()
        C_Map.GetPlayerMapPosition = realPos
        ghost = true
        Corpse:OnReleased()
    end
    Options:Set("routeToCorpse", true)
    check(Options:Get("corpseWith") == "ask", "ask by default")
    check(addon.OptionsPanel.widgets.corpseWith, "the settings page has the choice")
    die()
    check(WP:IsCorpseShown() and not Nav:IsActive() and #added == 0, "ask: the question, nothing started yet")
    WP:Answer("later")                                          -- Both
    check(Options:Get("corpseWith") == "both", "the answer is kept")
    check(Nav:IsActive() and state.entry.dest.corpse, "both: Mapzeroth's route")
    check(#added == 1 and math.abs(added[1][2] - 0.45) < 1e-3 and added[1][4].persistent == false,
        "both: a TomTom waypoint at the corpse")
    ghost = false
    Corpse:OnAlive()
    check(not Nav:IsActive() and removed[1] == "uid1", "alive: the route ends and our waypoint goes")
    Options:Set("corpseWith", "tomtom")
    die()
    check(not WP:IsShown() and not Nav:IsActive() and #added == 2, "tomtom: its waypoint, no route")
    ghost = false
    Corpse:OnAlive()
    TomTom.profile.general.corpse_arrow = true
    die()
    check(#added == 2 and not Nav:IsActive(), "tomtom with its own corpse arrow on: left to TomTom")
    ghost = false
    Corpse:OnAlive()
    check(#removed == 2, "nothing of ours to take away")
    Options:Set("corpseWith", "ask")
    die()
    WP:Answer("route")                                          -- Mapzeroth
    check(Options:Get("corpseWith") == "mapzeroth" and Nav:IsActive() and #added == 2, "mapzeroth: the route only")
    ghost = false
    Corpse:OnAlive()
    TomTom, UnitIsGhost, C_Timer = nil, nil, realTimer
    Options:Set("routeToCorpse", false)
    Options:Set("corpseWith", "ask")
end

-- Docked beside the map, the panel goes past any other frame hanging off the map's right edge (another addon's panel
-- docked there, a side tab), found on the screen rather than by name; not past one elsewhere, nor our own windows.
do
    local function rect(f, l, r, t, b)
        f.GetLeft, f.GetRight = function() return l end, function() return r end
        f.GetTop, f.GetBottom = function() return t end, function() return b end
        f.GetEffectiveScale = function() return 1 end
        f.IsVisible = function(self) return self._shown end
        f.GetNumPoints = function() return 0 end
    end
    local map, screen = WorldMapFrame, UIParent
    local mapShown = map._shown
    map._shown = true
    rect(map, 100, 1000, 800, 200)
    rect(screen, 0, 2400, 1200, 0)
    local other = mock()            -- another addon's panel, docked against the map's edge
    rect(other, 1002, 1300, 800, 200)
    local far = mock()              -- a window off on its own
    rect(far, 1500, 1800, 800, 200)
    local nav = mock()              -- our navigator, left beside the map
    rect(nav, 1001, 1400, 700, 600)
    nav.GetName = function() return "MapzerothRebuildNavigator" end
    local forbidden = mock()        -- a secure dialog (Communities'): touching it at all is an error
    forbidden.IsForbidden = function() return true end
    forbidden.IsVisible = function() error("Attempt to access forbidden object from code tainted by an AddOn") end
    map.GetChildren = function() return other end
    screen.GetChildren = function() return forbidden, far, nav end
    local frame = addon.Panel:GetFrame()
    frame.GetEffectiveScale = function() return 1 end
    local anchors = {}
    local realSetPoint = frame.SetPoint
    frame.SetPoint = function(self, p, rel) anchors[p] = rel end
    addon.Panel:Reanchor()
    check(anchors.LEFT == other and anchors.TOP == map, "docks past another addon's panel at the map's edge")
    other._shown = false
    anchors = {}
    addon.Panel:Reanchor()
    check(anchors.TOPLEFT == map and not anchors.LEFT, "back against the map when it closes (the far window and our navigator don't count)")
    -- A screen frame at the map's edge that isn't placed from the map (the quest tracker): not a neighbour.
    local tracker = mock()
    rect(tracker, 1010, 1240, 750, 300)
    screen.GetChildren = function() return forbidden, far, nav, tracker end
    anchors = {}
    addon.Panel:Reanchor()
    check(anchors.TOPLEFT == map and not anchors.LEFT, "the quest tracker standing near the map's edge doesn't push it out")
    -- The same frame placed from the map (Spoken: Places' panel on the screen) does.
    tracker.GetNumPoints = function() return 1 end
    tracker.GetPoint = function() return "TOPLEFT", map, "TOPRIGHT", 10, 0 end
    anchors = {}
    addon.Panel:Reanchor()
    check(anchors.LEFT == tracker, "a screen frame docked to the map still counts")
    screen.GetChildren = function() return forbidden, far, nav end
    other._shown = true
    frame.SetPoint = realSetPoint
    map.GetChildren, screen.GetChildren = nil, nil
    for _, f in ipairs({ map, screen, frame }) do
        f.GetLeft, f.GetRight, f.GetTop, f.GetBottom, f.GetEffectiveScale, f.IsVisible, f.GetNumPoints = nil, nil, nil, nil, nil, nil, nil
    end
    map._shown = mapShown
end

-- A zoom redraws the route at once (a redraw put off a frame leaves the markers at the old scale for that frame,
-- and OpenMap's jumping zoom flashed them huge); more changes in the same frame make one more redraw, next frame.
do
    local realTimer, realRedraw = C_Timer, RouteLines.Redraw
    local timers, redraws = {}, 0
    C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    RouteLines.Redraw = function() redraws = redraws + 1 end
    local zoom = RouteLines.OnZoom
    do
        zoom()
        check(redraws == 1, "the first scale change redraws at once: " .. redraws)
        zoom()
        zoom()
        check(redraws == 1, "more in the same frame wait")
        for _, fn in ipairs(timers) do fn() end
        check(redraws == 2, "and make one redraw next frame: " .. redraws)
        timers = {}
        zoom()
        check(redraws == 3, "a change in a later frame redraws at once again")
        for _, fn in ipairs(timers) do fn() end
        check(redraws == 3, "with nothing more to catch up")
    end
    C_Timer, RouteLines.Redraw = realTimer, realRedraw
end

-- Quick search (UI/QuickSearch.lua): the key's box searches every place, picks with the keys or the mouse, and routes
-- the pick through the panel, which starts the trip.
do
    local QS = addon.QuickSearch
    check(type(MapzerothQuickSearch_Toggle) == "function" and BINDING_NAME_MAPZEROTH_QUICKSEARCH == "Mapzeroth: Quick search",
        "the key binding's action and name are defined")
    MapzerothQuickSearch_Toggle()
    local qs, w = QS:GetState(), QS.widgets
    check(QS:IsShown() and #qs.entries > 100, "the key brings the box up with every place: " .. #qs.entries)
    check(#qs.results == 0 and qs.selected == 0 and not w.status:IsShown(), "empty, it lists nothing and says nothing")

    w.search:SetText("reagent")
    w.search._scripts.OnTextChanged(w.search)
    check(#qs.results > 1 and qs.selected == 1, "typing lists the matches and picks the first: " .. #qs.results)
    for _, r in ipairs(qs.results) do
        check(addon.Search:Fold(r.name):find("reagent", 1, true), "each match is a reagent place: " .. r.name)
    end
    w.search:SetText("reagent iron")
    w.search._scripts.OnTextChanged(w.search)
    check(#qs.results >= 1 and qs.results[1].name:lower():find("reagent", 1, true)
        and (qs.results[1].name .. " " .. (qs.results[1].zone or "")):lower():find("iron", 1, true),
        "a second word narrows it to Ironforge's: " .. tostring(qs.results[1] and qs.results[1].name))
    check(qs.results[1].name == "Ironforge Reagent Vendor", "the top hit is Ironforge's reagent vendor: " .. qs.results[1].name)
    check(w.rows[1]:IsShown() and w.rows[1].name:GetText() == qs.results[1].name, "the matches drop down under the box")

    w.search:SetText("iron")
    w.search._scripts.OnTextChanged(w.search)
    local n = #qs.results
    check(n > 2, "several places match 'iron': " .. n)
    w.search._scripts.OnArrowPressed(w.search, "DOWN")
    check(qs.selected == 2, "Down moves the pick")
    w.search._scripts.OnArrowPressed(w.search, "UP")
    w.search._scripts.OnArrowPressed(w.search, "UP")
    check(qs.selected == 1, "Up stops at the top")
    w.search._scripts.OnTabPressed(w.search)
    check(qs.selected == 2, "Tab moves down too")
    w.rows[3]._scripts.OnClick(w.rows[3])
    check(qs.selected == 3, "a click picks a row")
    for _ = 1, n + 5 do QS:Move(1) end
    check(qs.selected == n and qs.offset == math.max(0, n - 8), "the list scrolls to keep the pick in view: " .. qs.offset)

    w.search:SetText("zzzzqq")
    w.search._scripts.OnTextChanged(w.search)
    check(#qs.results == 0 and w.status:IsShown(), "nonsense matches nothing and it says so")
    check(QS:Route() == false and QS:IsShown(), "and Enter with nothing picked does nothing")

    -- Enter routes the pick: the box goes and the panel shows the route to it.
    w.search:SetText("ironforge")
    w.search._scripts.OnTextChanged(w.search)
    local picked = qs.results[qs.selected]
    local routed
    local real = addon.Panel.RouteToEntry
    addon.Panel.RouteToEntry = function(_, entry) routed = entry; return real(addon.Panel, entry) end
    w.search._scripts.OnEnterPressed(w.search)
    addon.Panel.RouteToEntry = real
    check(routed == picked and not QS:IsShown(), "Enter routes the picked place and the box goes: " .. picked.name)
    check(state.entry == picked and state.view == "route", "the panel has the route to it")
    if addon.Navigation:IsActive() then addon.Navigator:Stop() end

    -- The key again closes it; /mz find opens it with the words in it.
    QS:Show()
    MapzerothQuickSearch_Toggle()
    check(not QS:IsShown(), "the key again closes it")
    -- With the cursor in the box the game runs no bindings: the box closes on the bound key itself.
    local realKeys, realCtrl, realShift = GetBindingKey, IsControlKeyDown, IsShiftKeyDown
    GetBindingKey = function(action) if action == "MAPZEROTH_QUICKSEARCH" then return "CTRL-F", "F8" end end
    IsControlKeyDown, IsShiftKeyDown = function() return false end, function() return false end
    QS:Show()
    w.search._scripts.OnKeyDown(w.search, "F")
    check(QS:IsShown(), "a plain F is typing, not the key")
    w.search._scripts.OnKeyDown(w.search, "F8")
    check(not QS:IsShown(), "the bound key closes it from inside the box")
    QS:Show()
    IsControlKeyDown = function() return true end
    w.search._scripts.OnKeyDown(w.search, "LCTRL")
    check(QS:IsShown(), "holding the modifier alone doesn't")
    w.search._scripts.OnKeyDown(w.search, "F")
    check(not QS:IsShown(), "Ctrl-F, as bound, does")
    GetBindingKey, IsControlKeyDown, IsShiftKeyDown = realKeys, realCtrl, realShift
    SlashCmdList["MAPZEROTH"]("find  reagent iron ")
    check(QS:IsShown() and w.search:GetText() == "reagent iron" and #qs.results >= 1, "/mz find opens it with the words searched")
    w.search._scripts.OnEscapePressed(w.search)
    check(not QS:IsShown(), "Escape closes it")
end

-- Quick search: among equal matches, places in the player's zone come first.
do
    local QS = addon.QuickSearch
    local realStart = addon.GetPlayerStart
    local function topIn(mapID, text)
        addon.GetPlayerStart = function() return { mapID = mapID } end
        QS:Show(text)
        local qs = QS:GetState()
        local first = qs.results[1]
        QS:Hide()
        return qs.zone, first
    end
    for _, mapID in ipairs({ 1455, 1453 }) do
        local zone, first = topIn(mapID, "reagent")
        check(zone == maps[mapID].name, "the box knows the player's zone: " .. tostring(zone))
        check(first and first.zone == zone, "in " .. zone .. ", its reagent vendor is on top: " .. tostring(first and first.name))
    end
    local _, first = topIn(1453, "ironforge")
    check(first and first.name == "Ironforge", "a better match elsewhere still beats the zone: " .. tostring(first and first.name))
    addon.GetPlayerStart = function() return nil end
    C_Map.GetBestMapForUnit = function() return nil end
    local zone = topIn(nil, "reagent")
    check(zone == nil, "nowhere known (an instance), no zone is preferred")
    C_Map.GetBestMapForUnit = function() return 1453 end
    addon.GetPlayerStart = realStart
end

-- The guided tour (UI/Guide.lua, UI/GuideStops.lua) over the panel's stand-ins. Their frames have no place on screen,
-- so nothing is lit and the card sits in the middle: this runs every stop's own code and checks the tour puts the
-- panel back as it found it.
do
    local Guide, Panel, Navigator = addon.Guide, addon.Panel, addon.Navigator
    UIParent.GetWidth = function() return 1920 end
    UIParent.GetHeight = function() return 1080 end
    if addon.Navigation:IsActive() then Navigator:Stop() end
    WorldMapFrame._shown = false
    local frame = Panel:GetFrame()
    if frame:IsVisible() then Panel:Toggle() end
    check(not frame:IsVisible(), "the panel starts away")

    local list, finished, seen = Guide:List(), nil, {}
    check(Guide:Run(list, { finished = function(how) finished = how end }), "the tour starts")
    check(Guide.widgets.layer:IsShown(), "and covers the screen")
    while Guide:Running() and #seen <= #list do
        local id = Guide:StepID()
        seen[#seen + 1] = id
        local state = Panel:GetState()
        if id == "search" or id == "picks" or id == "stops" then
            check(frame:IsVisible() and state.view == "list", id .. ": the panel is open on its list")
        elseif id == "route" then
            check(state.view == "route" and state.plan and state.entry.key == "inn", "route: the nearest innkeeper's route")
            check(not addon.Navigation:IsActive(), "planned, not started")
        elseif id == "trip" then
            check(Navigator:InPreview() and Navigator.widgets.frame:IsShown(), "trip: the trip window's preview")
            check(Navigator.widgets.step:GetText() == state.plan.steps[1].text, "showing the route's first step")
            check(not addon.Navigation:IsActive(), "and no trip runs")
        elseif id == "map" then
            check(Guide.widgets.text:GetText():find(addon.L["GUIDE_MAP_WAIT"], 1, true), "map: with the map shut, it says to open it")
        end
        check(Guide.widgets.title:GetText() ~= "", id .. " has its title on the card")
        Guide:Next()
    end
    check(finished == "done" and #seen == #list, "Next through every stop finishes it: " .. table.concat(seen, ","))
    check(not Guide.widgets.layer:IsShown(), "the screen is clear again")
    check(not Navigator:InPreview() and not Navigator.widgets.frame:IsShown(), "the preview is gone")
    check(Panel:GetState().view == "list", "the panel is back on its list")
    check(not frame:IsVisible(), "and away again, as it was")

    -- Back, and Escape skips.
    Guide:Run(Guide:List())
    Guide:Next()
    Guide:Back()
    check(Guide:StepID() == "welcome", "Back goes back")
    Guide.widgets.back._scripts.OnClick()
    check(Guide:StepID() == "welcome", "and goes nowhere from the first")
    Guide:Next(); Guide:Next(); Guide:Next(); Guide:Next()
    check(Guide:StepID() == "route" and Panel:GetState().view == "route", "on the route stop")
    Guide.widgets.layer:Hide()
    Guide.widgets.layer._scripts.OnHide()             -- Escape closes the game's special frames, ours too
    check(not Guide:Running(), "Escape ends it")
    check(Panel:GetState().view == "list" and not frame:IsVisible(), "and puts the panel back too")

    -- A fight pauses it where it was, and /mz tour carries on from there.
    MapzerothRebuildDB.guide = nil
    Guide:StartTour(true)
    Guide:Next(); Guide:Next()
    Guide:Stop("combat")
    local g = Guide.DB()
    check(g.resume == "search" and g.done, "a fight remembers the stop: " .. tostring(g.resume))
    check(Guide.widgets.toast:IsShown() and Guide.widgets.toast.text:GetText() == addon.L["GUIDE_PAUSED"], "and says so")
    SlashCmdList["MAPZEROTH"]("tour")
    check(Guide:StepID() == "search" and g.resume == nil, "/mz tour carries on from it")
    Guide:Stop("combat")
    local realCombat = InCombatLockdown
    InCombatLockdown = function() return true end
    Guide.widgets.toast:Hide()
    SlashCmdList["MAPZEROTH"]("tour")
    check(not Guide:Running() and g.resume == "search" and Guide.widgets.toast:IsShown(),
        "asked for while still fighting: it says so, and keeps its place")
    InCombatLockdown = realCombat
    SlashCmdList["MAPZEROTH"]("tour")
    check(Guide:StepID() == "search", "so it carries on from there after the fight")
    Guide:Stop("skip")
    check(Guide.widgets.toast.text:GetText() == addon.L["GUIDE_SKIPPED"], "a skip says how to see it again")
    check(not frame:IsVisible(), "the panel is put away again")

    -- With a trip on, the trip stop shows the real window: no preview.
    Panel:Toggle()
    Panel:Query("ironforge flight")
    for i, r in ipairs(Panel:GetState().results) do
        if r.group == "flight" then Panel:Choose(i) break end
    end
    Panel:StartRoute()
    check(addon.Navigation:IsActive(), "a trip is on")
    Guide:Run(Guide:List({ "trip" }))
    check(not Navigator:InPreview(), "the trip stop leaves a real trip's window alone")
    Guide:Stop("done")
    check(addon.Navigation:IsActive() and Navigator.widgets.frame:IsShown(), "and the trip goes on")
    Navigator:Stop()

    -- At login: a new install is asked, up to three times; an old one gets what's new, once.
    MapzerothRebuildDB.guide = nil
    Guide:SetFresh(true)
    Guide:Greet()
    g = Guide.DB()
    check(g.newPlayer and g.notesSeen == Guide.LatestNews(), "a new install is a new player, caught up on what's new")
    local notice = Guide.widgets.notice
    check(Guide:NoticeShown() and notice.title:GetText() == addon.L["GUIDE_ASK_TITLE"], "asked whether to take the tour")
    check(notice.buttons[1].label:GetText() == addon.L["GUIDE_ASK_YES"] and notice.buttons[3]:IsShown(), "three answers")
    notice.buttons[2]._scripts.OnClick(notice.buttons[2])
    check(not Guide:NoticeShown() and not Guide:Running() and g.asked == 1, "Not now: closed, asked once")
    Guide:Greet(); notice.buttons[2]._scripts.OnClick(notice.buttons[2])
    Guide:Greet(); notice.buttons[1]._scripts.OnClick(notice.buttons[1])
    check(Guide:Running() and Guide:StepID() == "welcome", "Take the tour starts it")
    Guide:Stop("done")
    Guide:Greet()
    check(not Guide:NoticeShown(), "once taken, not asked again (and nothing new)")

    MapzerothRebuildDB.guide = nil
    Guide:SetFresh(false)
    Guide:Greet()
    g = Guide.DB()
    local shipped = addon.WHATS_NEW
    local version = "99.0.0"
    addon.WHATS_NEW = { { forever = version, lines = { "NEWS_GUIDE" }, stops = { "intro" } } }
    MapzerothRebuildDB.guide = nil
    Guide:Greet()
    g = Guide.DB()
    check(not g.newPlayer and g.notesSeen == version, "a player from before sees what's new: " .. tostring(g.notesSeen))
    check(notice.title:GetText() == addon.L["NEWS_TITLE"]:format(version), "titled with the version")
    check(notice.buttons[1].label:GetText() == addon.L["NEWS_SHOW"] and notice.buttons[2]:IsShown()
          and not notice.buttons[3]:IsShown(), "Show me and Got it")
    notice.buttons[1]._scripts.OnClick(notice.buttons[1])
    check(Guide:Running() and #Guide:List() == 11 and Guide:StepID() == "welcome", "Show me runs the whole tour")
    Guide:Stop("skip")
    Guide:Greet()
    check(not Guide:NoticeShown(), "and it shows once")
    addon.WHATS_NEW = shipped
    Guide:SetFresh(nil)
end

-- A tour is planned over several frames: what the player does meanwhile stands, whatever the plan turns out to be.
do
    local Panel, Nav, MultiRoute = addon.Panel, addon.Navigation, addon.MultiRoute
    if Nav:IsActive() then addon.Navigator:Stop() end
    local realRun, land = MultiRoute.Run, {}
    MultiRoute.Run = function(_, work, done) land[#land + 1] = function() done(work(function() end)) end end
    local points = { { mapID = 1453, x = 0.4, y = 0.4, name = "One" }, { mapID = 1453, x = 0.6, y = 0.6, name = "Two" } }
    local frame = Panel:GetFrame()
    if not frame:IsVisible() then Panel:Toggle() end

    Panel:RouteToPoints("Tour", points, true)
    check(Panel:GetState().view == "route" and #land == 1, "a tour is being planned")
    Panel:Query("")
    land[1]()
    check(Panel:GetState().view == "list" and not Nav:IsActive(), "back meanwhile: it isn't shown, nor started")

    Panel:RouteToPoints("Tour", points)
    Panel:OpenEditor()
    land[2]()
    check(Panel:GetState().view == "edit", "the editor opened meanwhile stays open")
    Panel:CloseEditor()
    land[3]()

    Panel:RouteToPoints("Tour", points, true)
    Panel:ShowRoute(Panel:GetState().entry)                -- a choice changed, or the ground router's answers came in
    land[4]()
    check(not Nav:IsActive(), "planned again meanwhile: the first plan is dropped")
    land[5]()
    check(Nav:IsActive(), "and the second starts the trip that was asked for")

    -- Another route asked for while that trip goes on, to wait for Start: it can be started.
    Panel:RouteToPoints("Other", points)
    land[6]()
    check(Panel.widgets.start:IsShown() and not Panel.widgets.navStop:IsShown(), "another route, waiting: Start, not Stop")
    addon.Navigator:Stop()

    -- Docked with the map closed, the window is "shown" and can't be seen: a route that waits for Start brings it up.
    WorldMapFrame._shown = false
    Panel:SetDocked(true)
    if not frame:IsShown() then Panel:Toggle(); Panel:PutAway(); frame:Show() end      -- as after the map was open
    check(frame:IsShown() and not frame:IsVisible(), "docked to the closed map")
    Panel:RouteToPoints("Unseen", points)
    check(frame:IsVisible() and Panel:GetState().view == "route", "the window comes up with it")
    land[7]()
    check(Panel:GetState().plan, "and its plan")
    Panel:PutAway()
    MultiRoute.Run = realRun
end
