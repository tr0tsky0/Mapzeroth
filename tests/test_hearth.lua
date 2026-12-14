useTestDistances()
addon.World:Build()

-- Matching a bind's text walks the settlements' names, some of which come from the
-- client's map and taxi data. None of that exists headless, so it answers "unknown".
C_Map = {
    GetMapInfo = function() return nil end,
    GetAreaInfo = function(id) if id == 87 then return "Goldshire" end end,  -- Goldshire's area
}
C_TaxiMap = { GetTaxiNodesForMap = function() return {} end }
Enum = { UIMapType = { Continent = 2 } }

-- 1. A bind saved at an inn snaps to that inn's node.
local goldshire = addon.World:GetNode("INN_295")
check(goldshire and goldshire.mapID == 1429, "the Goldshire inn is in the data")
check(addon:FindHearthNode({ mapID = 1429, x = goldshire.x + 0.004, y = goldshire.y - 0.003 }) == "INN_295",
    "a bind a few steps from the Goldshire inn snaps to it")
check(addon:FindHearthNode({ mapID = 1429, x = 0.90, y = 0.10 }) == nil, "a bind far from any inn snaps to nothing")

-- 2. A character bound before the addon has no position: match the bind text to a town.
check(addon:FindHearthNode({ name = "Goldshire" }) == "INN_295", "bind text 'Goldshire' finds the Goldshire inn")
check(addon:FindHearthNode({ name = "Nowhere" }) == nil, "unknown bind text finds nothing")
-- The client's text can be longer than our name for the place ("Stormwind City" for "Stormwind"), or shorter.
check(addon:FindHearthNode({ name = "Goldshire Village" }) == "INN_295", "bind text that continues the town's name still finds it")
check(addon:FindHearthNode({ name = "GOLDSHIRE" }) == "INN_295", "whatever its case")
check(addon:FindHearthNode({ name = "Gold" }) == nil, "but part of a word is no match")

-- 3. With the item and a bind, the hearthstone is a 10s cast plus a loading screen.
local hearth = makeCtx({ faction = "Horde", items = { 6948 }, hearthNode = "INN_295" })
local r = route(hearth, "TAXI_23", "INN_295")
check(r and r.steps[1].method == "hearthstone", "hearthstone is the first step: " .. (r and methods(r) or "nil"))
check(math.abs(r.cost - 25) < 1e-6, "cost is the cast plus one loading screen, got " .. r.cost)

-- 4. Without the item, on cooldown, or with no bind, it is not offered.
local function firstMethod(ctx)
    local result = route(ctx, "TAXI_23", "INN_295")
    return result and result.steps[1].method
end
check(firstMethod(makeCtx({ faction = "Horde", hearthNode = "INN_295" })) ~= "hearthstone", "no item, no hearthstone")
check(firstMethod(makeCtx({ faction = "Horde", items = { 6948 }, hearthNode = "INN_295", cooldowns = { [8690] = 900 } })) ~= "hearthstone",
    "on cooldown, no hearthstone")
check(firstMethod(makeCtx({ faction = "Horde", items = { 6948 } })) ~= "hearthstone", "no bind, no hearthstone")

-- 5. The bind is per character: each one keeps their own, and the old account-wide one is only a fallback.
local realName = "Realm"
UnitName = function() return "Alice" end
GetRealmName = function() return realName end
MapzerothRebuildDB = nil
check(addon:GetBind() == nil, "no saved bind at all")

MapzerothRebuildDB = { hearthstone = { mapID = 1429, x = 0.5, y = 0.5, name = "Legacy" } }
check(addon:GetBind().name == "Legacy", "a character that hasn't bound since gets the legacy bind")
check(MapzerothRebuildDB.hearthstones == nil, "and the legacy bind is not copied into their own")

addon:SaveBind(1429, 0.1, 0.2, "Goldshire")
check(MapzerothRebuildDB.hearthstone == nil, "a bind removes the legacy account-wide key")
check(addon:GetBind().name == "Goldshire", "Alice has her own bind")

UnitName = function() return "Bob" end
check(addon:GetBind() == nil, "Bob does not inherit Alice's bind")
addon:SaveBind(1429, 0.3, 0.4, "Lakeshire")
check(addon:GetBind().name == "Lakeshire", "Bob has his own bind")
UnitName = function() return "Alice" end
check(addon:GetBind().name == "Goldshire", "and Alice's is untouched")
check(MapzerothRebuildDB.hearthstones["Alice-Realm"].name == "Goldshire" and MapzerothRebuildDB.hearthstones["Bob-Realm"].name == "Lakeshire",
    "both are saved under their characters")

