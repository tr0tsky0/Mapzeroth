-- A continent's ground data holds only the quickest way's plain prices (N.quickest); all of them are an addon of their
-- own, Rough0, loaded for Offroading's Any (tools/navsim/pack.py split). With Some or Little it's never loaded, which
-- keeps about 22 MB out of memory. On Zephras Isle's data.

local NG = addon.NavGround

local function load(...)
    MapzerothNav = nil
    NG:Reset()
    NG:ResetJobs()
    NG.noLoad, NG.faction = true, "Alliance"
    if not loadNavData("ZephrasIsle") or not MapzerothNav[2991].quickest then return nil end
    local full = MapzerothNav["2991r0"]
    MapzerothNav["2991r0"] = nil
    for _, level in ipairs({ ... }) do
        if level == 0 then MapzerothNav["2991r0"] = full else loadNavData("ZephrasIsleRough" .. level) end
    end
    local c = NG:Continent(2991)
    for _, level in ipairs({ ... }) do check(NG:LoadRough(c, level), "level " .. level .. " goes with the data") end
    return c
end

if not load() then
    skip("no Zephras Isle data packed in two (tools/navsim/pack.py 2991)")
    return
end

local function walks(c, mode, tier, rough)
    local out, hubs = {}, NG:Hubs(c)
    local o = { level = 20, mode = mode, faction = "Alliance", drops = { tier = tier }, rough = rough }
    for i = 1, #hubs do
        for j = 1, #hubs do
            if i ~= j then
                local r = NG:Route(c, { hubs[i][2], hubs[i][3] }, { hubs[j][2], hubs[j][3] }, o)
                out[#out + 1] = r.status .. (r.cost and (" %.4f"):format(r.cost) or "")
            end
        end
    end
    local prices = NG:HubPrices(c, 20, mode, "Alliance", o.drops, rough)
    check(prices, "hub prices for " .. mode)
    for h = 0, #prices do
        for t = 0, #hubs do out[#out + 1] = tostring(prices[h][t]) end
    end
    return table.concat(out, ",")
end

local function size(s) return type(s) == "string" and #s or s.bytes end       -- kept compressed or not

local want = {}
local full = load(0)
for _, mode in ipairs({ "fastest", "safest" }) do
    for tier = 0, 2 do want[mode .. tier] = walks(full, mode, tier, 0) end
end
check(want.fastest0 ~= want.safest0, "the two modes differ here")

-- Some: the quickest way is priced as from the whole data, every drop tier, without it loaded.
local some = load(1)
check(not some.rough[0], "the rest of the plain prices aren't loaded")
for tier = 0, 2 do
    check(walks(some, "fastest", tier, 0) == want["fastest" .. tier], "the quickest way's prices are all there, drop tier " .. tier)
end
check(size(some.fac.A.cpool) < size(full.rough[0].fac.A.cpool), "and there's less of them")

-- The setting changed to Any: its prices load, and every mode is as from the whole data.
MapzerothNav = nil
loadNavData("ZephrasIsle")
check(NG:LoadRough(some, 0), "Any's prices load beside the others")
for key, w in pairs(want) do check(walks(some, key:sub(1, -2), tonumber(key:sub(-1)), 0) == w, "Any: " .. key) end

check(some.fac.A.cpool == some.rough[0].fac.A.cpool, "the quickest way's aren't kept twice")

-- Neither a level's addon nor Any's there (turned off): the quickest way, not none at all.
local bare = load()
check(walks(bare, "safest", 1, 1) == want.fastest1, "no other prices: the quickest way")
MapzerothNav = nil
NG:Reset()
