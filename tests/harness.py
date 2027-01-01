"""Headless test harness: loads the addon's TOC files in order into a Lua 5.1
runtime (lupa) with just enough WoW API stubbed, then runs Lua test files.

    python tests/harness.py                     # run every tests/test_*.lua (Forever)
    python tests/harness.py test_world           # run one
    python tests/harness.py --modern t1 t2      # as a retail client, from Mapzeroth-Dev_Mainline.toc
                                                  # (modern_smoke and modern_picker aren't named test_*.lua,
                                                  # so the default run above never picks them up:
                                                  # python tests/harness.py --modern modern_smoke modern_picker).
                                                  # `--toc <any>_Mainline.toc` means --modern with that TOC.
    python tests/harness.py --toc <name>.toc t1 t2   # run named files against a different TOC
    Add --verbose (anywhere) for a PASS/FAIL line per test and the tests' print output. By default a passing run
    prints one summary line ("N/N passed"); only failures print their name, error and captured print output. A test
    that couldn't check anything (no ground data: skip(why)) counts as skipped, not passed, and is named with why; one
    that left a part out (skip(why, true)) passes, and says so.
    python tests/harness.py --navground [--n 100]    # NavGround.lua against tools/navsim/router.py: parity, memory,
                                                     # time per query (tests/navground.py; needs the navsim cache
                                                     # and the data addons from tools/navsim/pack.py)
"""
import pathlib
import sys
import zlib

from lupa.lua51 import LuaRuntime

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import navsample  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOC = ROOT / "Mapzeroth-Dev_Forever.toc"          # the client loads one per game: _Forever on Forever, _Mainline on retail
MODERN_TOC = ROOT / "Mapzeroth-Dev_Mainline.toc"
ADDON_NAME = "Mapzeroth-Dev"    # what the client passes each file: the dev junction's name

STUBS = r"""
function GetLocale() return "enUS" end
function GetBuildInfo() return "1.60.1", "16001", "Sep 1 2026", 16001 end   -- Forever; --modern swaps it
function CreateFrame() return { RegisterEvent = function() end, RegisterUnitEvent = function() end, SetScript = function() end } end
function CreateVector2D(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
SlashCmdList = {}
function hooksecurefunc() end
-- Tests override these to play different characters.
function UnitFactionGroup() return "Alliance" end
function UnitClass() return "Druid", "DRUID" end
function UnitRace() return "Human", "Human", 1 end
function UnitLevel() return 20 end
function IsPlayerSpell() return false end
"""