-- 5b. Forever: first name and surname apart. Two characters with one first name keep their own binds.
UnitName = function() return "Soni", "Locksdottir" end
check(addon:CharacterKey() == "Soni Locksdottir", "the key is the full name, no realm: " .. addon:CharacterKey())
check(addon:OldCharacterKey({ ["Soni-Realm"] = {}, ["Soni Sofaa"] = {} }) == "Soni-Realm", "and the old key is the first name alone")
UnitName = function() return "Alice" end
check(addon:OldCharacterKey({ ["Alice-Realm"] = {} }) == nil, "no surname, no old key")
check(addon:CharacterKey() == "Alice-Realm", "Retail keeps the realm")

-- 5c. Forever keys with the realm in them (before it read blank) move to the full name; the one saved since it read
-- blank is the newer.
UnitName = function() return "Soni", "Locksdottir" end
MapzerothRebuildDB = { hearthstones = {
    ["Soni Locksdottir-Realm"] = { mapID = 1429, x = 0.1, y = 0.2, name = "Goldshire" },
    ["Soni Sofaa-Realm"] = { mapID = 1437, x = 0.1, y = 0.6, name = "Menethil Harbor" },
} }
check(addon:GetBind() and addon:GetBind().name == "Goldshire", "the bind under the realm key is found")
local hs = MapzerothRebuildDB.hearthstones
check(hs["Soni Locksdottir"] and hs["Soni Locksdottir-Realm"] == nil, "and moved to the full name")
check(hs["Soni Sofaa-Realm"], "another character's is left alone")
MapzerothRebuildDB = { hearthstones = {
    ["Soni Locksdottir-Realm"] = { mapID = 1429, x = 0.1, y = 0.2, name = "Goldshire" },
    ["Soni Locksdottir-"] = { mapID = 1429, x = 0.3, y = 0.4, name = "Lakeshire" },
} }
check(addon:GetBind() and addon:GetBind().name == "Lakeshire", "the blank-realm key wins over the old realm one")
hs = MapzerothRebuildDB.hearthstones
check(hs["Soni Locksdottir-Realm"] == nil and hs["Soni Locksdottir-"] == nil, "both old keys go")
MapzerothRebuildDB = { hearthstones = {
    ["Soni Locksdottir"] = { mapID = 1429, x = 0.5, y = 0.5, name = "Stormwind" },
    ["Soni Locksdottir-Realm"] = { mapID = 1429, x = 0.1, y = 0.2, name = "Goldshire" },
} }
check(addon:GetBind() and addon:GetBind().name == "Stormwind", "a bind under the new key is kept")
check(MapzerothRebuildDB.hearthstones["Soni Locksdottir-Realm"] == nil, "and the stale realm key goes")
addon:SaveBind(1429, 0.1, 0.2, "Goldshire")
check(MapzerothRebuildDB.hearthstones["Soni Locksdottir"].name == "Goldshire", "a new bind saves under the full name")
-- The old shared key held whichever Soni bound last (Menethil); this Soni is bound at Auberdine.
MapzerothRebuildDB = { hearthstones = { ["Soni-Realm"] = { mapID = 1437, x = 0.1, y = 0.6, name = "Menethil Harbor" } } }
UnitName = function() return "Soni", "Sofaa" end
GetBindLocation = function() return "Auberdine" end
check(addon:GetBind() == nil, "another character's bind under the old key is not taken")
check(MapzerothRebuildDB.hearthstones["Soni Sofaa"] == nil, "nor copied")
UnitName = function() return "Soni", "Locksdottir" end
GetBindLocation = function() return "Menethil Harbor" end
check(addon:GetBind() and addon:GetBind().name == "Menethil Harbor", "the old key's bind is taken when its name is ours")
check(MapzerothRebuildDB.hearthstones["Soni Locksdottir"], "and saved under the new key")
-- Bound somewhere else without the event being seen: the saved spot is stale, the client's name wins.
GetBindLocation = function() return "Auberdine" end
check(addon:GetBind() == nil, "a saved bind that isn't the client's bind is ignored")
GetBindLocation = nil
MapzerothRebuildDB = nil

-- 6. An entry in the Hearthstones list that doesn't say its method is still a hearthstone (Modern's data doesn't).
do
    local realList = addon.Abilities.Hearthstones
    addon.Abilities.Hearthstones = { { itemID = 6948, cost = 10 } }
    local known = addon:GetKnownTeleports(makeCtx({ items = { 6948 }, hearthNode = "INN_295" }))
    check(#known == 1 and known[1].method == "hearthstone", "a Hearthstones entry with no method is a hearthstone: "
        .. tostring(known[1] and known[1].method))
    local r2 = route(makeCtx({ faction = "Horde", items = { 6948 }, hearthNode = "INN_295" }), "TAXI_23", "INN_295")
    check(r2 and r2.steps[1].method == "hearthstone", "and the route's step says so")
    addon.Abilities.Hearthstones = realList
end

