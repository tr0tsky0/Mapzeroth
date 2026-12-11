-- The guided tour's and what's new's own logic (UI/Guide.lua): versions, which entry shows, what's put to the player
-- at login, where the card goes. Running the tour over the panel is in test_ui.lua.
local Guide = addon.Guide

-- Versions: only the numbers count.
check(Guide.Newer("1.10.0", "1.9.0"), "1.10 is newer than 1.9 (numbers, not text)")
check(not Guide.Newer("1.9.0", "1.10.0"), "and not the other way")
check(not Guide.Newer("1.9.0", "1.9.0"), "the same isn't newer")
check(Guide.Newer("2.0.0-dev", "1.10.0"), "a dev build reads as its numbers")
check(Guide.Newer("1.9.1", "1.9"), "a missing part counts as 0")
check(Guide.Newer("1.0.0", nil), "anything is newer than nothing seen")
check(not Guide.Newer(nil, "1.0.0"), "nothing isn't newer")

-- What's new: the newest entry this game has, once.
local news = {
    { modern = "2.8.0", lines = { "NEWS_GUIDE" } },                       -- Retail only
    { forever = "1.11.0", modern = "2.7.0", lines = { "NEWS_GUIDE" } },
    { forever = "1.10.0", modern = "2.6.0", lines = { "NEWS_GUIDE" } },
}
check(addon.RULESET == "forever", "these run as Forever")
local entry, version = Guide.NewsAfter(nil, news)
check(entry == news[2] and version == "1.11.0", "never seen any: the newest Forever has, skipping Retail's own")
check(Guide.NewsAfter("1.10.0", news) == news[2], "seen the one before: the newest")
check(Guide.NewsAfter("1.11.0", news) == nil, "seen the newest: nothing")
check(Guide.NewsAfter("1.12.0", news) == nil, "a newer version than any entry: nothing")
check(Guide.LatestNews(news) == "1.11.0", "a new install starts at the newest")
check(Guide.NewsAfter(nil, {}) == nil, "no entries: nothing")

-- The shipped list is well formed: versions, known stops, and every line in the locales.
local english = addon:GetLocaleStrings("enUS")
for i, e in ipairs(addon.WHATS_NEW) do
    check(e.forever or e.modern, "entry " .. i .. " is for one game or both")
    for _, game in ipairs({ "forever", "modern" }) do
        if e[game] then check(e[game]:match("^%d+%.%d+%.%d+$"), "entry " .. i .. " " .. game .. " version: " .. e[game]) end
    end
    check(#e.lines > 0, "entry " .. i .. " has lines")
    for _, key in ipairs(e.lines) do check(english[key], "entry " .. i .. " line " .. key .. " is a locale key") end
    for _, id in ipairs(e.stops or {}) do
        check(id == "intro" or Guide.stops[id], "entry " .. i .. " stop " .. id .. " exists")
    end
    if i > 1 then
        for _, game in ipairs({ "forever", "modern" }) do
            local newer, older = addon.WHATS_NEW[i - 1][game], e[game]
            if newer and older then check(Guide.Newer(newer, older), "entries are newest first (" .. game .. ")") end
        end
    end
end

-- At login: a new player is asked, up to three times, until they take, skip or refuse the tour; anyone else gets
-- what's new.
check(Guide.Choose({ newPlayer = true }, news) == "ask", "a new player is asked")
check(Guide.Choose({ newPlayer = true, asked = 2 }, news) == "ask", "asked twice: once more")
check(Guide.Choose({ newPlayer = true, asked = 3, notesSeen = "1.11.0" }, news) == nil, "three times: no more")
check(Guide.Choose({ newPlayer = true, done = true, notesSeen = "1.10.0" }, news) == news[2],
    "a new player who has had the tour gets what's new from then on")
check(Guide.Choose({ newPlayer = false }, news) == news[2], "a player from before gets what's new")
check(Guide.Choose({ newPlayer = false, notesSeen = "1.11.0" }, news) == nil, "seen it: nothing")

-- The stops: every one, in order, each with words.
local list = Guide:List()
check(#list == 11, "eleven stops on Forever: " .. #list)
check(list[1].id == "welcome" and list[#list].id == "settings", "welcome first, the settings last")
for i, stop in ipairs(list) do
    if i > 1 then check(stop.order > list[i - 1].order, "in order: " .. stop.id) end
    check(type(stop.title) == "string" and stop.title ~= "" and stop.title ~= ("GUIDE_" .. stop.id:upper() .. "_TITLE"),
        stop.id .. " has a title")
    local text = type(stop.text) == "function" and stop.text() or stop.text
    check(type(text) == "string" and #text > 20, stop.id .. " has text")
end
local some = Guide:List({ "trip", "welcome" })
check(#some == 2 and some[1].id == "welcome" and some[2].id == "trip", "a few stops by id, still in tour order")
local route = Guide.stops.route
check(route.text():find(addon.L["GUIDE_ROUTE_FOREVER"], 1, true), "Forever's route stop explains Fastest and Safest")

-- The card: beside the light, to its right when there's room, else below, left, above, and always on screen.
local W, H, SW, SH = 330, 150, 1920, 1080
local x, top = Guide.CardSpot({ l = 100, b = 500, r = 400, t = 700 }, W, H, SW, SH)
check(x == 400 + Guide.GAP and top == 700, "to the right of a light with room: " .. x .. "," .. top)
x, top = Guide.CardSpot({ l = 1700, b = 500, r = 1900, t = 700 }, W, H, SW, SH)
check(x == SW - W - Guide.MARGIN and top == 500 - Guide.GAP, "no room right: below, kept on screen")
x, top = Guide.CardSpot({ l = 1500, b = 20, r = 1900, t = 700 }, W, H, SW, SH)
check(x == 1500 - Guide.GAP - W and top == 700, "no room right or below: left")
x, top = Guide.CardSpot({ l = 0, b = 0, r = SW, t = SH }, W, H, SW, SH)
check(x >= Guide.MARGIN and x + W <= SW - Guide.MARGIN and top - H >= 0 and top <= SH, "a light over the whole screen: on screen")
x, top = Guide.CardSpot({ l = 1800, b = 1000, r = 1910, t = 1075 }, W, H, SW, SH)
check(x + W <= SW - Guide.MARGIN and top <= SH - Guide.MARGIN, "near the corner: kept inside")

-- With Daylight UI's quest tracker, the quests stop points to its right-click menu instead of our arrow.
do
    local quests = Guide.stops.quests
    local real = addon.DaylightPlugin
    check(quests.text() == addon.L["GUIDE_QUESTS_TEXT"], "without Daylight UI: our arrow")
    addon.DaylightPlugin = { QuestMenuInUse = function() return true end }
    check(quests.text() == addon.L["GUIDE_QUESTS_DAYLIGHT"]:format(addon.L["QUEST_ROUTE_MENU"]), "with it: its menu row, by name")
    check(quests.part() == nil, "and no arrow to light")
    addon.DaylightPlugin = { QuestMenuInUse = function() return false end }
    check(quests.text() == addon.L["GUIDE_QUESTS_TEXT"], "Daylight without its quest module: our arrow")
    addon.DaylightPlugin = real
end
