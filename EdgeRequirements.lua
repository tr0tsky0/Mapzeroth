local addonName, addon = ...

-- Data-driven requirement checks. An edge's `requirements` table is ANDed:
-- every key must pass. Each checker is (value, ctx) -> boolean, where ctx is
-- a player context (see PlayerAbilities.lua). Adding a requirement type is
-- adding one entry here.

local checkers
checkers = {
    faction  = function(value, ctx) return ctx.faction == value end,
    class    = function(value, ctx) return ctx.class == value end,
    race     = function(value, ctx) return ctx.race == value end,
    minLevel = function(value, ctx) return (ctx.level or 0) >= value end,
    maxLevel = function(value, ctx) return (ctx.level or 0) <= value end,
    quest    = function(value, ctx) return ctx.questCompleted(value) end,
    notQuest = function(value, ctx) return not ctx.questCompleted(value) end,
    -- questInLog = 79242: the quest is in the player's log now (taken, not yet handed in). A context that can't say fails.
    questInLog = function(value, ctx) return ctx.questInLog ~= nil and ctx.questInLog(value) and true or false end,
    holiday  = function(value, ctx) return ctx.holidayActive(value) end,
    -- minReputation = { factionID, reaction }: at least that standing (4 Neutral ... 7 Revered, 8 Exalted). A faction
    -- the client says nothing about fails.
    minReputation = function(value, ctx)
        local reaction = ctx.reputationReaction and ctx.reputationReaction(value[1])
        return reaction ~= nil and reaction >= value[2]
    end,

    -- minSkill = { "ENGINEERING", 300 }: at least that many points in the profession (addon.Professions token). Not
    -- having it, or the client not saying, fails.
    minSkill = function(value, ctx)
        local skill = ctx.professionSkill and ctx.professionSkill(value[1])
        return skill ~= nil and skill >= value[2]
    end,

    -- anyQuest = { 50769, 47098 }: true if any one of these quests is done (unlike `quest`,
    -- which needs a specific one; a Zidormi phase-switch that several different quest
    -- chains can unlock is the first real use of this).
    anyQuest = function(value, ctx)
        for _, questID in ipairs(value) do
            if ctx.questCompleted(questID) then return true end
        end
        return false
    end,

    -- anyOf = { quest = 123, faction = "Horde" }: true if any one entry passes.
    anyOf = function(value, ctx)
        for key, v in pairs(value) do
            local check = checkers[key]
            if check and check(v, ctx) then return true end
        end
        return false
    end,
}

addon.RequirementCheckers = checkers

function addon:MeetsRequirements(requirements, ctx)
    if not requirements then return true end
    for key, value in pairs(requirements) do
        local check = checkers[key]
        -- An unknown requirement can't be shown to hold, so it fails closed;
        -- the validator reports these.
        if not check or not check(value, ctx) then
            return false
        end
    end
    return true
end