PRELUDE = r"""
function check(cond, msg)
    if not cond then error("CHECK FAILED: " .. tostring(msg), 2) end
end

-- Why a test, or (part) a part of one, wasn't run: `skip(why) return`, or `skip(why, true)` and on with the rest.
skips = {}
function skip(why, part)
    skips[#skips + 1] = { why = why, part = part or false }
end

-- Loads a ground data addon's files (navdata/, or the committed sample of Zephras Isle), as "Kalimdor" or
-- "ZephrasIsleRough1". Returns false, loading nothing, when they aren't there.
function loadNavData(name)
    if not name:find("Rough") then loadNavData(name .. "Rough0") end      -- its plain prices: in the same pack before 2027
    local full = "Mapzeroth-Dev_Nav" .. name
    local folder = navDataFolder(full)
    if not folder then return false end
    for line in io.lines(folder .. full .. ".toc") do
        line = line:gsub("\r$", "")
        if line ~= "" and not line:match("^#") then assert(loadfile(folder .. line))(full, {}) end
    end
    return true
end

-- A player context. overrides: faction, class, race, level, spells = {id, ...}
function makeCtx(overrides)
    overrides = overrides or {}
    local known, items, toys = {}, {}, {}
    for _, id in ipairs(overrides.spells or {}) do known[id] = true end
    for _, id in ipairs(overrides.items or {}) do items[id] = true end
    for _, id in ipairs(overrides.toys or {}) do toys[id] = true end
    local equippable, equipped = {}, {}
    for _, id in ipairs(overrides.equippable or {}) do equippable[id] = true end
    for _, id in ipairs(overrides.equipped or {}) do equipped[id] = true end
    local ctx = {
        faction = overrides.faction or "Alliance",
        class = overrides.class or "MAGE",
        race = overrides.race or "Human",
        raceID = overrides.raceID or 1,
        level = overrides.level or 20,
        knowsSpell = function(id) return known[id] or false end,
        ridingBonus = overrides.ridingBonus,       -- the riding rank seen ridden at (PlayerAbilities' ridingSeen)
        professionSkill = function(token) return (overrides.skills or {})[token] end,   -- skills = { TAILORING = 76 }; absent: unknown
        talentRank = function(id) return (overrides.talents or {})[id] or 0 end,   -- talents = { [spellID] = points }
        hasItem = function(id) return items[id] or false end,
        hasToy = function(id) return toys[id] or false end,
        hasCharge = function(id) return ((overrides.charges or {})[id] or 0) > 0 end,   -- charges = { [itemID] = n }
        isEquippable = function(id) return equippable[id] or false end,
        isEquipped = function(id) return equipped[id] or false end,
        cooldownRemaining = function(id) return (overrides.cooldowns or {})[id] or 0 end,
        itemCooldownRemaining = function(id) return (overrides.itemCooldowns or {})[id] or 0 end,
        hearthNode = overrides.hearthNode or (overrides.hearthPlace and overrides.hearthPlace.id),
        hearthPlace = overrides.hearthPlace,       -- where the hearthstone lands when no inn is there (Hearth.lua)
        campPlace = overrides.campPlace,           -- where Return to Camp goes (Hearth.lua)
        questCompleted = function(id) return (overrides.quests or {})[id] or false end,
        questInLog = function(id) return (overrides.questLog or {})[id] or false end,   -- questLog = { [questID] = true }: taken, not handed in
        reputationReaction = function(id) return (overrides.reps or {})[id] end,   -- reps = { [factionID] = reaction }
        holidayActive = function(key) return (overrides.holidays or {})[key] or false end,
        loadingScreenTax = overrides.loadingScreenTax or 15,
        reagentFree = overrides.reagentFree,       -- the Reagent Economy perk: spells need no reagents
        reagentSaving = overrides.reagentSaving,   -- seconds a reagent spent must save; nil: the default
        maxCooldown = overrides.maxCooldown,                 -- seconds; nil is no limit
        cooldownSaving = overrides.cooldownSaving, -- seconds a long cooldown spent must save; nil: none (not the game's default)
        avoidTram = overrides.avoidTram,           -- the Deeprun Tram left out of routes
        mapArtID = function(id) return (overrides.mapArt or {})[id] end,     -- which side of Zidormi's zones
    }
    setFlights(ctx, overrides.flights or "all", overrides.assumeFlights)
    return ctx
end

-- Which flight points a test character can fly to, as the game's context has them (both predicates, always):
-- "all" (the default) is every flight, no rule; a function id -> true / false / nil is the raw found fact,
-- used by FlightKnowledge.Usable's rule with `assume` standing for the assumeFlightsFound setting.
function setFlights(ctx, found, assume)
    local FK = addon.FlightKnowledge
    if found == "all" then
        ctx.flightNodeFound = function() return true end
        ctx.flightUsable = FK.AnyFlight
    else
        ctx.flightNodeFound = found
        ctx.flightUsable = function(id) return FK.Usable(found(id), assume) end
    end
end

-- Rough yards between nodes: no client here, so zone maps are treated as
-- 2500 x 1700 yards and unrelated maps as a flat 3000 yards apart.
function useTestDistances()
    addon.TravelGraph.DistanceProvider = function(a, b)
        if a.mapID == b.mapID then
            return math.sqrt(((a.x - b.x) * 2500) ^ 2 + ((a.y - b.y) * 1700) ^ 2)
        end
        return 3000
    end
    -- The shipped Geometry.lua was measured with the client's real distances: a test measuring with these instead
    -- computes its geometry with them too, or its walks and flights would mix the two.
    addon.Geometry, addon.GeometryMeta, addon.GeometryPacked = nil, nil, nil
end

-- Yards between places as the retail client measures them (--modern only): each map projected into its continent's
-- world coordinates by RETAIL_MAP_BOUNDS (map x runs east to west across world Y, map y north to south across world X);
-- places on two continents have no distance, as in the client. The shipped Geometry.lua was measured this way, so it
-- stays.
function useRetailDistances()
    local bounds = assert(RETAIL_MAP_BOUNDS, "useRetailDistances needs a --modern run")
    local function world(p)
        local b = bounds[p.mapID]
        if not b then return nil end
        return b.continent, b.maxY - p.x * (b.maxY - b.minY), b.maxX - p.y * (b.maxX - b.minX)
    end
    addon.TravelGraph.DistanceProvider = function(a, b)
        local ca, ay, ax = world(a)
        local cb, by, bx = world(b)
        if not ca or ca ~= cb then return nil end
        return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
    end
end

-- Route from startID to goalID as this player; returns the result or nil.
function route(ctx, startID, goalID)
    addon.World:Build()
    local graph = addon.TravelGraph:Build(ctx)
    return addon.Pathfinder:FindPath(graph, startID, goalID)
end

function methods(result)
    local out = {}
    for _, step in ipairs(result.steps) do out[#out + 1] = step.method end
    return table.concat(out, ",")
end
"""


