-- Tours in the order given (MultiRoute.lua, entry.inOrder: the In Order box on a tour's route): the stops are visited
-- as listed, not in the quickest order, and one-use abilities still go to one leg at most.
addon.World:Build()
useTestDistances()
addon.GetNodeName = function(_, id) return "Place " .. id end     -- names come from the client
addon.HasNodeName = function() return true end
C_Map = C_Map or { GetMapInfo = function() return nil end }      -- no client maps: stops are placed on our own

local MR, J = addon.MultiRoute, addon.Journey
local HEARTH = 6948

-- Listed out of the quickest order from Westfall: Lakeshire first, then back west to Sentinel Hill, then Goldshire.
local POINTS = {
    { mapID = 1433, x = 0.27, y = 0.45, name = "Lakeshire" },
    { mapID = 1436, x = 0.56, y = 0.47, name = "Sentinel Hill" },
    { mapID = 1429, x = 0.42, y = 0.65, name = "Goldshire" },
}
local westfall = { id = "YOU_westfall", mapID = 1436, x = 0.5, y = 0.7 }
local ctx = makeCtx({ faction = "Alliance", items = { HEARTH }, hearthNode = "INN_6740" })

local function plan(inOrder)
    local entry = MR:Entry("Trail", POINTS)
    entry.inOrder = inOrder
    local session = J:Build(ctx, westfall, J:ExtrasOf(entry))
    return session and J:PlanEntry(session, entry), entry
end

local function names(p)
    local out = {}
    for _, leg in ipairs(p and p.legs or {}) do out[#out + 1] = leg.name end
    return table.concat(out, " > ")
end

local quickest = plan(false)
local given, entry = plan(true)
check(quickest and #quickest.legs == 3, "the quickest order plans all three stops: " .. names(quickest))
check(given and #given.legs == 3, "in order, all three stops are planned: " .. names(given))
check(names(given) == "Lakeshire > Sentinel Hill > Goldshire", "in order, the stops come as listed: " .. names(given))
check(names(quickest) ~= names(given), "the quickest order is a different one: " .. names(quickest))
check(given and quickest and given.cost >= quickest.cost - 1e-6, "and the order given takes no less time")
for i, leg in ipairs(given and given.legs or {}) do
    check(leg.stop == entry.stops[i] and leg.stop.number == i and leg.heading:find("^" .. i .. "%. "),
        "leg " .. i .. " goes to stop " .. i .. ", numbered so")
end
local hearths = 0
for _, step in ipairs(given and given.raw or {}) do
    if step.method == "hearthstone" then hearths = hearths + 1 end
end
check(hearths <= 1, "the hearthstone is used at most once in order too: " .. hearths)

-- Planned again with a stop gone (Navigation's rest of the tour, no kept legs): still in the order given.
local rest = { name = "Trail", stops = { entry.stops[1], entry.stops[3] }, inOrder = true }
local session = J:Build(ctx, westfall, J:ExtrasOf(rest))
local again = session and J:PlanEntry(session, rest)
check(names(again) == "Lakeshire > Goldshire", "the rest of an in-order tour stays in order: " .. names(again))
