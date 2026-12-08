local addonName, addon = ...

-- Ground speed for a container: base run speed times the best multiplier the
-- player has available. Mounting and outdoor-only forms turn off when the
-- container is indoor; a form flagged indoorCapable keeps working there.

-- The riding skill a mounted run speed shows (yards a second): the fastest rank it reaches, nil for none. A mount
-- is only as fast as its rider's skill, so being on one at +60% says Apprentice whatever the spellbook claims.
-- Snapped down to a rank, so a speed buff on top (Crusader Aura, a carrot on a stick) isn't taken for the next.
function addon:RidingBonusForSpeed(run)
    if type(run) ~= "number" or run <= 0 then return nil end
    local measured, best = run / addon.WALK_SPEED - 1, nil
    for _, skill in ipairs(addon.RidingSkills or {}) do
        if skill.bonus <= measured + 0.02 and (not best or skill.bonus > best) then best = skill.bonus end
    end
    return best
end

local function bestRidingBonus(ctx)
    local best = ctx.ridingBonus        -- the rank last seen ridden at (PlayerAbilities: ridingSeen), if any
    for _, skill in ipairs(addon.RidingSkills or {}) do
        if ctx.knowsSpell(skill.spellID) and (not best or skill.bonus > best) then
            best = skill.bonus
        end
    end
    return best
end

-- The multiplier on base speed that wins in this container, and the form behind it (nil: none, or a mount).
local MOUNTED = { mounted = true }     -- a walk ridden: a "Ride to" step, with a mount for its picture

local function bestMultiplier(container, ctx)
    local indoor = addon.World:GetFlag(container, "indoor")
    local best, winner = 1.0, nil

    if not indoor then
        -- Riding data wins when a dataset has it (Forever: the skills the character knows, none known is no mount).
        -- A dataset without it (Modern) declares a flat addon.DEFAULT_MOUNT_BONUS instead; the validator stops both.
        local riding
        if addon.RidingSkills then riding = bestRidingBonus(ctx) else riding = addon.DEFAULT_MOUNT_BONUS end
        if riding and 1.0 + riding > best then best, winner = 1.0 + riding, MOUNTED end
    end

    for _, form in ipairs(addon.Abilities and addon.Abilities.GroundForms or {}) do
        if ctx.knowsSpell(form.spellID) and (not indoor or form.indoorCapable) then
            -- A form's own bonus, plus what each talent that speeds it up adds per rank (Cat Form's Feral Swiftness).
            local bonus = form.bonus or 0
            for _, talent in ipairs(form.talents or {}) do
                bonus = bonus + talent.perRank * ctx.talentRank(talent.spellID)
            end
            if 1.0 + bonus > best then best, winner = 1.0 + bonus, form end
        end
    end

    return best, winner
end

local iconSources = {}      -- spellID -> { spellID }, one table per form so edges share it

-- container is a World container object or a path. The second result is what a walking step shows as its
-- picture: the spell of the form that sets the speed ({ spellID }), { mounted = true } on a mount (the step reads
-- "Ride to" and shows a horse or a wolf), or nil on foot.
function addon:GetGroundSpeed(container, ctx)
    if ctx.ghost then return ctx.ghostSpeed or addon.WALK_SPEED, nil end      -- no mount or form: the ghost's own run
    local multiplier, winner = bestMultiplier(container, ctx)
    local source
    if winner == MOUNTED then
        source = MOUNTED
    elseif winner then
        source = iconSources[winner.spellID]
        if not source then
            source = { spellID = winner.spellID }
            iconSources[winner.spellID] = source
        end
    end
    return addon.WALK_SPEED * multiplier, source
end

-- Multiplier on a flight-path mount's speed from perks that make it faster (currently just
-- Forever's Frequent Flier legacy perk; always 1.0 on Modern, where the perk doesn't exist).
-- A flight edge's baked-in `cost` seconds divides by this in TravelGraph:Build, the same way
-- a walk edge's divides by GetGroundSpeed above.
function addon:GetFlightSpeedMultiplier(ctx)
    local perk = addon.FREQUENT_FLIER
    if perk and ctx.knowsSpell(perk.spellID) then
        return 1 + perk.speedBonus
    end
    return 1
end
