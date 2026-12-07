-- Containers.lua (Forever)
--
-- Per-container flag overrides. The container TREE itself is derived from the
-- dotted `container` paths on the nodes (see World.lua); this file only holds
-- what a container overrides. A flag not set on a container is inherited from
-- the nearest ancestor that sets it, and the root ("") sets the defaults.
--
--   fly    - flying mounts allowed. Forever has no flying at all.
--   indoor - mounts / outdoor-only speed forms unusable inside.
--   phaseGroup / phaseSide - phased zones (none exist in Forever).

local addonName, addon = ...

addon.Containers = addon.Containers or {}

addon.Containers[""] = { fly = false, indoor = false }

-- The Wizard's Sanctum is an interior off Stormwind's map: no mounted speed inside.
addon.Containers["easternkingdoms.elwynn_forest.stormwind_wizards_sanctum"] = { indoor = true }
-- Blackrock Mountain's instance approaches are indoors too.
addon.Containers["easternkingdoms.blackrock_mountain"] = { indoor = true }

-- Riverglades' western highlands: the road from the Burning Steppes and Redridge crossings down to the Swamp of
-- Sorrows, cut off from the valley by a ridge. The way into the valley is the pass by Twilight's Shroud
-- (PASS_TWILIGHTS_SHROUD_*). `region` is where the part lies on the zone's map (x, y pairs, 0-1, round the ridge's
-- crest from the pass south): a spot inside it (the player, a quest pin) belongs to this part. The player at
-- Riverglades 25.4, 71.6 was routed straight over the ridge to The Lost Scout at 39.5, 75.5 (seen in game 2026-12-07).
addon.Containers["easternkingdoms.riverglades.west"] = {
    region = { mapID = 2548,
        0.000, 0.540,   0.305, 0.540,   0.335, 0.620,   0.345, 0.700,   0.360, 0.750,
        0.375, 0.800,   0.420, 0.860,   0.500, 0.880,   0.500, 1.000,   0.000, 1.000 },
}
