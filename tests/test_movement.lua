addon.World:Build()
local function speed(spells, container)
    return addon:GetGroundSpeed(container or "kalimdor.mulgore", makeCtx({ spells = spells }))
end

check(speed({}) == 7, "no riding, no forms: base speed, got " .. speed({}))
check(math.abs(speed({ 33388 }) - 7 * 1.6) < 1e-9, "apprentice riding +60%")
check(math.abs(speed({ 33388, 33391 }) - 7 * 2.0) < 1e-9, "journeyman beats apprentice")
check(math.abs(speed({ 783 }) - 7 * 1.4) < 1e-9, "travel form +40% outdoors")
check(math.abs(speed({ 783, 33388 }) - 7 * 1.6) < 1e-9, "best bonus wins, they don't stack")

-- Indoors, mounts and outdoor-only forms are off.
addon.Containers["kalimdor.testhall"] = { indoor = true }
addon.World:Build()
check(speed({ 33388, 783 }, "kalimdor.testhall") == 7, "indoor: base speed")

-- Cat Form: its speed is Feral Swiftness' 15% a rank, and it works indoors.
local function catSpeed(points, container)
    return addon:GetGroundSpeed(container or "kalimdor.mulgore",
        makeCtx({ spells = { 768, 17002 }, talents = { [17002] = points } }))
end
check(catSpeed(0) == 7, "Cat Form without Feral Swiftness: base speed")
check(math.abs(catSpeed(1) - 7 * 1.15) < 1e-9, "Feral Swiftness rank 1: +15%")
check(math.abs(catSpeed(2, "kalimdor.testhall") - 7 * 1.3) < 1e-9, "Feral Swiftness rank 2: +30%, even indoors")
check(math.abs(addon:GetGroundSpeed("kalimdor.mulgore",
    makeCtx({ spells = { 768, 783 }, talents = { [17002] = 2 } })) - 7 * 1.4) < 1e-9, "Travel Form outdoors beats Cat Form")

check(math.abs(speed({ 5118 }) - 7 * 1.3) < 1e-9, "Aspect of the Cheetah +30%")

-- On a mount the walk is ridden: the second answer says so (a "Ride to" step with a mount for its picture). On foot,
-- indoors, or when a form is faster, it doesn't.
local function source(ctxArgs, container)
    return select(2, addon:GetGroundSpeed(container or "kalimdor.mulgore", makeCtx(ctxArgs)))
end
check(source({ spells = { 33388 } }) and source({ spells = { 33388 } }).mounted, "apprentice riding: the walk is ridden")
check(source({}) == nil, "on foot: nothing behind the walk")
check(source({ spells = { 33388 } }, "kalimdor.testhall") == nil, "indoors: walked, not ridden")
check(source({ spells = { 783 } }).spellID == 783, "Travel Form faster than no mount: the form's own picture")

-- A rank seen ridden at counts as known, for when the client won't say the spell is (Forever, 2026-12-08).
check(math.abs(speed({}) - 7) < 1e-9 and math.abs(addon:GetGroundSpeed("kalimdor.mulgore",
    makeCtx({ ridingBonus = 0.60 })) - 7 * 1.6) < 1e-9, "apprentice seen ridden: +60%")
check(math.abs(addon:GetGroundSpeed("kalimdor.mulgore", makeCtx({ ridingBonus = 0.60, spells = { 33391 } })) - 7 * 2.0) < 1e-9,
      "a known skill better than the one seen wins")

-- The rank a mounted run speed shows: snapped down, so a buff on top isn't taken for the next rank.
check(addon:RidingBonusForSpeed(7) == nil, "on foot speed: no rank")
check(addon:RidingBonusForSpeed(7 * 1.6) == 0.60, "+60%: apprentice")
check(addon:RidingBonusForSpeed(7 * 1.6 * 1.03) == 0.60, "+60% with a carrot: still apprentice")
check(addon:RidingBonusForSpeed(7 * 2.0) == 1.00, "+100%: journeyman")
check(addon:RidingBonusForSpeed(7 * 1.59999) == 0.60, "float noise at +60%: apprentice")

-- Mounted in game: the rank is remembered for this character, and a later context carries it.
MapzerothRebuildDB = nil
local savedUnitName = UnitName
UnitName = UnitName or function() return "Rider" end
IsMounted, GetUnitSpeed = function() return true end, function() return 11.2, 11.2, 11.2, 4.7 end
addon:NoteRidingSpeed()
check(addon:GetPlayerContext().ridingBonus == 0.60, "seen riding at +60%: the context knows apprentice")
GetUnitSpeed = function() return 0, 7, 7, 4.7 end
IsMounted = function() return false end
addon:NoteRidingSpeed()
check(addon:GetPlayerContext().ridingBonus == 0.60, "getting off the mount doesn't forget it")
IsMounted, GetUnitSpeed, MapzerothRebuildDB, UnitName = nil, nil, nil, savedUnitName
check(math.abs(speed({ 5118 }, "kalimdor.testhall") - 7 * 1.3) < 1e-9, "and indoors")

-- Frequent Flier: +20% flight-path mount speed, nothing without it.
check(addon:GetFlightSpeedMultiplier(makeCtx({})) == 1, "no Frequent Flier: no change")
check(math.abs(addon:GetFlightSpeedMultiplier(makeCtx({ spells = { 1225490 } })) - 1.2) < 1e-9,
      "Frequent Flier: +20% flight speed")

-- End to end: a real flight edge's cost (TAXI_2 -> TAXI_4, Stormwind -> Sentinel Hill, 78s) shrinks
-- by the same factor, and its fare is untouched (FareFactor already covers the gold discount
-- separately -- see Constants.lua).
useTestDistances()
local without = route(makeCtx({}), "TAXI_2", "TAXI_4")
local with = route(makeCtx({ spells = { 1225490 } }), "TAXI_2", "TAXI_4")
check(math.abs(without.cost - 78) < 1e-6, "base flight cost unchanged: " .. without.cost)
check(math.abs(with.cost - 78 / 1.2) < 1e-6, "Frequent Flier speeds up the flight: " .. with.cost)
check(with.fare == without.fare, "fare untouched by the speed perk: " .. with.fare)
