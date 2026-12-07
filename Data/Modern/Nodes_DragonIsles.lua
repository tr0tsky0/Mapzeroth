-- Nodes_DragonIsles.lua (Modern) -- hand-maintained. First converted from the 1.x addon's data (2026-09); edited here since 2026-10-16.
-- Modern's nodes for this part of the world, in containers by uiMapID (`<group>.map<id>`, `.interior` for
-- indoor ones, `_art<N>` for a Zidormi phase side). Flight masters are TAXI_<TaxiNodes id> and instances
-- INSTANCE_<NAME> with their journal id: the client names those. `area = <AreaTable id>` names a node by area.
-- Adding, moving or removing a node changes Geometry.lua: run python tools/dump_geometry.py --modern afterwards.

local addonName, addon = ...

addon.Nodes = addon.Nodes or {}

addon.Nodes.DragonIsles = {
    { id = "TAXI_2798", container = "dragon_isles.map2023", mapID = 2023, x = 0.8052, y = 0.5755 }, -- Pinewood Post
    { id = "TAXI_2803", container = "dragon_isles.map2022", mapID = 2022, x = 0.4574, y = 0.2717 }, -- Uktulut Pier
    { id = "ZEPPELIN_WAKING_SHORES_ORGRIMMAR", container = "dragon_isles.map2022", mapID = 2022, x = 0.8162, y = 0.2796 }, -- Zeppelin to Orgrimmar
    { id = "TAXI_2793", container = "dragon_isles.map2023", mapID = 2023, x = 0.7133, y = 0.7890 }, -- Forkriver Crossing
    { id = "AMIRDRASSIL_DRUID", container = "dragon_isles.map2239", mapID = 2239, x = 0.5834, y = 0.8477, area = 15105 }, -- Amirdrassil, Dragon Isles
    { id = "INSTANCE_THE_NOKHUD_OFFENSIVE", container = "dragon_isles.map2023", mapID = 2023, x = 0.6100, y = 0.3900, kind = "instance", journal = 1198 }, -- The Nokhud Offensive
    { id = "TYRHOLD_RESERVOIR_WAYGATE", container = "dragon_isles.map2133", mapID = 2133, x = 0.5234, y = 0.7854 }, -- Tyrhold Reservoir
    { id = "TAXI_2825", container = "dragon_isles.map2023", mapID = 2023, x = 0.5664, y = 0.7648 }, -- Ohn'iri Springs
    { id = "TAXI_2795", container = "dragon_isles.map2023", mapID = 2023, x = 0.4643, y = 0.4154 }, -- Broadhoof Outpost
    { id = "TAXI_2806", container = "dragon_isles.map2022", mapID = 2022, x = 0.6514, y = 0.5713 }, -- Life Vault Ruins
    { id = "FORBIDDEN_REACH", container = "dragon_isles.map2151", mapID = 2151, x = 0.3495, y = 0.6095 }, -- Morqut Village Entrance
    { id = "ZARALEK_CAVERN_MOLE", container = "dragon_isles.map2133", mapID = 2133, x = 0.5270, y = 0.2770, area = 14655 }, -- Zaralek Cavern (Obsidian Rest)
    { id = "BELAMETH", container = "dragon_isles.map2239", mapID = 2239, x = 0.5493, y = 0.6388, area = 15115 }, -- Bel'ameth
    { id = "TAXI_2810", container = "dragon_isles.map2112", mapID = 2112, x = 0.4436, y = 0.6798, city = "valdrakken" }, -- Flightmaster
    { id = "INSTANCE_RUBY_LIFE_POOLS", container = "dragon_isles.map2022", mapID = 2022, x = 0.6000, y = 0.7500, kind = "instance", journal = 1202 }, -- Ruby Life Pools
    { id = "TAXI_2773", container = "dragon_isles.map2024", mapID = 2024, x = 0.3702, y = 0.6082 }, -- Azure Archives
    { id = "TAXI_2804", container = "dragon_isles.map2022", mapID = 2022, x = 0.5412, y = 0.3716 }, -- Uktulut Backwater
    { id = "TAXI_2790", container = "dragon_isles.map2023", mapID = 2023, x = 0.8499, y = 0.2380 }, -- Timberstep Outpost
    { id = "TAXI_2799", container = "dragon_isles.map2023", mapID = 2023, x = 0.8741, y = 0.3691 }, -- Rusza'thar Reach
    { id = "INSTANCE_DAWN_OF_THE_INFINITES", container = "dragon_isles.map2025", mapID = 2025, x = 0.6100, y = 0.8400, kind = "instance", journal = 1209 }, -- Dawn of the Infinites
    { id = "TAXI_2808", container = "dragon_isles.map2022", mapID = 2022, x = 0.4230, y = 0.6626 }, -- Obsidian Bulwark
    { id = "TAXI_2865", container = "dragon_isles.map2133", mapID = 2133, x = 0.4033, y = 0.6787 }, -- Dragonscale Camp
    { id = "INSTANCE_ALGETHAR_ACADEMY", container = "dragon_isles.map2025", mapID = 2025, x = 0.5800, y = 0.4200, kind = "instance", journal = 1201 }, -- Algeth'ar Academy
    { id = "TAXI_2855", container = "dragon_isles.map2151", mapID = 2151, x = 0.3552, y = 0.5920 }, -- Morqut Village
    { id = "TAXI_2811", container = "dragon_isles.map2025", mapID = 2025, x = 0.5113, y = 0.6702 }, -- Gelikyr Post
    { id = "INSTANCE_THE_AZURE_VAULT", container = "dragon_isles.map2024", mapID = 2024, x = 0.3800, y = 0.6400, kind = "instance", journal = 1203 }, -- The Azure Vault
    { id = "FORBIDDEN_REACH_WAYGATE", container = "dragon_isles.map2151", mapID = 2151, x = 0.2909, y = 0.6245, area = 14594 }, -- Morqut Islet
    { id = "TAXI_2817", container = "dragon_isles.map2022", mapID = 2022, x = 0.7283, y = 0.5197 }, -- Skytop Observatory
    { id = "DOCK_WAKING_SHORES", container = "dragon_isles.map2022", mapID = 2022, x = 0.8194, y = 0.3065 }, -- Alliance Dock
    { id = "TAXI_2801", container = "dragon_isles.map2022", mapID = 2022, x = 0.2370, y = 0.8313 }, -- Apex Observatory
    { id = "TAXI_2863", container = "dragon_isles.map2133", mapID = 2133, x = 0.5562, y = 0.5484 }, -- Loamm
    { id = "TAXI_2816", container = "dragon_isles.map2025", mapID = 2025, x = 0.5733, y = 0.7907 }, -- Shifting Sands
    { id = "TAXI_2786", container = "dragon_isles.map2024", mapID = 2024, x = 0.6594, y = 0.2545 }, -- Rhonin's Shield
    { id = "PORTAL_VALDRAKKEN_BADLANDS", container = "dragon_isles.map2112", mapID = 2112, x = 0.2597, y = 0.4078, city = "valdrakken" }, -- Badlands Portal
    { id = "BELANAAR", container = "dragon_isles.map2239", mapID = 2239, x = 0.5140, y = 0.1580, area = 15121 }, -- Belanaar
    { id = "TAXI_2789", container = "dragon_isles.map2024", mapID = 2024, x = 0.1923, y = 0.2373 }, -- Three-Falls Lookout
    { id = "AZURE_SPAN_MOLE", container = "dragon_isles.map2024", mapID = 2024, x = 0.8010, y = 0.3900, area = 14017 }, -- The Azure Span (Vakthros Summit)
    { id = "TAXI_2805", container = "dragon_isles.map2022", mapID = 2022, x = 0.7604, y = 0.3509 }, -- Wingrest Embassy
    { id = "INSTANCE_VAULT_OF_THE_INCARNATES", container = "dragon_isles.map2025", mapID = 2025, x = 0.7300, y = 0.5500, kind = "instance", journal = 1200 }, -- Vault of the Incarnates
    { id = "TAXI_2809", container = "dragon_isles.map2022", mapID = 2022, x = 0.4772, y = 0.8337 }, -- Dragonscale Basecamp
    { id = "TAXI_2864", container = "dragon_isles.map2133", mapID = 2133, x = 0.5102, y = 0.2587 }, -- Obsidian Rest
    { id = "VALDRAKKEN", container = "dragon_isles.map2112", mapID = 2112, x = 0.5960, y = 0.4140, city = "valdrakken" }, -- Portal Room
    { id = "TAXI_2915", container = "dragon_isles.map2239", mapID = 2239, x = 0.5010, y = 0.5582 }, -- Bel'ameth Flightmaster
    { id = "TAXI_2774", container = "dragon_isles.map2024", mapID = 2024, x = 0.4654, y = 0.3981 }, -- Camp Antonidas
    { id = "INSTANCE_ABERRUS_THE_SHADOWED_CRUCIBLE", container = "dragon_isles.map2133", mapID = 2133, x = 0.4800, y = 0.1100, kind = "instance", journal = 1208 }, -- Aberrus, the Shadowed Crucible
    { id = "INSTANCE_NELTHARUS", container = "dragon_isles.map2022", mapID = 2022, x = 0.2500, y = 0.5600, kind = "instance", journal = 1199 }, -- Neltharus
    { id = "TAXI_2794", container = "dragon_isles.map2023", mapID = 2023, x = 0.3989, y = 0.6099 }, -- Teerakai
    { id = "INSTANCE_HALLS_OF_INFUSION", container = "dragon_isles.map2025", mapID = 2025, x = 0.5900, y = 0.6000, kind = "instance", journal = 1204 }, -- Halls of Infusion
    { id = "TAXI_2802", container = "dragon_isles.map2022", mapID = 2022, x = 0.2428, y = 0.5851 }, -- Obsidian Throne
    { id = "TAXI_2813", container = "dragon_isles.map2025", mapID = 2025, x = 0.4941, y = 0.4205 }, -- Algeth'era
    { id = "INSTANCE_BRACKENHIDE_HOLLOW", container = "dragon_isles.map2024", mapID = 2024, x = 0.1100, y = 0.4800, kind = "instance", journal = 1196 }, -- Brackenhide Hollow
    { id = "TAXI_2812", container = "dragon_isles.map2025", mapID = 2025, x = 0.5982, y = 0.8136 }, -- Temporal Conflux
    { id = "TAXI_2815", container = "dragon_isles.map2025", mapID = 2025, x = 0.3564, y = 0.7890 }, -- Garden Shrine
    { id = "TAXI_2814", container = "dragon_isles.map2025", mapID = 2025, x = 0.6192, y = 0.1915 }, -- Veiled Ossuary
    { id = "TAXI_2775", container = "dragon_isles.map2024", mapID = 2024, x = 0.1310, y = 0.4888 }, -- Iskaara
    { id = "TAXI_2818", container = "dragon_isles.map2025", mapID = 2025, x = 0.7191, y = 0.5634 }, -- Vault of the Incarnates
    { id = "TAXI_2796", container = "dragon_isles.map2023", mapID = 2023, x = 0.3001, y = 0.5806 }, -- Shady Sanctuary
    { id = "THE_WAKING_SHORES_MOLE", container = "dragon_isles.map2022", mapID = 2022, x = 0.3230, y = 0.5490, area = 14012 }, -- The Waking Shores (The Slagmire)
    { id = "TAXI_2784", container = "dragon_isles.map2024", mapID = 2024, x = 0.6341, y = 0.5851 }, -- Camp Nowhere
    { id = "TAXI_2807", container = "dragon_isles.map2022", mapID = 2022, x = 0.5766, y = 0.6797 }, -- Ruby Life Pools
    { id = "TAXI_2788", container = "dragon_isles.map2024", mapID = 2024, x = 0.6514, y = 0.1633 }, -- Theron's Watch
    { id = "TAXI_2787", container = "dragon_isles.map2024", mapID = 2024, x = 0.4884, y = 0.2253 }, -- Cobalt Assembly
    { id = "TAXI_2797", container = "dragon_isles.map2023", mapID = 2023, x = 0.6674, y = 0.2501 }, -- Emberwatch
    { id = "TAXI_2792", container = "dragon_isles.map2023", mapID = 2023, x = 0.6319, y = 0.4171 }, -- Maruukai
    { id = "TAXI_2800", container = "dragon_isles.map2022", mapID = 2022, x = 0.1739, y = 0.8881 }, -- Uktulut Outpost
    { id = "TAXI_2903", container = "emerald_dream.map2200", mapID = 2200, x = 0.6873, y = 0.5458 }, -- Verdant Landing
    { id = "AMIRDRASSIL", container = "emerald_dream.map2200", mapID = 2200, x = 0.5060, y = 0.6250, area = 14860 }, -- Amirdrassil
    { id = "INSTANCE_AMIRDRASSIL_THE_DREAMS_HOPE", container = "emerald_dream.map2200", mapID = 2200, x = 0.2800, y = 0.3100, kind = "instance", journal = 1207 }, -- Amirdrassil, the Dream's Hope
    { id = "TAXI_2905", container = "emerald_dream.map2200", mapID = 2200, x = 0.3564, y = 0.3362 }, -- Wellspring Overlook
    { id = "TAXI_2902", container = "emerald_dream.map2200", mapID = 2200, x = 0.5111, y = 0.6219 }, -- Central Encampment
    { id = "TAXI_2904", container = "emerald_dream.map2200", mapID = 2200, x = 0.5538, y = 0.2931 }, -- Eye of Ysera
    { id = "TIMEWAYS_ARRIVAL_RUBY_LIFE_POOLS", container = "dragon_isles.map2022", mapID = 2022, x = 0.5804, y = 0.7840, area = 13944 }, -- The Waking Shores: where the Timeways portal to the Ruby Life Pools lands
    { id = "BORDER_OHNAHRAN_ZARALEK_EAST", container = "dragon_isles.map2023", mapID = 2023, x = 0.8623, y = 0.2656, area = 14094 }, -- Ohn'ahran Plains: the eastern cave down to Zaralek
    { id = "BORDER_ZARALEK_OHNAHRAN_EAST", container = "dragon_isles.map2133", mapID = 2133, x = 0.7879, y = 0.4699, area = 14711 }, -- Zaralek Cavern: the way up to eastern Ohn'ahran
    { id = "BORDER_OHNAHRAN_ZARALEK_WEST", container = "dragon_isles.map2023", mapID = 2023, x = 0.3765, y = 0.5844, area = 14356 }, -- Ohn'ahran Plains: the western cave down to Zaralek
    { id = "BORDER_ZARALEK_OHNAHRAN_WEST", container = "dragon_isles.map2133", mapID = 2133, x = 0.3106, y = 0.7593, area = 14696 }, -- Zaralek Cavern: the way up to western Ohn'ahran
    { id = "BORDER_AZURE_SPAN_ZARALEK", container = "dragon_isles.map2024", mapID = 2024, x = 0.1829, y = 0.2118, area = 13843 }, -- The Azure Span: the cave down to Zaralek
    { id = "BORDER_ZARALEK_AZURE_SPAN", container = "dragon_isles.map2133", mapID = 2133, x = 0.3472, y = 0.9741, area = 14696 }, -- Zaralek Cavern: the way up to the Azure Span
}
