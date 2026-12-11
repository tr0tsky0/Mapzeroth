-- Floor.lua: which level of Undercity's map the player is on (the ruins above, the city below), from an NPC of ours in
-- interact range or else IsIndoors; and a start on the upper level walks among the ruins' nodes.
useTestDistances()
addon.World:Build()
local Floor, World = addon.Floor, addon.World
check(Floor, "Floor.lua is loaded on Forever")
local RUINS = "easternkingdoms.tirisfal_glades.undercity_ruins"
local ruins = World:GetContainer(RUINS)
check(ruins and ruins ~= World:GetContainerForMap(1458), "the ruins are their own container, not the map's")

if not strsplit then
    function strsplit(sep, s)
        local out = {}
        for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%-", "%%-")) do out[#out + 1] = part end
        return unpack(out)
    end
end

-- The client, as each case sets it: units by token { guid, near }, indoors, combat.
local units, indoors, combat = {}, nil, false
UnitExists = function(u) return units[u] ~= nil end
UnitGUID = function(u) return units[u] and units[u].guid end
CheckInteractDistance = function(u) return units[u] and units[u].near or false end
IsIndoors = function() return indoors end
InCombatLockdown = function() return combat end
local function creature(id) return "Creature-0-1-0-1-" .. id .. "-0000ABCDEF" end

check(Floor:Level(1458) == nil, "nothing to go by: no answer")
check(Floor:Level(1453) == nil, "a map with one level: no answer")

indoors = false
local path, how = Floor:Level(1458)
check(path == RUINS and how == "indoors", "outdoors on Undercity's map is the ruins: " .. tostring(path))
check(Floor:Container(1458) == ruins, "and the player's container is the ruins'")

indoors = true
check(Floor:Level(1458) == nil and Floor:Container(1458) == nil, "indoors with no NPC near: left as it is")

-- The banker (2458) is below. In reach: the city, even outdoors.
indoors = false
units.nameplate3 = { guid = creature(2458), near = true }
path, how = Floor:Level(1458)
check(path ~= RUINS and how == "npc", "an Undercity banker in reach puts the player below: " .. tostring(path))
check(Floor:Container(1458) == nil, "which is the map's own container: nothing to change")
-- Out of reach, an NPC says nothing.
units.nameplate3.near = false
check(select(2, Floor:Level(1458)) == "indoors", "a banker out of reach says nothing")
-- A secret GUID, a player, a range check that errors: no answer from them.
units.nameplate3 = { guid = creature(2458), near = true }
issecretvalue = function() return true end
check(select(2, Floor:Level(1458)) == "indoors", "a secret GUID is skipped")
issecretvalue = nil
units.nameplate3 = { guid = "Player-1-0ABC", near = true }
check(select(2, Floor:Level(1458)) == "indoors", "a player isn't an NPC")
units.nameplate3 = { guid = creature(2458), near = true }
CheckInteractDistance = function() error("blocked") end
check(select(2, Floor:Level(1458)) == "indoors", "a blocked range check is no answer")
CheckInteractDistance = nil
check(select(2, Floor:Level(1458)) == "indoors", "nor is a missing one")
combat = true
check(Floor:Level(1458) == nil, "in combat: no answer at all")
combat = false
units = {}

-- The player's start (Location.lua) on the upper level carries it, under an id of its own.
local pos = { x = 0.65, y = 0.30 }
C_Map = C_Map or { GetMapInfo = function() return nil end }
C_TaxiMap = C_TaxiMap or { GetTaxiNodesForMap = function() return {} end }
C_Map.GetBestMapForUnit = function() return 1458 end
C_Map.GetPlayerMapPosition = function() return { GetXY = function() return pos.x, pos.y end } end
local up = addon:GetPlayerStart()
check(up and up.floorContainer == ruins and up.id:find("_up$"), "a start in the ruins: " .. tostring(up and up.id))
indoors = true
local down = addon:GetPlayerStart()
check(down and down.floorContainer == nil and not down.id:find("_up$"), "a start below doesn't")

-- From the ruins to the bank goes down an elevator; from below it doesn't.
local horde = makeCtx({ faction = "Horde", race = "Undead", level = 30 })
local function via(start)
    local session = addon.Journey:Build(horde, start)
    local plan = addon.Journey:Plan(session, "BANK_2458")
    local ids = {}
    for _, step in ipairs(plan and plan.steps or {}) do ids[#ids + 1] = tostring(step.fromID) .. ">" .. tostring(step.nodeID)
        for _, p in ipairs(step.path or {}) do ids[#ids + 1] = tostring(p.id) end end
    return table.concat(ids, " ")
end
local fromUp = via(up)
check(fromUp:find("UNDERCITY_ELEVATOR_TOP_", 1, true) and fromUp:find("UNDERCITY_ELEVATOR_BOTTOM_", 1, true),
    "from the ruins the way to the bank goes down an elevator: " .. fromUp)
local fromDown = via(down)
check(not fromDown:find("UNDERCITY_ELEVATOR_TOP_", 1, true), "from below it doesn't: " .. fromDown)

IsIndoors, UnitExists, UnitGUID, InCombatLockdown = nil, nil, nil, nil