def toc_files(toc=None):
    files = []
    for line in (toc or TOC).read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        files.append(line.replace("\\", "/"))
    return files


def compile_chunk(loadstring, source, name):
    """loadstring returns a function on success, or (nil, message) on failure."""
    result = loadstring(source, "@" + name)
    if isinstance(result, tuple):
        raise SystemExit(f"syntax error in {name}: {result[1]}")
    return result


# A retail client, for --modern (with Mapzeroth-Dev_Mainline.toc, Modern's data): Constants.lua's addon.RULESET.
MODERN_STUBS = r'''
function GetBuildInfo() return "12.1.0", "63000", "Sep 1 2026", 120100 end
'''


# Each retail map's place in the world, from the client's own UiMapAssignment table (tools/modern_source, wago.tools):
# the row covering the whole map (0-1) gives its continent and world box. For --modern tests that want real distances.
UIMAP_ASSIGNMENT = ROOT / "tools" / "modern_source" / "uimap_assignment_retail.csv"


def retail_map_bounds(lua):
    import csv
    bounds = lua.eval("{}")
    with UIMAP_ASSIGNMENT.open(encoding="utf-8") as f:
        for row in csv.DictReader(f):
            whole = (float(row["UiMin_0"]), float(row["UiMin_1"]), float(row["UiMax_0"]), float(row["UiMax_1"])) == (0, 0, 1, 1)
            ui_map = int(row["UiMapID"])
            if whole and row["OrderIndex"] == "0" and ui_map not in bounds:
                bounds[ui_map] = lua.table(continent=int(row["MapID"]),
                                           minX=float(row["Region_0"]), minY=float(row["Region_1"]),
                                           maxX=float(row["Region_3"]), maxY=float(row["Region_4"]))
    return bounds


def unpack_block(text):
    """C_EncodingUtil.DecompressString (raw Deflate): the block's bytes, each a character of `text`."""
    return zlib.decompress(text.encode("latin-1"), -15)


# Lua strings reach Python as UTF-8 text, so a block's high bytes are written as the characters of the same number first.
UNPACK_LUA = r'''
local unpackBlock = ...
local utf8 = {}
for i = 128, 255 do utf8[string.char(i)] = string.char(192 + math.floor(i / 64), 128 + i % 64) end
C_EncodingUtil = { DecompressString = function(s) return unpackBlock((s:gsub("[\128-\255]", utf8))) end }
'''


