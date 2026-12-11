local addonName, addon = ...

-- Which level of a two-level map the player is on. Undercity's map (1458) holds both the ruins of Lordaeron above and
-- the city below; the map position can't tell them apart, and the player's container is the city's (it has more
-- nodes), so a player in the ruins was routed as if downstairs.
--
-- Two signals, out of combat only:
--   * an NPC from our own data (Pois.lua, each tied to its node's container) as target, mouseover or nameplate, in
--     interact range (about 10 yd, measured in 3D by the client): the player is on that NPC's level;
--   * else IsIndoors(): the city below is indoors, the ruins are not, so outdoors on this map is the ruins.
-- No answer leaves the player where Location.lua put them.
--
-- Kept apart so it can go with no trace: a secret GUID or a missing or blocked call is no answer, and deleting this
-- file and its line in each dev .toc removes it (Location.lua asks `addon.Floor` only if it is there). Both games load
-- it (test_rulesets: the .tocs list the same engine files); on Retail no map here has our containers, so it answers nil.

local Floor = {}
addon.Floor = Floor

-- Per map: the upper level's container (the default is the map's own container, the lower level).
Floor.LEVELS = {
    [1458] = { upper = "easternkingdoms.tirisfal_glades.undercity_ruins" },   -- Undercity
}

local UNITS = { "target", "mouseover" }
for i = 1, 40 do UNITS[#UNITS + 1] = "nameplate" .. i end

-- npc id -> container path, for the NPCs on the maps above.
local npcLevel
local function levelsByNpc()
    if npcLevel then return npcLevel end
    local World = addon.World
    if not (World and World.ForEachNode and World.GetNodeContainer) then return {} end
    local found = {}
    World:ForEachNode(function(node)
        local c = Floor.LEVELS[node.mapID] and node.npcs and World:GetNodeContainer(node.id)
        if c then
            for _, npc in ipairs(node.npcs) do
                if npc.id then found[npc.id] = c.path end
            end
        end
    end)
    if next(found) then npcLevel = found end         -- the world may not be built yet: ask again next time
    return found
end

local function secret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

local function npcID(unit)
    if not (UnitExists and UnitExists(unit)) then return nil end
    local guid = UnitGUID and UnitGUID(unit)
    if type(guid) ~= "string" or secret(guid) then return nil end
    local kind, _, _, _, _, id = strsplit("-", guid)
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    return tonumber(id)
end

local function inReach(unit)
    if not CheckInteractDistance then return false end
    local ok, near = pcall(CheckInteractDistance, unit, 3)
    return ok and near == true
end

-- The container path of the level the player stands on, on map `mapID`, or nil when it can't be told (or the map
-- has one level). `how` says which signal answered ("npc" or "indoors"), for /mzr.
function Floor:Level(mapID)
    local levels = self.LEVELS[mapID]
    if not levels then return nil end
    if InCombatLockdown and InCombatLockdown() then return nil end
    local byNpc = levelsByNpc()
    for _, unit in ipairs(UNITS) do
        local id = npcID(unit)
        local path = id and byNpc[id]
        if path and inReach(unit) then return path, "npc" end
    end
    if IsIndoors then
        local ok, indoors = pcall(IsIndoors)
        if ok and indoors == false then return levels.upper, "indoors" end
    end
    return nil
end

-- The container the player is in when it isn't the map's own (the upper level), else nil.
function Floor:Container(mapID)
    local path = self:Level(mapID)
    local World = addon.World
    local c = path and World and World.GetContainer and World:GetContainer(path)
    if c and c ~= World:GetContainerForMap(mapID) then return c end
    return nil
end
