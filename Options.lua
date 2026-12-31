local addonName, addon = ...

-- The player's settings: what they are, their defaults and limits, and who to tell when one
-- changes. They live in MapzerothRebuildDB.settings (per account). Nothing here draws anything;
-- UI/OptionsPanel.lua is the page that edits them.
--
-- (Named Options, not Settings: Settings is the game's own settings API.)

local Options = {}
addon.Options = Options

-- Distances in metres unless the client is English outside Europe (region 3): an English client in Europe is as
-- likely Scandinavian or Dutch as British.
local function defaultUnits()
    local locale = GetLocale and GetLocale()
    if locale ~= "enUS" and locale ~= "enGB" then return "metres" end
    if GetCurrentRegion and GetCurrentRegion() == 3 then return "metres" end
    return "yards"
end

-- key -> { default, min, max, step } for numbers; text settings have a default, and `choices` (a set) when only some
-- values are allowed; on/off ones say boolean.
local definitions = {
    loadingScreenTax = { default = addon.DEFAULT_LOADING_SCREEN_TAX, min = 0, max = 20, step = 1 },   -- seconds a loading screen costs a route
    maxCooldown = { default = 8, min = 1, max = 8, step = 1 },          -- hours: a longer cooldown isn't routed through; the top (8+) is no limit
    -- seconds a route must save to spend a reagent on a spell (Forever's mage teleports use up a rune)
    reagentSaving = { default = addon.DEFAULT_REAGENT_SAVING, min = 1, max = 300, step = 1 },
    -- seconds a route must save to spend a real cooldown (hearthstone, transporters: Constants.lua); 0 is any saving
    cooldownSaving = { default = addon.DEFAULT_COOLDOWN_SAVING, min = 0, max = 600, step = 15 },
    -- The Deeprun Tram is left out of routes: Stormwind to Ironforge by flight or on foot instead.
    avoidTram = { default = false, boolean = true },
    scale = { default = 1, min = 0.7, max = 1.5, step = 0.05 },           -- size of our windows
    -- Walks (Forever, RoadNet.MODES): "safest" keeps to roads, "fastest" goes as straight as blocked ground allows. The
    -- route picker's choice beside One way / Round trip (UI/Panel.lua). Replaced the five-step "roadPreference" slider.
    routeMode = { default = "safest", choices = { safest = true, fastest = true } },
    theme = { default = "moderndark" },
    themePicked = { default = false, boolean = true },                    -- the saved theme is the player's pick (UI/Theme.lua)
    showRouteOnMap = { default = true, boolean = true },                  -- the route drawn on the world map
    showRouteOnMinimap = { default = true, boolean = true },              -- and on the minimap, while following a trip
    -- The navigator's arrow and the minimap's line of the step being followed coloured by the ground ahead: swum, or
    -- how steep the climb (MapRoute.TravelColor). Trial (Shaun, 2026-12-21), off by default.
    travelColors = { default = false, boolean = true },
    -- The game's map waypoint kept a little way ahead on the route while following a trip, so its in-world marker
    -- (Retail) leads the way (UI/RoutePin.lua). Shelved (Shaun, 2026-12-15): off, and not on the options page.
    routePin = { default = false, boolean = true },
    -- A flight point Mapzeroth hasn't seen a flight master's window about counts as found (FlightKnowledge.lua). Off on
    -- Forever, where nearly everyone starts a fresh character and has found nothing yet.
    assumeFlightsFound = { default = addon.RULESET ~= "forever", boolean = true },
    docked = { default = true, boolean = true },                          -- the panel: docked beside the map, or free-floating (UI/Panel.lua)
    dockedHidden = { default = false, boolean = true },                   -- docked, the player hid it: the map opens without it, after a reload too
    hideSllcmHint = { default = false, boolean = true },                  -- the picker's pointer to Skyborne Ley Line & Convergence Marker, dismissed (UI/Panel.lua)
    hideMinimapButton = { default = false, boolean = true },              -- the button on the minimap rim (UI/MinimapButton.lua)
    hideMapButton = { default = false, boolean = true },                  -- the button in the world map's corner (UI/MapButton.lua)
    roundTrip = { default = false, boolean = true },                      -- routes are there and back to here (UI/Panel.lua's choice on a route)
    -- A tour visits its stops in the order given, not the quickest order (MultiRoute.lua): the In Order box on a tour's
    -- route (UI/Panel.lua), kept for the next tour. A saved route remembers its own choice.
    tourInOrder = { default = false, boolean = true },
    -- A TomTom waypoints tour being followed drops a stop whose waypoint was deleted in TomTom (UI/Navigator.lua). Off:
    -- players also delete waypoints just to tidy the map once they're on their way.
    dropRemovedTomTom = { default = false, boolean = true },
    -- A started trip opens the navigator window (UI/Navigator.lua). Off: the trip runs on the map, minimap and Daylight
    -- data text only, until the button on the panel brings the window up.
    showNavigator = { default = true, boolean = true },
    -- A waypoint newly set on the map (placed, or from a map pin link in chat) is routed to (UI/WaypointPrompt.lua):
    -- "off" (Your Waypoint is still the top pick), "ask" (the question whether to route there) or "on" (the route starts
    -- at once). Replaced the boolean askWaypointRoute (2026-12-10): false reads as "off", true as "ask" (legacy below).
    waypointRoute = { default = "ask", choices = { off = true, ask = true, on = true },
                      legacy = function(saved) if saved.askWaypointRoute == false then return "off" end end },
    -- Quests offer a route: the arrow on each quest in the game's tracker (UI/QuestArrow.lua) and "Route with Mapzeroth"
    -- in Daylight UI's quest menu (UI/DaylightPlugin.lua). Off: neither; Your Quest is still a pick.
    questTrackerRoute = { default = true, boolean = true },
    -- A quest newly made the one followed in the quest tracker (super-tracked) is routed to (UI/WaypointPrompt.lua):
    -- "off", "ask" (the question, as for a new waypoint) or "on" (the route starts at once).
    autoQuestRoute = { default = "off", choices = { off = true, ask = true, on = true } },
    -- Releasing your spirit routes the ghost back to its corpse (Corpse.lua).
    routeToCorpse = { default = false, boolean = true },
    -- With TomTom loaded, who takes the ghost back (Corpse.lua): "ask" (asked on release, the answer kept), "mapzeroth",
    -- "tomtom" (its waypoint and arrow) or "both".
    corpseWith = { default = "ask", choices = { ask = true, mapzeroth = true, tomtom = true, both = true } },
    stepMarkers = { default = "icon" },                                   -- a route step shows how it travels: "icon" (a picture) or "chip" (a coloured bar)
    units = { default = defaultUnits(), choices = { yards = true, metres = true } },   -- distances shown (UI/Navigator.lua)
    -- Development only, not on the options page (Stage 3 of the navmesh routing spec): walks searched and drawn by the
    -- ground router (NavGround.lua, Forever, with its Mapzeroth_Nav<Continent> data addons) instead of RoadNet.
    -- groundMode is the player's walking choice (Options:WalkMode / SetWalkMode, on the options page and the route
    -- picker since 2026-12-19): "auto" picks each zone's from the character's level, "safest" keeps to roads
    -- everywhere, "fastest" goes straight everywhere. routeMode is kept in step (fastest, else safest).
    groundRouter = { default = true, boolean = true },   -- on since 2.0.0 (the release ships no road data)
    groundMode = { default = "auto", choices = { auto = true, safest = true, fastest = true } },
    -- How tall a drop off a ledge the ground router's walks take (NavGround.DROP_TIERS): "auto" by the level in each
    -- zone (Shaun, 2026-12-14), or fixed: "safe" (no damage, 15 yd), "some" (35 yd), "trust" (55 yd). Health isn't
    -- checked (Forever's is a secret number).
    groundDrops = { default = "auto", choices = { auto = true, safe = true, some = true, trust = true } },
    -- Offroading (Shaun, 2026-12-21; "some" by default since 2.1.0): how much steep climbing a walk may take to be quicker
    -- (NavGround.ROUGH_SETTING). "any": whatever is quickest; "some" and "little" charge for uphill yards on steep
    -- ground, so a climb has to save more to be taken. Going down it, along it or off a ledge isn't charged. Apart
    -- from groundMode, which is about roads and danger.
    groundRough = { default = "some", choices = { any = true, some = true, little = true } },
}

-- "showPick_<key>": whether the picker offers that pick (a top pick or one of Nearest's) (Sections.lua names the
-- keys; the profession ones depend on the dataset, so they aren't listed above). All shown until turned off.
local PICK_PREFIX = "showPick_"
local pickDefinition = { default = true, boolean = true }

local function definition(key)
    return definitions[key] or (type(key) == "string" and key:sub(1, #PICK_PREFIX) == PICK_PREFIX and pickDefinition) or nil
end

local listeners = {}

local function store(create)
    if not MapzerothRebuildDB then
        if not create then return nil end
        MapzerothRebuildDB = {}
    end
    if not MapzerothRebuildDB.settings then
        if not create then return nil end
        MapzerothRebuildDB.settings = {}
    end
    return MapzerothRebuildDB.settings
end

function Options:Default(key)
    local d = definition(key)
    return d and d.default
end

-- Whether the picker pick named `key` (Sections.lua) is shown.
function Options:ShowsPick(key)
    return self:Get(PICK_PREFIX .. key) ~= false
end

function Options:SetShowsPick(key, shown)
    return self:Set(PICK_PREFIX .. key, shown)
end

-- min, max, step of a numeric setting.
function Options:Range(key)
    local d = definition(key)
    return d and d.min, d and d.max, d and d.step
end

function Options:Get(key)
    local saved = store(false)
    local value = saved and saved[key]
    if value == nil then
        -- A setting that replaced an older one reads the old one's saved value until it is set itself.
        local d = definition(key)
        value = saved and d and d.legacy and d.legacy(saved)
        if value == nil then return self:Default(key) end
    end
    return value
end

-- A value forced into a setting's limits, and to a whole number of steps for numbers.
local function clean(key, value)
    local d = definition(key)
    if not d then return nil end
    if d.boolean then return value and true or false end
    if d.choices then return d.choices[value] and value or d.default end
    if d.min then
        value = tonumber(value)
        if not value then return d.default end
        value = math.max(d.min, math.min(d.max, value))
        -- Round to the nearest step (the tiny addition keeps 0.85 from rounding down).
        value = d.min + math.floor((value - d.min) / d.step + 0.5 + 1e-9) * d.step
        return math.max(d.min, math.min(d.max, value))
    end
    return value
end

-- Change a setting. Returns the value actually kept.
function Options:Set(key, value)
    value = clean(key, value)
    if value == nil then return nil end
    if value == self:Get(key) then return value end
    store(true)[key] = value
    for _, fn in ipairs(listeners) do fn(key, value) end
    return value
end

-- Save a setting without telling anyone (for whoever just applied it themselves).
function Options:Store(key, value)
    value = clean(key, value)
    if value ~= nil then store(true)[key] = value end
end

function Options:Reset()
    for key, d in pairs(definitions) do self:Set(key, d.default) end
    local picks = {}
    for key in pairs(store(false) or {}) do
        if definition(key) == pickDefinition then picks[#picks + 1] = key end
    end
    for _, key in ipairs(picks) do self:Set(key, true) end
    self:Store("themePicked", false)            -- back to no choice: the next login starts on the preferred theme
end

-- fn(key, value) runs after any setting changes.
function Options:OnChange(fn)
    listeners[#listeners + 1] = fn
end

-- How walks go: "auto", "safest" or "fastest". The route picker's Fastest (routeMode) from before groundMode was the
-- player's choice still counts as Fastest.
function Options:WalkMode()
    if self:Get("routeMode") == "fastest" then return "fastest" end
    return self:Get("groundMode") or "auto"
end

-- Choose how walks go, keeping routeMode (RoadNet's and the geometry's two modes) in step: Auto prices them as Safest.
function Options:SetWalkMode(mode)
    if mode ~= "auto" and mode ~= "safest" and mode ~= "fastest" then return end
    self:Set("routeMode", mode == "fastest" and "fastest" or "safest")
    self:Set("groundMode", mode)
end