def new_runtime(toc=None, modern=False):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(STUBS)
    lua.eval("loadstring")(UNPACK_LUA)(unpack_block)
    if modern:
        lua.execute(MODERN_STUBS)
    addon = lua.eval("{}")
    loadstring = lua.eval("loadstring")
    for name in toc_files(toc or (MODERN_TOC if modern else None)):
        path = ROOT / name
        chunk = compile_chunk(loadstring, path.read_text(encoding="utf-8"), name)
        chunk(ADDON_NAME, addon)
    # Test support that isn't part of the addon: the data validator.
    support = ROOT / "tests" / "Validator.lua"
    compile_chunk(loadstring, support.read_text(encoding="utf-8"), support.name)(ADDON_NAME, addon)
    lua.globals().addon = addon
    lua.globals().ADDON_ROOT = str(ROOT)          # for tests that read the addon's own files (test_rulesets)
    if modern and UIMAP_ASSIGNMENT.is_file():
        lua.globals().RETAIL_MAP_BOUNDS = retail_map_bounds(lua)
    return lua


def run_test(name, toc=None, modern=False, verbose=False):
    """Runs one test file. Returns "pass", "fail" or "skip", and why whatever was skipped was."""
    lua = new_runtime(toc, modern)
    path = ROOT / "tests" / f"{name}.lua"
    lua.globals().navDataFolder = navsample.folder
    lua.execute(PRELUDE)
    # The ground router is on by default (2.0.0); the road-router tests want it off, and the tests for the router
    # itself switch it on.
    lua.execute('addon.Options:Set("groundRouter", false)')
    printed = []
    if verbose:
        printed = None
    else:
        lua.globals().print = lambda *a: printed.append("\t".join(str(x) for x in a))
    chunk = compile_chunk(lua.eval("loadstring"), path.read_text(encoding="utf-8"), path.name)
    outcome = lua.eval("pcall")(chunk)
    # pcall gives a bare true on success, (false, message) on failure.
    ok, result = outcome if isinstance(outcome, tuple) else (outcome, None)
    skips = [(s.why, s.part) for s in lua.globals().skips.values()]
    outcome = "fail" if not ok else "skip" if any(not part for _, part in skips) else "pass"
    if verbose:
        print(f"{outcome.upper()} {name}" + ("" if ok else f": {result}"))
    elif not ok:
        print(f"FAIL {name}: {result}")
        for line in printed[-40:]:
            print(f"  | {line}")
    return outcome, [f"{name}{' (in part)' if part else ''}: {why}" for why, part in skips]


def main():
    args = sys.argv[1:]
    if args[:1] == ["--navground"]:
        sys.path.insert(0, str(ROOT / "tests"))
        import navground
        raise SystemExit(navground.main(args[1:]))
    verbose = "--verbose" in args
    args = [a for a in args if a != "--verbose"]
    toc, modern = None, False
    if args[:1] == ["--modern"]:
        modern, args = True, args[1:]
    elif args[:1] == ["--toc"]:
        # A _Mainline .toc is retail's: run as a retail client (the old Mapzeroth-Rebuild_Mainline.toc name included).
        modern = args[1].endswith("_Mainline.toc")
        if args[1] != "Mapzeroth-Rebuild_Mainline.toc":
            toc = ROOT / args[1]
        args = args[2:]
    names = args or sorted(p.stem for p in (ROOT / "tests").glob("test_*.lua"))
    results = [run_test(n, toc, modern, verbose) for n in names]
    outcomes = [outcome for outcome, _ in results]
    skipped = outcomes.count("skip")
    if not verbose:
        print(f"{outcomes.count('pass')}/{len(outcomes)} passed" + (f", {skipped} skipped" if skipped else ""))
    for _, whys in results:
        for why in whys:
            print(f"SKIPPED {why}")
    raise SystemExit(1 if "fail" in outcomes else 0)


if __name__ == "__main__":
    main()
