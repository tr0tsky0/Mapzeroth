-- Nodes_Draenor.lua (Modern) -- hand-maintained. First converted from the 1.x addon's data (2026-09); edited here since 2026-10-16.
-- Modern's nodes for this part of the world, in containers by uiMapID (`<group>.map<id>`, `.interior` for
-- indoor ones, `_art<N>` for a Zidormi phase side). Flight masters are TAXI_<TaxiNodes id> and instances
-- INSTANCE_<NAME> with their journal id: the client names those. `area = <AreaTable id>` names a node by area.
-- Adding, moving or removing a node changes Geometry.lua: run python tools/dump_geometry.py --modern afterwards.

local addonName, addon = ...

addon.Nodes = addon.Nodes or {}

addon.Nodes.Draenor = {
    { id = "TAXI_1574", container = "draenor.map550", mapID = 550, x = 0.6215, y = 0.3293 }, -- Joz's Rylaks
    { id = "TAXI_1511", container = "draenor.map543", mapID = 543, x = 0.4620, y = 0.9220 }, -- Bastion Rise
    { id = "TAXI_1384", container = "draenor.map539", mapID = 539, x = 0.4562, y = 0.2545 }, -- Exile's Rise
    { id = "NAGRAND_DRAENOR_WORMHOLE", container = "draenor.map550", mapID = 550, x = 0.5000, y = 0.5000, area = 6755 }, -- Nagrand (Grassy plains)
    { id = "TAXI_1520", container = "draenor.map534", mapID = 534, x = 0.4585, y = 0.5506 }, -- Breaker's Crown
    { id = "TAXI_1643", container = "draenor.map534", mapID = 534, x = 0.2623, y = 0.3871 }, -- Aktar's Post
    { id = "INSTANCE_SKYREACH", container = "draenor.map542", mapID = 542, x = 0.3500, y = 0.3300, kind = "instance", journal = 476 }, -- Skyreach
    { id = "TAXI_1451", container = "draenor.map535", mapID = 535, x = 0.7950, y = 0.5680 }, -- Anchorite's Sojourn
    { id = "NAGRAND_DRAENOR_MOLE", container = "draenor.map550", mapID = 550, x = 0.6570, y = 0.0830, area = 6755 }, -- Nagrand (Draenor)
    { id = "TAXI_1509", container = "draenor.map542", mapID = 542, x = 0.6181, y = 0.4232 }, -- Talon Watch
    { id = "DARK_PORTAL_SHADOWMOON_VALLEY", container = "draenor.map539", mapID = 539, x = 0.2718, y = 0.0788 }, -- The Dark Portal
    { id = "TAXI_1524", container = "draenor.map534", mapID = 534, x = 0.4300, y = 0.2010 }, -- Iron Docks
    { id = "TAXI_1387", container = "draenor.map525", mapID = 525, x = 0.2402, y = 0.3700 }, -- Bladespire Citadel
    { id = "TAXI_1644", container = "draenor.map534", mapID = 534, x = 0.0919, y = 0.5590 }, -- The Iron Front
    { id = "LUNARFALL_SHIPYARD", container = "draenor.map539", mapID = 539, x = 0.2790, y = 0.1120, area = 7706 }, -- Lunarfall Shipyard
    { id = "TAXI_1382", container = "draenor.map539", mapID = 539, x = 0.4020, y = 0.5540 }, -- Twilight Glade
    { id = "LUNARFALL", container = "draenor.map582", mapID = 582, x = 0.2990, y = 0.3390, area = 6790, city = "lunarfall" }, -- Lunarfall
    { id = "INSTANCE_SHADOWMOON_BURIAL_GROUNDS", container = "draenor.map539", mapID = 539, x = 0.3200, y = 0.4200, kind = "instance", journal = 537 }, -- Shadowmoon Burial Grounds
    { id = "INSTANCE_AUCHINDOUN", container = "draenor.map535", mapID = 535, x = 0.4600, y = 0.7400, kind = "instance", journal = 547 }, -- Auchindoun
    { id = "TAXI_1462", container = "draenor.map535", mapID = 535, x = 0.7030, y = 0.5703 }, -- Terokkar Refuge
    { id = "TAXI_1504", container = "draenor.map550", mapID = 550, x = 0.8288, y = 0.4442 }, -- Wor'var
    { id = "TAXI_1539", container = "draenor.map534", mapID = 534, x = 0.3930, y = 0.3664 }, -- Skysea Ridge
    { id = "WARSPEAR_ASHRAN", container = "draenor.map624", mapID = 624, x = 0.5884, y = 0.5135, area = 7333, city = "warspear" }, -- Warspear
    { id = "TAXI_1523", container = "draenor.map543", mapID = 543, x = 0.4604, y = 0.7656 }, -- Deeproot
    { id = "INSTANCE_HELLFIRE_CITADEL", container = "draenor.map534", mapID = 534, x = 0.4700, y = 0.5300, kind = "instance", journal = 669 }, -- Hellfire Citadel
    { id = "INSTANCE_BLACKROCK_FOUNDRY", container = "draenor.map543", mapID = 543, x = 0.5100, y = 0.2900, kind = "instance", journal = 457 }, -- Blackrock Foundry
    { id = "INSTANCE_HIGHMAUL", container = "draenor.map550", mapID = 550, x = 0.3400, y = 0.3800, kind = "instance", journal = 477 }, -- Highmaul
    { id = "INSTANCE_GRIMRAIL_DEPOT", container = "draenor.map543", mapID = 543, x = 0.5500, y = 0.3200, kind = "instance", journal = 536 }, -- Grimrail Depot
    { id = "TAXI_1559", container = "draenor.map525", mapID = 525, x = 0.7323, y = 0.5961 }, -- Wolf's Stand
    { id = "TAXI_1468", container = "draenor.map539", mapID = 539, x = 0.5860, y = 0.3150 }, -- Elodor (Alliance)
    { id = "TAXI_1572", container = "draenor.map550", mapID = 550, x = 0.5067, y = 0.3034 }, -- Rilzit's Holdfast
    { id = "TAXI_1646", container = "draenor.map534", mapID = 534, x = 0.4643, y = 0.7022 }, -- Vault of the Earth
    { id = "INSTANCE_IRON_DOCKS", container = "draenor.map543", mapID = 543, x = 0.4500, y = 0.1300, kind = "instance", journal = 558 }, -- Iron Docks
    { id = "TAXI_1475", container = "draenor.map539", mapID = 539, x = 0.4390, y = 0.7727 }, -- Socrethar's Rise
    { id = "DARK_PORTAL_STORMSHIELD", container = "draenor.map622", mapID = 622, x = 0.3171, y = 0.5248, city = "stormshield" }, -- The Dark Portal
    { id = "TAXI_1513", container = "draenor.map542", mapID = 542, x = 0.3679, y = 0.2459 }, -- Apexis Excavation
    { id = "TAXI_1454", container = "draenor.map535", mapID = 535, x = 0.5428, y = 0.6755 }, -- Exarch's Refuge
    { id = "INSTANCE_BLOODMAUL_SLAG_MINES", container = "draenor.map525", mapID = 525, x = 0.4900, y = 0.2500, kind = "instance", journal = 385 }, -- Bloodmaul Slag Mines
    { id = "TAXI_1529", container = "draenor.map539", mapID = 539, x = 0.5974, y = 0.8123 }, -- Darktide Roost
    { id = "TAXI_1395", container = "draenor.map525", mapID = 525, x = 0.8347, y = 0.6084 }, -- Thunder Pass
    { id = "STORMSHIELD_ASHRAN", container = "draenor.map622", mapID = 622, x = 0.6150, y = 0.3990, area = 7332, city = "stormshield" }, -- Stormshield
    { id = "TAXI_1487", container = "draenor.map542", mapID = 542, x = 0.3921, y = 0.4283 }, -- Axefall
    { id = "TAXI_1519", container = "draenor.map543", mapID = 543, x = 0.5230, y = 0.5920 }, -- Highpass
    { id = "INSTANCE_THE_EVERBLOOM", container = "draenor.map543", mapID = 543, x = 0.5900, y = 0.4500, kind = "instance", journal = 556 }, -- The Everbloom
    { id = "TAXI_1453", container = "draenor.map535", mapID = 535, x = 0.5420, y = 0.6850 }, -- Exarch's Refuge
    { id = "TAXI_1396", container = "draenor.map525", mapID = 525, x = 0.5145, y = 0.4089 }, -- Darkspear's Edge
    { id = "TAXI_1442", container = "draenor.map543", mapID = 543, x = 0.4545, y = 0.6932 }, -- Beastwatch
    { id = "TAXI_1502", container = "draenor.map550", mapID = 550, x = 0.7960, y = 0.4980 }, -- The Ring of Trials
    { id = "TAXI_1388", container = "draenor.map525", mapID = 525, x = 0.3167, y = 0.0963 }, -- Throm'Var
    { id = "DARK_PORTAL_FROSTFIRE_RIDGE", container = "draenor.map525", mapID = 525, x = 0.4066, y = 0.6720 }, -- The Dark Portal
    { id = "TAXI_1467", container = "draenor.map539", mapID = 539, x = 0.5680, y = 0.5700 }, -- The Draakorium
    { id = "TAXI_1386", container = "draenor.map525", mapID = 525, x = 0.2120, y = 0.5590 }, -- Wor'gol
    { id = "TAXI_1441", container = "draenor.map535", mapID = 535, x = 0.6087, y = 0.1034 }, -- Frostwolf Overlook
    { id = "TALADOR_WORMHOLE", container = "draenor.map535", mapID = 535, x = 0.5000, y = 0.5000, area = 6662 }, -- Talador (A reddish-orange forest)
    { id = "TAXI_1443", container = "draenor.map535", mapID = 535, x = 0.7029, y = 0.2941 }, -- Vol'jin's Pride
    { id = "GORGROND_MOLE", container = "draenor.map543", mapID = 543, x = 0.4670, y = 0.3870, area = 6721 }, -- Gorgrond
    { id = "TAXI_1505", container = "draenor.map550", mapID = 550, x = 0.4910, y = 0.4813 }, -- Riverside Post
    { id = "TAXI_1580", container = "draenor.map534", mapID = 534, x = 0.6869, y = 0.2897 }, -- Everbloom Overlook
    { id = "TAXI_1569", container = "draenor.map539", mapID = 539, x = 0.2336, y = 0.4456 }, -- Akeeta's Hovel
    { id = "TAXI_1556", container = "draenor.map539", mapID = 539, x = 0.7030, y = 0.5040 }, -- Tranquil Court
    { id = "TAXI_1507", container = "draenor.map550", mapID = 550, x = 0.6230, y = 0.4060 }, -- Yrel's Watch
    { id = "TAXI_1515", container = "draenor.map542", mapID = 542, x = 0.5159, y = 0.3079 }, -- Crow's Crook
    { id = "TAXI_1620", container = "draenor.map534", mapID = 534, x = 0.5730, y = 0.5880 }, -- Lion's Watch
    { id = "TAXI_1390", container = "draenor.map525", mapID = 525, x = 0.4003, y = 0.5148 }, -- Stonefang Outpost
    { id = "TAXI_1445", container = "draenor.map535", mapID = 535, x = 0.5498, y = 0.4054 }, -- Durotan's Grasp
    { id = "TAXI_1573", container = "draenor.map550", mapID = 550, x = 0.4930, y = 0.7562 }, -- Nivek's Overlook
    { id = "TAXI_1440", container = "draenor.map535", mapID = 535, x = 0.8017, y = 0.2518 }, -- Zangarra
    { id = "TAXI_1645", container = "draenor.map534", mapID = 534, x = 0.0950, y = 0.5280 }, -- The Iron Front
    { id = "TAXI_1508", container = "draenor.map542", mapID = 542, x = 0.4585, y = 0.4370 }, -- Veil Terokk
    { id = "TAXI_1383", container = "draenor.map539", mapID = 539, x = 0.5940, y = 0.4580 }, -- Path of the Light
    { id = "TAXI_1476", container = "draenor.map582", mapID = 582, x = 0.4770, y = 0.4944, city = "lunarfall" }, -- Lunarfall Flightmaster
    { id = "TAXI_1493", container = "draenor.map542", mapID = 542, x = 0.3890, y = 0.6180 }, -- Southport
    { id = "TAXI_1510", container = "draenor.map542", mapID = 542, x = 0.6100, y = 0.7297 }, -- Pinchwhistle Gearworks
    { id = "TAXI_1452", container = "draenor.map535", mapID = 535, x = 0.4207, y = 0.7648 }, -- Retribution Point
    { id = "FROSTWALL", container = "draenor.map525", mapID = 525, x = 0.4792, y = 0.6808, area = 7004 }, -- Frostwall
    { id = "FROSTWALL_SHIPYARD", container = "draenor.map525", mapID = 525, x = 0.4298, y = 0.7356, area = 7703 }, -- Frostwall Shipyard
    { id = "TAXI_1450", container = "draenor.map535", mapID = 535, x = 0.3185, y = 0.4791 }, -- Shattrath City (Draenor)
    { id = "TAXI_1447", container = "draenor.map535", mapID = 535, x = 0.6950, y = 0.2150 }, -- Fort Wrynn (Alliance)
    { id = "TAXI_1528", container = "draenor.map525", mapID = 525, x = 0.8710, y = 0.6230 }, -- Iron Siegeworks
    { id = "TAXI_1448", container = "draenor.map535", mapID = 535, x = 0.6310, y = 0.2580 }, -- Redemption Rise
    { id = "TAXI_1432", container = "draenor.map590", mapID = 590, x = 0.4572, y = 0.5039, city = "frostwall" }, -- Frostwall Garrison
    { id = "SHADOWMOON_VALLEY_WORMHOLE", container = "draenor.map539", mapID = 539, x = 0.5000, y = 0.5000, area = 6719 }, -- Shadowmoon Valley (Shadows...)
    { id = "TAXI_1420", container = "draenor.map622", mapID = 622, x = 0.3076, y = 0.4862, city = "stormshield" }, -- Stormshield Flightmaster
    { id = "TAXI_1381", container = "draenor.map539", mapID = 539, x = 0.4530, y = 0.3890 }, -- Embaari Village
    { id = "TAXI_1408", container = "draenor.map624", mapID = 624, x = 0.4420, y = 0.3419, city = "warspear" }, -- Warspear Flightmaster
    { id = "FLIGHT_LUNARFALL_ALLIANCE", container = "draenor.map539", mapID = 539, x = 0.3040, y = 0.1770 }, -- Lunarfall (Alliance)
    { id = "TAXI_1647", container = "draenor.map534", mapID = 534, x = 0.4356, y = 0.4215 }, -- Malo's Lookout
    { id = "TAXI_1503", container = "draenor.map550", mapID = 550, x = 0.7363, y = 0.2621 }, -- Throne of the Elements
    { id = "TAXI_1621", container = "draenor.map534", mapID = 534, x = 0.6016, y = 0.4619 }, -- Vol'mar
    { id = "TAXI_1514", container = "draenor.map543", mapID = 543, x = 0.4097, y = 0.8698 }, -- Evermorn Springs
    { id = "TAXI_1512", container = "draenor.map543", mapID = 543, x = 0.4710, y = 0.9051 }, -- Bastion Rise
    { id = "TAXI_1648", container = "draenor.map534", mapID = 534, x = 0.2933, y = 0.6281 }, -- Sha'naari Refuge
    { id = "GORGROND_WORMHOLE", container = "draenor.map543", mapID = 543, x = 0.5000, y = 0.5000, area = 6721 }, -- Gorgrond (Primal Forest)
    { id = "TAXI_1506", container = "draenor.map550", mapID = 550, x = 0.6330, y = 0.6160 }, -- Telaari Station
    { id = "TAXI_1568", container = "draenor.map534", mapID = 534, x = 0.5687, y = 0.4577 }, -- Everbloom Wilds
    { id = "TAXI_1518", container = "draenor.map534", mapID = 534, x = 0.6340, y = 0.5740 }, -- Wildwood Wash
    { id = "GRIM_CAMPFIRE_GORGROND", container = "draenor.map543", mapID = 543, x = 0.7400, y = 0.2450 }, -- Grim Campfire
    { id = "TAXI_1389", container = "draenor.map525", mapID = 525, x = 0.5140, y = 0.2130 }, -- Bloodmaul Slag Mines
    { id = "FROSTFIRE_RIDGE_WORMHOLE", container = "draenor.map525", mapID = 525, x = 0.5000, y = 0.5000, area = 6720 }, -- Frostfire Ridge (Lava and snow)
    { id = "SPIRES_OF_ARAK_WORMHOLE", container = "draenor.map542", mapID = 542, x = 0.5000, y = 0.5000, area = 6722 }, -- Spires of Arak (A jagged landscape)
}
