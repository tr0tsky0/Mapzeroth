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

-- Redridge's east strip: the road from the second Riverglades crossing east along the north rim and down the east
-- side to the Swamp of Sorrows, behind the mountains that ring the Lakeshire valley. Its only ways out are those two
-- crossings. The region follows the road's side of the mountains, drawn from the in-game map; the skinning trainer
-- at 88.8, 71.0, below the road's last bend, falls inside it.
addon.Containers["easternkingdoms.redridge_mountains.east"] = {
    region = { mapID = 1433,
        0.600, 0.000,   1.000, 0.000,   1.000, 1.000,   0.830, 1.000,   0.830, 0.360,
        0.780, 0.310,   0.600, 0.240 },
}

-- Rut'theran Village, on the shore under Teldrassil's branches: the way up is the portal to Darnassus (Edges.lua),
-- never a walk. Its fishing trainer (generated in Pois.lua as Teldrassil's) stands there too.
addon.Containers["kalimdor.teldrassil.ruttheran"] = {
    region = { mapID = 1438,
        0.400, 0.850,   0.750, 0.850,   0.750, 1.000,   0.400, 1.000 },
}
