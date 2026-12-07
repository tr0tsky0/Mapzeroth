-- Nodes_EasternKingdoms.lua (Forever)
--
-- Flight master candidates collected via MapzerothDataTools (/mzdump nodes
-- 1415), resolved to each node's own zone mapID. `container` is a
-- first-pass guess from the zone name in the original dump; double-check
-- against the real container tree once World.lua exists.
--
-- Dropped from the raw dump: "zzOLDBolder'ok, Riverglades" and
-- "zzOLDRiverglades, Farholde Keep" (Blizzard's own naming convention for
-- cut content — shared exact coordinates with Thorium Point and Southshore
-- respectively).
--
-- "Rog'mar" / "Farholde Keep" (Riverglades, mapID 2548) are real, active
-- content, distinct from the zzOLD-prefixed cut version above. Treated as
-- a regular Eastern Kingdoms zone (the placeholder edge dump's link to
-- Kalimdor nodes was most likely an artifact of the dump, not real). Can't
-- be verified in-game until the beta level cap rises (zone is ~level 35-45,
-- cap is currently 20).

local addonName, addon = ...

addon.Nodes = addon.Nodes or {}

addon.Nodes.EasternKingdoms = {
    { id = "TAXI_2",  container = "easternkingdoms.elwynn_forest",       mapID = 1453, x = 0.7098, y = 0.7293 }, -- Stormwind
    { id = "TAXI_4",  container = "easternkingdoms.westfall",            mapID = 1436, x = 0.5657, y = 0.5267 }, -- Sentinel Hill
    { id = "TAXI_5",  container = "easternkingdoms.redridge_mountains",  mapID = 1433, x = 0.2534, y = 0.5899 }, -- Lakeshire
    { id = "TAXI_6",  container = "easternkingdoms.dun_morogh",          mapID = 1455, x = 0.5589, y = 0.4787 }, -- Ironforge
    { id = "TAXI_7",  container = "easternkingdoms.wetlands",            mapID = 1437, x = 0.0952, y = 0.5966 }, -- Menethil Harbor
    { id = "TAXI_8",  container = "easternkingdoms.loch_modan",          mapID = 1432, x = 0.3394, y = 0.5079 }, -- Thelsamar
    { id = "TAXI_10", container = "easternkingdoms.silverpine_forest",   mapID = 1421, x = 0.4556, y = 0.4242 }, -- The Sepulcher
    { id = "TAXI_11", container = "easternkingdoms.tirisfal_glades",     mapID = 1458, x = 0.6308, y = 0.4832 }, -- Undercity
    { id = "TAXI_12", container = "easternkingdoms.duskwood",            mapID = 1431, x = 0.7759, y = 0.4438 }, -- Darkshire
    { id = "TAXI_13", container = "easternkingdoms.hillsbrad_foothills", mapID = 1424, x = 0.6021, y = 0.1875 }, -- Tarren Mill
    { id = "TAXI_14", container = "easternkingdoms.hillsbrad_foothills", mapID = 1424, x = 0.4944, y = 0.5210 }, -- Southshore
    { id = "TAXI_16", container = "easternkingdoms.arathi_highlands",    mapID = 1417, x = 0.4579, y = 0.4613 }, -- Refuge Pointe
    { id = "TAXI_17", container = "easternkingdoms.arathi_highlands",    mapID = 1417, x = 0.7306, y = 0.3262 }, -- Hammerfall
    { id = "TAXI_18", container = "easternkingdoms.stranglethorn_vale",  mapID = 1434, x = 0.2682, y = 0.7700 }, -- Booty Bay
    { id = "TAXI_19", container = "easternkingdoms.stranglethorn_vale",  mapID = 1434, x = 0.2753, y = 0.7767 }, -- Booty Bay
    { id = "TAXI_20", container = "easternkingdoms.stranglethorn_vale",  mapID = 1434, x = 0.3251, y = 0.2928 }, -- Grom'gol
    { id = "TAXI_21", container = "easternkingdoms.badlands",            mapID = 1418, x = 0.0406, y = 0.4489 }, -- Kargath
    { id = "TAXI_43", container = "easternkingdoms.hinterlands",         mapID = 1425, x = 0.1111, y = 0.4609 }, -- Aerie Peak
    { id = "TAXI_45", container = "easternkingdoms.blasted_lands",       mapID = 1419, x = 0.6549, y = 0.2443 }, -- Nethergarde Keep
    { id = "TAXI_56", container = "easternkingdoms.swamp_of_sorrows",    mapID = 1435, x = 0.4605, y = 0.5468 }, -- Stonard
    { id = "TAXI_66", container = "easternkingdoms.western_plaguelands", mapID = 1422, x = 0.4295, y = 0.8495 }, -- Chillwind Camp
    { id = "TAXI_67", container = "easternkingdoms.eastern_plaguelands", mapID = 1423, x = 0.7170, y = 0.4956 }, -- Light's Hope Chapel
    { id = "TAXI_68", container = "easternkingdoms.eastern_plaguelands", mapID = 1423, x = 0.7045, y = 0.4759 }, -- Light's Hope Chapel
    { id = "TAXI_70", container = "easternkingdoms.burning_steppes",     mapID = 1428, x = 0.6558, y = 0.2422 }, -- Flame Crest
    { id = "TAXI_71", container = "easternkingdoms.burning_steppes",     mapID = 1428, x = 0.8438, y = 0.6830 }, -- Morgan's Vigil
    { id = "TAXI_74", container = "easternkingdoms.searing_gorge",       mapID = 1427, x = 0.3789, y = 0.3043 }, -- Thorium Point
    { id = "TAXI_75", container = "easternkingdoms.searing_gorge",       mapID = 1427, x = 0.3483, y = 0.3058 }, -- Thorium Point
    { id = "TAXI_76", container = "easternkingdoms.hinterlands",         mapID = 1425, x = 0.8170, y = 0.8189 }, -- Revantusk Village
    { id = "TAXI_84", container = "easternkingdoms.eastern_plaguelands", mapID = 1423, x = 0.1845, y = 0.2417 }, -- Plaguewood Tower
    { id = "TAXI_85", container = "easternkingdoms.eastern_plaguelands", mapID = 1423, x = 0.4716, y = 0.2031 }, -- Northpass Tower
    { id = "TAXI_86", container = "easternkingdoms.eastern_plaguelands", mapID = 1423, x = 0.5780, y = 0.4160 }, -- Eastwall Tower
    { id = "TAXI_87", container = "easternkingdoms.eastern_plaguelands", mapID = 1423, x = 0.3259, y = 0.6398 }, -- Crown Guard Tower
    { id = "TAXI_3203", container = "easternkingdoms.riverglades",      mapID = 2548, x = 0.5961, y = 0.4506 }, -- Rog'mar (VERIFY in-game once level cap allows)
    { id = "TAXI_3276", container = "easternkingdoms.riverglades",      mapID = 2548, x = 0.6059, y = 0.8157 }, -- Farholde Keep (flown from in game 2026-10-18)
    -- No flight master at Powderfuse Port (checked in game 2026-10-18), though a slot for one shows on the Alliance flight map.
    -- The pass between Riverglades' western highlands and its valley, at the pools by Twilight's Shroud (area 16685,
    -- a part of Riverglades in the game's AreaTable): one spot on each side of the highlands' region line
    -- (Containers.lua), 30 yd apart, joined in Edges.lua. Placed from the zone's map art, not yet captured in game.
    { id = "PASS_TWILIGHTS_SHROUD_WEST", container = "easternkingdoms.riverglades.west", mapID = 2548, x = 0.3000, y = 0.5450, area = 16685 },
    { id = "PASS_TWILIGHTS_SHROUD",      container = "easternkingdoms.riverglades",      mapID = 2548, x = 0.3000, y = 0.5350, area = 16685 },
    -- Coldridge Pass, the tunnel out of Coldridge Valley (Containers.lua): one end in the valley's northeast corner,
    -- the other where it comes out into Dun Morogh's main valley, both from the extent of the tunnel's area (800) in the
    -- terrain files. Not yet captured in game.
    { id = "PASS_COLDRIDGE_PASS_VALLEY", container = "easternkingdoms.dun_morogh.coldridge", mapID = 1426, x = 0.3200, y = 0.7300, area = 800 },
    { id = "PASS_COLDRIDGE_PASS",        container = "easternkingdoms.dun_morogh",           mapID = 1426, x = 0.3520, y = 0.6050, area = 800 },
    -- Dalaran's gate, on the south side of its walls (Shaun, 2026-12-07): one spot each side of the city's region line
    -- (Containers.lua). Horde can walk in too, at their own risk.
    { id = "PASS_DALARAN_GATE_INSIDE", container = "easternkingdoms.alterac_mountains.dalaran", mapID = 1416, x = 0.2180, y = 0.8150, area = 279 },
    { id = "PASS_DALARAN_GATE",        container = "easternkingdoms.alterac_mountains",         mapID = 1416, x = 0.2190, y = 0.8350, area = 279 },

    -- Docks / zeppelin towers — estimated the same way as Nodes_Kalimdor.lua's
    -- (Atlas map calibration + /mzdump resolve). VERIFY IN-GAME.
    -- Powderfuse Port resolving to mapID 2548 (Riverglades) independently
    -- confirms that container assignment from the taxi-node dump.
    { id = "ZEPPELIN_TIRISFAL_ORGRIMMAR", container = "easternkingdoms.tirisfal_glades", mapID = 1420, x = 0.6070, y = 0.5880 }, -- Tirisfal Zeppelin Tower, the Orgrimmar platform (captured live)
    { id = "ZEPPELIN_TIRISFAL_GROMGOL", container = "easternkingdoms.tirisfal_glades", mapID = 1420, x = 0.6190, y = 0.5910 }, -- Tirisfal Zeppelin Tower, the Grom'gol platform (captured live)
    { id = "ZEPPELIN_GROMGOL_ORGRIMMAR", container = "easternkingdoms.stranglethorn_vale", mapID = 1434, x = 0.3130, y = 0.3010 }, -- Grom'gol Zeppelin Tower, the Orgrimmar platform (captured live)
    { id = "ZEPPELIN_GROMGOL_TIRISFAL", container = "easternkingdoms.stranglethorn_vale", mapID = 1434, x = 0.3160, y = 0.2920 }, -- Grom'gol Zeppelin Tower, the Undercity platform (captured live)
    { id = "DOCK_MENETHIL",     container = "easternkingdoms.wetlands",            mapID = 1437, x = 0.0464, y = 0.5716 }, -- Menethil pier for the Auberdine/Southshore loop (captured live; the earlier estimate was ~7% off in y)
    { id = "DOCK_MENETHIL_THERAMORE", container = "easternkingdoms.wetlands",    mapID = 1437, x = 0.0509, y = 0.6351 }, -- Menethil pier for the Theramore ship (captured live)
    { id = "DOCK_SOUTHSHORE",   container = "easternkingdoms.hillsbrad_foothills", mapID = 1424, x = 0.5053, y = 0.6975 }, -- Southshore Harbor (captured live; the earlier estimate was ~19% off in y)
    { id = "DOCK_STORMWIND",    container = "easternkingdoms.elwynn_forest",       mapID = 1453, x = 0.2255, y = 0.5613 }, -- Stormwind Harbor (captured live; the earlier Atlas-calibrated estimate, 0.3910/0.5082, was well off)
    { id = "DOCK_BOOTYBAY",     container = "easternkingdoms.stranglethorn_vale",  mapID = 1434, x = 0.2590, y = 0.7310 }, -- Booty Bay Harbor (user, in game 2026-11-21)
    -- Captured live with `/mzdump here` (exact, not estimated).
    { id = "DOCK_DALARAN",      container = "easternkingdoms.alterac_mountains",  mapID = 1416, x = 0.1262, y = 0.5203 }, -- Dalaran (ship to/from Zephras Isle). Forever's alternate-timeline Dalaran city, on the Alterac Mountains map -- not the Northrend one, no separate city mapID seen
    { id = "PORTAL_DALARAN_STORMWIND", container = "easternkingdoms.alterac_mountains", mapID = 1416, x = 0.1205, y = 0.5636 }, -- Dalaran: "Skyborne Portal to Stormwind" (Skyborne only; one way since the Stormwind side was removed, see Edges.lua)
    -- Stormwind: the Dalaran portal exits inside the Wizard's Sanctum (captured live), so it's walled off from
    -- the rest of the city like a walled city's own gate, just within one map: the entrance pair below sits in
    -- its own nested container, joined to the main Stormwind container only by the zero-cost gate edge in
    -- Edges.lua, so a route out of the Sanctum reads "walk to the entrance" rather than a straight line through
    -- its walls.
    { id = "PORTAL_STORMWIND_DALARAN", container = "easternkingdoms.elwynn_forest.stormwind_wizards_sanctum", mapID = 1453, x = 0.4987, y = 0.8667 }, -- Stormwind: where the Dalaran portal lands, inside the Wizard's Sanctum. The return portal to Dalaran here has been removed in game (2026-11), so this is an arrival point only
    { id = "ENTRANCE_SW_WIZARDS_SANCTUM_OUTER", container = "easternkingdoms.elwynn_forest", mapID = 1453, x = 0.4944, y = 0.8677, kind = "entrance" }, -- Stormwind: Wizard's Sanctum entrance, outside (captured live)
    { id = "ENTRANCE_SW_WIZARDS_SANCTUM_INNER", container = "easternkingdoms.elwynn_forest.stormwind_wizards_sanctum", mapID = 1453, x = 0.4936, y = 0.8693, kind = "entrance" }, -- Stormwind: Wizard's Sanctum entrance, inside (captured live)
    -- Undercity is two levels. Its gate opens from Tirisfal into the Ruins of Lordaeron, on the surface; everything
    -- the city has (flight master, inn, bank, trainers) is underground, down one of three elevators from the ruins.
    -- The ruins are their own nested container (both on Undercity's map), holding the gate and the three elevator
    -- tops, so a route in walks from the gate to an elevator and rides it down (Edges.lua), never straight through.
    -- All eight captured in person (2026-10-10). The gate's two sides are this pair rather than rows in
    -- tools/poi_source/captured.tsv, because gen_pois.py gives a node its map's container, not the ruins'.
    { id = "ENTRANCE_UNDERCITY_OUTER", container = "easternkingdoms.tirisfal_glades", mapID = 1420, x = 0.6185, y = 0.6501, kind = "entrance", city = "undercity", area = 153 }, -- Tirisfal: Undercity's gate, outside (Ruins of Lordaeron)
    { id = "ENTRANCE_UNDERCITY_INNER", container = "easternkingdoms.tirisfal_glades.undercity_ruins", mapID = 1458, x = 0.6617, y = 0.0038, kind = "entrance", city = "undercity" }, -- Undercity: the gate, inside (the ruins, upper level)
    { id = "UNDERCITY_ELEVATOR_TOP_1", container = "easternkingdoms.tirisfal_glades.undercity_ruins", mapID = 1458, x = 0.6595, y = 0.5028, city = "undercity" }, -- Undercity: south elevator, top
    { id = "UNDERCITY_ELEVATOR_TOP_2", container = "easternkingdoms.tirisfal_glades.undercity_ruins", mapID = 1458, x = 0.7010, y = 0.4413, city = "undercity" }, -- Undercity: east elevator, top
    { id = "UNDERCITY_ELEVATOR_TOP_3", container = "easternkingdoms.tirisfal_glades.undercity_ruins", mapID = 1458, x = 0.6177, y = 0.4407, city = "undercity" }, -- Undercity: west elevator, top
    { id = "UNDERCITY_ELEVATOR_BOTTOM_1", container = "easternkingdoms.tirisfal_glades", mapID = 1458, x = 0.6593, y = 0.5425, city = "undercity" }, -- Undercity: south elevator, bottom
    { id = "UNDERCITY_ELEVATOR_BOTTOM_2", container = "easternkingdoms.tirisfal_glades", mapID = 1458, x = 0.7274, y = 0.4425, city = "undercity" }, -- Undercity: east elevator, bottom
    { id = "UNDERCITY_ELEVATOR_BOTTOM_3", container = "easternkingdoms.tirisfal_glades", mapID = 1458, x = 0.5940, y = 0.4402, city = "undercity" }, -- Undercity: west elevator, bottom
    { id = "TRAM_STORMWIND",    container = "easternkingdoms.elwynn_forest",      mapID = 1453, x = 0.6903, y = 0.3110 }, -- Deeprun Tram exterior entrance, Stormwind (captured live)
    { id = "TRAM_IRONFORGE",    container = "easternkingdoms.dun_morogh",         mapID = 1455, x = 0.7641, y = 0.5123 }, -- Deeprun Tram exterior entrance, Ironforge (captured live)
    { id = "DOCK_POWDERFUSE",   container = "easternkingdoms.riverglades",        mapID = 2548, x = 0.8031, y = 0.5439, area = 16727 }, -- Powderfuse Port (captured live; the boat to Steamwheedle Port)
}
