-- The nearest-ley-line pick (LeyShare.lua): its places come from Skyborne Leyline & Convergence Marker's SLLCM_GetNodes.
-- Mapzeroth sends nothing on SLLCM's channel since SLLCM 1.7.3.

useTestDistances()
addon.World:Build()

local LS = addon.LeyShare

-- A Skyborne Alliance character in Arathi.
function UnitRace() return "Skyborne", "Skyborne", 99 end
function UnitFactionGroup() return "Alliance" end
local mapNow = 1417
C_Map = {
    GetMapInfo = function(id) return { name = "map " .. id } end,
    GetBestMapForUnit = function() return mapNow end,
    -- 2500 x 1700 yards a map, like useTestDistances; each map its own continent, so maps never meet.
    GetWorldPosFromMapPos = function(id, v) return id, CreateVector2D(v.x * 2500, v.y * 1700) end,
}
MapzerothRebuildDB = {}

check(LS.Networking == nil and LS.OnConfirmed == nil, "nothing left that sends")

-- The pick's places come from SLLCM (SLLCM_GetNodes): two in Arathi. It goes to the nearest.
local sllcmNodes = { [1417] = { { 0.253, 0.300 }, { 0.480, 0.605 } } }
local askedFaction
function SLLCM_GetNodes(faction)
    askedFaction = faction
    local out = {}
    for mapID, list in pairs(sllcmNodes) do
        out[mapID] = {}
        for i, q in ipairs(list) do out[mapID][i] = { q[1], q[2] } end
    end
    return out
end
C_Spell = { GetSpellInfo = function(id) return { name = "Profession " .. id } end }   -- a route's steps may name a trainer
C_TaxiMap = C_TaxiMap or { GetTaxiNodesForMap = function() return {} end }            -- or a flight master
local playerAt = { 0.47, 0.60 }
C_Map.GetPlayerMapPosition = function() return CreateVector2D(playerAt[1], playerAt[2]) end
local WEST, CLOSE = "LEY_A_1417_2530_3000", "LEY_A_1417_4800_6050"
local J = addon.Journey
local pick = { name = "Nearest Ley Line", pick = true, group = "leyline", nodeIDs = {} }
local both = LS:PlaceIDs(pick)
check(#both == 2 and both[1] == CLOSE and both[2] == WEST and askedFaction == "Alliance",
    "the pick's places are SLLCM's nodes for our faction, nearest first: " .. table.concat(both, " "))
check(LS:GetPlace(WEST).name == "map 1417 Ley Line", "named like a ley line")
local session = J:Build(makeCtx({ faction = "Alliance" }), { id = "YOU_ley", mapID = 1417, x = 0.47, y = 0.60 }, J:ExtrasOf(pick))
local plan = J:PlanEntry(session, pick)
check(plan and plan.goal == CLOSE, "the route goes to the nearest: " .. tostring(plan and plan.goal))
check(plan.steps[#plan.steps].text:find("map 1417 Ley Line", 1, true), "and the step names it: " .. plan.steps[#plan.steps].text)
local round, trip = J:PlanRoundTrip(session, pick)
check(round and round.goal == CLOSE and trip.placeChosen, "a round trip too, and keeps to it")
check(#J:ExtrasOf(trip) == 2, "the chosen trip still carries the pick's places, for planning again part way")

-- The places: SLLCM's 25 nodes nearest the player on their continent, chosen once for a pick.
local savedNodes = sllcmNodes
sllcmNodes = { [1417] = {}, [1418] = { { 0.5, 0.5 } } }      -- 1418 is another continent (each test map is one)
for i = 1, 30 do sllcmNodes[1417][i] = { 0.02 + i * 0.03, 0.60 } end   -- 75 yards apart, along the player's row
local places = LS:NearbyPlaces()
local onOther, farthest = false, 0
for _, place in ipairs(places) do
    if place.mapID ~= 1417 then onOther = true end
    farthest = math.max(farthest, math.abs(place.x - 0.47))
end
check(#places == 25 and not onOther, "the 25 nearest on the player's continent: " .. #places)
check(farthest < 0.40, "and not the farthest five: " .. farthest)
local pick2 = { name = "Nearest Ley Line", pick = true, group = "leyline", nodeIDs = {} }
local kept = LS:PlacesFor(pick2)
playerAt = { 0.9, 0.9 }
check(LS:PlacesFor(pick2) == kept and #LS:PlaceIDs(pick2) == 25, "a pick keeps the places it was given")
playerAt = { 0.47, 0.60 }
sllcmNodes = savedNodes
UnitFactionGroup = function() return "Horde" end
check(LS:NearbyPlaces()[1].id:find("^LEY_H_") and askedFaction == "Horde", "a Horde player asks for and gets convergences")
UnitFactionGroup = function() return "Alliance" end
-- What the picker offers.
check(LS:PickMode() == "route", "a Skyborne with SLLCM: the pick")
local getNodes = SLLCM_GetNodes
SLLCM_GetNodes = nil
check(LS:PickMode() == "hint" and #LS:NearbyPlaces() == 0, "without it: the row pointing to SLLCM, and no places")
addon.Options:Set("hideSllcmHint", true)
check(LS:PickMode() == nil, "nothing once that's dismissed")
LS.forceHint = true
check(LS:PickMode() == "hint", "unless /mzr sllcm asks for it")
LS.forceHint = nil
addon.Options:Set("hideSllcmHint", false)
SLLCM_GetNodes = getNodes
UnitRace = function() return "Human", "Human", 1 end
check(#LS:NearbyPlaces() == 0, "anyone not Skyborne: no places")
UnitRace = function() return "Skyborne", "Skyborne", 99 end
