local addonName, addon = ...

-- The small window that follows a trip once it has started: the step you are on, and what
-- matters for that kind of step (distance on foot, a bar in flight or on a boat, a button for
-- a hearthstone or teleport), then "Destination reached". It hangs off the screen, not the
-- map, so it stays while you run around with the map closed; drag it where you like.
-- The what-to-show logic is Navigation.lua's; this file only draws its model. Styling goes
-- through addon.Theme, and frames are built on first use.

local Navigator = {}
addon.Navigator = Navigator

local L = addon.L
local Theme = addon.Theme
local Journey = addon.Journey
local Navigation = addon.Navigation

local WIDTH, HEIGHT, PAD = 354, 142, 14
local INNER = WIDTH - 2 * PAD
local INTERVAL = 0.5            -- seconds between updates
local POINTER_INTERVAL = 0.05   -- and between turns of the arrow (and the yards beside it) on foot, in between
local ARROW = 54                -- the direction arrow, in pixels
local MINI_ROOM = 14            -- round the arrow on its own, for the button at its corner
local MINI_Y = 110              -- where it starts: this far above the middle of the screen, clear of the character
local LINGER = 5                -- seconds "arrived" stays up before the window closes itself

local ui

local METRES_PER_YARD = 0.9144

-- "N yards" or "N metres", by the "units" setting.
local function distanceText(yards)
    if addon.Options:Get("units") == "metres" then
        return L["NAV_DISTANCE_METRES"]:format(math.floor(yards * METRES_PER_YARD + 0.5))
    end
    return L["NAV_DISTANCE"]:format(math.floor(yards + 0.5))
end

-- Each update of the trip goes to the panel, and to the Daylight UI plugin when that is loaded (nil: no trip now).
local function tripUpdate(model)
    addon.Panel:OnTripUpdate(model)
    if addon.RoutePin then addon.RoutePin:OnTrip(model) end
    if addon.DaylightPlugin then addon.DaylightPlugin:OnTrip(model) end
end

-- The window holds a secure button (ui.use), so in combat the game counts the whole window as protected: it can't be
-- shown, hidden, moved or scaled until combat ends (ADDON_ACTION_BLOCKED). The real hide, a show of a hidden window, its
-- placing and its scale wait for PLAYER_REGEN_ENABLED. A hide in combat leaves the window up, saying it closes when
-- combat ends: faded out instead, it still took clicks and its button still cast, unseen. (Render leaves it saying so.)
local function closingNotice()
    ui.count:SetText("")
    ui.step:SetText(L["NAV_CLOSES_AFTER_COMBAT"])
    ui.status:SetText("")
    ui.note:SetText("")
    ui.left:SetText("")
    ui.bar:Hide()
    ui.arrow:Hide()
    ui.pointing = false
end

local function setShown(on)
    local frame = ui.frame
    if not on then ui.mini:Hide() end                           -- not protected: goes at once, in combat too
    if InCombatLockdown() then
        ui.pending = on
        if not on and frame:IsShown() then closingNotice() end
        return                                                  -- a hidden window is shown and placed once combat ends
    end
    ui.pending = nil
    frame:SetShown(on)
end

