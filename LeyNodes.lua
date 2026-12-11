local addonName, addon = ...

-- Ley lines and elemental convergences for the "Nearest Ley Line" / "Nearest Elemental Convergence" picks (Skyborne).
-- Mapzeroth has no node list of its own: the places come from Skyborne Leyline & Convergence Marker (SLLCM, the
-- player's other addon) through its SLLCM_GetNodes, so the picks need SLLCM loaded.
--
-- Mapzeroth used to send the player's racial sightings (SLLCM's R message) on SLLCM's hidden channel. SLLCM 1.7.3
-- (2026-12-10) sends nothing unasked and only its dev copy reads R, so that went, with the channel, the first-run
-- question and the sharing settings page (2026-12-11). New locations reach players through SLLCM's Data.lua.

local LeyNodes = {}
addon.LeyNodes = LeyNodes

local SAME_YARDS = 70                -- two places closer than this are the same node: the racial works from up to
                                     -- ~30 yd, so two casts at one node can be 60 yd apart

local function skyborne()
    return addon.LeyLineSpell ~= nil and UnitRace ~= nil and select(2, UnitRace("player")) == "Skyborne"
end

local function factionTag()
    return UnitFactionGroup("player") == "Horde" and "H" or "A"
end

local function playerMap()
    return C_Map.GetBestMapForUnit("player")
end

-- Saved data from the sharing days: per-phase sightings, "not there"s, Q times, the saved phase, sightings at places
-- our data lacked, and the sharing settings.
local function forgetOld()
    local db = MapzerothRebuildDB
    if type(db) ~= "table" then return end
    db.sightings, db.sightingsGone, db.sightingQueries, db.sightingPhase, db.sharedNodes = nil, nil, nil, nil, nil
    local options = db.settings
    if type(options) == "table" then
        options.shareSightings, options.shareAsked, options.detectMinimapNodes = nil, nil, nil
    end
end

local function worldPos(mapID, x, y)
    local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x, y))
    if not ok or not pos then return nil end
    local wx, wy = pos:GetXY()
    return wx, wy, continent
end

local function yardsApart(ax, ay, ac, bx, by, bc)
    if not (ax and bx) or ac ~= bc then return nil end
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

---------------------------------------------------------------------------
-- Nodes: SLLCM_GetNodes gives every place SLLCM knows, so the "Nearest" pick is only offered while SLLCM is loaded. A
-- pick goes to the PLACE_COUNT nodes nearest the player on their continent. They are put in the graph only when that
-- pick is planned (Journey:ExtrasOf), and held on the pick's entry, so a plan and its replans keep to the same ones
-- (the picker builds a new entry each time it opens).
---------------------------------------------------------------------------

local PLACE_COUNT = 25
local placeByID = {}     -- every place made this session, by id (ids are the same for the same spot)

local function sllcmNodes()
    return type(SLLCM_GetNodes) == "function"
end

-- What the picker offers a Skyborne (Sections asks Relevance who is one): "route" with SLLCM loaded, "hint" without it
-- (the row offers its link instead) until the player dismisses that, else nil. forceHint: /mzr sllcm (MapzerothDataTools).
function LeyNodes:PickMode()
    if sllcmNodes() and not self.forceHint then return "route" end
    if addon.Options:Get("hideSllcmHint") and not self.forceHint then return nil end
    return "hint"
end

local function placeAt(mapID, x, y)
    local tag = factionTag()
    local id = ("LEY_%s_%d_%d_%d"):format(tag, mapID, math.floor(x * 10000 + 0.5), math.floor(y * 10000 + 0.5))
    local place = placeByID[id]
    if not place then
        local kindKey = tag == "H" and "NODE_KIND_CONVERGENCE" or "NODE_KIND_LEYLINE"
        place = {
            id = id, mapID = mapID, x = x, y = y,
            leave = true,          -- somewhere to leave as well as reach (Journey:Build), for a round trip's way back
            name = addon.L[kindKey]:format(addon:GetZoneName(mapID) or ""),
        }
        placeByID[id] = place
    end
    return place
end

-- The places a pick can go to, chosen now: { { id, mapID, x, y, name, leave }, ... } (see above).
function LeyNodes:NearbyPlaces()
    if not (skyborne() and sllcmNodes()) then return {} end
    local ok, byMap = pcall(SLLCM_GetNodes, factionTag() == "H" and "Horde" or "Alliance")
    if not ok or type(byMap) ~= "table" then return {} end
    local here = playerMap()
    local okPos, pos = pcall(C_Map.GetPlayerMapPosition, here or 0, "player")
    local px, py, pc
    if here and okPos and pos then px, py, pc = worldPos(here, pos.x, pos.y) end

    local nearby = {}
    if px then
        for mapID, list in pairs(byMap) do
            if type(mapID) == "number" and type(list) == "table" then
                for _, p in ipairs(list) do
                    local x, y = p[1], p[2]
                    if type(x) == "number" and type(y) == "number" then
                        local wx, wy, wc = worldPos(mapID, x, y)
                        if wx and wc == pc then
                            nearby[#nearby + 1] = { (wx - px) ^ 2 + (wy - py) ^ 2, mapID, x, y, wx, wy, wc }
                        end
                    end
                end
            end
        end
        table.sort(nearby, function(a, b) return a[1] < b[1] end)
    end

    local places, taken = {}, {}
    local function take(mapID, x, y, wx, wy, wc)
        if not wx then wx, wy, wc = worldPos(mapID, x, y) end
        if not wx then return end
        for _, w in ipairs(taken) do
            local d = yardsApart(wx, wy, wc, w[1], w[2], w[3])
            if d and d < SAME_YARDS then return end
        end
        taken[#taken + 1] = { wx, wy, wc }
        places[#places + 1] = placeAt(mapID, x, y)
    end
    for i = 1, math.min(PLACE_COUNT, #nearby) do
        local n = nearby[i]
        take(n[2], n[3], n[4], n[5], n[6], n[7])
    end
    return places
end

-- A pick's places, chosen the first time they are asked for and then kept on the entry (a round trip's copy shares them).
function LeyNodes:PlacesFor(entry)
    if not entry.leyPlaces then entry.leyPlaces = self:NearbyPlaces() end
    return entry.leyPlaces
end

-- Their ids, for the pick's goals.
function LeyNodes:PlaceIDs(entry)
    local ids = {}
    for _, place in ipairs(self:PlacesFor(entry)) do ids[#ids + 1] = place.id end
    return ids
end

function LeyNodes:GetPlace(id)
    return placeByID[id]
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
    forgetOld()
end)
