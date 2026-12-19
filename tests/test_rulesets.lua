-- One .toc per game: Mapzeroth-Dev_Forever.toc (WoW: Forever loads _Forever) and Mapzeroth-Dev_Mainline.toc (retail
-- loads _Mainline). The data files carry no guard of their own, so these .toc files are the only thing keeping a
-- game's data out of the other client.

local function readToc(name)
    local header, files = {}, {}
    local toc = assert(io.open(ADDON_ROOT .. "/" .. name, "r"))
    for line in toc:lines() do
        line = line:gsub("\r$", "")
        local key, value = line:match("^## ([^:]+):%s*(.*)$")
        if key then
            header[key] = value
        elseif line ~= "" and not line:match("^#") then
            files[#files + 1] = line
        end
    end
    toc:close()
    return header, files
end

local TOCS = { Forever = "Mapzeroth-Dev_Forever.toc", Modern = "Mapzeroth-Dev_Mainline.toc" }
-- Engine files only one game has, on purpose: the ground router reads Forever's navmesh data addons; the in-world
-- marker's distance text is Retail's only (Forever never shows the marker, and its PTR makes it secure, 2026-12-19).
local ONLY = { ["NavGround.lua"] = "Forever", ["UI\\PinDistance.lua"] = "Modern" }
local headers, engine, data = {}, {}, {}
for game, name in pairs(TOCS) do
    local header, files = readToc(name)
    headers[game], engine[game], data[game] = header, {}, {}
    for _, line in ipairs(files) do
        local folder = line:match("^Data[\\/](%a+)[\\/]")
        if ONLY[line] then
            check(ONLY[line] == game, name .. " lists " .. line .. ", which is " .. ONLY[line] .. "'s only")
        elseif folder then
            check(folder == game, name .. " lists only " .. game .. "'s data, not " .. line)
            data[game][#data[game] + 1] = line
        else
            engine[game][#engine[game] + 1] = line
        end
    end
end

-- Everything but the data is the same in both, in the same order (an engine file added to one .toc only would load
-- in one game and be missing in the other).
check(#engine.Forever == #engine.Modern, "both .toc files list as many engine files: "
    .. #engine.Forever .. ", " .. #engine.Modern)
for i = 1, math.max(#engine.Forever, #engine.Modern) do
    check(engine.Forever[i] == engine.Modern[i], "engine file " .. i .. " is the same in both .toc files: "
        .. tostring(engine.Forever[i]) .. ", " .. tostring(engine.Modern[i]))
end
for key, value in pairs(headers.Forever) do
    if key ~= "Interface" and key ~= "Notes" then
        check(headers.Modern[key] == value, "## " .. key .. " is the same in both .toc files")
    end
end
for key in pairs(headers.Modern) do
    check(headers.Forever[key] ~= nil, "## " .. key .. " is in both .toc files")
end
check(tonumber(headers.Forever.Interface) and tonumber(headers.Forever.Interface) < addon.RULESET_INTERFACE_THRESHOLD,
    "the _Forever .toc is Forever's interface: " .. tostring(headers.Forever.Interface))
check(tonumber(headers.Modern.Interface) and tonumber(headers.Modern.Interface) >= addon.RULESET_INTERFACE_THRESHOLD,
    "the _Mainline .toc is retail's interface: " .. tostring(headers.Modern.Interface))
check(#data.Forever > 10 and #data.Modern > 10, "each .toc lists its game's data: " .. #data.Forever .. ", " .. #data.Modern)

-- No data file still starts with the old per-file guard (a generator that kept writing it would make the file a no-op
-- now that Constants.lua no longer promises it).
for game, files in pairs(data) do
    for _, line in ipairs(files) do
        local f = assert(io.open(ADDON_ROOT .. "/" .. line:gsub("\\", "/"), "r"))
        local text = f:read("*a")
        f:close()
        check(not text:find("RULESET ~=", 1, true), line .. " has no ruleset guard")
    end
end

-- This run is a Forever client, from the _Forever .toc: Forever's data loaded, none of Modern's.
check(addon.RULESET == "forever", "the harness plays Forever")
check(addon.RidingSkills and addon.PICKER_LAYOUT == "settlements", "Forever's data is loaded")
check(addon.CURRENT_EXPANSION == nil and addon.Instances == nil and addon.HOLIDAYS == nil, "and none of Modern's")
check(addon.Nodes.EK == nil and addon.Nodes.Pois ~= nil, "no Modern node group")

-- Forever's shipped Geometry.lua (written by tools/dump_geometry.py): in use while it fits the loaded
-- nodes; a stale one is ignored by the engine (computed live), which fails here so a release never ships it.
do
    addon.World:Build()
    check(addon.GeometryPacked, "Forever ships a Geometry.lua")
    -- Accepted only while its node count and every id in it still match the loaded nodes (a node renamed or added
    -- since the last dump makes it stale, and the engine then ignores it).
    check(addon.TravelGraph:ShippedGeometry(),
        "the shipped geometry fits the loaded nodes (stale? re-run python tools/dump_geometry.py)")
end