-- 7. A mage teleport uses up a Rune of Teleportation: with none in the bags it isn't offered.
do
    local function toStormwind(ctx)
        for _, entry in ipairs(addon:GetKnownTeleports(ctx)) do
            if entry.ability.spellID == 3561 then return true end
        end
        return false
    end
    check(not toStormwind(makeCtx({ class = "MAGE", spells = { 3561 } })), "Teleport: Stormwind without a rune is not offered")
    check(toStormwind(makeCtx({ class = "MAGE", spells = { 3561 }, items = { 17031 } })), "with a rune it is")
    for _, t in ipairs(addon.Abilities.Teleports) do
        if t.spellID >= 3561 and t.spellID <= 3567 then
            check(t.reagent == 17031, "mage teleport " .. t.spellID .. " needs a rune")
        end
    end
end

-- 8. A rune costs money, so a teleport that spends one has to save the reagentSaving setting over the best route without
-- it (a player in Stormwind isn't told to teleport to Stormwind). With the Reagent Economy perk it's free: no rune
-- needed, and any saving will do. The route's time is the real one either way.
do
    local function plan(from, to, extra)
        local o = { faction = "Alliance", class = "MAGE" }
        for k, v in pairs(extra or {}) do o[k] = v end
        return route(makeCtx(o), from, to)
    end
    local MIN = addon.DEFAULT_REAGENT_SAVING
    check(MIN and MIN > 0, "a reagent teleport has a minimum saving")
    local withRune = { spells = { 3561 }, items = { 17031 } }
    local perk = { spells = { 3561 }, reagentFree = true }

    -- Across Stormwind: walking is far less than the cast, a loading screen and the minimum saving.
    local walk = plan("TAXI_2", "CITY_STORMWIND")
    local tele = 10 + 15
    check(walk and walk.cost < tele + MIN, "the Stormwind walk is short enough for this check: " .. tostring(walk and walk.cost))
    local r = plan("TAXI_2", "CITY_STORMWIND", withRune)
    check(r and r.steps[1].method ~= "teleport", "no rune spent teleporting across Stormwind: " .. (r and methods(r) or "nil"))
    check(r and math.abs(r.cost - walk.cost) < 1e-6, "and its time is the walk's")
    if walk.cost > tele + 1 then
        -- The setting lowered to 1 s: then even this short a saving is worth a rune.
        local low = plan("TAXI_2", "CITY_STORMWIND", { spells = { 3561 }, items = { 17031 }, reagentSaving = 1 })
        check(low and low.steps[1].method == "teleport", "with the setting at 1 s the rune is spent: " .. (low and methods(low) or "nil"))
    end
    if walk.cost > tele then
        local free = plan("TAXI_2", "CITY_STORMWIND", perk)
        check(free and free.steps[1].method == "teleport", "with the perk the free teleport wins: " .. (free and methods(free) or "nil"))
    end

    -- From far away the saving is easily worth a rune, and the time shown has no minimum saving in it.
    local far = plan("TAXI_23", "CITY_STORMWIND", withRune)
    check(far and far.steps[1].method == "teleport", "from far off the mage teleports: " .. (far and methods(far) or "nil"))
    check(far and far.cost < tele + MIN, "the time shown is the teleport's own: " .. tostring(far and far.cost))

    -- The perk: no rune in the bags, still offered.
    local known = addon:GetKnownTeleports(makeCtx({ class = "MAGE", spells = { 3561 }, reagentFree = true }))
    local found = false
    for _, e in ipairs(known) do if e.ability.spellID == 3561 then found = e.bias < 1 end end
    check(found, "with Reagent Economy Teleport: Stormwind needs no rune and carries no minimum saving")
    check(addon.REAGENT_ECONOMY and #addon.REAGENT_ECONOMY > 0, "Forever knows the Reagent Economy perk's spells")
end

-- A ghost (released, running back to its corpse) only walks: no hearthstone or teleport, flight, ship or portal, and
-- no mount, at the ghost's own run speed.
do
    local ghost = makeCtx({ faction = "Horde", items = { 6948 }, hearthNode = "INN_295", spells = { 33388 } })
    ghost.ghost, ghost.ghostSpeed = true, 9
    addon.World:Build()
    local graph = addon.TravelGraph:Build(ghost)
    check(#graph.anywhere == 0, "a ghost has nothing usable from anywhere: " .. #graph.anywhere)
    local other = {}
    for _, list in pairs(graph.adjacency) do
        for _, edge in ipairs(list) do
            if edge.method ~= "walk" then other[edge.method] = true end
        end
    end
    check(next(other) == nil, "and only walks: " .. (next(other) or ""))
    check(addon:GetGroundSpeed("kalimdor.mulgore", ghost) == 9, "at its own speed, mount or not")
    local r = route(ghost, "TAXI_23", "INN_295")
    check(r == nil or methods(r):gsub("walk", ""):gsub(",", "") == "", "a ghost's route walks: " .. (r and methods(r) or "none"))
    local alive = route(makeCtx({ faction = "Horde", items = { 6948 }, hearthNode = "INN_295" }), "TAXI_23", "INN_295")
    check(alive and alive.steps[1].method == "hearthstone", "alive again, the hearthstone is back (no stale cache)")
end

-- Engineering transporters (Forever's Abilities.Items): a field transporter needs a charge left, and the
-- Dimensional Transporter needs Engineering 300.
do
    local function lands(ctx, itemID)
        for _, entry in ipairs(addon:GetKnownTeleports(ctx)) do
            if entry.ability.itemID == itemID then return entry.to end
        end
    end
    check(lands(makeCtx({ items = { 260819 }, charges = { [260819] = 2 } }), 260819) == "TRANSPORTER_GADGETZAN",
        "a field transporter with charges goes to Gadgetzan")
    check(lands(makeCtx({ items = { 260819 } }), 260819) == nil, "an empty one isn't offered")
    check(lands(makeCtx({ items = { 260823 }, skills = { ENGINEERING = 300 } }), 260823) == "TRANSPORTER_HYJAL",
        "the Dimensional Transporter goes to Mount Hyjal with Engineering 300")
    check(lands(makeCtx({ items = { 260823 }, skills = { ENGINEERING = 299 } }), 260823) == nil, "not below it")
    for _, item in ipairs(addon.Abilities.Items) do
        local name = addon:GetNodeName(item.to)
        check(name and name ~= item.to, "landing has a name: " .. item.to .. " = " .. tostring(name))
    end
end

-- 10. A long cooldown (the hearthstone, a transporter) is only spent when it saves the cooldownSaving setting over the
-- best route without it: from the Cathedral to the auction house, a short walk, the hearthstone to the Trade District
-- inn next door isn't worth an hour's cooldown. A short cooldown (a class teleport) is left alone. The route's time is
-- the real one either way.
do
    local function plan(from, to, extra)
        local o = { faction = "Alliance", items = { 6948 }, hearthNode = "INN_6740" }
        for k, v in pairs(extra or {}) do o[k] = v end
        return route(makeCtx(o), from, to)
    end
    local MIN = addon.DEFAULT_COOLDOWN_SAVING
    check(MIN and MIN > 0 and addon.Options:Get("cooldownSaving") == MIN, "a long cooldown has a minimum saving by default")
    check(addon.COOLDOWN_SAVING_FROM > 60 and addon.COOLDOWN_SAVING_FROM <= 3600,
        "the hearthstone's cooldown counts as long, a class teleport's minute doesn't")

    local walk = route(makeCtx({ faction = "Alliance" }), "TRAINER_PRIEST_376", "AUCTION_8670")
    local hearth = 10 + 15
    check(walk and walk.cost > hearth + 1 and walk.cost < hearth + MIN,
        "the Cathedral walk is between the hearthstone and the minimum saving: " .. tostring(walk and walk.cost))
    local none = plan("TRAINER_PRIEST_376", "AUCTION_8670")
    check(none and none.steps[1].method == "hearthstone", "with no minimum (0) the quicker hearthstone wins: " .. (none and methods(none) or "nil"))
    local r = plan("TRAINER_PRIEST_376", "AUCTION_8670", { cooldownSaving = MIN })
    check(r and r.steps[1].method ~= "hearthstone", "with the default the walk wins: " .. (r and methods(r) or "nil"))
    check(r and math.abs(r.cost - walk.cost) < 1e-6, "and its time is the walk's: " .. tostring(r and r.cost))

    -- From far away the hearthstone saves far more than the minimum, and the time shown has no minimum in it.
    local far = plan("TAXI_23", "INN_6740", { cooldownSaving = MIN })
    check(far and far.steps[1].method == "hearthstone", "from far off it's still the hearthstone: " .. (far and methods(far) or "nil"))
    check(far and far.cost < hearth + 1, "the time shown is the hearthstone's own: " .. tostring(far and far.cost))

    -- The minimum is a bias on long cooldowns only.
    local function biasOf(ctx, match)
        for _, entry in ipairs(addon:GetKnownTeleports(ctx)) do
            if match(entry.ability) then return entry.bias end
        end
    end
    local hb = biasOf(makeCtx({ items = { 6948 }, hearthNode = "INN_6740", cooldownSaving = 60 }), function(a) return a.itemID == 6948 end)
    check(hb and hb >= 60 and hb < 61, "the hearthstone carries the minimum: " .. tostring(hb))
    local db = biasOf(makeCtx({ class = "DRUID", spells = { 18960 }, cooldownSaving = 60 }), function(a) return a.spellID == 18960 end)
    check(db and db < 1, "Teleport: Moonglade (no cooldown) doesn't: " .. tostring(db))
end
