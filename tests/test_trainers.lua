addon.World:Build()

local function find(pred)
    for _, node in ipairs(addon.Nodes.Pois) do if pred(node) then return node end end
end
local function relevant(node, overrides) return addon.Trainers:IsRelevant(node, makeCtx(overrides)) end

-- 1. Class trainers: your class only.
local mage = find(function(n) return n.trainer == "MAGE" and n.city == "stormwind" end)
check(relevant(mage, { class = "MAGE" }), "a mage sees the mage trainer")
check(not relevant(mage, { class = "DRUID" }), "a druid doesn't")

-- 2. Weapon masters: only when they teach a weapon your class can learn and you lack.
local stormwind = find(function(n) return n.trainer == "WEAPON" and n.city == "stormwind" end)  -- polearms, swords, staves, daggers, crossbows
local darnassus = find(function(n) return n.trainer == "WEAPON" and n.city == "darnassus" end)  -- staves, bows, daggers, thrown, fist
check(relevant(stormwind, { class = "MAGE" }), "a mage can learn swords, staves and daggers in Stormwind")
check(relevant(darnassus, { class = "MAGE" }), "and staves and daggers in Darnassus")
check(relevant(stormwind, { class = "PALADIN" }), "a paladin can learn polearms and swords in Stormwind")
check(not relevant(darnassus, { class = "PALADIN" }), "but nothing in Darnassus (staves, bows, daggers, thrown, fist)")
-- ...and drops out once you have everything it teaches that you could learn.
check(not relevant(stormwind, { class = "MAGE", spells = { 201, 227, 1180 } }),
    "a mage who knows swords, staves and daggers is done with Stormwind")
check(relevant(stormwind, { class = "MAGE", spells = { 227, 1180 } }), "one weapon still to learn keeps it")

-- 3. Professions: a profession you have, until you outgrow the trainer.
local tailor = find(function(n) return n.trainer == "TAILORING" and n.city == "stormwind" end)
check(not relevant(tailor, { class = "MAGE" }), "no tailoring, no tailoring trainers")
check(relevant(tailor, { class = "MAGE", spells = { 3908 } }), "an Apprentice tailor sees the trainers")
-- The Stormwind tailoring node holds trainers that teach up to Journeyman and up to Expert.
check(relevant(tailor, { class = "MAGE", spells = { 3908, 3909 } }), "a Journeyman still has the Expert rank to learn")
check(not relevant(tailor, { class = "MAGE", spells = { 3908, 3909, 3910 } }), "an Expert has outgrown them all")

-- Skill gates the next rank: a Journeyman at 76/150 can't learn Expert (125), so no Expert trainer is worth a trip.
check(not relevant(tailor, { class = "MAGE", spells = { 3908, 3909 }, skills = { TAILORING = 76 } }), "a Journeyman at 76 isn't sent to Stormwind's Expert tailors")
check(relevant(tailor, { class = "MAGE", spells = { 3908, 3909 }, skills = { TAILORING = 125 } }), "but at 125 they are")

-- The place holding a given trainer NPC, and that NPC's record.
local function findNPC(id)
    for _, node in ipairs(addon.Nodes.Pois) do
        for _, npc in ipairs(node.npcs or {}) do
            if npc.id == id then return node, npc end
        end
    end
end
local function relevantIDs(node, overrides)
    local ids = {}
    for _, npc in ipairs(addon.Trainers:RelevantNPCs(node, makeCtx(overrides))) do ids[npc.id or 0] = true end
    return ids
end

