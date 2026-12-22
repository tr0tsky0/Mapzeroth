local addonName, addon = ...

-- /mz report: one pasteable line about the route on show, for a player to give the author when a route looks wrong.
-- The text is read by the author (English, compact), never translated. No character name or realm goes in it.

local Report = {}
addon.Report = Report

local L = addon.L
local MAX_POINTS = 120                      -- per walk step; longer lines are thinned evenly

local function num(v, places)
    if type(v) ~= "number" then return "?" end
    local f = "%." .. (places or 0) .. "f"
    return (f:format(v):gsub("%.?0+$", ""))
end

-- A list of points as "x,y,z;..." (world yards, or 0-1 map units with `places` set), at most MAX_POINTS of them.
local function points(list, places)
    local n = #list
    local out, step = {}, math.max(1, math.ceil(n / MAX_POINTS))
    for i = 1, n, step do
        local p = list[i]
        out[#out + 1] = num(p[1] or p.x, places) .. "," .. num(p[2] or p.y, places) .. (p[3] and ("," .. num(p[3])) or "")
    end
    local last = list[n]
    if n > 1 and (n - 1) % step ~= 0 then
        out[#out + 1] = num(last[1] or last.x, places) .. "," .. num(last[2] or last.y, places)
    end
    return table.concat(out, ";")
end

local function clean(text)
    return (tostring(text or ""):gsub("|", "/"):gsub("[%c]", " "))
end

local function stepText(i, step)
    local parts = { ("%d %s"):format(i, tostring(step.method)) }
    if step.name then parts[#parts + 1] = '"' .. clean(step.name) .. '"' end
    parts[#parts + 1] = num(step.seconds) .. "s"
    if step.yards then parts[#parts + 1] = num(step.yards) .. "yd" end
    if step.mapID then parts[#parts + 1] = "map " .. step.mapID end
    local path = step.path
    if step.method == "walk" and path and #path > 0 then
        local mapped = {}
        for _, p in ipairs(path) do mapped[#mapped + 1] = { p.x, p.y } end
        parts[#parts + 1] = ("nodes[%d map %s] %s"):format(#path, tostring(path[1].mapID), points(mapped, 4))
        local NG = addon.NavGround
        local g = NG and step.ground
        if g then
            local pts = g.done and g.points or g.interim
            parts[#parts + 1] = ("ground[%s %d pts yd %s cost %s] %s"):format(g.done and "done" or "interim", pts and #pts or 0,
                num(g.yards), num(g.cost), pts and points(pts) or "")
        end
    end
    return table.concat(parts, " ")
end

-- The report as one line of text.
function Report:Text()
    local out = {}
    local function add(s) out[#out + 1] = s end
    local meta = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
    local version, interface, build = meta and meta(addonName, "Version") or "?", select(4, GetBuildInfo()), select(2, GetBuildInfo())
    add(("Mapzeroth report: %s %s interface %s build %s"):format(version, addon.RULESET, tostring(interface), tostring(build)))
    local NG = addon.NavGround
    if NG and NG.Active then
        add("ground router " .. (NG:Active() and "on" or "off") .. " mode " .. tostring(addon.Options:Get("groundMode"))
            .. " drops " .. tostring(addon.Options:Get("groundDrops")) .. " offroading " .. tostring(addon.Options:Get("groundRough")))
    end
    local mapID = C_Map and C_Map.GetBestMapForUnit("player")
    local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
    if pos then
        local x, y = pos:GetXY()
        add(("player map %d %s,%s level %s %s"):format(mapID, num(x, 4), num(y, 4), tostring(UnitLevel("player")),
            tostring(UnitFactionGroup("player"))))
    else
        add("player position unknown")
    end
    local plan, entry
    if addon.Panel and addon.Panel.ShownPlan then plan, entry = addon.Panel:ShownPlan() end
    if not plan and addon.Navigation then plan = addon.Navigation:CurrentPlan() end
    if not plan then
        add("no route on show: plan the trip first, then type /mz report")
    else
        add(("route to \"%s\" total %ss steps %d"):format(clean(entry and entry.name or plan.goal), num(plan.cost), #(plan.steps or {})))
        for i, step in ipairs(plan.steps or {}) do add(stepText(i, step)) end
    end
    return table.concat(out, " | ")
end

function Report:Open()
    local ok, text = pcall(self.Text, self)
    if not ok then text = "Mapzeroth report failed: " .. clean(text) end
    addon.LinkPopup:Show(L["REPORT_TITLE"], text, nil, L["REPORT_COPY"])
end
