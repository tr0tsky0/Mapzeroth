-- Retail's default for the least time a long cooldown must save: from Harandar to Toshley's Station with a
-- Time-Lost Artifact, a cloak that gets to Stormwind over 2 minutes sooner is used (a player's report, 2026-12-28).
-- Run: python tests/harness.py --modern modern_cooldowns

useRetailDistances()
addon.World:Build()
addon.GetNodeName = function(_, id) return id end
C_Map = { GetMapInfo = function(id) return { name = "map" .. id, mapType = 3 } end }

check(addon.Options:Get("cooldownSaving") == 120, "2 minutes by default on Retail")
local J = addon.Journey
local at = addon.World:GetNode("PORTAL_HARANDAR_VOIDSTORM")
local function firstTeleport(item, saving)
    local items = { 103678, item }
    local ctx = makeCtx({ faction = "Alliance", level = 80, items = items, equippable = items, cooldownSaving = saving })
    local plan = J:Plan(J:Build(ctx, { id = "START_CD", mapID = at.mapID, x = at.x, y = at.y }), "TOSHLEYS_STATION_TRANSPORTER")
    for _, step in ipairs(plan.steps) do
        if step.method == "teleport" then return step.nodeID or step.to end
    end
end
local default = addon.Options:Get("cooldownSaving")
check(firstTeleport(65360, default) == "STORMWIND_PORTAL_ROOM_LOWER", "the Cloak of Coordination is used")
check(firstTeleport(63379, default) == "TIMELESS_ISLE", "the Baradin's Wardens Tabard saves under 2 minutes: kept")
check(firstTeleport(63379, 60) == "TOL_BARAD_ALLIANCE", "and is used at 1 minute")
check(firstTeleport(65360, 180) == "TIMELESS_ISLE", "at 3 minutes the cloak was passed over for the Timeless Isle")
