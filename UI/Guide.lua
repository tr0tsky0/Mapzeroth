local addonName, addon = ...

-- The guided tour, and the "what's new" box after an update. (Named Guide: a "tour" in this addon's code is a route
-- through several stops, MultiRoute.lua.)
--
-- The tour dims the screen except one lit part of Mapzeroth, with a card beside it: a title, a few lines, "3 of 10",
-- and Back, Next and Skip tour. Escape skips too, and a fight ends it at once, remembering the stop (/mz tour carries
-- on from there). Its stops are in UI/GuideStops.lua, each added with Guide:Add(id, def):
--   order               where it comes in the tour
--   title, text         locale keys' text, or functions returning text
--   ruleset             (optional) "forever" or "modern": only in that game
--   available()         (optional) false leaves the stop out
--   enter(ctx), leave(ctx)   (optional) set the stop up and put it back. ctx lasts the whole tour; Guide.Undo(ctx, fn)
--                       queues fn for when the tour ends, however it ends.
--   part()              the regions to light (one box round those shown); none shown: the card sits in the middle
--   look                true: the lit part can be seen but not clicked (the trip window's preview, a quest's arrow)
--   wait                text added while the part isn't on screen (the map: "Open your map"); the light moves to it
--                       once it shows
-- Guide:Run(list, opts) runs any list of stops (the what's-new box's Show me runs a few).
--
-- The dim is four dark frames round the light that take the mouse, so the lit part stays usable and nothing else
-- is clicked by mistake. The keyboard is never taken: game keys still work, and Escape closes the layer as one of
-- the game's special frames. Only our own frames: the map is never opened or closed from here (that taints it), and
-- no StaticPopup (it taints gamepad mode on Forever): the questions are our own frame, styled by addon.Theme.
--
-- At login (a few seconds in, never in combat) a new player is asked once whether to take the tour; "Not now" asks
-- again at the next login, up to MAX_ASKS times. A player who had Mapzeroth before gets the newest entry of
-- WhatsNew.lua they haven't seen instead, once. A new install counts every entry as seen. Kept in
-- MapzerothRebuildDB.guide: seen (this code has run), newPlayer, asked, done, resume (a stop id), notesSeen (a version).

local Guide = {}
addon.Guide = Guide

local L = addon.L
local Theme = addon.Theme

Guide.CARD_W = 330          -- the card's width
Guide.PAD = 14              -- inside the card and the questions
Guide.GAP = 14              -- from the light to the card
Guide.MARGIN = 8            -- the card stays this far inside the screen
Guide.LIGHT_PAD = 6         -- round the lit part
Guide.DIM = 0.6             -- how dark the rest of the screen goes
Guide.EDGE = 2              -- the light's outline
Guide.FOLLOW = 0.2          -- seconds between looks at where the lit part is now
Guide.ASK_DELAY = 5         -- seconds after login before the question
Guide.MAX_ASKS = 3
Guide.TOAST_TIME = 6
Guide.NOTICE_W = 400
Guide.NOTICE_Y = -140       -- the questions, down from the top of the screen
Guide.BTN_H = 22

local stops, order = {}, {}
Guide.stops = stops

local S                     -- the running tour: { list, opts, i, ctx, drawn }
local ui                    -- the layer and card, once built
local fresh                 -- no saved variables at all when the addon loaded: a new install

-- Saved state
local function db()
    MapzerothRebuildDB = MapzerothRebuildDB or {}
    MapzerothRebuildDB.guide = MapzerothRebuildDB.guide or {}
    return MapzerothRebuildDB.guide
end
Guide.DB = db

-- Errors in a stop's own code are reported (BugSack and the like) and the tour goes on.
local function safe(fn, ...)
    if not fn then return end
    local ok, err = pcall(fn, ...)
    if not ok and geterrorhandler then geterrorhandler()(err) end
    return ok, err
end

local function textOf(v)
    if type(v) == "function" then
        local ok, text = pcall(v)
        return ok and text or ""
    end
    return v or ""
end

