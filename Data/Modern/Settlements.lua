-- Settlements.lua (Modern) -- hand-maintained. First converted from the 1.x addon's data (2026-09); edited here since 2026-10-16.
-- The same shape as Forever's cities (Data/Forever/Pois.lua): addon.Cities, and a CITY_<KEY> centre node for
-- each. No entrances: Modern flies, so a city is arrived at by its centre, not through gates. Towns are in Pois.lua.

local addonName, addon = ...

addon.Cities = {
    boralus = { mapID = 1161, x = 0.6417, y = 0.3973, faction = "Alliance", maps = { 1161 }, expansion = 8 },
    dalaran_broken_isles = { mapID = 627, x = 0.5270, y = 0.5241, faction = "Both", maps = { 627 }, expansion = 7, hub = true },
    dalaran_northrend = { mapID = 125, x = 0.5487, y = 0.4921, faction = "Both", maps = { 125 }, expansion = 3, hub = true },
    darnassus = { mapID = 89, x = 0.4009, y = 0.6333, faction = "Alliance", maps = { 89 }, expansion = 1 },
    dazaralor = { mapID = 1165, x = 0.5288, y = 0.4284, faction = "Horde", maps = { 1165 }, expansion = 8 },
    dornogal = { mapID = 2339, x = 0.4716, y = 0.4257, faction = "Both", maps = { 2339 }, expansion = 11, hub = true },
    exodar = { mapID = 103, x = 0.5098, y = 0.4812, faction = "Alliance", maps = { 103 }, expansion = 2 },
    frostwall = { mapID = 590, x = 0.4572, y = 0.5039, faction = "Horde", maps = { 590 }, expansion = 6 },
    ironforge = { mapID = 87, x = 0.4229, y = 0.4705, faction = "Alliance", maps = { 87 }, expansion = 1 },
    lunarfall = { mapID = 582, x = 0.3880, y = 0.4167, faction = "Alliance", maps = { 582 }, expansion = 6 },
    orgrimmar = { mapID = 85, x = 0.4850, y = 0.6233, faction = "Horde", maps = { 85 }, expansion = 1, hub = true },
    oribos = { mapID = 1670, x = 0.4033, y = 0.4234, faction = "Both", maps = { 1670, 1671 }, expansion = 9, hub = true },
    shattrath = { mapID = 111, x = 0.6061, y = 0.3888, faction = "Both", maps = { 111 }, expansion = 2 },
    shrine_of_seven_stars = { mapID = 390, x = 0.8565, y = 0.6060, faction = "Alliance", maps = { 390 }, expansion = 5, taxi = "TAXI_1057" },
    shrine_of_two_moons = { mapID = 390, x = 0.6265, y = 0.2182, faction = "Horde", maps = { 390 }, expansion = 5, taxi = "TAXI_1058" },
    silvermoon = { mapID = 2393, x = 0.5115, y = 0.6493, faction = "Both", maps = { 2393 }, expansion = 12, hub = true },
    silvermoon_bc = { mapID = 110, x = 0.6056, y = 0.5532, faction = "Horde", maps = { 110 }, expansion = 2 },
    stormshield = { mapID = 622, x = 0.4132, y = 0.4700, faction = "Alliance", maps = { 622 }, expansion = 6 },
    stormwind = { mapID = 84, x = 0.5587, y = 0.4588, faction = "Alliance", maps = { 84 }, expansion = 1, hub = true },
    thunder_bluff = { mapID = 88, x = 0.2909, y = 0.3071, faction = "Horde", maps = { 88 }, expansion = 1 },
    undercity = { mapID = 90, x = 0.6630, y = 0.3840, faction = "Horde", maps = { 90 }, expansion = 1 },
    undermine = { mapID = 2346, x = 0.3981, y = 0.4850, faction = "Both", maps = { 2346 }, expansion = 11 },
    valdrakken = { mapID = 2112, x = 0.4331, y = 0.5005, faction = "Both", maps = { 2112 }, expansion = 10, hub = true },
    warspear = { mapID = 624, x = 0.5152, y = 0.4277, faction = "Horde", maps = { 624 }, expansion = 6 },
}

addon.Towns = {}