-- The arrow on its own (the window's minimize button): it stands in for the window while a step on foot has a way to
-- point; any other step (a flight, a hearthstone to click, a boat, arrival) brings the window back for as long as it
-- lasts. Kept in the saved variables, like where the arrow was dragged to (navArrowPos: from the middle of the screen,
-- in UIParent's units). It has no secure button, so unlike the window it can come and go in combat. The arrow takes no
-- mouse at all, so clicks and mouseovers reach the world under it; only the small button at its corner does, and that
-- shows only while the cursor is near.
local function wantsSmall()
    return MapzerothRebuildDB ~= nil and MapzerothRebuildDB.navSmall == true
end

local function placeMini()
    local at = MapzerothRebuildDB and MapzerothRebuildDB.navArrowPos
    local scale = addon.Options:Get("scale")
    ui.mini:ClearAllPoints()
    ui.mini:SetPoint("CENTER", UIParent, "CENTER", (at and at.x or 0) / scale, (at and at.y or MINI_Y) / scale)
end

local function saveMini()
    local x, y = ui.mini:GetCenter()
    local midX, midY = UIParent:GetCenter()
    if not (x and midX) then return end
    local scale = addon.Options:Get("scale")
    MapzerothRebuildDB = MapzerothRebuildDB or {}
    MapzerothRebuildDB.navArrowPos = { x = x * scale - midX, y = y * scale - midY }
    placeMini()
end

-- The corner button, only with the cursor near (not while it steers the camera: hidden then, it sits where it was).
local function hoverMini()
    if not ui.mini:IsShown() then return end
    local near = ui.miniMoving or (ui.mini:IsMouseOver() and not (IsMouselooking and IsMouselooking()))
    ui.restore:SetShown(near and true or false)
end

-- Which of the two this update shows. In combat the window can't change: it stays as it is beside the arrow, and the
-- first update after combat puts it right.
local function arrange(model)
    local onFoot = model and model.kind == "walk" and not (model.finished or model.offRoute) and model.heading or nil
    local small = onFoot ~= nil and not ui.away and wantsSmall()
    ui.minimize:SetShown(onFoot ~= nil)
    if small then ui.miniArrow:SetRotation(onFoot) end
    ui.mini:SetShown(small)
    if not small then ui.restore:Hide() end
    if not model or ui.away or InCombatLockdown() then return end
    if small then
        ui.frame:Hide()
    elseif not ui.frame:IsShown() then
        Navigator:Place()
        ui.frame:Show()
    end
end

-- The window's minimize button and the arrow's restore button.
function Navigator:SetSmall(on)
    MapzerothRebuildDB = MapzerothRebuildDB or {}
    MapzerothRebuildDB.navSmall = on and true or nil
    if ui and Navigation:IsActive() then self:Tick() end
end

function Navigator:ApplyScale()
    if not ui then return end
    ui.mini:SetScale(addon.Options:Get("scale"))
    placeMini()
    if InCombatLockdown() then
        ui.rescale = true
        return
    end
    ui.frame:SetScale(addon.Options:Get("scale"))
end

local function onUpdate(_, elapsed)
    ui.timer = (ui.timer or 0) + elapsed
    ui.pointerTimer = (ui.pointerTimer or 0) + elapsed
    if ui.timer >= INTERVAL then
        ui.timer, ui.pointerTimer = 0, 0
        Navigator:Tick()
    elseif ui.pointerTimer >= POINTER_INTERVAL then
        ui.pointerTimer = 0
        Navigator:Point()
        hoverMini()
    end
end
Navigator.OnUpdate = onUpdate           -- for tests

local function running(on)
    ui.events:SetScript("OnUpdate", on and onUpdate or nil)
end

-- Combat is over: do what it held back.
local function afterCombat()
    if ui.rescale then
        ui.rescale = nil
        Navigator:ApplyScale()
    end
    local pending = ui.pending
    if pending == nil then return end
    if pending and not ui.frame:IsShown() then Navigator:Place() end
    setShown(pending)
    if pending then Navigator:Tick() end
end

-- Where the window sits. Where the player last dragged it, kept in the saved variables; until they have, just
-- below the panel (the picker), so a trip starts under it instead of somewhere across the screen. The panel's
-- position is read once, here, not followed: the trip window has to stay put when the map closes.
function Navigator:SavePosition()
    local left, top = ui.frame:GetLeft(), ui.frame:GetTop()
    if not (left and top) then return end
    MapzerothRebuildDB = MapzerothRebuildDB or {}
    MapzerothRebuildDB.navPos = { x = left, y = top }
end

function Navigator:Place()
    local frame = ui.frame
    frame:ClearAllPoints()
    local saved = MapzerothRebuildDB and MapzerothRebuildDB.navPos
    if saved then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
        return
    end
    local panel = addon.Panel and addon.Panel:GetFrame()
    local left, bottom = panel and panel:GetLeft(), panel and panel:GetBottom()
    if left and bottom then
        -- Screen units differ between the two frames (the panel lives under the map, which can be scaled).
        local ratio = panel:GetEffectiveScale() / frame:GetEffectiveScale()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left * ratio, bottom * ratio - 4)
        return
    end
    frame:SetPoint("TOP", UIParent, "TOP", 0, -160)
end

local function build()
    ui = {}
    Navigator.widgets = ui              -- for tests
    addon.Options:OnChange(function(key) if key == "scale" then Navigator:ApplyScale() end end)
    local frame = Theme:Panel(UIParent, "MapzerothRebuildNavigator")
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -160)         -- until Place puts it where it belongs
    frame:SetFrameStrata("HIGH")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        if not InCombatLockdown() then self:StartMoving() end      -- protected in combat (setShown)
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        Navigator:SavePosition()
    end)
    frame:Hide()
    ui.frame = frame
    -- The trip's clock runs on this frame, never hidden, so a trip goes on with the window put away; only while one runs.
    ui.events = CreateFrame("Frame")
    ui.events:RegisterEvent("PLAYER_REGEN_ENABLED")
    ui.events:SetScript("OnEvent", afterCombat)

    ui.title = Theme:Text(frame, "title")
    ui.title:SetPoint("TOPLEFT", PAD, -12)
    ui.title:SetWidth(INNER - 180)
    ui.title:SetWordWrap(false)

    ui.count = Theme:Text(frame, "dim")
    ui.count:SetPoint("TOPRIGHT", -(PAD + 106), -15)
    ui.count:SetJustifyH("RIGHT")

    ui.stop = Theme:Button(frame, L["NAV_STOP"], 50, 20)
    ui.stop:SetPoint("TOPRIGHT", -PAD, -12)
    ui.stop:SetScript("OnClick", function() Navigator:Stop() end)

    -- Plan the route again from where the player is (they left it, and the steps no longer fit).
    ui.recalc = Theme:IconButton(frame, 20, "reroute", L["NAV_RECALC"])
    ui.recalc:SetPoint("TOPRIGHT", -(PAD + 80), -12)
    ui.recalc:SetScript("OnClick", function() Navigator:Recalculate() end)

    -- On to the next step without reaching this one's exact spot (the general area was enough).
    ui.skip = Theme:IconButton(frame, 20, "skip", L["NAV_SKIP"])
    ui.skip:SetPoint("TOPRIGHT", -(PAD + 56), -12)
    ui.skip.icon:SetRotation(-math.pi / 2)              -- the navigator's own arrow, pointing right
    ui.skip:SetScript("OnClick", function() Navigator:Skip() end)

    -- Down to just the arrow. In the bottom corner, which only a step without an arrow uses (arrange hides it then).
    ui.minimize = Theme:SignButton(frame, 20, "minus", L["NAV_MINIMIZE"])
    ui.minimize:SetPoint("BOTTOMRIGHT", -PAD, 12)
    ui.minimize:SetScript("OnClick", function() Navigator:SetSmall(not wantsSmall()) end)
    ui.minimize:Hide()

    -- LOW: the game's windows, and the map, open over it.
    ui.mini = CreateFrame("Frame", nil, UIParent)
    ui.mini:SetSize(ARROW + 2 * MINI_ROOM, ARROW + 2 * MINI_ROOM)
    ui.mini:SetFrameStrata("LOW")
    ui.mini:SetClampedToScreen(true)
    ui.mini:SetMovable(true)
    ui.mini:EnableMouse(false)
    ui.mini:Hide()
    ui.miniArrow = Theme:Arrow(ui.mini, ARROW)
    ui.miniArrow:SetPoint("CENTER")
    -- A click brings the window back, a drag moves the arrow.
    ui.restore = Theme:SignButton(ui.mini, 20, "plus", L["NAV_RESTORE"], true)
    ui.restore:SetPoint("TOPRIGHT")
    ui.restore:RegisterForDrag("LeftButton")
    ui.restore:SetScript("OnMouseDown", function() ui.miniDragged = nil end)
    ui.restore:SetScript("OnDragStart", function()
        ui.miniMoving, ui.miniDragged = true, true
        ui.mini:StartMoving()
    end)
    ui.restore:SetScript("OnDragStop", function()
        ui.miniMoving = nil
        ui.mini:StopMovingOrSizing()
        saveMini()
    end)
    ui.restore:SetScript("OnClick", function()
        if not ui.miniDragged then Navigator:SetSmall(false) end        -- letting go of a drag isn't a click
    end)
    -- Hidden in the middle of a drag (the step ended): the drag ends there.
    ui.restore:SetScript("OnHide", function(self)
        Theme:HideTooltip(self)
        if ui.miniMoving then
            ui.miniMoving = nil
            ui.mini:StopMovingOrSizing()
            saveMini()
        end
    end)
    ui.restore:Hide()

    ui.step = Theme:Text(frame, "body")
    ui.step:SetPoint("TOPLEFT", PAD, -38)
    ui.step:SetWidth(INNER)
    ui.step:SetWordWrap(true)
    ui.step:SetMaxLines(2)

    -- On foot: an arrow that turns to point at the destination, relative to where you face.
    ui.arrow = Theme:Arrow(frame, ARROW)
    ui.arrow:SetPoint("TOPLEFT", PAD, -68)
    ui.arrow:Hide()

    ui.status = Theme:Text(frame, "accent")
    ui.status:SetPoint("TOPLEFT", PAD, -74)
    ui.status:SetWidth(INNER - 90)
    ui.status:SetWordWrap(false)

    -- On foot with no line to follow: a note beside the arrow, under the yards, that it points straight there.
    ui.note = Theme:Text(frame, "warn")
    ui.note:SetPoint("TOPLEFT", PAD + ARROW + 8, -106)
    ui.note:SetWidth(INNER - ARROW - 8)
    ui.note:SetWordWrap(false)

    ui.left = Theme:Text(frame, "dim")
    ui.left:SetPoint("TOPRIGHT", -PAD, -74)
    ui.left:SetJustifyH("RIGHT")

    -- Bottom strip: a progress bar for flights and boats, or a button for something to use.
    ui.bar = Theme:Bar(frame, INNER, 12)
    ui.bar:SetPoint("BOTTOMLEFT", PAD, 16)

    -- A secure button: it can cast a spell or use an item on a click, but its attributes can only
    -- be changed out of combat.
    -- It shows the spell's or item's own icon beside its name.
    ui.use = Theme:ActionButton(frame, INNER, 34, "SecureActionButtonTemplate")
    ui.use:SetPoint("BOTTOMLEFT", PAD, 10)
    ui.use:RegisterForClicks("AnyUp", "AnyDown")
    -- For an "Equip" step the button is not secure (equipping isn't protected): after the click, put the item on.
    -- (Registered for both press and release: equip once, on the release.)
    ui.use:SetScript("PostClick", function(self, _, down)
        if self.equipItem and not down then addon.Equipment:Equip(self.equipItem) end
    end)

    Navigator:ApplyScale()
end

-- Sets what the use-button does for this step, if we can (not in combat).
local function configureUse(step)
    if InCombatLockdown() then
        ui.status:SetText(L["NAV_COMBAT"])
        return
    end
    ui.use:Enable()
    if ui.useStep == step then return end
    ui.useStep = step

    local source = step.source or {}
    local label = step.text
    ui.use:SetIcon(Theme:StepIcon(step.method, step.source))
    ui.use.equipItem = nil
    if step.method == "equip" then
        ui.use:SetAttribute("type", nil)
        ui.use:SetAttribute("item", nil)
        ui.use:SetAttribute("spell", nil)
        ui.use.equipItem = source.itemID
        ui.use.label:SetText(label)
        return
    end
    if source.itemID then
        ui.use:SetAttribute("type", "item")
        ui.use:SetAttribute("item", "item:" .. source.itemID)
        ui.use:SetAttribute("spell", nil)
        local name = addon:GetAbilityLabel(source)
        label = name and L["STEP_USE_ITEM"]:format(name) or label
    elseif source.spellID then
        ui.use:SetAttribute("type", "spell")
        ui.use:SetAttribute("spell", source.spellID)
        ui.use:SetAttribute("item", nil)
        local name = addon:GetAbilityLabel(source)
        label = name and L["STEP_CAST"]:format(name) or label
    end
    ui.use.label:SetText(label)
end

-- The player flew somewhere the route didn't go (a mis-click; to change their mind they can stop and pick
-- again): plan the way on from where they landed.
-- Follows `plan` instead of the trip being followed; false when there is no plan to follow.
-- airborneSince (optional): the plan begins with the flight the player is on (Navigation:Start).
local function restart(entry, plan, airborneSince)
    if not (plan and #plan.steps > 0) then return false end
    plan.holiday = entry and entry.holiday              -- a holiday route keeps its look on the map
    Navigation:Start(entry, plan, "NAV_REROUTED", airborneSince)
    addon.Panel:OnRerouted(entry, plan)
    ui.useStep = nil
    -- The trip before may have got there or been stopped (the run back to the corpse): this one's end is still to
    -- come, and the clock runs again.
    ui.arrivedAt, ui.moment = nil, nil
    running(true)
    Navigator:Tick()
    return true
end

-- No route from here to go on with: the trip stops, and the screen's error line says why (it used to just vanish).
-- The player didn't ask for that, so the map waypoint it was going to stays.
local function noRoute(self)
    self:Stop(true)
    if UIErrorsFrame then UIErrorsFrame:AddMessage(L["ROUTE_NONE"], 1, 0.1, 0.1) end
end

function Navigator:Replan(entry, returnTo, source)
    local plan = Journey:PlanFromHere(entry, returnTo)
    if not restart(entry, plan) then noRoute(self) end
    if source and plan then Navigation:NoteReplan(source .. ":planned", nil, plan) end
end

-- A trip put aside (the run back to the corpse, UI/Corpse.lua) taken up again: planned from here over several frames
-- (a tour can take a while), unless the trip changed meanwhile. No route from here: the trip stops.
function Navigator:Resume(entry, returnTo)
    local before = Navigation:CurrentPlan()
    addon.MultiRoute:Run(function(yield) return Journey:PlanFromHere(entry, returnTo, yield) end, function(plan)
        if Navigation:CurrentPlan() ~= before then return end          -- another trip started (or this one stopped)
        if not restart(entry, plan) then noRoute(self) end
    end)
end

-- The recalculate button: the rest of the trip planned again from here. If no route can be found from here, the trip
-- goes on as it was.
function Navigator:Recalculate()
    local entry, returnTo = Navigation:ReplanTarget()
    if not entry then return end
    local plan = Journey:PlanFromHere(entry, returnTo)
    if restart(entry, plan) then Navigation:NoteReplan("user", "recalculate", plan) end
end

-- The rest of the trip planned again from here with what the ground router has since worked out (NavGround:Ready,
-- held back by Navigation:MayReplan). The trip is only replaced when the way changes: other steps, or the same steps
-- more than REFINE_SECONDS apart. Otherwise it goes on as it is, its walks' lines and times drawn in place.
Navigator.REFINE_SECONDS = 10
-- share (optional): how much of the first step is still ahead. A walk's seconds are the planner's (plannedSeconds): timed
-- again by its drawn line (MapRoute.GroundDrawn) they can't be told against a new plan's, whose lines aren't drawn yet.
local function signature(steps, from, share)
    local out, seconds = {}, 0
    for i = from, #steps do
        local st = steps[i]
        out[#out + 1] = tostring(st.method) .. ">" .. tostring(st.nodeID)
        seconds = seconds + (st.plannedSeconds or st.seconds or 0) * (i == from and share or 1)
    end
    return table.concat(out, ","), seconds
end

-- How much of the step being walked is still ahead, 0 to 1: what the window's time left says, less the later steps.
local function shareLeft(steps, model)
    local step = steps[model.index]
    if model.kind ~= "walk" or not (model.remaining and step and (step.seconds or 0) > 0) then return 1 end
    local left = model.remaining
    for i = model.index + 1, #steps do left = left - (steps[i].seconds or 0) end
    return math.max(0, math.min(1, left / step.seconds))
end

-- A plan's steps as a trip follows them: a round trip's way back after the way there (a tour's are one list already).
local function allSteps(plan)
    if not plan.back then return plan.steps end
    local out = {}
    for _, step in ipairs(plan.steps) do out[#out + 1] = step end
    for _, step in ipairs(plan.back.steps) do out[#out + 1] = step end
    return out
end

function Navigator:Refine(source)
    local entry, returnTo = Navigation:ReplanTarget()
    if not entry then return end
    local plan = Journey:PlanFromHere(entry, returnTo)
    if not (plan and #plan.steps > 0) then return end
    local current, model = Navigation:CurrentPlan(), Navigation:Model()
    if current and model and model.index then
        local a, sa = signature(current.steps, model.index, shareLeft(current.steps, model))
        local b, sb = signature(allSteps(plan), 1)
        -- the step being walked starts from the player now, so only its end and the rest are compared
        a, b = a:gsub("^[^>]*>", ""), b:gsub("^[^>]*>", "")
        if a == b and math.abs(sa - sb) <= self.REFINE_SECONDS then
            Navigation:NoteReplan(source, "kept: the same way", plan)
            return
        end
    end
    if restart(entry, plan) then Navigation:NoteReplan(source, "the way changed", plan) end
end

-- The skip button: the step counts as done, and the next one shows at once.
function Navigator:Skip()
    if Navigation:Skip(Navigation:Sample()) then self:Render(Navigation:Update(Navigation:Sample())) end
end

-- Show the current model of the trip.
function Navigator:Render(model)
    if not ui then return end
    -- Just took off on a flight the route doesn't have: the route from now on starts with that flight. If it can't
    -- be planned, the trip waits for the landing and plans again from there (model.offRoute, below).
    local flight = model and model.flightReplan
    if flight then
        local plan = Journey:PlanFromFlight(flight.entry, flight.returnTo, flight.from, flight.stops)
        if restart(flight.entry, plan, flight.takeoff) then
            Navigation:NoteReplan("takeoff", "a flight the route didn't have", plan)
            return
        end
    end
    ui.pointing = false             -- until a step on foot says otherwise
    -- The map and the minimap show the route of the trip that has been started, over any the panel is previewing.
    local plan = model and not model.finished and not model.replan and Navigation:CurrentPlan() or nil
    local index = model and model.index or nil
    if addon.RouteLines then addon.RouteLines:Follow(plan, index) end
    if addon.MinimapLines then addon.MinimapLines:Follow(plan, index) end
    if model and model.replan then
        self:Replan(model.entry, model.returnTo, model.source)
        return
    end
    addon.Equipment:Sync(model)             -- put back what an equip step replaced, once the trip is past using it
    arrange(model)
    if not model then
        running(false)
        setShown(false)
        tripUpdate(nil)
        return
    end

    local combat = InCombatLockdown()
    -- Put away in combat (setShown): the trip goes on, the window keeps saying it closes when combat ends.
    if combat and ui.pending == false then
        if model.finished then
            if not ui.arrivedAt then addon.RoutePin:ClearWaypoint(model.dest) end
            ui.arrivedAt = ui.arrivedAt or GetTime()
            if GetTime() - ui.arrivedAt >= LINGER then self:Stop() return end
        end
        tripUpdate(model)
        return
    end
    -- A new step, or the end: a theme that can draws the eye to the window (not as the trip first shows).
    local moment = model.finished and "end" or model.index
    if ui.moment ~= nil and moment ~= ui.moment then Theme:Pulse(ui.frame) end
    ui.moment = moment
    ui.title:SetText(model.destination or "")
    -- Planning again only makes sense standing on the ground: not once there, nor in the air or at sea.
    -- So does skipping a step: a flight or a ship that has left ends by itself.
    local grounded = not (model.finished or model.offRoute or model.phase == "flying" or model.phase == "underway")
    ui.recalc:SetShown(grounded)
    ui.skip:SetShown(grounded)

    if model.finished then
        -- Arrived: leave it up for a moment, then clear the trip (the same as pressing Close).
        if not ui.arrivedAt then addon.RoutePin:ClearWaypoint(model.dest) end
        ui.arrivedAt = ui.arrivedAt or GetTime()
        if GetTime() - ui.arrivedAt >= LINGER then
            self:Stop()
            return
        end
        ui.count:SetText("")
        ui.step:SetText(L["NAV_ARRIVED"])
        ui.status:SetText("")
        ui.note:SetText("")
        ui.left:SetText("")
        ui.bar:Hide()
        ui.arrow:Hide()
        if not combat then ui.use:Hide() end
        ui.stop.label:SetText(L["NAV_CLOSE"])
        tripUpdate(model)
        return
    end

    ui.stop.label:SetText(L["NAV_STOP"])
    ui.count:SetText(model.notice and L[model.notice] or L["NAV_STEP_OF"]:format(model.index, model.total))
    if model.offRoute then
        -- Somewhere the route doesn't go: say where, and that it will sort itself out on landing.
        ui.step:SetText(L["NAV_OFFROUTE"]:format(addon:GetNodeName(model.flyingTo)))
        ui.status:SetText("")
        ui.note:SetText("")
        ui.left:SetText("")
        ui.bar:Hide()
        ui.arrow:Hide()
        if not combat then ui.use:Hide() end
        tripUpdate(model)
        return
    end
    ui.step:SetText(model.step.text)
    ui.left:SetText(L["NAV_LEFT"]:format(Journey:FormatTime(model.remaining)))

    local status, showBar, showUse = "", false, false
    if model.kind == "walk" then
        ui.pointing = true          -- Point turns the arrow and counts the yards down between updates
        if model.distance then status = distanceText(model.distance) end
    elseif model.kind == "flight" then
        status = model.phase == "flying" and L["NAV_FLYING"] or L["NAV_WAIT_FLIGHT"]
        if model.overrun then status = L["NAV_LONGER"] end
        showBar = model.phase == "flying"
    elseif model.kind == "transport" then
        status = model.phase == "underway" and L["NAV_UNDERWAY"] or L["NAV_WAIT_BOARD"]
        if model.overrun then status = L["NAV_LONGER"] end
        showBar = model.phase == "underway"
    elseif model.kind == "ability" then
        showUse = true
        -- An item just put on has a cooldown before it can be used: say how long is left.
        local itemID = model.step.source and model.step.source.itemID
        local wait = itemID and model.step.method ~= "equip" and addon.Equipment:CooldownLeft(itemID) or 0
        if wait > 0.5 then status = L["NAV_ITEM_READY_IN"]:format(math.ceil(wait)) end
    elseif model.kind == "portal" then
        status = model.step and model.step.clickPortal and L["NAV_PORTAL_CLICK"] or L["NAV_PORTAL"]
    end
    ui.status:SetText(status)
    local problem = model.kind == "walk" and addon.NavGround and addon.NavGround:LineProblem(model.step)
    ui.note:SetText(problem and L[problem == "missing" and "NAV_NO_GROUND" or "NAV_NO_LINE"] or "")

    -- The arrow, when we know which way the player is facing; the text moves aside for it.
    local heading = model.kind == "walk" and model.heading
    ui.arrow:SetShown(heading ~= nil and heading ~= false)
    if heading then ui.arrow:SetRotation(heading) end
    local indent = heading and (ARROW + 8) or 0
    ui.status:ClearAllPoints()
    ui.status:SetPoint("TOPLEFT", PAD + indent, heading and -88 or -74)     -- level with the arrow's middle
    ui.status:SetWidth(INNER - 90 - indent)
    ui.left:ClearAllPoints()
    ui.left:SetPoint("TOPRIGHT", -PAD, heading and -88 or -74)

    ui.bar:SetShown(showBar)
    if showBar then ui.bar:SetValue(model.progress or 0) end
    if not combat then ui.use:SetShown(showUse) end
    if showUse then configureUse(model.step) end
    tripUpdate(model)
end

-- Travel colours (setting travelColors, MapRoute.TravelColor): the arrow in the colour of the ground just ahead, else
-- the theme's (skin.arrow's) as usual.
local function tintArrow(drop, swim, climb)
    local r, g, b
    if addon.Options:Get("travelColors") then r, g, b = addon.MapRoute.TravelColor(swim, climb, drop and true or nil) end
    if not r then r, g, b = Theme:Color("accent") end
    ui.arrow:SetVertexColor(r, g, b)
    ui.miniArrow:SetVertexColor(r, g, b)
end

-- Between updates on foot: turn the arrow and count the yards down from where the player is now, nothing else.
-- (The arrow's showing and the text beside it are laid out by Render; this only changes what it already shows.)
function Navigator:Point()
    if not (ui and ui.pointing) then return end
    local distance, heading, drop, swim, climb = Navigation:Pointer()
    if heading then
        if ui.arrow:IsShown() then ui.arrow:SetRotation(heading) end
        ui.miniArrow:SetRotation(heading)
    end
    tintArrow(drop, swim, climb)
    if drop then
        ui.status:SetText(L["NAV_DROP_DOWN"])        -- a ledge close ahead, the way down (RoadNet's drops)
    elseif distance then
        ui.status:SetText(distanceText(distance))
    end
end

-- One update: read where the player is, move the trip on, redraw.
function Navigator:Tick()
    Navigator:Render(Navigation:Update(Navigation:Sample()))
    Navigator:CheckTomTom()
end

-- With the setting on, a tour of TomTom's waypoints drops the stops whose waypoint was deleted in TomTom, and the rest
-- is planned again from here (spread over frames, as the panel plans a tour). TomTom has no event for it: looked at once
-- a second, and not in the air or at sea (it waits for the landing). A rest that can't be planned leaves the trip as it
-- was, and isn't tried again for that trip.
local TOMTOM_CHECK_SECONDS = 1
function Navigator:CheckTomTom()
    if not (ui and addon.Options:Get("dropRemovedTomTom")) or ui.dropping then return end
    local now = GetTime and GetTime() or 0
    if ui.tomtomAt and now - ui.tomtomAt < TOMTOM_CHECK_SECONDS then return end
    ui.tomtomAt = now
    local plan = Navigation:CurrentPlan()
    if not plan or plan == ui.dropFailed then return end
    local model = Navigation:Model()
    if not model or model.finished or model.offRoute or model.phase == "flying" or model.phase == "underway" then return end
    if UnitOnTaxi and UnitOnTaxi("player") then return end     -- a trip re-planned in the air has a walk step meanwhile
    local points = addon:GetTomTomPoints()
    local gone = points and Navigation:StopsGone(addon.MultiRoute.PlaceIDs(points))
    if gone then self:DropStops(gone) end
end

-- The trip without the stops in `gone` (a set of place ids): none left ends it.
function Navigator:DropStops(gone)
    local entry, returnTo = Navigation:ReplanTarget(gone)
    if not (entry and entry.stops) then return end
    if #entry.stops == 0 then
        self:Stop()
        return
    end
    local before = Navigation:CurrentPlan()
    ui.dropping = true
    addon.MultiRoute:Run(function(yield) return Journey:PlanFromHere(entry, returnTo, yield) end, function(plan)
        ui.dropping = nil
        if Navigation:CurrentPlan() ~= before then return end          -- the trip changed or stopped meanwhile
        if not restart(entry, plan) then ui.dropFailed = before else Navigation:NoteReplan("tomtom", "stops deleted in TomTom", plan) end
    end)
end

-- Begin showing the trip that Navigation has been started on.
function Navigator:Show()
    if not ui then build() end
    ui.preview = nil                    -- a trip started from the tour's preview: it's the real thing now
    ui.useStep = nil
    ui.arrivedAt = nil
    ui.moment = nil
    ui.away = not addon.Options:Get("showNavigator")       -- the setting off: the trip starts with the window put away
    if not (ui.away or InCombatLockdown()) then self:Place() end   -- in combat, a hidden window is placed when it ends
    setShown(not ui.away)
    running(true)
    self:Tick()
end

function Navigator:Hide()
    if ui then setShown(false) end
end

-- Whether the trip's window is put away (the panel's button, or the setting at the start).
function Navigator:IsAway()
    return ui ~= nil and ui.away == true
end

-- The panel's button: put the window away for this trip, or bring it back. Returns whether it is away now.
function Navigator:ToggleWindow()
    if not (ui and Navigation:IsActive()) then return false end
    ui.away = not ui.away
    if not (ui.away or ui.frame:IsShown() or InCombatLockdown()) then self:Place() end
    setShown(not ui.away)
    if not ui.away then self:Tick() end
    return ui.away
end

-- Stop following the trip and close the window. The map waypoint it was going to is cleared, unless keepWaypoint.
function Navigator:Stop(keepWaypoint)
    if ui then
        ui.arrivedAt = nil
        running(false)
    end
    local onTheWay = Navigation:ReplanTarget()         -- nil once it has got there: stopped by the player otherwise
    local dest = Navigation:TripDest()
    if onTheWay and addon.WaypointPrompt then addon.WaypointPrompt:OnTripStopped({ dest = dest }) end
    Navigation:Stop()
    if onTheWay and not keepWaypoint then addon.RoutePin:ClearWaypoint(dest) end
    addon.Equipment:Sync(nil)
    if addon.RouteLines then addon.RouteLines:Follow(nil) end
    if addon.MinimapLines then addon.MinimapLines:Follow(nil) end
    self:Hide()
    tripUpdate(nil)
end

-- The guided tour's look at the window with no trip on (UI/GuideStops.lua): the first step of `plan` (the route on
-- the panel) as it would show on foot, written straight into the window. Nothing is followed, drawn on the map or
-- told to anyone, and the clock doesn't run. False when it can't: in combat, or with a trip on (the tour shows that).
Navigator.PREVIEW_HEADING = 0.6         -- the arrow, turned a little to the left
Navigator.PREVIEW_YARDS = 120
function Navigator:Preview(plan, destination)
    local step = plan and plan.steps and plan.steps[1]
    if not step or InCombatLockdown() or Navigation:IsActive() then return false end
    if not ui then build() end
    ui.preview = true
    self:Place()
    ui.title:SetText(destination or "")
    ui.count:SetText(L["NAV_STEP_OF"]:format(1, #plan.steps))
    ui.note:SetText("")
    ui.step:SetText(step.text or "")
    ui.stop.label:SetText(L["NAV_STOP"])
    ui.recalc:Show()
    ui.skip:Show()
    ui.minimize:Show()
    ui.bar:Hide()
    ui.use:Hide()
    ui.arrow:Show()
    ui.arrow:SetRotation(Navigator.PREVIEW_HEADING)
    ui.status:ClearAllPoints()
    ui.status:SetPoint("TOPLEFT", PAD + ARROW + 8, -88)
    ui.status:SetWidth(INNER - 90 - ARROW - 8)
    ui.status:SetText(distanceText(Navigator.PREVIEW_YARDS))
    ui.left:ClearAllPoints()
    ui.left:SetPoint("TOPRIGHT", -PAD, -88)
    ui.left:SetText(L["NAV_LEFT"]:format(Journey:FormatTime(plan.cost or 0)))
    ui.frame:Show()
    return true
end

-- The preview over: the window goes, unless a trip has started meanwhile (its next update redraws it).
function Navigator:EndPreview()
    if not (ui and ui.preview) then return end
    ui.preview = nil
    ui.moment = nil
    if not Navigation:IsActive() then setShown(false) end
end

function Navigator:InPreview()
    return ui ~= nil and ui.preview == true
end