function Guide.Undo(ctx, fn)
    ctx.undo = ctx.undo or {}
    ctx.undo[#ctx.undo + 1] = fn
end

-- Stops

function Guide:Add(id, def)
    def.id = id
    if not stops[id] then order[#order + 1] = id end
    stops[id] = def
end

-- This player's stops in order: all of them, or only the ids given.
function Guide:List(ids)
    local want
    if ids then
        want = {}
        for _, id in ipairs(ids) do want[id] = true end
    end
    local list = {}
    for _, id in ipairs(order) do
        local d = stops[id]
        if (not want or want[id]) and (not d.ruleset or d.ruleset == addon.RULESET) then
            local ok, on = true, true
            if d.available then ok, on = pcall(d.available) end
            if ok and on then list[#list + 1] = d end
        end
    end
    table.sort(list, function(a, b) return (a.order or 0) < (b.order or 0) end)
    return list
end

-- Placing the light and the card (in UIParent's units, y up)

-- A region's box on screen, or nil while it isn't shown.
function Guide.BoxOf(region)
    if not (type(region) == "table" and region.IsVisible and region:IsVisible()) then return nil end
    local l, b, r, t = region:GetLeft(), region:GetBottom(), region:GetRight(), region:GetTop()
    if not (l and b and r and t) then return nil end
    local scaled = region.GetEffectiveScale and region or region:GetParent()
    local k = scaled:GetEffectiveScale() / UIParent:GetEffectiveScale()
    return { l = l * k, b = b * k, r = r * k, t = t * k }
end

-- One box round every region shown of those part() returns, or nil.
local function partBox(step)
    if not step.part then return nil end
    local got = { pcall(step.part) }
    if not got[1] then return nil end
    local box
    for i = 2, table.maxn(got) do
        local b = Guide.BoxOf(got[i])
        if b then
            box = box and { l = math.min(box.l, b.l), b = math.min(box.b, b.b),
                            r = math.max(box.r, b.r), t = math.max(box.t, b.t) } or b
        end
    end
    return box
end

-- Top left of a w x h card beside a light at rect on a sw x sh screen: to its right, else below, left, above, and
-- last over its middle (a light as big as the screen). Always inside the screen.
function Guide.CardSpot(rect, w, h, sw, sh)
    local gap, edge = Guide.GAP, Guide.MARGIN
    local x, top
    if sw - rect.r >= w + gap + edge then x, top = rect.r + gap, rect.t
    elseif rect.b >= h + gap + edge then x, top = rect.l, rect.b - gap
    elseif rect.l >= w + gap + edge then x, top = rect.l - gap - w, rect.t
    elseif sh - rect.t >= h + gap + edge then x, top = rect.l, rect.t + gap + h
    else x, top = (rect.l + rect.r - w) / 2, (rect.b + rect.t + h) / 2 end
    x = math.max(edge, math.min(sw - w - edge, x))
    top = math.max(h + edge, math.min(sh - edge, top))
    return x, top
end

-- The layer

local function build()
    ui = {}
    Guide.widgets = ui                      -- for tests
    local layer = CreateFrame("Frame", "MapzerothRebuildGuide", UIParent)
    layer:SetAllPoints(UIParent)
    layer:SetFrameStrata("FULLSCREEN_DIALOG")
    layer:Hide()
    ui.layer = layer
    -- Escape closes the game's special frames, ours among them: that's a skip.
    if UISpecialFrames then table.insert(UISpecialFrames, "MapzerothRebuildGuide") end
    layer:SetScript("OnHide", function() if S then Guide:Stop("skip") end end)

    ui.dims = {}
    for i = 1, 4 do
        local d = CreateFrame("Frame", nil, layer)
        d:EnableMouse(true)
        d.tex = d:CreateTexture(nil, "BACKGROUND")
        d.tex:SetAllPoints()
        d.tex:SetColorTexture(0, 0, 0, Guide.DIM)
        ui.dims[i] = d
    end
    -- Over the light for a stop that's only to look at: takes the clicks, draws nothing.
    ui.cover = CreateFrame("Frame", nil, layer)
    ui.cover:EnableMouse(true)
    ui.edges = {}
    for i = 1, 4 do ui.edges[i] = layer:CreateTexture(nil, "ARTWORK") end

    local card = Theme:Panel(layer, "MapzerothRebuildGuideCard")
    card:SetWidth(Guide.CARD_W)
    card:SetFrameLevel(layer:GetFrameLevel() + 20)
    card:EnableMouse(true)
    ui.card = card
    local inner = Guide.CARD_W - 2 * Guide.PAD

    ui.count = Theme:Text(card, "dim")
    ui.count:SetPoint("TOPRIGHT", -Guide.PAD, -Guide.PAD)
    ui.count:SetJustifyH("RIGHT")

    ui.title = Theme:Text(card, "title")
    ui.title:SetPoint("TOPLEFT", Guide.PAD, -Guide.PAD)
    ui.title:SetWidth(inner - 60)
    ui.title:SetWordWrap(false)

    ui.text = Theme:Text(card, "body")
    ui.text:SetPoint("TOPLEFT", Guide.PAD, -(Guide.PAD + 26))
    ui.text:SetWidth(inner)
    ui.text:SetWordWrap(true)

    ui.skip = Theme:Button(card, L["GUIDE_SKIP"], 90, Guide.BTN_H)
    ui.skip:SetPoint("BOTTOMLEFT", Guide.PAD, Guide.PAD)
    ui.skip:SetScript("OnClick", function() Guide:Stop("skip") end)
    ui.next = Theme:Button(card, L["GUIDE_NEXT"], 74, Guide.BTN_H, true)
    ui.next:SetPoint("BOTTOMRIGHT", -Guide.PAD, Guide.PAD)
    ui.next:SetScript("OnClick", function() Guide:Next() end)
    ui.back = Theme:Button(card, L["GUIDE_BACK"], 74, Guide.BTN_H)
    ui.back:SetPoint("RIGHT", ui.next, "LEFT", -8, 0)
    ui.back:SetScript("OnClick", function() Guide:Back() end)

    -- The lit part may move or change size while its stop shows (a window the player drags): the light follows.
    layer:SetScript("OnUpdate", function(_, elapsed)
        if not S then return end
        S.wait = (S.wait or 0) + elapsed
        if S.wait < Guide.FOLLOW then return end
        S.wait = 0
        local ok, err = pcall(Guide.Follow, Guide)
        if not ok then
            Guide:Stop("error")
            if geterrorhandler then geterrorhandler()(err) end
        end
    end)
end

local function key(rect)
    return rect and string.format("%d,%d,%d,%d", rect.l, rect.b, rect.r, rect.t) or "none"
end

-- The dark round the light (rect nil: all of it), the outline and the look-only cover.
local function light(rect, look)
    local layer = ui.layer
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    local r = rect or { l = sw / 2, b = sh / 2, r = sw / 2, t = sh / 2 }
    local top, bottom, left, right = ui.dims[1], ui.dims[2], ui.dims[3], ui.dims[4]
    for _, d in ipairs(ui.dims) do d:ClearAllPoints() end
    top:SetPoint("BOTTOMLEFT", layer, "BOTTOMLEFT", 0, r.t)
    top:SetPoint("TOPRIGHT", layer, "TOPRIGHT")
    bottom:SetPoint("BOTTOMLEFT", layer, "BOTTOMLEFT")
    bottom:SetPoint("TOPRIGHT", layer, "BOTTOMRIGHT", 0, r.b)
    left:SetPoint("BOTTOMLEFT", layer, "BOTTOMLEFT", 0, r.b)
    left:SetPoint("TOPRIGHT", layer, "BOTTOMLEFT", r.l, r.t)
    right:SetPoint("BOTTOMLEFT", layer, "BOTTOMLEFT", r.r, r.b)
    right:SetPoint("TOPRIGHT", layer, "BOTTOMRIGHT", 0, r.t)

    local cr, cg, cb = Theme:Color("accent")
    local e = Guide.EDGE
    local sides = {
        { r.l - e, r.t, r.r + e, r.t + e }, { r.l - e, r.b - e, r.r + e, r.b },
        { r.l - e, r.b, r.l, r.t }, { r.r, r.b, r.r + e, r.t },
    }
    for i, tex in ipairs(ui.edges) do
        local s = sides[i]
        tex:ClearAllPoints()
        tex:SetPoint("BOTTOMLEFT", layer, "BOTTOMLEFT", s[1], s[2])
        tex:SetPoint("TOPRIGHT", layer, "BOTTOMLEFT", s[3], s[4])
        tex:SetColorTexture(cr, cg, cb, 1)
        tex:SetShown(rect ~= nil)
    end

    ui.cover:ClearAllPoints()
    ui.cover:SetPoint("BOTTOMLEFT", layer, "BOTTOMLEFT", r.l, r.b)
    ui.cover:SetPoint("TOPRIGHT", layer, "BOTTOMLEFT", r.r, r.t)
    ui.cover:SetShown(rect ~= nil and look == true)
end

-- The card's height once its text is in.
local function fitCard()
    ui.text:SetHeight(0)
    local th = math.ceil(ui.text:GetStringHeight() or 0)
    ui.text:SetHeight(math.max(1, th))
    local h = Guide.PAD * 2 + 26 + th + 14 + Guide.BTN_H
    ui.card:SetHeight(h)
    return h
end

-- Draw the stop the tour is on: its words, the light where its part is now, the card beside it.
local function paint()
    local step, n = S.list[S.i], #S.list
    local box = partBox(step)
    local body = textOf(step.text)
    if step.wait and not box then body = body .. "\n\n" .. textOf(step.wait) end
    ui.count:SetText(L["GUIDE_COUNT"]:format(S.i, n))
    ui.title:SetText(textOf(step.title))
    ui.text:SetText(body)
    ui.next.label:SetText(L[S.i == n and "GUIDE_DONE" or "GUIDE_NEXT"])
    if S.i == 1 then ui.back:Disable() else ui.back:Enable() end
    local h = fitCard()

    local rect
    if box then
        local p = Guide.LIGHT_PAD
        rect = { l = box.l - p, b = box.b - p, r = box.r + p, t = box.t + p }
    end
    light(rect, step.look)
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    local x, top
    if rect then x, top = Guide.CardSpot(rect, Guide.CARD_W, h, sw, sh)
    else x, top = (sw - Guide.CARD_W) / 2, (sh + h) / 2 end
    ui.card:ClearAllPoints()
    ui.card:SetPoint("TOPLEFT", ui.layer, "BOTTOMLEFT", x, top)
    S.drawn = key(rect and box)
end

-- Where the lit part is now: drawn again when it has moved, appeared or gone.
function Guide:Follow()
    if not S then return end
    local step = S.list[S.i]
    if key(partBox(step)) ~= S.drawn then paint() end
end

local function go(i)
    local prev = S.list[S.i]
    if prev and prev.leave then safe(prev.leave, S.ctx) end
    S.i = i
    local step = S.list[i]
    if step.enter then safe(step.enter, S.ctx) end
    paint()
end

-- Runs `list` (Guide:List) as a tour. opts: from (a stop id to start at), finished(how, stopID) with how "done",
-- "skip", "combat" or "error". False when it can't start (in combat, or nothing to show).
function Guide:Run(list, opts)
    if S then self:Stop("skip") end
    if (InCombatLockdown and InCombatLockdown()) or not list or #list == 0 then return false end
    if not ui then build() end
    opts = opts or {}
    S = { list = list, opts = opts, i = 0, ctx = {} }
    local start = 1
    for i, d in ipairs(list) do
        if d.id == opts.from then start = i end
    end
    ui.layer:Show()
    local ok, err = pcall(go, start)
    if not ok then
        self:Stop("error")
        if geterrorhandler then geterrorhandler()(err) end
        return false
    end
    return true
end

function Guide:Next()
    if not S then return end
    if S.i >= #S.list then return self:Stop("done") end
    go(S.i + 1)
end

function Guide:Back()
    if S and S.i > 1 then go(S.i - 1) end
end

-- Ends the tour, putting back whatever its stops changed.
function Guide:Stop(how)
    if not S then return end
    local run = S
    S = nil                                 -- first: hiding the layer below must not end it again
    local step = run.list[run.i]
    if step and step.leave then safe(step.leave, run.ctx) end
    local undo = run.ctx.undo or {}
    for i = #undo, 1, -1 do safe(undo[i]) end
    if ui then ui.layer:Hide() end
    if run.opts.finished then safe(run.opts.finished, how, step and step.id) end
end

function Guide:Running() return S ~= nil end
function Guide:StepID() return S and S.list[S.i] and S.list[S.i].id or nil end

-- A line at the bottom of the screen for a few seconds (never the chat window).
function Guide:Toast(text)
    if not ui then build() end
    if not ui.toast then
        local t = Theme:Panel(UIParent)
        t:SetFrameStrata("FULLSCREEN_DIALOG")
        t:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 180)
        t:SetHeight(36)
        t.text = Theme:Text(t, "body")
        t.text:SetPoint("CENTER")
        t:Hide()
        ui.toast = t
    end
    local t = ui.toast
    t.text:SetText(text)
    t:SetWidth(math.ceil(t.text:GetStringWidth() or 300) + 2 * Guide.PAD)
    t:Show()
    t.shownAt = GetTime()
    local at = t.shownAt
    if C_Timer and C_Timer.After then
        C_Timer.After(Guide.TOAST_TIME, function() if t.shownAt == at then t:Hide() end end)
    end
end

-- The intro tour

-- From where a fight stopped it, unless fromStart.
function Guide:StartTour(fromStart)
    local g = db()
    local from = not fromStart and g.resume or nil
    local started = self:Run(self:List(), { from = from, finished = function(how, id)
        local saved = db()
        saved.done = true
        if how == "combat" then
            saved.resume = id
            Guide:Toast(L["GUIDE_PAUSED"])
        elseif how == "skip" then
            Guide:Toast(L["GUIDE_SKIPPED"])
        end
    end })
    if started then
        g.resume = nil
    elseif InCombatLockdown and InCombatLockdown() then
        self:Toast(L["GUIDE_PAUSED"])               -- still fighting: where it stopped is kept
    end
    return started
end

-- The About page's button: the settings window covers the screen, so the tour starts once it closes.
-- onClosed (optional): called as the window closes.
function Guide:StartFromSettings(onClosed)
    local panel = SettingsPanel
    if not (panel and panel:IsShown()) then return self:StartTour(true) end
    self.afterSettings = true
    self.settingsClosed = onClosed
    if not self.settingsHooked then
        self.settingsHooked = true
        panel:HookScript("OnHide", function()
            if not Guide.afterSettings then return end
            Guide.afterSettings = nil
            local closed = Guide.settingsClosed
            Guide.settingsClosed = nil
            if closed then safe(closed) end
            if C_Timer and C_Timer.After then
                C_Timer.After(0.3, function() Guide:StartTour(true) end)
            else
                Guide:StartTour(true)
            end
        end)
    end
    return true
end

-- The questions (a new player's, what's new)

local function buildNotice()
    local f = Theme:Panel(UIParent, "MapzerothRebuildGuideNotice")
    f:SetWidth(Guide.NOTICE_W)
    f:SetPoint("TOP", UIParent, "TOP", 0, Guide.NOTICE_Y)
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)
    f:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, "MapzerothRebuildGuideNotice") end
    -- Closed any other way than a button (Escape): the caller's onClose.
    f:SetScript("OnHide", function()
        local close = ui.onClose
        ui.onClose = nil
        if close then safe(close) end
    end)
    local inner = Guide.NOTICE_W - 2 * Guide.PAD
    f.title = Theme:Text(f, "title")
    f.title:SetPoint("TOPLEFT", Guide.PAD, -Guide.PAD)
    f.title:SetWidth(inner)
    f.text = Theme:Text(f, "body")
    f.text:SetPoint("TOPLEFT", Guide.PAD, -(Guide.PAD + 26))
    f.text:SetWidth(inner)
    f.text:SetWordWrap(true)
    f.buttons = {}
    for i = 1, 3 do
        local b = Theme:Button(f, "", 80, Guide.BTN_H, i == 1)
        if i == 1 then b:SetPoint("BOTTOMRIGHT", -Guide.PAD, Guide.PAD)
        else b:SetPoint("RIGHT", f.buttons[i - 1], "LEFT", -8, 0) end
        b:SetScript("OnClick", function(self)
            ui.onClose = nil
            f:Hide()
            if self.action then safe(self.action) end
        end)
        f.buttons[i] = b
    end
    ui.notice = f
end

-- A question: buttons = { { label, fn }, ... } from the right, the first the main one. onClose: Escape.
function Guide:Notice(title, text, buttons, onClose)
    if not ui then build() end
    if not ui.notice then buildNotice() end
    local f = ui.notice
    ui.onClose = nil
    f:Hide()
    f.title:SetText(title)
    f.text:SetText(text)
    f.text:SetHeight(0)
    local th = math.ceil(f.text:GetStringHeight() or 0)
    f.text:SetHeight(math.max(1, th))
    for i, b in ipairs(f.buttons) do
        local spec = buttons[i]
        b:SetShown(spec ~= nil)
        if spec then
            b.label:SetText(spec[1])
            b:SetWidth(math.max(80, math.ceil(b.label:GetStringWidth() or 0) + 24))
            b.action = spec[2]
        end
    end
    f:SetHeight(Guide.PAD * 2 + 26 + th + 16 + Guide.BTN_H)
    f:Show()
    ui.onClose = onClose
    return f
end

function Guide:NoticeShown()
    return ui ~= nil and ui.notice ~= nil and ui.notice:IsShown()
end

function Guide:Ask()
    local g = db()
    g.asked = (g.asked or 0) + 1
    return self:Notice(L["GUIDE_ASK_TITLE"], L["GUIDE_ASK_TEXT"], {
        { L["GUIDE_ASK_YES"], function() Guide:StartTour(true) end },
        { L["GUIDE_ASK_LATER"] },
        { L["GUIDE_ASK_NEVER"], function() db().done = true end },
    })
end

-- What's new

-- Whether version a is newer than b (nil b: anything is). Only the numbers count: "2.0.0-dev" is 2.0.0.
function Guide.Newer(a, b)
    if not a then return false end
    if not b then return true end
    local pa, pb = {}, {}
    for n in tostring(a):gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in tostring(b):gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x > y end
    end
    return false
end

-- The newest entry of `news` (WhatsNew.lua, newest first) this game has, newer than `seen`; nil if none.
function Guide.NewsAfter(seen, news)
    for _, entry in ipairs(news or addon.WHATS_NEW or {}) do
        local version = entry[addon.RULESET]
        if version then
            if Guide.Newer(version, seen) then return entry, version end
            return nil
        end
    end
    return nil
end

-- The newest version with an entry in this game.
function Guide.LatestNews(news)
    for _, entry in ipairs(news or addon.WHATS_NEW or {}) do
        if entry[addon.RULESET] then return entry[addon.RULESET] end
    end
    return nil
end

-- What to put to the player at login: "ask", a what's-new entry, or nil.
function Guide.Choose(g, news)
    if g.newPlayer and not g.done and (g.asked or 0) < Guide.MAX_ASKS then return "ask" end
    return (Guide.NewsAfter(g.notesSeen, news))
end

function Guide:ShowNews(entry, version)
    if not entry then entry, version = Guide.NewsAfter(nil) end
    if not entry then return nil end
    version = version or entry[addon.RULESET]
    db().notesSeen = version
    local lines = {}
    for _, k in ipairs(entry.lines or {}) do lines[#lines + 1] = "- " .. L[k] end
    local buttons = { { L["NEWS_OK"] } }
    if entry.stops and #entry.stops > 0 then
        local wanted = entry.stops
        buttons = { { L["NEWS_SHOW"], function()
            for _, id in ipairs(wanted) do
                if id == "intro" then return Guide:StartTour(true) end
            end
            Guide:Run(Guide:List(wanted))
        end }, { L["NEWS_OK"] } }
    end
    return self:Notice(L["NEWS_TITLE"]:format(version), table.concat(lines, "\n"), buttons)
end

-- At login: the question or what's new, once out of combat.
function Guide:Greet()
    if InCombatLockdown and InCombatLockdown() then
        self.greetPending = true
        return
    end
    self.greetPending = nil
    local g = db()
    if not g.seen then
        g.seen = true
        g.newPlayer = fresh == true
        if fresh then g.notesSeen = Guide.LatestNews() end      -- a new install starts caught up
    end
    local pick = Guide.Choose(g)
    if pick == "ask" then
        self:Ask()
    elseif pick then
        self:ShowNews(pick)
    end
end

-- Events
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event, arg)
    if event == "ADDON_LOADED" then
        -- The saved variables are in now (they load just before this): none at all is a new install.
        if arg == addonName and fresh == nil then fresh = MapzerothRebuildDB == nil end
    elseif event == "PLAYER_LOGIN" then
        if C_Timer and C_Timer.After then C_Timer.After(Guide.ASK_DELAY, function() Guide:Greet() end) end
    elseif event == "PLAYER_REGEN_DISABLED" then
        -- Runs before the lock starts, so the trip window's preview can still be hidden.
        if S then Guide:Stop("combat") end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if Guide.greetPending then Guide:Greet() end
    end
end)

-- For tests: what the loading saw.
function Guide:SetFresh(on) fresh = on end
