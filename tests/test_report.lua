-- /mz report (Report.lua): one line with the route on show, the walk's nodes and its ground line, nothing personal.
local Report = addon.Report
check(Report ~= nil, "Report exists")

local text = Report:Text()
check(text:find("Mapzeroth report:", 1, true), "starts with the header: " .. text)
check(text:find("no route on show", 1, true), "no plan: says so")

local points = {}
for i = 1, 400 do points[i] = { -9000 + i, 100 + i * 0.5, 10 } end
local plan = {
    cost = 245, goal = "Goldshire",
    steps = {
        { method = "walk", name = "Goldshire", seconds = 120, yards = 410, mapID = 37,
          path = { { mapID = 37, x = 0.41, y = 0.55 }, { mapID = 37, x = 0.42, y = 0.56 } },
          ground = { done = true, points = points, yards = 405, cost = 410 } },
        { method = "taxi", name = "Stormwind", seconds = 125 },
    },
}
local oldShown = addon.Panel.ShownPlan
addon.Panel.ShownPlan = function() return plan, { name = "Goldshire" } end
text = Report:Text()
check(text:find('route to "Goldshire" total 245s steps 2', 1, true), "route line: " .. text)
check(text:find("1 walk", 1, true) and text:find("2 taxi", 1, true), "both steps")
check(text:find("nodes[2 map 37] 0.41,0.55;0.42,0.56", 1, true), "walk nodes in map units: " .. text)
check(text:find("ground[done 400 pts", 1, true), "ground line counted")
local _, semis = text:match("ground%[done 400 pts[^%]]*%] ([^ ]*)"):gsub(";", ";")
check(semis <= 125, "the ground line is thinned to about 120 points, got " .. semis)
check(not text:find("\n"), "one line")
addon.Panel.ShownPlan = oldShown