addon.Nodes = addon.Nodes or {}
addon.Nodes.Settlements = {
    { id = "CITY_BORALUS", container = "kul_tiras.map1161", mapID = 1161, x = 0.6417, y = 0.3973, kind = "settlement", city = "boralus" },
    { id = "CITY_DALARAN_BROKEN_ISLES", container = "broken_isles.map627", mapID = 627, x = 0.5270, y = 0.5241, kind = "settlement", city = "dalaran_broken_isles" },
    { id = "CITY_DALARAN_NORTHREND", container = "northrend.map125", mapID = 125, x = 0.5487, y = 0.4921, kind = "settlement", city = "dalaran_northrend" },
    { id = "CITY_DARNASSUS", container = "teldrassil.map89_art67", mapID = 89, x = 0.4009, y = 0.6333, kind = "settlement", city = "darnassus" },
    { id = "CITY_DAZARALOR", container = "zandalar.map1165", mapID = 1165, x = 0.5288, y = 0.4284, kind = "settlement", city = "dazaralor" },
    { id = "CITY_DORNOGAL", container = "khaz_algar.map2339", mapID = 2339, x = 0.4716, y = 0.4257, kind = "settlement", city = "dornogal" },
    { id = "CITY_EXODAR", container = "draenei_home.map103", mapID = 103, x = 0.5098, y = 0.4812, kind = "settlement", city = "exodar" },
    { id = "CITY_FROSTWALL", container = "draenor.map590", mapID = 590, x = 0.4572, y = 0.5039, kind = "settlement", city = "frostwall" },
    { id = "CITY_IRONFORGE", container = "ek_overworld.map87", mapID = 87, x = 0.4229, y = 0.4705, kind = "settlement", city = "ironforge" },
    { id = "CITY_LUNARFALL", container = "draenor.map582", mapID = 582, x = 0.3880, y = 0.4167, kind = "settlement", city = "lunarfall" },
    { id = "CITY_ORGRIMMAR", container = "kalimdor_overworld.map85", mapID = 85, x = 0.4850, y = 0.6233, kind = "settlement", city = "orgrimmar" },
    { id = "CITY_ORIBOS", container = "sl_oribos.map1670", mapID = 1670, x = 0.4033, y = 0.4234, kind = "settlement", city = "oribos" },
    { id = "CITY_SHATTRATH", container = "outlands.map111", mapID = 111, x = 0.6061, y = 0.3888, kind = "settlement", city = "shattrath" },
    { id = "CITY_SHRINE_OF_SEVEN_STARS", container = "pandaria.map390", mapID = 390, x = 0.8565, y = 0.6060, kind = "settlement", city = "shrine_of_seven_stars" },
    { id = "CITY_SHRINE_OF_TWO_MOONS", container = "pandaria.map390", mapID = 390, x = 0.6265, y = 0.2182, kind = "settlement", city = "shrine_of_two_moons" },
    { id = "CITY_SILVERMOON", container = "ek_overworld.map2393", mapID = 2393, x = 0.5115, y = 0.6493, kind = "settlement", city = "silvermoon" },
    { id = "CITY_SILVERMOON_BC", container = "quelthalas.map110", mapID = 110, x = 0.6056, y = 0.5532, kind = "settlement", city = "silvermoon_bc" },
    { id = "CITY_STORMSHIELD", container = "draenor.map622", mapID = 622, x = 0.4132, y = 0.4700, kind = "settlement", city = "stormshield" },
    { id = "CITY_STORMWIND", container = "ek_overworld.map84", mapID = 84, x = 0.5587, y = 0.4588, kind = "settlement", city = "stormwind" },
    { id = "CITY_THUNDER_BLUFF", container = "kalimdor_overworld.map88", mapID = 88, x = 0.2909, y = 0.3071, kind = "settlement", city = "thunder_bluff" },
    { id = "CITY_UNDERCITY", container = "ek_overworld.map90", mapID = 90, x = 0.6630, y = 0.3840, kind = "settlement", city = "undercity" },
    { id = "CITY_UNDERMINE", container = "undermine.map2346", mapID = 2346, x = 0.3981, y = 0.4850, kind = "settlement", city = "undermine" },
    { id = "CITY_VALDRAKKEN", container = "dragon_isles.map2112", mapID = 2112, x = 0.4331, y = 0.5005, kind = "settlement", city = "valdrakken" },
    { id = "CITY_WARSPEAR", container = "draenor.map624", mapID = 624, x = 0.5152, y = 0.4277, kind = "settlement", city = "warspear" },
}
