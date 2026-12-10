local addonName, addon = ...

-- The places a player can pick as a destination, with the name to show and search on.
-- Each entry is:
--   nodeID     the node to route to (the first of nodeIDs)
--   nodeIDs    every node that counts as arriving; the trip goes to whichever is cheapest
--   name       the client-language display name
--   zone       the zone's name (for the second line and for searching)
--   group      what sort of place: "place" (a city or town), "flight", "transport",
--              "instance", or a place kind ("inn", "bank", "trainer", "leyline", ...)
--   relevant   false for things this player has little use for by default (other classes'
--              trainers and the like); they are still found by searching
--   hostile    an NPC place (inn, trainer, vendor...) whose NPCs all belong to the other faction: listed, but
--              searches leave it out (Search:Query); they won't serve this player
--   expansion  for a city, dungeon or raid whose data says (Modern's): its expansion (by major version, Classic 1 ...
--   raid       an instance: true for a raid, nil for a dungeon
--   minLevel   an instance the client knows the level of (Forever's): the group finder's suggested range for it
--   maxLevel   (minLevel-maxLevel, by its `instanceMap`), else the dungeon finder's minimum (by its `lfg` ids; no maxLevel)
--   details    optional, what a place offers that a search can hit and the list shows: for a
--              weapon master, { { text = "One-Handed Swords", alias = "..." }, ... } (the weapon skills
--              its trainers teach, in the client's names)
-- A city or town is an entry of its own (group "place"). A town routes to its centre node.
-- A city is enclosed, so it routes to whichever of its entrances is nearest, or to its
-- centre node until entrances have been captured for it.

local Destinations = {}
addon.Destinations = Destinations

local L = addon.L

-- Every weapon skill any class can learn: what a weapon master might teach.
local function weaponSkills()
    local set = {}
    for _, list in pairs(addon.ClassWeapons or {}) do
        for _, spellID in ipairs(list) do set[spellID] = true end
    end
    return set
end

-- The weapon skills the trainers at a weapon master teach, as search details, in skill order.
local function weaponDetails(node, skills)
    local taught = {}
    for _, npc in ipairs(node.npcs or {}) do
        for _, spellID in ipairs(npc.teaches or {}) do
            if skills[spellID] then taught[spellID] = true end
        end
    end
    local ids = {}
    for spellID in pairs(taught) do ids[#ids + 1] = spellID end
    table.sort(ids)
    local details = {}
    for _, spellID in ipairs(ids) do
        local name = addon:GetSkillName(spellID)
        if name then
            local alias = "SKILL_ALIAS_" .. spellID
            details[#details + 1] = { text = name, alias = addon:HasString(alias) and L[alias] or nil }
        end
    end
    return #details > 0 and details or nil
end

local TRANSPORT = { DOCK = true, ZEPPELIN = true, TRAM = true, PORTAL = true, TELEPORT = true }
local FLIGHT = { TAXI = true, FLIGHT = true }

-- Whether an NPC place's NPCs are all the other faction's (ctx.faction): when any NPC there says whose it is, those
-- that say none serve both (as Trainers counts them); when none says, the node's own faction, else its town's or city's
-- ("Both": either). A place with no NPCs (a city, a dungeon, a flight master, which has its own rule) is never hostile,
-- unless the data says whose it is (a trade hub's bank, an object with no NPC).
local function isHostile(node, ctx)
    if not ctx.faction then return false end
    if not node.npcs then
        return node.faction ~= nil and node.faction ~= "Both" and node.faction ~= ctx.faction
    end
    local said
    for _, npc in ipairs(node.npcs) do
        if npc.faction then said = true end
    end
    if said then
        for _, npc in ipairs(node.npcs) do
            if not npc.faction or npc.faction == ctx.faction then return false end
        end
        return true
    end
    local settlement = node.city and addon.Cities and addon.Cities[node.city]
        or node.town and addon.Towns and addon.Towns[node.town]
    local owner = node.faction or (settlement and settlement.faction)
    return owner ~= nil and owner ~= "Both" and owner ~= ctx.faction
end

-- What sort of destination a node is, or nil for one that isn't offered (border crossings
-- are plumbing between zones, not places; so is a pass between two parts of one).
local function groupOf(node)
    -- A settlement's centre and a city's entrances are how a place is arrived at, not
    -- destinations of their own: they are offered through the city or town's entry.
    if node.kind == "settlement" or node.kind == "entrance" then return nil end
    if node.kind then return node.kind end
    local kind = addon:NodeKindFromID(node.id)       -- <KIND>_<PLACE>, in both flavours
    if FLIGHT[kind] then return "flight" end
    if kind == "BORDER" or kind == "PASS" then return nil end
    if kind == "INSTANCE" then return "instance" end
    if TRANSPORT[kind] then return "transport" end
    -- A spot inside a city or town with no kind of its own (where a teleport lands, a portal room) is part of the
    -- settlement, offered through the settlement's entry rather than listed again under its own name.
    if node.city or node.town then return nil end
    return "other"
end

-- The nodes that count as arriving at a settlement: a walled city's entrances (Forever: no flying, so a city is
-- entered through its gates), otherwise its centre node (CITY_<KEY> / TOWN_<KEY>). `entrances` is from entrancesByCity.
-- A town with no centre node of its own (Modern's) is arrived at by its inns.
local function arrivalNodes(key, field, entrances, innsByTown)
    local centre = field:upper() .. "_" .. key:upper()
    if field == "city" and entrances[key] then return entrances[key] end
    if addon.World:GetNode(centre) then return { centre } end
    if field == "town" then return innsByTown[key] end
end

-- town key -> { inn node ids }, sorted.
local function innsByTown()
    local byTown = {}
    addon.World:ForEachNode(function(node)
        if node.kind == "inn" and node.town then
            byTown[node.town] = byTown[node.town] or {}
            table.insert(byTown[node.town], node.id)
        end
    end)
    for _, list in pairs(byTown) do table.sort(list) end
    return byTown
end

-- city key -> { entrance node ids }, from every node of kind "entrance".
local function entrancesByCity()
    local byCity = {}
    addon.World:ForEachNode(function(node)
        if node.kind == "entrance" and node.city then
            byCity[node.city] = byCity[node.city] or {}
            table.insert(byCity[node.city], node.id)
        end
    end)
    for _, list in pairs(byCity) do table.sort(list) end
    return byCity
end

-- The client's name for an expansion by major version (Classic 1 ... Midnight 12), or "Expansion N" when it has none.
function addon:GetExpansionName(rev)
    return _G["EXPANSION_NAME" .. (rev - 1)] or L["SECTION_EXPANSION"]:format(rev)
end

-- The name of the continent a map is on, for telling two cities of one name apart when they carry no expansion.
local function continentName(mapID)
    local continent = addon:GetContinentMapID(mapID)
    local info = continent and C_Map.GetMapInfo(continent)
    return info and info.name
end

-- The group finder's suggested level range for each instance map it has an activity for: { [mapID] = { min, max } },
-- across an instance's several activities (Scarlet Monastery's wings) the lowest min and the highest max. Empty when
-- the client has no group finder.
function addon:GroupFinderRanges()
    local ranges, lfg = {}, C_LFGList
    if not (lfg and lfg.GetAvailableCategories and lfg.GetAvailableActivities and lfg.GetActivityInfoTable) then return ranges end
    local ok, categories = pcall(lfg.GetAvailableCategories)
    for _, category in ipairs(ok and categories or {}) do
        local okActs, activities = pcall(lfg.GetAvailableActivities, category)
        for _, activity in ipairs(okActs and activities or {}) do
            local okInfo, info = pcall(lfg.GetActivityInfoTable, activity)
            local map, low, high = okInfo and info and info.mapID, okInfo and info and info.minLevelSuggestion,
                okInfo and info and info.maxLevelSuggestion
            if map and map > 0 and low and low > 0 and high and high >= low then
                local range = ranges[map]
                if range then
                    range[1], range[2] = math.min(range[1], low), math.max(range[2], high)
                else
                    ranges[map] = { low, high }
                end
            end
        end
    end
    return ranges
end

-- An instance node's levels: the group finder's suggested range (min, max) when it has one for the node's
-- `instanceMap` (ranges: from GroupFinderRanges), else the dungeon finder's minimum and no max (the least of its `lfg`
-- ids', for an instance the finder splits into wings), else nil.
function addon:GetInstanceLevels(node, ranges)
    if not node then return nil end
    local range = node.instanceMap and ranges and ranges[node.instanceMap]
    if range then return range[1], range[2] end
    if not (node.lfg and GetLFGDungeonInfo) then return nil end
    local lowest
    for _, id in ipairs(node.lfg) do
        local ok, name, _, _, minLevel = pcall(GetLFGDungeonInfo, id)
        if ok and name and type(minLevel) == "number" and minLevel > 0 and (not lowest or minLevel < lowest) then
            lowest = minLevel
        end
    end
    return lowest
end

-- Builds the list for this player (ctx from addon:GetPlayerContext()), prepared for Search.
function Destinations:Build(ctx)
    local World = addon.World
    local entries = {}
    local skills = weaponSkills()
    local byInstance = {}                       -- journal instance id -> its entry
    local byInn = {}                            -- "city:<key>" / "town:<key>" -> the entry for that place's inns
    local ranges = addon:GroupFinderRanges()

    World:ForEachNode(function(node)
        local group = groupOf(node)
        if not group then return end
        -- The other faction's flight masters can't be spoken to: not a place to go.
        if group == "flight" then
            local owner = addon:GetFlightOwner(node.id)
            if owner and ctx.faction and owner ~= ctx.faction then return end
        end
        local name = addon:GetNodeName(node.id)
        if not name or name == node.id then return end   -- no name yet: leave it out
        local instanceID, instanceFaction = nil, nil
        if group == "instance" then instanceID, instanceFaction = addon:GetInstanceRef(node.id) end
        -- An entrance only one faction can use isn't offered to the other; two entrances to one instance
        -- (a faction's each, or a rotating pair) are one destination, reached by whichever is cheaper.
        if instanceFaction and ctx.faction and instanceFaction ~= ctx.faction then return end
        local shared = instanceID and byInstance[instanceID]
        if shared then
            table.insert(shared.nodeIDs, node.id)
            return
        end
        -- A town that is its inn (Modern's: no centre node) is listed as the town; its inn isn't listed again.
        if node.kind == "inn" and node.town and not World:GetNode("TOWN_" .. node.town:upper()) then return end
        -- A city's or town's inns (Stormwind has several) are one destination too: "Stormwind Inn", the nearest.
        local innKey = node.kind == "inn" and (node.city and "city:" .. node.city or node.town and "town:" .. node.town)
        if innKey and byInn[innKey] then
            table.insert(byInn[innKey].nodeIDs, node.id)
            return
        end
        local instance = instanceID and addon.Instances and addon.Instances[instanceID]
        local minLevel, maxLevel
        if group == "instance" then minLevel, maxLevel = addon:GetInstanceLevels(node, ranges) end
        entries[#entries + 1] = {
            instanceID = instanceID, expansion = instance and instance[1], raid = instance and instance[2] or node.raid or nil,
            minLevel = minLevel, maxLevel = maxLevel,
            nodeID = node.id, nodeIDs = { node.id }, name = name, group = group, kind = node.kind,
            zone = addon:GetZoneName(node.mapID),
            relevant = addon.Relevance:IsRelevant(node, ctx),
            hostile = isHostile(node, ctx) or nil,
            details = node.kind == "trainer" and node.trainer == "WEAPON" and weaponDetails(node, skills) or nil,
            trainer = node.trainer,
        }
        if instanceID then byInstance[instanceID] = entries[#entries] end
        if innKey then byInn[innKey] = entries[#entries] end
    end)

    -- Whose a place is: its faction's, or both's (or nobody's on record). The other faction's are still
    -- found by searching, but aren't listed by default.
    local function ours(settlement)
        return settlement.faction == nil or settlement.faction == "Both" or ctx.faction == nil or settlement.faction == ctx.faction
    end

    -- Two settlements the client gives the same name (Modern's two Dalarans, the Burning Crusade and the Midnight
    -- Silvermoon) are told apart by their expansion ("Silvermoon City (Midnight)"), or by their continent when the data
    -- gives no expansion.
    local entrances, inns, made, names = entrancesByCity(), innsByTown(), {}, {}
    local function addSettlements(list, getName, field, label)
        for key, settlement in pairs(list or {}) do
            local name = getName(addon, key)
            local nodeIDs = name and arrivalNodes(key, field, entrances, inns)
            if nodeIDs then
                made[#made + 1] = {
                    nodeID = nodeIDs[1], nodeIDs = nodeIDs, name = name, group = "place", kind = label,
                    zone = addon:GetZoneName(settlement.mapID), relevant = ours(settlement), faction = settlement.faction,
                    expansion = settlement.expansion, hub = settlement.hub, mapID = settlement.mapID,
                }
                names[name] = (names[name] or 0) + 1
            end
        end
    end
    addSettlements(addon.Cities, addon.GetCityName, "city", "city")
    addSettlements(addon.Towns, addon.GetTownName, "town", "town")
    for _, entry in ipairs(made) do
        if names[entry.name] > 1 then
            local which = entry.expansion and addon:GetExpansionName(entry.expansion) or continentName(entry.mapID)
            if which then entry.name = entry.name .. " (" .. which .. ")" end
        end
        entry.mapID = nil
        entries[#entries + 1] = entry
    end

    table.sort(entries, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.nodeID < b.nodeID
    end)
    return addon.Search:Prepare(entries)
end

-- Tests only.
-- The entry for a node, or nil. A city and its flight master share a node, so a group
-- ("place", "flight", ...) can say which is meant.
function Destinations:Find(entries, nodeID, group)
    for _, entry in ipairs(entries) do
        if entry.nodeID == nodeID and (not group or entry.group == group) then return entry end
    end
end
