-- A walk with no line says why (NavGround:LineProblem): its ground data isn't there, or no way was found. Needs no
-- ground data: the missing addon is really missing, and the way not found is a stand-in's answer.
local NG = addon.NavGround
useTestDistances()
addon.World:Build()
addon.Options:Set("groundRouter", true)
NG:Reset()
NG:ResetJobs()
NG.noLoad, NG.faction = true, "Alliance"

local told = 0
local realPanel = addon.Panel.LinesFailed
addon.Panel.LinesFailed = function() told = told + 1 end

local function spot(id, x) return { id = id, world = { continent = 1, x = x, y = 0 } } end
local function walk(yards) return { method = "walk", text = "Walk", path = { spot("A", 0), spot("B", yards) } } end

-- Not known to be missing until its load has been tried.
local step = walk(500)
check(NG:LineProblem(step) == nil, "nothing to say while the line may still come")
NG:StepLine(step, { level = 10, faction = "Alliance" })
NG:Drain()
local why, title = NG:LineProblem(step)
check(why == "missing" and title == NG:DataAddon(1), "the continent's data isn't there: " .. tostring(why) .. " " .. tostring(title))
check(told == 1, "and the panel is told once")
C_AddOns = C_AddOns or {}
local realMeta = C_AddOns.GetAddOnMetadata
C_AddOns.GetAddOnMetadata = function(name, field) return field == "Title" and name == NG:DataAddon(1) and "Ground data" or nil end
check(select(2, NG:LineProblem(step)) == "Ground data", "turned off, the addon goes by its title in the AddOns list")
C_AddOns.GetAddOnMetadata = realMeta
check(NG:LineProblem(walk(30)) == nil, "a walk of 30 yd: straight there will do")
check(NG:LineProblem({ method = "taxi", path = step.path }) == nil, "only walks")
check(NG:LineProblem({ method = "walk", path = { { id = "A", world = { continent = 530, x = 0, y = 0 } },
    { id = "B", world = { continent = 530, x = 500, y = 0 } } } }) == nil, "nor anywhere that never had ground data")

-- The data is there, but there's no way between the walk's ends.
NG:Reset()
NG:ResetJobs()
told = 0
local realEnsure, realRoute = NG.Ensure, NG.Route
local fake = { instance = 1, fac = { A = {} }, hubIndex = {}, zones = {}, rough = {}, N = {}, ncfg = 4 }
NG.Ensure = function() return fake end
NG.Route = function() return { status = "noroute" } end
step = walk(500)
NG:StepLine(step, { level = 10, faction = "Alliance" })
NG:Drain()
check(NG:LineProblem(step) == "noline" and told == 1, "no way found: " .. tostring(NG:LineProblem(step)) .. " " .. told)
step.ground.interim = {}
check(NG:LineProblem(step) == nil, "but not while the last line to the same end stands in for it")
step.ground.interim = nil

-- The words: the navigator's are short, one line beside the arrow.
for _, key in ipairs({ "ROUTE_GROUND_MISSING", "ROUTE_NO_LINE", "NAV_NO_GROUND", "NAV_NO_LINE" }) do
    check(addon.L[key] ~= key, key .. " has words")
end

NG.Ensure, NG.Route, addon.Panel.LinesFailed = realEnsure, realRoute, realPanel
NG:Reset()
NG:ResetJobs()
addon.Options:Set("groundRouter", false)
