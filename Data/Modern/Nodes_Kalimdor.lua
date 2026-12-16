-- Nodes_Kalimdor.lua (Modern) -- hand-maintained. First converted from the 1.x addon's data (2026-09); edited here since 2026-10-16.
-- Modern's nodes for this part of the world, in containers by uiMapID (`<group>.map<id>`, `.interior` for
-- indoor ones, `_art<N>` for a Zidormi phase side). Flight masters are TAXI_<TaxiNodes id> and instances
-- INSTANCE_<NAME> with their journal id: the client names those. `area = <AreaTable id>` names a node by area.
-- Adding, moving or removing a node changes Geometry.lua: run python tools/dump_geometry.py --modern afterwards.

local addonName, addon = ...

addon.Nodes = addon.Nodes or {}

addon.Nodes.Kalimdor = {
    { id = "TAXI_94", container = "draenei_home.map103", mapID = 103, x = 0.5437, y = 0.3644, city = "exodar" }, -- Flightmaster
    { id = "DOCK_AZUREMYST_ISLE", container = "draenei_home.map97", mapID = 97, x = 0.2148, y = 0.5407 }, -- Azuremyst Isle Dock
    { id = "TAXI_624", container = "draenei_home.map97", mapID = 97, x = 0.4968, y = 0.4918 }, -- Azure Watch
    { id = "EXODAR", container = "draenei_home.map103", mapID = 103, x = 0.4760, y = 0.5980, city = "exodar" }, -- Entrance
    { id = "TAXI_93", container = "draenei_home.map106", mapID = 106, x = 0.5730, y = 0.5420 }, -- Blood Watch
    { id = "DARNASSUS", container = "teldrassil.map89_art67", mapID = 89, x = 0.4350, y = 0.7870, area = 1657, city = "darnassus" }, -- Darnassus
    { id = "PORTAL_RUTTHERAN_EXODAR", container = "teldrassil.map57_art67", mapID = 57, x = 0.5238, y = 0.8947 }, -- Portal to Exodar
    { id = "TAXI_27", container = "teldrassil.map57_art67", mapID = 57, x = 0.5539, y = 0.8845 }, -- Rut'theran Village
    { id = "TAXI_456", container = "teldrassil.map57_art67", mapID = 57, x = 0.5420, y = 0.5010 }, -- Dolanaar
    { id = "PORTAL_RUTTHERAN_STORMWIND", container = "teldrassil.map57_art67", mapID = 57, x = 0.5503, y = 0.9363 }, -- Portal to Stormwind
    { id = "TAXI_457", container = "teldrassil.map89_art67", mapID = 89, x = 0.3667, y = 0.4796, city = "darnassus" }, -- Flightmaster
    { id = "RAZORWIND_PORTAL_TO_FORBIDDEN_REACH", container = "razorwind_shores.map2351", mapID = 2351, x = 0.5424, y = 0.5589 }, -- Portal to the Forbidden Reach
    { id = "RAZORWIND_SHORES", container = "razorwind_shores.map2351", mapID = 2351, x = 0.5400, y = 0.4960 }, -- Entrance Portal
    { id = "INSTANCE_RAGEFIRE_CHASM", container = "kalimdor_overworld.map86", mapID = 86, x = 0.6700, y = 0.5100, kind = "instance", journal = 226 }, -- Ragefire Chasm
    { id = "DIRE_MAUL_DUNGEON", container = "kalimdor_overworld.map69", mapID = 69, x = 0.6200, y = 0.3100, area = 2577 }, -- Dire Maul
    { id = "TAXI_79", container = "kalimdor_overworld.map78", mapID = 78, x = 0.5560, y = 0.6300 }, -- Marshal's Stand
    { id = "MOUNT_HYJAL", container = "kalimdor_overworld.map198", mapID = 198, x = 0.6350, y = 0.2340, area = 5038 }, -- Nordrassil
    { id = "TAXI_613", container = "kalimdor_overworld.map76", mapID = 76, x = 0.5133, y = 0.7426 }, -- Southern Rocketway
    { id = "TAXI_32", container = "kalimdor_overworld.map70", mapID = 70, x = 0.6740, y = 0.5040 }, -- Theramore
    { id = "TAXI_539", container = "kalimdor_overworld.map71", mapID = 71, x = 0.5650, y = 0.5900 }, -- Bootlegger Outpost
    { id = "CAVERNS_OF_TIME", container = "kalimdor_overworld.map74", mapID = 74, x = 0.5460, y = 0.2830, area = 2300 }, -- Caverns of Time
    { id = "DOCK_RATCHET", container = "kalimdor_overworld.map10", mapID = 10, x = 0.6993, y = 0.7338 }, -- Ratchet Dock
    { id = "WINTER_VEIL_SLEIGH_ORGRIMMAR", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5041, y = 0.7946, city = "orgrimmar" }, -- Father Winter's Helper <Express Transportation> (wowvendor.com's coords, not yet checked in game)
    { id = "TAXI_23", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5204, y = 0.6144, city = "orgrimmar" }, -- Flightmaster
    { id = "TAXI_65", container = "kalimdor_overworld.map77", mapID = 77, x = 0.6060, y = 0.2540 }, -- Talonbranch Glade
    { id = "TAXI_389", container = "kalimdor_overworld.map199", mapID = 199, x = 0.4880, y = 0.6800 }, -- Fort Triumph
    { id = "INSTANCE_FIRELANDS", container = "kalimdor_overworld.map198", mapID = 198, x = 0.4700, y = 0.7700, kind = "instance", journal = 78 }, -- Firelands
    { id = "DARKSHORE_ZIDORMI_PRESENT", container = "kalimdor_overworld.map62_art1176", mapID = 62, x = 0.4888, y = 0.2447 }, -- Zidormi (Present Darkshore)
    { id = "TAXI_61", container = "kalimdor_overworld.map63", mapID = 63, x = 0.7311, y = 0.6296 }, -- Splintertree Post
    { id = "PORTAL_ORGRIMMAR_HONEYDEW_VILLAGE", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5745, y = 0.9193, city = "orgrimmar" }, -- Portal to Honeydew Village
    { id = "TAXI_458", container = "kalimdor_overworld.map10", mapID = 10, x = 0.6252, y = 0.1730 }, -- Nozzlepot's Outpost
    { id = "DARKMOON_FAIRE_ENTRANCE_MULGORE", container = "kalimdor_overworld.map7", mapID = 7, x = 0.3680, y = 0.3582 }, -- Darkmoon Faire Entrance
    { id = "TAXI_540", container = "kalimdor_overworld.map65", mapID = 65, x = 0.5451, y = 0.4001 }, -- The Sludgewerks
    { id = "INSTANCE_THE_CULLING_OF_STRATHOLME", container = "kalimdor_overworld.map75", mapID = 75, x = 0.5704, y = 0.8255, kind = "instance", journal = 279 }, -- The Culling of Stratholme
    { id = "MOUNT_HYJAL_DRUID", container = "kalimdor_overworld.map198", mapID = 198, x = 0.5929, y = 0.2583, area = 5038 }, -- Nordrassil
    { id = "INSTANCE_THE_VORTEX_PINNACLE", container = "kalimdor_overworld.map249", mapID = 249, x = 0.7600, y = 0.8300, kind = "instance", journal = 68 }, -- The Vortex Pinnacle
    { id = "TAXI_366", container = "kalimdor_overworld.map66", mapID = 66, x = 0.4333, y = 0.2959 }, -- Furien's Post
    { id = "ORGRIMMAR_PORTAL_ROOM_ENTRANCE", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5334, y = 0.9047, city = "orgrimmar" }, -- Entrance to Portal Room
    { id = "MOONGLADE", container = "kalimdor_overworld.map80", mapID = 80, x = 0.5670, y = 0.3550, area = 2361 }, -- Nighthaven
    { id = "PORTAL_ORGRIMMAR_WARSPEAR", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5529, y = 0.9178, city = "orgrimmar" }, -- Portal to Warspear
    { id = "TAXI_361", container = "kalimdor_overworld.map65", mapID = 65, x = 0.5860, y = 0.5440 }, -- Windshear Hold
    { id = "PORTAL_ORGRIMMAR_DORNOGAL", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5847, y = 0.9121, city = "orgrimmar" }, -- Portal to Dornogal
    { id = "TAXI_44", container = "kalimdor_overworld.map76", mapID = 76, x = 0.5228, y = 0.4990 }, -- Bilgewater Harbor
    { id = "FERALAS", container = "kalimdor_overworld.map69", mapID = 69, x = 0.4514, y = 0.4173, area = 5072 }, -- Feathermoon Stronghold
    { id = "TAXI_541", container = "kalimdor_overworld.map65", mapID = 65, x = 0.4930, y = 0.5250 }, -- Mirkfallon Post
    { id = "PORTAL_ORGRIMMAR_BC_SILVERMOON", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5478, y = 0.9032, city = "orgrimmar" }, -- Portal to Burning Crusade Silvermoon
    { id = "ORGRIMMAR_PORTAL_ROOM_UPPER", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5710, y = 0.8981, city = "orgrimmar" }, -- Portal Room (Upper)
    { id = "TAXI_166", container = "kalimdor_overworld.map77", mapID = 77, x = 0.5140, y = 0.8060 }, -- Emerald Sanctuary
    { id = "TAXI_594", container = "kalimdor_overworld.map77", mapID = 77, x = 0.4330, y = 0.3110 }, -- Whisperwind Grove
    { id = "TAXI_614", container = "kalimdor_overworld.map76", mapID = 76, x = 0.6711, y = 0.2094 }, -- Northern Rocketway
    { id = "GADGETZAN_TRANSPORTER", container = "kalimdor_overworld.map71", mapID = 71, x = 0.5200, y = 0.2700, area = 976 }, -- Gadgetzan
    { id = "PORTAL_ORGRIMMAR_ORIBOS", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5822, y = 0.8803, city = "orgrimmar" }, -- Portal to Oribos
    { id = "TAXI_53", container = "kalimdor_overworld.map83", mapID = 83, x = 0.5828, y = 0.4884 }, -- Everlook
    { id = "ORGRIMMAR_DARK_PORTAL_BL_NPC", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5704, y = 0.9062, city = "orgrimmar" }, -- Thrallmar Mage
    { id = "PORTAL_ORGRIMMAR_UNDERCITY", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5081, y = 0.5547, city = "orgrimmar" }, -- Portal to Undercity
    { id = "PORTAL_ORGRIMMAR_NIGHTHOLD", container = "kalimdor_overworld.map85", mapID = 85, x = 0.3813, y = 0.7536, city = "orgrimmar" }, -- Portal to The Nighthold
    { id = "THRONE_OF_FLAME_MOLE", container = "kalimdor_overworld.map198", mapID = 198, x = 0.5720, y = 0.7710, area = 616 }, -- Mount Hyjal (Kalimdor - Throne of Flame)
    { id = "TAXI_369", container = "kalimdor_overworld.map66", mapID = 66, x = 0.7100, y = 0.3250 }, -- Thunk's Abode
    { id = "PORTAL_ORGRIMMAR_VALDRAKKEN", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5712, y = 0.8754, city = "orgrimmar" }, -- Portal to Valdrakken
    { id = "PORTAL_ORGRIMMAR_THUNDER_TOTEM", container = "kalimdor_overworld.map85", mapID = 85, x = 0.3813, y = 0.7536, city = "orgrimmar" }, -- Portal to Thunder Totem
    { id = "TAXI_568", container = "kalimdor_overworld.map69", mapID = 69, x = 0.4050, y = 0.1546 }, -- Camp Ataya
    { id = "TAXI_674", container = "kalimdor_overworld.map249", mapID = 249, x = 0.2190, y = 0.6473 }, -- Schnottz's Landing
    { id = "TAXI_532", container = "kalimdor_overworld.map71", mapID = 71, x = 0.4000, y = 0.7740 }, -- Gunstan's Dig
    { id = "THERAMORE", container = "kalimdor_overworld.map70", mapID = 70, x = 0.6600, y = 0.4900 }, -- Theramore
    { id = "PORTAL_CAVERNS_OF_TIME_STORMWIND", container = "kalimdor_overworld.map74", mapID = 74, x = 0.5883, y = 0.2689 }, -- Portal to Stormwind
    { id = "PORTAL_ORGRIMMAR_SILVERMOON", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5616, y = 0.8844, city = "orgrimmar" }, -- Portal to Silvermoon (hovered 2026-10-23; had Honeydew's spot)
    { id = "TAXI_536", container = "kalimdor_overworld.map1", mapID = 1, x = 0.5475, y = 0.7338 }, -- Sen'jin Village
    { id = "TAXI_362", container = "kalimdor_overworld.map65", mapID = 65, x = 0.6758, y = 0.6261 }, -- Krom'gar Fortress
    { id = "PORTAL_ORGRIMMAR_DAZARALOR", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5768, y = 0.8987, city = "orgrimmar" }, -- Portal to Dazar'alor
    { id = "FIRE_PLUME_RIDGE_MOLE", container = "kalimdor_overworld.map78", mapID = 78, x = 0.5290, y = 0.5590, area = 537 }, -- Un'Goro Crater (Kalimdor - Fire Plume Ridge)
    { id = "TAXI_386", container = "kalimdor_overworld.map78", mapID = 78, x = 0.4420, y = 0.4100 }, -- Mossy Pile
    { id = "INSTANCE_ZULFARRAK", container = "kalimdor_overworld.map71", mapID = 71, x = 0.3900, y = 0.2200, kind = "instance", journal = 241 }, -- Zul'Farrak
    { id = "ZEPPELIN_THUNDER_BLUFF", container = "kalimdor_overworld.map88", mapID = 88, x = 0.1879, y = 0.2564, city = "thunder_bluff" }, -- Zeppelin Dock
    { id = "MOONGLADE_DRUID", container = "kalimdor_overworld.map80", mapID = 80, x = 0.6759, y = 0.6019 }, -- Stormrage Barrow
    { id = "TAXI_390", container = "kalimdor_overworld.map199", mapID = 199, x = 0.4062, y = 0.2023 }, -- Hunter's Hill
    { id = "DOCK_ECHO_ISLES", container = "kalimdor_overworld.map1", mapID = 1, x = 0.7182, y = 0.7885 }, -- Dock
    { id = "TAXI_365", container = "kalimdor_overworld.map65", mapID = 65, x = 0.3360, y = 0.6080 }, -- Farwatcher's Glen
    { id = "TAXI_402", container = "kalimdor_overworld.map7", mapID = 7, x = 0.4768, y = 0.5872 }, -- Bloodhoof Village
    { id = "INSTANCE_THRONE_OF_THE_FOUR_WINDS", container = "kalimdor_overworld.map249", mapID = 249, x = 0.3800, y = 0.8000, kind = "instance", journal = 74 }, -- Throne of the Four Winds
    { id = "TAXI_360", container = "kalimdor_overworld.map65", mapID = 65, x = 0.4604, y = 0.3224 }, -- Cliffwalker Post
    { id = "TAXI_367", container = "kalimdor_overworld.map66", mapID = 66, x = 0.3710, y = 0.7180 }, -- Thargad's Camp
    { id = "TAXI_339", container = "kalimdor_overworld.map62_art1176", mapID = 62, x = 0.4360, y = 0.7540 }, -- Grove of the Ancients
    { id = "DOCK_THERAMORE", container = "kalimdor_overworld.map70", mapID = 70, x = 0.7123, y = 0.5590 }, -- Theramore Dock
    { id = "PORTAL_ORGRIMMAR_AZSUNA", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5716, y = 0.8836, city = "orgrimmar" }, -- Portal to Azsuna
    { id = "TAXI_29", container = "kalimdor_overworld.map65", mapID = 65, x = 0.5016, y = 0.6120 }, -- Sun Rock Retreat
    { id = "INSTANCE_WELL_OF_ETERNITY", container = "kalimdor_overworld.map75", mapID = 75, x = 0.2323, y = 0.6436, kind = "instance", journal = 185 }, -- Well of Eternity
    { id = "ULDUM", container = "kalimdor_overworld.map1527", mapID = 1527, x = 0.5490, y = 0.3420, area = 5466 }, -- Ramkahen
    { id = "TAXI_30", container = "kalimdor_overworld.map64", mapID = 64, x = 0.1096, y = 0.1158 }, -- Westreach Summit
    { id = "TAXI_350", container = "kalimdor_overworld.map63", mapID = 63, x = 0.3721, y = 0.4177 }, -- Hellscream's Watch
    { id = "TAXI_597", container = "kalimdor_overworld.map77", mapID = 77, x = 0.5616, y = 0.0910 }, -- Irontree Clearing
    { id = "INSTANCE_RUINS_OF_AHNQIRAJ", container = "kalimdor_overworld.map327", mapID = 327, x = 0.5800, y = 0.1400, kind = "instance", journal = 743 }, -- Ruins of Ahn'Qiraj
    { id = "ZEPPELIN_ORGRIMMAR_WAKING_SHORES", container = "kalimdor_overworld.map1", mapID = 1, x = 0.5599, y = 0.1310 }, -- Zeppelin to the Waking Shores
    { id = "TAXI_338", container = "kalimdor_overworld.map63", mapID = 63, x = 0.1780, y = 0.2050 }, -- Blackfathom Camp
    { id = "TAXI_63", container = "kalimdor_overworld.map80", mapID = 80, x = 0.4403, y = 0.4538 }, -- Nighthaven Flightmaster
    { id = "TAXI_80", container = "kalimdor_overworld.map10", mapID = 10, x = 0.6810, y = 0.7180 }, -- Ratchet
    { id = "TAXI_565", container = "kalimdor_overworld.map69", mapID = 69, x = 0.5090, y = 0.1750 }, -- Dreamer's Rest
    { id = "TAXI_559", container = "kalimdor_overworld.map198", mapID = 198, x = 0.6220, y = 0.2130 }, -- Nordrassil
    { id = "ULDUM_ZIDORMI_PAST", container = "kalimdor_overworld.map249_art289", mapID = 249, x = 0.5600, y = 0.3514 }, -- Zidormi (Past Uldum)
    { id = "TAXI_42", container = "kalimdor_overworld.map69", mapID = 69, x = 0.7464, y = 0.4424 }, -- Camp Mojache
    { id = "DUSTWALLOW_ZIDORMI_PAST", container = "kalimdor_overworld.map70_art75", mapID = 70, x = 0.5590, y = 0.4956 }, -- Zidormi (Past Dustwallow)
    { id = "TAXI_531", container = "kalimdor_overworld.map71", mapID = 71, x = 0.3285, y = 0.7727 }, -- Dawnrise Expedition
    { id = "FERALAS_DRUID", container = "kalimdor_overworld.map69", mapID = 69, x = 0.5120, y = 0.1103, area = 1111 }, -- Dream Bough
    { id = "SILITHUS_ZIDORMI_PAST", container = "kalimdor_overworld.map81_art86", mapID = 81, x = 0.7892, y = 0.2203 }, -- Zidormi (Past Silithus)
    { id = "TAXI_26", container = "kalimdor_overworld.map62_art67", mapID = 62, x = 0.5172, y = 0.1771 }, -- Lor'danel Flightmaster
    { id = "TAXI_356", container = "kalimdor_overworld.map63", mapID = 63, x = 0.4910, y = 0.6614 }, -- Silverwind Refuge
    { id = "ZEPPELIN_ORGRIMMAR_GROMGOL", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5236, y = 0.5334, city = "orgrimmar" }, -- Zeppelin to Grom'gol
    { id = "PORTAL_ORGRIMMAR_DALARAN_NORTHREND", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5634, y = 0.9148, city = "orgrimmar" }, -- Portal to Northrend Dalaran
    { id = "ZEPPELIN_ORGRIMMAR_THUNDER_BLUFF", container = "kalimdor_overworld.map85", mapID = 85, x = 0.4310, y = 0.6487, city = "orgrimmar" }, -- Zeppelin to Thunder Bluff
    { id = "INSTANCE_TEMPLE_OF_AHNQIRAJ", container = "kalimdor_overworld.map327", mapID = 327, x = 0.4700, y = 0.0700, kind = "instance", journal = 744 }, -- Temple of Ahn'Qiraj
    { id = "INSTANCE_DRAGON_SOUL", container = "kalimdor_overworld.map75", mapID = 75, x = 0.6175, y = 0.2649, kind = "instance", journal = 187 }, -- Dragon Soul
    { id = "FLIGHT_LORDANEL_PRESENT", container = "kalimdor_overworld.map62_art1176", mapID = 62, x = 0.5150, y = 0.1930 }, -- Lor'danel
    { id = "ORGRIMMAR_EMBASSY", container = "kalimdor_overworld.map85", mapID = 85, x = 0.4024, y = 0.7812, city = "orgrimmar" }, -- Embassy
    { id = "THE_VORTEX_PINNACLE", container = "kalimdor_overworld.map75", mapID = 75, x = 0.7600, y = 0.8300, area = 5583 }, -- The Vortex Pinnacle
    { id = "INSTANCE_NYALOTHA_THE_WAKING_CITY_ULDUM", container = "kalimdor_overworld.map249", mapID = 249, x = 0.3800, y = 0.4400, kind = "instance", journal = 1180 }, -- Ny'alotha, the Waking City
    { id = "INSTANCE_ONYXIAS_LAIR", container = "kalimdor_overworld.map70", mapID = 70, x = 0.5600, y = 0.7100, kind = "instance", journal = 760 }, -- Onyxia's Lair
    { id = "INSTANCE_RAZORFEN_KRAUL", container = "kalimdor_overworld.map199", mapID = 199, x = 0.4200, y = 0.9400, kind = "instance", journal = 234 }, -- Razorfen Kraul
    { id = "TAXI_22", container = "kalimdor_overworld.map88", mapID = 88, x = 0.4627, y = 0.4961, city = "thunder_bluff" }, -- Flightmaster
    { id = "TAXI_52", container = "kalimdor_overworld.map83", mapID = 83, x = 0.6080, y = 0.4960 }, -- Everlook
    { id = "DUSTWALLOW_ZIDORMI_PRESENT", container = "kalimdor_overworld.map70_art498", mapID = 70, x = 0.5590, y = 0.4956 }, -- Zidormi (Present Dustwallow)
    { id = "DARKSHORE_ZIDORMI_PAST", container = "kalimdor_overworld.map62_art67", mapID = 62, x = 0.4888, y = 0.2447 }, -- Zidormi (Past Darkshore)
    { id = "TAXI_537", container = "kalimdor_overworld.map1", mapID = 1, x = 0.5263, y = 0.4266 }, -- Razor Hill
    { id = "INSTANCE_HALLS_OF_ORIGINATION", container = "kalimdor_overworld.map75", mapID = 75, x = 0.7100, y = 0.5200, kind = "instance", journal = 70 }, -- Halls of Origination
    { id = "ZEPPELIN_ORGRIMMAR_WARSONG", container = "kalimdor_overworld.map85", mapID = 85, x = 0.4469, y = 0.6241, city = "orgrimmar" }, -- Zeppelin to Warsong Hold
    { id = "TAXI_167", container = "kalimdor_overworld.map63", mapID = 63, x = 0.8450, y = 0.4490 }, -- Forest Song
    { id = "INSTANCE_END_TIME", container = "kalimdor_overworld.map75", mapID = 75, x = 0.5751, y = 0.2980, kind = "instance", journal = 184 }, -- End Time
    { id = "INSTANCE_HOUR_OF_TWILIGHT", container = "kalimdor_overworld.map75", mapID = 75, x = 0.6645, y = 0.2940, kind = "instance", journal = 186 }, -- Hour of Twilight
    { id = "PORTAL_ORGRIMMAR_SHATTRATH_OUTLANDS", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5739, y = 0.9143, city = "orgrimmar" }, -- Portal to Shattrath (Outlands)
    { id = "TAXI_387", container = "kalimdor_overworld.map199", mapID = 199, x = 0.3900, y = 0.0970 }, -- Honor's Stand
    { id = "INSTANCE_THE_BLACK_MORASS", container = "kalimdor_overworld.map75", mapID = 75, x = 0.3683, y = 0.8337, kind = "instance", journal = 255 }, -- The Black Morass
    { id = "TAXI_25", container = "kalimdor_overworld.map10", mapID = 10, x = 0.4898, y = 0.5950 }, -- The Crossroads
    { id = "INSTANCE_OLD_HILLSBRAD_FOOTHILLS", container = "kalimdor_overworld.map75", mapID = 75, x = 0.2714, y = 0.3623, kind = "instance", journal = 251 }, -- Old Hillsbrad Foothills
    { id = "PORTAL_CAVERNS_OF_TIME_ORGRIMMAR", container = "kalimdor_overworld.map74", mapID = 74, x = 0.5818, y = 0.2680 }, -- Portal to Orgrimmar
    { id = "INSTANCE_BLACKFATHOM_DEEPS", container = "kalimdor_overworld.map63", mapID = 63, x = 0.1400, y = 0.1500, kind = "instance", journal = 227 }, -- Blackfathom Deeps
    { id = "INSTANCE_MARAUDON", container = "kalimdor_overworld.map66", mapID = 66, x = 0.3000, y = 0.6200, kind = "instance", journal = 232 }, -- Maraudon
    { id = "INSTANCE_RAZORFEN_DOWNS", container = "kalimdor_overworld.map64", mapID = 64, x = 0.4900, y = 0.2600, kind = "instance", journal = 233 }, -- Razorfen Downs
    { id = "TAXI_370", container = "kalimdor_overworld.map66", mapID = 66, x = 0.3980, y = 0.2820 }, -- Ethel Rethor
    { id = "INSTANCE_WAILING_CAVERNS", container = "kalimdor_overworld.map10", mapID = 10, x = 0.3900, y = 0.7000, kind = "instance", journal = 240 }, -- Wailing Caverns
    { id = "TAXI_653", container = "kalimdor_overworld.map249", mapID = 249, x = 0.2630, y = 0.0820 }, -- Oasis of Vir'sar
    { id = "TAXI_354", container = "kalimdor_overworld.map63", mapID = 63, x = 0.6770, y = 0.8998 }, -- The Mor'Shan Ramparts
    { id = "TAXI_558", container = "kalimdor_overworld.map198", mapID = 198, x = 0.2040, y = 0.3800 }, -- Grove of Aessina
    { id = "TAXI_55", container = "kalimdor_overworld.map70", mapID = 70, x = 0.3485, y = 0.3171 }, -- Brackenwall Village
    { id = "DARKSHORE_PORTAL_EXIT", container = "kalimdor_overworld.map62_art1176", mapID = 62, x = 0.4595, y = 0.1874, area = 148 }, -- Darkshore
    { id = "THE_GREAT_DIVIDE_MOLE", container = "kalimdor_overworld.map199", mapID = 199, x = 0.3910, y = 0.0930, area = 5385 }, -- Southern Barrens (Kalimdor - The Great Divide)
    { id = "TAXI_683", container = "kalimdor_overworld.map76", mapID = 76, x = 0.1413, y = 0.6579 }, -- Valormok
    { id = "TAXI_569", container = "kalimdor_overworld.map69", mapID = 69, x = 0.5074, y = 0.4813 }, -- Stonemaul Hold
    { id = "INSTANCE_THE_BATTLE_FOR_MOUNT_HYJAL", container = "kalimdor_overworld.map75", mapID = 75, x = 0.3592, y = 0.1585, kind = "instance", journal = 750 }, -- The Battle for Mount Hyjal
    { id = "TAXI_38", container = "kalimdor_overworld.map66", mapID = 66, x = 0.2108, y = 0.7426 }, -- Shadowprey Village
    { id = "TAXI_513", container = "kalimdor_overworld.map64", mapID = 64, x = 0.8065, y = 0.7091 }, -- Fizzle & Pozzik's Speedbarge
    { id = "TAXI_39", container = "kalimdor_overworld.map71", mapID = 71, x = 0.5110, y = 0.2940 }, -- Gadgetzan
    { id = "TAXI_391", container = "kalimdor_overworld.map199", mapID = 199, x = 0.4286, y = 0.7038 }, -- Desolation Hold
    { id = "TAXI_77", container = "kalimdor_overworld.map199", mapID = 199, x = 0.4333, y = 0.4760 }, -- Vendetta Point
    { id = "TAXI_652", container = "kalimdor_overworld.map249", mapID = 249, x = 0.5610, y = 0.3340 }, -- Ramkahen Flightmaster
    { id = "INSTANCE_LOST_CITY_OF_THE_TOLVIR", container = "kalimdor_overworld.map75", mapID = 75, x = 0.6000, y = 0.6400, kind = "instance", journal = 69 }, -- Lost City of the Tol'vir
    { id = "PORTAL_DARKSHORE_BELAMETH_PRESENT", container = "kalimdor_overworld.map62_art1176", mapID = 62, x = 0.5362, y = 0.1877 }, -- Portal to Bel'ameth
    { id = "TAXI_364", container = "kalimdor_overworld.map65", mapID = 65, x = 0.7080, y = 0.8060 }, -- Northwatch Expedition Base Camp
    { id = "TAXI_557", container = "kalimdor_overworld.map198", mapID = 198, x = 0.4100, y = 0.4270 }, -- Shrine of Aviana
    { id = "TAXI_58", container = "kalimdor_overworld.map63", mapID = 63, x = 0.1001, y = 0.3506 }, -- Zoram'gar Outpost
    { id = "ULDUM_ZIDORMI_PRESENT", container = "kalimdor_overworld.map1527_art260", mapID = 1527, x = 0.5600, y = 0.3514 }, -- Zidormi (Present Uldum)
    { id = "ORGRIMMAR_PORTAL_ROOM_STAIRS", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5484, y = 0.9017, city = "orgrimmar" }, -- Portal Room (Stairs)
    { id = "SILITHUS_ZIDORMI_PRESENT", container = "kalimdor_overworld.map81_art962", mapID = 81, x = 0.7892, y = 0.2203 }, -- Zidormi (Present Silithus)
    { id = "TAXI_40", container = "kalimdor_overworld.map71", mapID = 71, x = 0.5180, y = 0.2729 }, -- Gadgetzan
    { id = "SILITHUS", container = "kalimdor_overworld.map81", mapID = 81, x = 0.4150, y = 0.4490 }, -- Magni's Camp
    { id = "EVERLOOK_RIPPER", container = "kalimdor_overworld.map83", mapID = 83, x = 0.6100, y = 0.3900, area = 2255 }, -- Everlook
    { id = "TAXI_363", container = "kalimdor_overworld.map65", mapID = 65, x = 0.7040, y = 0.8945 }, -- Malaka'jin
    { id = "TAXI_31", container = "kalimdor_overworld.map69", mapID = 69, x = 0.7680, y = 0.5660 }, -- Shadebough
    { id = "TAXI_567", container = "kalimdor_overworld.map69", mapID = 69, x = 0.5660, y = 0.5390 }, -- Tower of Estulan
    { id = "TAXI_41", container = "kalimdor_overworld.map69", mapID = 69, x = 0.4640, y = 0.4630 }, -- Feathermoon
    { id = "TAXI_69", container = "kalimdor_overworld.map80", mapID = 80, x = 0.3179, y = 0.6639 }, -- Lake Elune'ara
    { id = "TAXI_179", container = "kalimdor_overworld.map70", mapID = 70, x = 0.4200, y = 0.7420 }, -- Mudsprocket
    { id = "TAXI_37", container = "kalimdor_overworld.map66", mapID = 66, x = 0.6510, y = 0.1010 }, -- Nijel's Point
    { id = "TAXI_368", container = "kalimdor_overworld.map66", mapID = 66, x = 0.5690, y = 0.5320 }, -- Karnum's Glade
    { id = "TAXI_388", container = "kalimdor_overworld.map199", mapID = 199, x = 0.6620, y = 0.4710 }, -- Northwatch Hold
    { id = "TAXI_781", container = "kalimdor_overworld.map198", mapID = 198, x = 0.2760, y = 0.6320 }, -- Sanctuary of Malorne
    { id = "TAXI_33", container = "kalimdor_overworld.map65", mapID = 65, x = 0.3830, y = 0.3200 }, -- Thal'darah Overlook
    { id = "TAXI_351", container = "kalimdor_overworld.map63", mapID = 63, x = 0.3600, y = 0.7060 }, -- Stardust Spire
    { id = "TAXI_28", container = "kalimdor_overworld.map63", mapID = 63, x = 0.3440, y = 0.4800 }, -- Astranaar
    { id = "PORTAL_DARKSHORE_BELAMETH_PAST", container = "kalimdor_overworld.map62_art67", mapID = 62, x = 0.5362, y = 0.1877 }, -- Portal to Bel'ameth
    { id = "ORGRIMMAR_PORTAL_ROOM_LOWER", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5625, y = 0.9031, city = "orgrimmar" }, -- Portal Room (Lower)
    { id = "TAXI_49", container = "kalimdor_overworld.map80", mapID = 80, x = 0.4760, y = 0.6690 }, -- Lake Elune'ara
    { id = "TAXI_595", container = "kalimdor_overworld.map77", mapID = 77, x = 0.4410, y = 0.6200 }, -- Wildheart Point
    { id = "WESTERN_EARTHSHRINE_OG", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5007, y = 0.3779, city = "orgrimmar" }, -- Western Earthshrine
    -- Its portals, each where you stand to click it (hovered 2026-10-23; Vashj'ir's captured by position, as this
    -- character can't use it yet)
    { id = "PORTAL_ORGRIMMAR_VASHJIR", container = "kalimdor_overworld.map85", mapID = 85, x = 0.4934, y = 0.3668, city = "orgrimmar" },
    { id = "PORTAL_ORGRIMMAR_DEEPHOLM", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5073, y = 0.3652, city = "orgrimmar" },
    { id = "PORTAL_ORGRIMMAR_HYJAL", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5089, y = 0.3817, city = "orgrimmar" },
    { id = "PORTAL_ORGRIMMAR_TWILIGHT_HIGHLANDS", container = "kalimdor_overworld.map85", mapID = 85, x = 0.5018, y = 0.3911, city = "orgrimmar" },
    { id = "PORTAL_ORGRIMMAR_ULDUM", container = "kalimdor_overworld.map85", mapID = 85, x = 0.4915, y = 0.3837, city = "orgrimmar" },
    { id = "PORTAL_ORGRIMMAR_TOL_BARAD", container = "kalimdor_overworld.map85", mapID = 85, x = 0.4755, y = 0.3906, city = "orgrimmar" },
    { id = "TAXI_62", container = "kalimdor_overworld.map80", mapID = 80, x = 0.4400, y = 0.4520 }, -- Nighthaven Flightmaster
    { id = "FLIGHT_GROVE_OF_THE_ANCIENTS_PAST", container = "kalimdor_overworld.map62_art67", mapID = 62, x = 0.4360, y = 0.7540 }, -- Grove of the Ancients
    { id = "TAXI_616", container = "kalimdor_overworld.map198", mapID = 198, x = 0.7260, y = 0.7620 }, -- Gates of Sothann
    { id = "THUNDER_BLUFF", container = "kalimdor_overworld.map88", mapID = 88, x = 0.2221, y = 0.1687, city = "thunder_bluff" }, -- Entrance
    { id = "PORTAL_ORGRIMMAR_CAVERNS_OF_TIME", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5640, y = 0.9228, city = "orgrimmar" }, -- Portal to Caverns of Time
    { id = "PORTAL_ORGRIMMAR_RAZORWIND_SHORES", container = "kalimdor_overworld.map85.interior", mapID = 85, x = 0.5877, y = 0.8953, city = "orgrimmar" }, -- Portal to Razorwind Shores
    { id = "INSTANCE_DIRE_MAUL_CAPITAL_GARDENS", container = "kalimdor_overworld.map69", mapID = 69, x = 0.5960, y = 0.4050, kind = "instance", journal = 230 }, -- Dire Maul (Feralas): one entrance for all three wings, listed under Capital Gardens
    { id = "BRAWLGAR_ARENA", container = "brawlgar_arena.map503", mapID = 503, x = 0.4222, y = 0.7481 }, -- Brawl'gar Arena: where the Pugilist's ring lands you
    { id = "BRAWLGAR_TO_ORGRIMMAR", container = "brawlgar_arena.map503", mapID = 503, x = 0.5553, y = 0.1426 }, -- Brawl'gar Arena: the way out to Orgrimmar
    { id = "ORGRIMMAR_TO_BRAWLGAR", container = "kalimdor_overworld.map85", mapID = 85, x = 0.7055, y = 0.3103, area = 5170, city = "orgrimmar" }, -- Orgrimmar (Valley of Strength): the way in to Brawl'gar Arena
    { id = "PET_PORTAL_ARRIVAL_WAILING_CAVERNS", container = "kalimdor_overworld.map10", mapID = 10, x = 0.3874, y = 0.6860, area = 386 }, -- Northern Barrens: the Wailing Caverns' cave mouth, for the pet battle portals that land just inside
    { id = "PORTAL_EXODAR_STORMWIND", container = "draenei_home.map103", mapID = 103, x = 0.4829, y = 0.6268 }, -- The Exodar: the portal to Stormwind
    { id = "BORDER_EXODAR_AZUREMYST_EAST", container = "draenei_home.map103", mapID = 103, x = 0.8815, y = 0.6510 }, -- The Exodar: the east door, to Azuremyst
    { id = "BORDER_AZUREMYST_EXODAR_EAST", container = "draenei_home.map97", mapID = 97, x = 0.3698, y = 0.4704 }, -- Azuremyst: outside the Exodar's east door
    { id = "BORDER_EXODAR_AZUREMYST_WEST", container = "draenei_home.map103", mapID = 103, x = 0.4159, y = 0.7367 }, -- The Exodar: the west door, to Azuremyst
    { id = "BORDER_AZUREMYST_EXODAR_WEST", container = "draenei_home.map97", mapID = 97, x = 0.2464, y = 0.4941 }, -- Azuremyst: outside the Exodar's west door
    { id = "BORDER_AZUREMYST_BLOODMYST", container = "draenei_home.map97", mapID = 97, x = 0.4209, y = 0.0157 }, -- Azuremyst: the road north into Bloodmyst
    { id = "BORDER_BLOODMYST_AZUREMYST", container = "draenei_home.map106", mapID = 106, x = 0.6553, y = 0.9515 }, -- Bloodmyst: the road south into Azuremyst
    { id = "AZUREMYST_PORTAL_ARRIVAL_LORDANEL", container = "kalimdor_overworld.map62_art1176", mapID = 62, x = 0.4595, y = 0.1874 }, -- Darkshore (present): where Azuremyst's portal lands, by Lor'danel
}