-- Trainers by title tier cover a skill range (Journeyman 0-75, Expert 50-150, Artisan 125-225), overlapping. Stormwind's
-- tailors: Lawrence (Journeyman), Sellandus (Expert, in a place of his own up the hill), Georgio (Artisan).
local sellandusNode = findNPC(5567)
check(sellandusNode and #sellandusNode.npcs == 1, "Sellandus stands in a place of his own, not merged with the other tailors")
local function tailorsAt(skill)
    local ctx = { class = "MAGE", spells = { 3908, 3909 }, skills = { TAILORING = skill } }
    local ids = relevantIDs(sellandusNode, ctx)
    for id in pairs(relevantIDs(tailor, ctx)) do ids[id] = true end
    return ids
end
check(tailorsAt(30)[1300] and not tailorsAt(30)[5567] and not tailorsAt(30)[1346], "at 30 only the Journeyman tailor")
local at60 = tailorsAt(60)
check(at60[1300] and at60[5567] and not at60[1346], "at 60 the Journeyman and Expert tailors both have recipes")
local at76 = tailorsAt(76)
check(at76[5567] and not at76[1300] and not at76[1346], "at 76 (the reported case) only Sellandus, the Expert")
local at130 = tailorsAt(130)
check(at130[5567] and at130[1346] and not at130[1300], "at 130 the Expert and Artisan overlap")
check(not tailorsAt(160)[5567] and tailorsAt(160)[1346], "at 160 only the Artisan")

-- At the cap of their rank only the next rank lets a player go on, so a trainer that can't teach it isn't worth the
-- trip even while its recipes' range covers their skill. Reported: a Journeyman enchanter at 150/150 was sent to
-- Stormwind's enchanters (Lucan Cordell, Expert Enchanter, and Betty Quin, Journeyman: up to Journeyman), who can't
-- teach Expert; Kitta Firewind (Artisan Enchanter) at the Tower of Azora in Elwynn does.
local swEnchant = find(function(n) return n.trainer == "ENCHANTING" and n.city == "stormwind" end)
local kitta, kittaNPC = findNPC(11072)
check(kitta and kitta.mapID == 1429 and kittaNPC.tier == 3, "Kitta Firewind is the Artisan-titled enchanter in Elwynn")
local journeymanEnchanter = { 7411, 7412 }
local function enchanter(skill) return { class = "MAGE", faction = "Alliance", spells = journeymanEnchanter, skills = { ENCHANTING = skill } } end
check(not relevant(swEnchant, enchanter(150)), "a Journeyman enchanter at 150/150 isn't sent to Stormwind's enchanters")
check(relevant(kitta, enchanter(150)), "Kitta, who teaches Expert, is")
check(relevant(swEnchant, enchanter(149)), "below the cap Stormwind's Expert Enchanter still has recipes worth a visit")
check(relevant(kitta, enchanter(149)), "and so does Kitta")
check(not relevant(swEnchant, { class = "MAGE", faction = "Alliance", spells = { 7411, 7412, 7413 }, skills = { ENCHANTING = 160 } }),
    "an Expert enchanter has outgrown Stormwind's")
-- Artisan Enchanting comes only from Annora, inside Uldaman: a place at the dungeon's entrance, marked inside it.
local annora, annoraNPC = findNPC(11073)
local uldaman = addon.World:GetNode("INSTANCE_ULDAMAN")
check(annora and annora.inside == "INSTANCE_ULDAMAN" and annoraNPC.tier == 4, "Annora stands inside Uldaman")
check(uldaman and annora.mapID == uldaman.mapID and annora.x == uldaman.x and annora.y == uldaman.y, "her place is Uldaman's entrance")
check(not annoraNPC.faction, "she trains both factions")
local expertEnchanter = { 7411, 7412, 7413 }
local function expertAt(skill, faction) return { class = "MAGE", faction = faction or "Alliance", spells = expertEnchanter, skills = { ENCHANTING = skill } } end
check(relevant(annora, expertAt(225)) and relevant(annora, expertAt(225, "Horde")), "an Expert enchanter at 225/225 is sent to Annora, Alliance or Horde")
check(not relevant(kitta, expertAt(225)), "not to Kitta, who teaches up to Expert")
check(not relevant(annora, enchanter(150)), "a Journeyman at 150 isn't sent to Uldaman")
check(not relevant(annora, { class = "MAGE", spells = { 7411, 7412, 7413, 13920 }, skills = { ENCHANTING = 300 } }), "an Artisan at 300 is done with her")
C_Spell = C_Spell or { GetSpellInfo = function(id) return { name = "Skill " .. id } end }
C_Map = C_Map or { GetAreaInfo = function(id) return "Area " .. id end }   -- the dungeon's name comes from its area
check(addon:GetNodeName(annora.id) == addon.L["NODE_KIND_TRAINER"]:format(addon:GetNodeName("INSTANCE_ULDAMAN"), addon:GetTrainerTypeName("ENCHANTING")),
    "the place is named after the dungeon: " .. tostring(addon:GetNodeName(annora.id)))

-- The same for every crafting profession and rank: an Apprentice tailor at 75/75 needs Journeyman, which Lawrence
-- (Journeyman Tailor, teaches Apprentice) can't give; Sellandus (Expert Tailor) can.
local apprenticeAtCap = { class = "MAGE", spells = { 3908 }, skills = { TAILORING = 75 } }
local apprenticeIDs = relevantIDs(tailor, apprenticeAtCap)
for id in pairs(relevantIDs(sellandusNode, apprenticeAtCap)) do apprenticeIDs[id] = true end
check(apprenticeIDs[5567] and not apprenticeIDs[1300], "an Apprentice tailor at 75/75 goes to Sellandus, not Lawrence")
check(relevantIDs(tailor, { class = "MAGE", spells = { 3908 }, skills = { TAILORING = 74 } })[1300], "at 74 Lawrence still has recipes")
-- An Expert tailor at 225/225 needs Artisan: Georgio (Artisan Tailor, teaches Expert) can't, Timothy (Master) can.
local expertAtCap = { class = "MAGE", spells = { 3908, 3909, 3910 }, skills = { TAILORING = 225 } }
check(not relevantIDs(tailor, expertAtCap)[1346], "an Expert tailor at 225/225 isn't sent to Georgio")
local timothy = findNPC(11052)
check(timothy and relevantIDs(timothy, expertAtCap)[11052], "but to Timothy, the Master Tailor")

-- Master-tier trainers teach the last rank, which an Expert hasn't got yet.
local master = findNPC(11052)   -- Timothy Worthington, Master Tailor: 3908, 3909, 3910, 12180
check(master and relevant(master, { class = "MAGE", spells = { 3908, 3909, 3910 } }), "an Expert tailor still has Artisan to learn")
check(master and not relevant(master, { class = "MAGE", spells = { 3908, 3909, 3910, 12180 } }), "an Artisan is done")

-- A trainer won't talk to a player whose rank is well below its top rank: Timothy's is Artisan (4). An Apprentice (1)
-- is told they need more training; from Journeyman (2) on he talks to them, and teaches the next rank.
check(master and not relevant(master, { class = "MAGE", spells = { 3908 } }), "the Artisan trainer isn't offered to an Apprentice: he won't talk to them")
check(master and relevant(master, { class = "MAGE", spells = { 3908, 3909 } }), "a Journeyman can talk to him: he teaches Expert")
-- The trainers an Apprentice can use are the ones that teach Journeyman and talk to them.
check(relevant(tailor, { class = "MAGE", spells = { 3908 } }), "an Apprentice still has Stormwind's Journeyman and Expert trainers")

-- Only the rank after yours: a trainer that teaches nothing you can learn next isn't useful, however high it goes.
local function synthetic(teaches) return { kind = "trainer", trainer = "TAILORING", npcs = { { id = 1, teaches = teaches } } } end
check(not relevant(synthetic({ 12180 }), { class = "MAGE", spells = { 3908, 3909 } }), "a trainer of only Artisan has nothing for a Journeyman, who needs Expert first")
check(relevant(synthetic({ 12180 }), { class = "MAGE", spells = { 3908, 3909, 3910 } }), "but an Expert is ready for it")
check(not relevant(synthetic({ 3909 }), { class = "MAGE", spells = { 3908, 3909 } }), "and one that teaches only what you know has nothing")
check(relevant(synthetic({ 3909, 3910 }), { class = "MAGE", spells = { 3908 } }), "an Expert-tier trainer talks to an Apprentice and teaches Journeyman")
check(not relevant(synthetic({ 3909, 3910, 12180 }), { class = "MAGE", spells = { 3908 } }), "an Artisan-tier one doesn't, even though it lists Journeyman")

-- A page that lists another profession's ranks doesn't make a trainer relevant to it.
local telathir, telathirNPC = findNPC(5500)   -- Journeyman Alchemist
check(telathir and #telathirNPC.teaches == 1 and telathirNPC.teaches[1] == 2259, "Tel'Athir teaches only alchemy ranks")
check(not relevantIDs(telathir, { class = "MAGE", spells = { 2366 } })[5500], "so a herbalist doesn't need him")
check(not relevantIDs(telathir, { class = "MAGE", spells = { 2259 } })[5500], "and an alchemist has already learned all he teaches (Apprentice)")
local marsh = findNPC(4609)   -- Doctor Marsh, Expert Alchemist: Apprentice and Journeyman
check(relevantIDs(marsh, { class = "MAGE", faction = "Horde", spells = { 2259 } })[4609], "an Apprentice alchemist needs Journeyman from Doctor Marsh")
check(not relevantIDs(marsh, { class = "MAGE", faction = "Horde", spells = { 2259, 3101 } })[4609], "a Journeyman has outgrown him")

-- Gathering professions' trainers teach every rank to anyone: an Artisan skinning trainer still trains an Apprentice
-- (reported in Shen'dar Village, where "Nearest Skinning Trainer" sent a Horde Apprentice to Shadowprey instead).
local shendar = find(function(n) return n.trainer == "SKINNING" and n.town == "shendar_village" end)
check(shendar and relevant(shendar, { class = "SHAMAN", faction = "Horde", spells = { 8613 } }),
    "Shen'dar's Artisan skinning trainer is there for an Apprentice")
check(not relevant(shendar, { class = "SHAMAN", faction = "Horde", spells = { 8613, 8617, 8618, 10768 } }), "but not for an Artisan")

-- Specialization trainers stay in the drill-down.
local shadoweave = findNPC(9584)
check(shadoweave and not relevant(shadoweave, { class = "MAGE", spells = { 3908 } }), "Shadoweave tailoring isn't shown by default")

-- No rank data isn't the same as teaching nothing.
local melynn = findNPC(4159)   -- Expert Tailor with no rank list from Wowhead
check(melynn and relevant(melynn, { class = "MAGE", spells = { 3908, 3909, 3910 } }), "unknown teaching: shown to anyone with the profession")
check(melynn and not relevant(melynn, { class = "MAGE" }), "but not to someone without it")
check(relevant(find(function(n) return n.trainer == "RIDING" and n.city == "orgrimmar" end), { class = "MAGE", faction = "Horde" }),
    "a riding instructor with no teach list is still shown")

-- The other faction's trainers don't train you.
local orgMage = find(function(n) return n.trainer == "MAGE" and n.city == "orgrimmar" end)
check(orgMage.npcs[1].faction == "Horde", "Orgrimmar's mage trainers are Horde")
check(relevant(orgMage, { class = "MAGE", faction = "Horde" }), "a Horde mage can train there")
check(not relevant(orgMage, { class = "MAGE", faction = "Alliance" }), "an Alliance mage can't")
local durotarMage = find(function(n) return n.trainer == "MAGE" and n.mapID == 1411 and not n.city end)
check(durotarMage and not relevant(durotarMage, { class = "MAGE", faction = "Alliance" }), "nor in the Valley of Trials, outside any town")
check(not relevant(find(function(n) return n.trainer == "WEAPON" and n.city == "orgrimmar" end), { class = "MAGE", faction = "Alliance" }),
    "or at the Horde's weapon masters")
local bootyRogue = find(function(n) return n.trainer == "ROGUE" and n.town == "booty_bay" end)
check(bootyRogue and relevant(bootyRogue, { class = "ROGUE", faction = "Alliance" }) and relevant(bootyRogue, { class = "ROGUE", faction = "Horde" }),
    "a neutral town's trainer trains both")

-- 4. Riding and pets.
local riding = find(function(n) return n.trainer == "RIDING" and n.mapID == 1426 end)
check(relevant(riding, { class = "MAGE", level = 40 }), "riding ranks you don't know are worth showing")
check(not relevant(riding, { class = "MAGE", level = 39 }), "but not before 40, when Apprentice Riding is taught")
check(relevant(riding, { class = "MAGE", level = 60, spells = { 33388 } }), "Journeyman Riding still to learn")
check(not relevant(riding, { class = "MAGE", level = 59, spells = { 33388 } }), "though not before 60")
check(not relevant(riding, { class = "MAGE", level = 60, spells = { 33388, 33391 } }), "both riding ranks known, nothing left")
local pet = find(function(n) return n.trainer == "PET" and n.city == "stormwind" end)
check(pet and relevant(pet, { class = "HUNTER" }), "pet trainers are for hunters")
check(pet and not relevant(pet, { class = "WARLOCK" }), "not warlocks")
local demon = find(function(n) return n.trainer == "DEMON" and n.city == "stormwind" end)
check(demon, "Stormwind has a demon trainer place")
check(demon and relevant(demon, { class = "WARLOCK" }), "demon trainers are for warlocks")
check(demon and not relevant(demon, { class = "HUNTER" }), "not hunters")
-- Pet trainers are their own NPCs, not the hunter class trainers.
local karrina = find(function(n) return n.trainer == "PET" and n.city == "stormwind" end)
check(karrina and karrina.npcs and karrina.npcs[1].id == 2879, "Karrina Mekenda is Stormwind's pet trainer")
check(not find(function(n) return n.trainer == "HUNTER" and n.npcs and n.npcs[1].id == 2879 end), "and no longer a hunter class trainer")

-- 5. Anything that isn't a trainer is always relevant.
local inn = find(function(n) return n.kind == "inn" end)
check(relevant(inn, { class = "MAGE" }), "an inn is not filtered")

-- Finding 8: Forever's own classes, perks and (no) holidays come from Data/Forever/Game.lua.
local classCount = 0
for _ in pairs(addon.CLASS_TOKENS) do classCount = classCount + 1 end
check(classCount == 9 and not addon.CLASS_TOKENS.DEATHKNIGHT, "Forever has its nine classes")
check(addon.FREQUENT_FLIER and addon.FREQUENT_FLIER.spellID == 1225490, "Forever has the Frequent Flier perk")
check(addon.HOLIDAYS == nil, "Forever has no holiday table")

-- A profession is had by knowing any of its ranks: a Journeyman whose Apprentice spell has been replaced (only 8617
-- known) still has skinning, and needs Expert.
check(shendar and relevant(shendar, { class = "SHAMAN", faction = "Horde", spells = { 8617 } }),
    "a Journeyman skinner who no longer knows the Apprentice spell still sees the trainers")

-- Knowing your skill must not hide trainers that have no tier: gathering trainers teach every rank to anyone, and
-- First Aid, Cooking and Fishing trainers aren't tiered either.
local herbs = find(function(n) return n.trainer == "HERBALISM" and n.city == "stormwind" end)
check(relevant(herbs, { class = "MAGE", spells = { 2366, 2368 }, skills = { HERBALISM = 76 } }), "a Journeyman herbalist at 76 still sees the herbalism trainers")
local firstAid = find(function(n) return n.trainer == "FIRSTAID" and n.city == "dalaran" end)
check(relevant(firstAid, { class = "MAGE", spells = { 3273 }, skills = { FIRSTAID = 30 } }), "an Apprentice first aider at 30 still sees the first aid trainers")
-- A Journeyman fisher has nothing left to learn from any trainer: Brannock (Feathermoon), whose Wowhead page lists
-- no ranks, mustn't show as "unknown".
local brannock = find(function(n) return n.id == "TRAINER_FISHING_7946" end)
check(brannock and not relevant(brannock, { class = "MAGE", faction = "Alliance", spells = { 7620, 7731 }, skills = { FISHING = 142 } }),
    "a Journeyman fisher doesn't see Brannock")

-- Ranks no trainer teaches: Cooking, First Aid and Fishing's Expert is a book, their Artisan a quest.
do
    local function rel(id, overrides) return addon.Relevance:IsRelevant(addon.World:GetNode(id), makeCtx(overrides)) end
    local journeyman = { 2550, 3102 }
    check(rel("BOOK_COOKING_3955", { faction = "Alliance", spells = journeyman, skills = { COOKING = 146 } }),
        "a Journeyman cook at 146 is sent to Shandrina for the Expert book")
    check(not rel("BOOK_COOKING_3955", { faction = "Alliance", spells = journeyman, skills = { COOKING = 100 } }), "not below 125")
    check(not rel("BOOK_COOKING_3955", { faction = "Alliance", spells = { 2550 }, skills = { COOKING = 146 } }), "not an Apprentice")
    check(not rel("BOOK_COOKING_12033", { faction = "Alliance", spells = journeyman, skills = { COOKING = 146 } }), "not to the Horde's Wulan")
    check(not rel("BOOK_COOKING_3955", { faction = "Alliance", spells = { 2550, 3102, 3413 }, skills = { COOKING = 146 } }), "not once they know Expert")
    check(not rel("BOOK_COOKING_3955", { faction = "Alliance" }), "not without cooking")
    check(rel("BOOK_FISHING_2626", { faction = "Horde", spells = { 7620, 7731 }, skills = { FISHING = 142 } }), "Old Man Heming sells to both")
    local expert = { 2550, 3102, 3413 }
    check(rel("RANKQUEST_COOKING_8125", { level = 40, spells = expert, skills = { COOKING = 225 } }), "an Expert cook at 225 and 40 is sent to Dirge")
    check(not rel("RANKQUEST_COOKING_8125", { level = 34, spells = expert, skills = { COOKING = 225 } }), "not below level 35")
    check(not rel("RANKQUEST_COOKING_8125", { level = 40, spells = expert, skills = { COOKING = 224 } }), "not below 225")
    check(not rel("RANKQUEST_COOKING_8125", { level = 40, spells = journeyman, skills = { COOKING = 225 } }), "not before Expert")
    -- Knowing Expert doesn't bring the Journeyman trainers back.
    local cook = find(function(n) return n.trainer == "COOKING" and n.city == "stormwind" end)
    check(not relevant(cook, { spells = expert, skills = { COOKING = 160 } }), "an Expert cook has no use for a trainer")
end
-- A book or quest place is named after who to talk to.
check(addon:GetNodeName("BOOK_FISHING_2626") == "Old Man Heming", "the Booty Bay fishing book is Old Man Heming: " .. tostring(addon:GetNodeName("BOOK_FISHING_2626")))
check(addon:GetNodeName("RANKQUEST_COOKING_8125") == "Dirge Quikcleave", "the Gadgetzan cooking quest is Dirge Quikcleave")
