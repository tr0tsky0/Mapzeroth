local addonName, addon = ...

-- The ground router (Forever only; Stage 3 of the navmesh routing spec): walks searched on ground derived from the
-- client's navmesh, from any point to any point, ported from tools/navsim/router.py. Its data is a LoadOnDemand addon
-- per continent (<this addon's folder>_Nav<Continent>, written by tools/navsim/pack.py, whose docstring gives the
-- layout): packed strings read in place, never a Lua table per vertex or polygon. Only the player's faction's prices
-- are kept once loaded.
--
-- A query: locate both ends on a polygon; attach each to its region's vertices (string-pulled walks through the
-- region's polygons, priced by class); search the region graph with the cell and zone overlays (customizable route
-- planning) and the end tables; unpack the overlay hops into region edges; then draw: each stretch between jumps
-- (drops, lifts, doors) searched again over the fine polygons of the regions crossed, funnelled (Detour's
-- findStraightPath), with priced raycast shortcuts. Costs are yards priced by the road preference each zone's band
-- gives (the level-aware ground costs), so the cost is the search's, and the line drawn is what was priced.
--
-- Everything can run inside a coroutine: NavGround.Tick() yields once the frame's budget (BUDGET_MS) is spent.
-- NavGround:RouteAsync runs a query over frames; the plain calls run it at once (tests, small queries).

local NavGround = {}
addon.NavGround = NavGround

local sbyte, floor, sqrt, abs, huge = string.byte, math.floor, math.sqrt, math.abs, math.huge
local tinsert = table.insert
local min, max, ceil = math.min, math.max, math.ceil

NavGround.BUDGET_MS = 4           -- ms of work a frame, sliced (a slice may run a little past it: under 5)
NavGround.BUDGET_MAP_MS = 8       -- with the world map open and out of combat: the player is looking at the line coming
NavGround.IDLE_TRIM = 30          -- s with no job before the decoded regions are dropped (a re-plan soon after reuses them)
NavGround.SNAP = { 5, 10 }        -- yd: an end's polygon within this, nearest first
NavGround.FAR_SNAP = 40           -- yd: else this far, flagged "far"
NavGround.RUN = 7                 -- yd a second on foot (router.RUN): the time of a line
NavGround.SHORTCUT = 20           -- yd: fixed edges saving more ground than this are waypoints of the A* bound
NavGround.RING = 0                -- regions' neighbours added around a stretch when drawing (Stage 3b: 2 cost twice the time for 1% better lines)
NavGround.HWEIGHT = 8             -- A* weight of the drawing search
NavGround.GUIDE = true            -- the drawing search heads along the coarse route (dsearch's guide), not at its end
NavGround.WINDOW = 200            -- corners ahead a raycast shortcut may reach
NavGround.RESCAN = 8              -- a second shortcut pass over the drawn line's own corners: this many ahead, from the far one back (0: none)
NavGround.STRIDE = 0              -- corners between far shortcuts tried after galloping (0: none; Stage 3b: 16 cost 65% more time for 0.4%)
NavGround.REGION_BYTES = 10 * 1024 * 1024   -- decoded regions kept up to about this much memory (least recently used
                                            -- go first), and none once no job is left (Trim)
NavGround.QUERY_BYTES = 20 * 1024 * 1024    -- ... but a query keeps what it decoded (Evict) only up to this much
NavGround.BLOCK_BYTES = 3 * 1024 * 1024     -- unpacked blocks of the strings kept compressed, at most (none once idle)
NavGround.REGION_BYTE_SCALE = 2.05 -- the estimate against collectgarbage: 3,001 Eastern Kingdoms regions held 35.9 MB
                                   -- where 1.64 said 28.8 (flat arrays, 2026-12-15)

local CONTINENTS = { [0] = "EasternKingdoms", [1] = "Kalimdor", [2991] = "ZephrasIsle" }
NavGround.CONTINENTS = CONTINENTS
local C_SWIM, C_ROAD, C_HOST_A, C_HOST_H = 1, 2, 4, 8
local C_UP = 16                   -- in class yards: the uphill yards over rough ground, on top of each polygon's own class
                                  -- (only with an offroading level's data loaded: LoadRough)
local KIND_CUT = 9
local NONE24, NONE32 = 16777215, 4294967295

-- ------------------------------------------------------------------------------------------------ frame slicing

local clock = debugprofilestop or function() return os.clock() * 1000 end
local sliceStart, slicing = 0, false
local sliceBudget = 4
local work, nextCheck = 0, 0
local CHECK = 2                   -- Tick()s between looks at the clock

-- Called often from the hot loops: inside a sliced run, yields when the frame's budget is spent.
-- Phase times of the current query (ms), for profiling: NavGround.lastStats gets them.
local phase = {}
local function addPhase(k, t) phase[k] = (phase[k] or 0) + (clock() - t) end

-- CPU work per phase of a query (search, unpack, draw), as /mzr ground reports it: the ms of work summed over the
-- frames it was sliced across (wall time includes the frames between), how many frames it did work in, and its largest
-- single frame's share. sliceId counts the frames (step's resumes).
local cpu, cpuPhase, segStart, sliceId = {}, nil, 0, 0
local function charge()
    local t = clock()
    if cpuPhase then
        local d = t - segStart
        local e = cpu[cpuPhase]
        if not e then
            e = { ms = 0, frames = 0, max = 0, cur = 0, slice = -1 }
            cpu[cpuPhase] = e
        end
        e.ms = e.ms + d
        if e.slice ~= sliceId then e.slice, e.frames, e.cur = sliceId, e.frames + 1, 0 end
        e.cur = e.cur + d
        if e.cur > e.max then e.max = e.cur end
    end
    segStart = t
end
local function setPhase(name)
    charge()
    cpuPhase = name
end

local function Tick()
    work = work + 1
    if slicing and work >= nextCheck then
        nextCheck = work + CHECK
        if NavGround.sliceProbe then NavGround.sliceProbe() end
        if clock() - sliceStart > sliceBudget then
            charge()
            coroutine.yield()
            segStart = clock()
        end
    end
end
NavGround.Tick = Tick

-- ------------------------------------------------------------------------------------------------ bytes

local function U16(s, o) local a, b = sbyte(s, o + 1, o + 2); return a + b * 256 end
local function U24(s, o) local a, b, c = sbyte(s, o + 1, o + 3); return a + b * 256 + c * 65536 end
local function U32(s, o) local a, b, c, d = sbyte(s, o + 1, o + 4); return a + b * 256 + c * 65536 + d * 16777216 end
local function I24(s, o)
    local v = U24(s, o)
    if v >= 8388608 then v = v - 16777216 end
    return v
end
local function I16(s, o)
    local v = U16(s, o)
    if v >= 32768 then v = v - 65536 end
    return v
end

-- ------------------------------------------------------------------------------------------------ the heap

-- A binary min-heap of (k1, k2, v), ordered by k1, then k2, then v (router.py's heapq tuples and navbridge's
-- priority queues break ties the same way).
local Heap = {}
Heap.__index = Heap
local function newHeap() return setmetatable({ n = 0, a = {}, b = {}, v = {} }, Heap) end

function Heap:push(k1, k2, v)
    local A, B, Vv = self.a, self.b, self.v
    local n = self.n + 1
    self.n = n
    while n > 1 do
        local p = (n - n % 2) / 2
        local pa, pb, pv = A[p], B[p], Vv[p]
        if pa < k1 or (pa == k1 and (pb < k2 or (pb == k2 and pv <= v))) then break end
        A[n], B[n], Vv[n] = pa, pb, pv
        n = p
    end
    A[n], B[n], Vv[n] = k1, k2, v
end

function Heap:pop()
    local n = self.n
    if n == 0 then return nil end
    local A, B, Vv = self.a, self.b, self.v
    local r1, r2, rv = A[1], B[1], Vv[1]
    local k1, k2, v = A[n], B[n], Vv[n]
    A[n], B[n], Vv[n] = nil, nil, nil
    n = n - 1
    self.n = n
    if n > 0 then
        local i = 1
        while true do
            local l = i * 2
            if l > n then break end
            local c = l
            local r = l + 1
            if r <= n then
                local la, lb, ra, rb = A[l], B[l], A[r], B[r]
                if ra < la or (ra == la and (rb < lb or (rb == lb and Vv[r] < Vv[l]))) then c = r end
            end
            local ca, cb, cv = A[c], B[c], Vv[c]
            if k1 < ca or (k1 == ca and (k2 < cb or (k2 == cb and v <= cv))) then break end
            A[i], B[i], Vv[i] = ca, cb, cv
            i = c
        end
        A[i], B[i], Vv[i] = k1, k2, v
    end
    return r1, r2, rv
end

-- ------------------------------------------------------------------------------------------------ compressed strings

-- The biggest strings stay compressed in memory (tools/navsim/pack.py Blocks): { size = bytes a block holds, bytes = of
-- them all, and each block }, unpacked one at a time by the client. Measured in game: 0.09 ms for 16 KB, 0.2 for 64
-- (Shaun's /mzr ground unpack, 2027-01-01). The blocks last used are kept: two generations of half BLOCK_BYTES each, a
-- block used again moving to the younger and the older going when that's full.
local young, old, youngBytes, lastId = {}, {}, 0, 0
NavGround.blockStats = { unpacked = 0, ms = 0 }

local function block(z, b)
    if not z.id then
        lastId = lastId + 1
        z.id = lastId * 65536
    end
    local key = z.id + b
    local s = young[key]
    if s then return s end
    s = old[key]
    if not s then
        local t = clock()
        s = C_EncodingUtil.DecompressString(z[b + 1])
        if not s then error("NavGround: a block of the ground data doesn't unpack") end
        local st = NavGround.blockStats
        st.unpacked, st.ms = st.unpacked + 1, st.ms + clock() - t
    end
    if youngBytes + #s > NavGround.BLOCK_BYTES / 2 then old, young, youngBytes = young, {}, 0 end
    young[key], youngBytes = s, youngBytes + #s
    return s
end

local function dropBlocks() young, old, youngBytes = {}, {}, 0 end

-- Bytes from .. to - 1 (0-based) of a string, compressed or plain: a string holding them, and where they start in it.
local function piece(z, from, to)
    if type(z) == "string" then return z, from end
    local size = z.size
    local b = floor(from / size)
    local o = from - b * size
    if o + to - from <= size then return block(z, b), o end
    local parts = { block(z, b):sub(o + 1) }
    local last = floor((to - 1) / size)
    for i = b + 1, last do
        parts[#parts + 1] = i < last and block(z, i) or block(z, i):sub(1, to - i * size)
    end
    return table.concat(parts), 0
end
NavGround.Piece = piece           -- tests

-- ------------------------------------------------------------------------------------------------ data

local continents = {}
NavGround.loaded = continents

local function factionLetter(faction)
    if faction == "Horde" or faction == "H" then return "H" end
    return "A"
end

-- The faction whose prices are kept: the player's (tests set NavGround.faction, and keepFactions to keep both).
local function ownFaction()
    if NavGround.faction then return factionLetter(NavGround.faction) end
    return factionLetter(UnitFactionGroup and UnitFactionGroup("player"))
end

local FACTION_KEYS = { "ep", "cix", "cpool", "zix", "zpool", "et", "etpool", "rt", "rtpool", "hp" }

-- The data addon's name for a continent: the release folder's or the dev junction's, after this addon's own.
function NavGround:DataAddon(instance)
    local name = CONTINENTS[instance]
    return name and (addonName .. "_Nav" .. name)
end

-- Loads a LoadOnDemand addon by name; returns the ms it took (one frame: it can't be sliced).
local function loadAddon(name)
    local load = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
    local t = clock()
    if name and load then pcall(load, name) end
    return clock() - t
end

-- Whether a continent's prices for an offroading level are as loaded as they'll be (not there counts: c.rough false).
local function roughReady(c, rough)
    return c.rough[rough] ~= nil or (rough == 0 and not c.N.quickest)
end

-- Offroading (the groundRough option): how much climbing of steep ground a walk may take. Going down it or along it
-- counts for nothing: a way down is just walked or jumped (Shaun, 2026-12-21). Each level but "any" has its own
-- LoadOnDemand addon per continent (<data addon>Rough<level>, tools/navsim/roughpack.py): the edge prices, overlays and
-- hub tables with uphill yards priced up, so a search costs what it does without. c.rough[level] is its data:
-- { mult = a straight uphill yard's price multiplied by, fac = as c.fac }, or false when there's none to load.
-- "any" has one too, Rough0, with all the plain prices: the continent's own addon holds only the quickest way's (N.quickest,
-- band 0), which the other levels time walks against (quickestOpts). Packs from before 2027 have them all in the one.
-- c.up: a byte per polygon, 0 or 1 + the way uphill in 255ths of a turn (rough.py).
NavGround.ROUGH_SETTING = { any = 0, some = 1, little = 2 }

function NavGround:LoadRough(c, level)
    if roughReady(c, level) then return c.rough[level] end
    c.rough[level] = false
    local key = c.instance .. "r" .. level
    if not (MapzerothNav and MapzerothNav[key]) and not self.noLoad then
        self.loadMs[key] = loadAddon(self:DataAddon(c.instance) .. "Rough" .. level)
    end
    local N = MapzerothNav and MapzerothNav[key]
    if not (N and N.loaded) then return false end
    MapzerothNav[key] = nil
    if N.base ~= c.N.hash then return false end         -- made for other ground data: its edges aren't these
    local fac = {}
    for f in pairs(c.fac) do
        fac[f] = { ep = N["ep_" .. f] or c.fac[f].ep, cix = N["cix_" .. f], cpool = N["cpool_" .. f], zix = N["zix_" .. f],
                   zpool = N["zpool_" .. f], hp = N["hp_" .. f] }
    end
    c.up = c.up or N.up
    c.rough[level] = { mult = N.rough, fac = fac }
    if level == 0 then c.fac = fac end          -- the quickest way's are in there too: the copies go
    return c.rough[level]
end

-- The prices a query reads: its offroading level's when they're loaded, else the plain ones. Returns the strings, the
-- level they are, a straight uphill yard's price, and the mode to ask in: with neither loaded, only the quickest way's are
-- there.
local function pricesOf(c, f, rough, mode)
    local r = c.rough[rough or 0]
    if r and r.fac[f] then return r.fac[f], rough or 0, r.mult, mode end
    r = c.rough[0]
    if r and r.fac[f] then return r.fac[f], 0, 1, mode end
    return c.fac[f], 0, 1, c.N.quickest and "fastest" or mode
end

-- The continent's data, loading its addon on first use. nil when it isn't there (not installed, another client).
function NavGround:Continent(instance)
    local c = continents[instance]
    if c then return c end
    local N = MapzerothNav and MapzerothNav[instance]
    if not (N and N.loaded) and not self.noLoad then
        NavGround.loadMs[instance] = loadAddon(self:DataAddon(instance))
        N = MapzerothNav and MapzerothNav[instance]
    end
    if not (N and N.loaded and N.version == 1) then return nil end
    MapzerothNav[instance] = nil
    c = { N = N, instance = instance, scale = N.scale, rcache = {}, p2r = {}, rcount = 0, prices = {}, rough = {} }
    -- Each faction's strings, and only the player's kept (the other's are left for the collector).
    local keep = ownFaction()
    c.fac = {}
    for _, f in ipairs({ "A", "H" }) do
        if f == keep or self.keepFactions then
            local t = {}
            for _, k in ipairs(FACTION_KEYS) do t[k] = N[k .. "_" .. f] end
            c.fac[f] = t
        end
        for _, k in ipairs(FACTION_KEYS) do N[k .. "_" .. f] = nil end
    end
    c.faction = keep
    c.zones = N.zones
    c.zoneIndex = {}
    for i, m in ipairs(N.zones) do c.zoneIndex[m] = i - 1 end
    c.hubIndex = {}
    for i, id in ipairs(N.hubs or {}) do c.hubIndex[id] = i - 1 end
    c.V, c.E, c.R, c.C = N.V, N.E, N.R, N.C
    c.cn, c.zn = N.cn, N.zn
    c.off = N.offroad
    -- Drop tiers: overlays per configuration (band + 4 x tier), and the drops taller than a safe one (dt: [edge u32]
    -- [tier u8]), which a query whose zone takes a lower tier leaves out. Packs from before them: 4, none.
    c.ncfg = N.ncfg or 4
    c.dropTier = {}
    if c.ncfg > 4 and N.dt then
        for k = 0, #N.dt / 5 - 1 do c.dropTier[U32(N.dt, k * 5)] = sbyte(N.dt, k * 5 + 5) end
    end
    -- A* waypoints: fixed edges (drops, lifts, doors, transitions) that cover more ground than they cost. Packed (va:
    -- [ax i24][ay i24][bx i24][by i24][fix u24]), or found here in packs from before Stage 3b.
    c.viaA, c.viaB, c.viaC = {}, {}, {}
    if N.va then
        local va, sc = N.va, c.scale
        for k = 0, #va / 15 - 1 do
            local o = k * 15
            c.viaA[k + 1] = { I24(va, o) / sc, I24(va, o + 3) / sc }
            c.viaB[k + 1] = { I24(va, o + 6) / sc, I24(va, o + 9) / sc }
            c.viaC[k + 1] = U24(va, o + 12) / sc
        end
    end
    local ed, es = N.ed, N.es
    if N.va then es = nil end
    local epA = (c.fac.A or c.fac.H).ep
    for u = 0, es and c.V - 1 or -1 do
        local j0, j1 = U32(es, u * 4), U32(es, u * 4 + 4)
        for j = j0, j1 - 1 do
            local kind = sbyte(ed, j * 4 + 4)
            if kind >= 1 and kind <= 4 then
                local v = U24(ed, j * 4)
                local ux, uy = NavGround.VertexXY(c, u)
                local vx, vy = NavGround.VertexXY(c, v)
                local span = sqrt((ux - vx) ^ 2 + (uy - vy) ^ 2)
                local fix = U16(epA, j * 4) / c.scale
                if span - fix > NavGround.SHORTCUT then
                    local n = #c.viaA + 1
                    c.viaA[n], c.viaB[n], c.viaC[n] = { ux, uy }, { vx, vy }, fix
                end
            end
        end
        Tick()
    end
    continents[instance] = c
    if MapzerothNav[instance .. "r0"] then self:LoadRough(c, 0) end       -- handed in with it (tests, tools)
    return c
end

-- For tests: forget loaded continents (their data must be handed in again).
NavGround.loadMs = {}       -- each continent's LoadAddOn, ms (/mzr ground draw)
local loadFailed = {}       -- continents whose data didn't load: not asked for again (each draw would ask)
function NavGround:Reset()
    for k in pairs(continents) do continents[k] = nil end
    for k in pairs(loadFailed) do loadFailed[k] = nil end
end
NavGround.continents = continents    -- tests

-- ------------------------------------------------------------------------------------------------ vertices and edges

local VI = 21    -- vi record size

function NavGround.VertexXY(c, v)
    local s, o, sc = c.N.vx, v * 8, c.scale
    return I24(s, o) / sc, I24(s, o + 3) / sc, I16(s, o + 6) / sc
end
local VertexXY = NavGround.VertexXY

local function vCell(c, v) return U16(c.N.vi, v * VI) end
local function vZone(c, v) return sbyte(c.N.vi, v * VI + 3) end
local function vReg(c, v) return U24(c.N.vi, v * VI + 3), U24(c.N.vi, v * VI + 6) end
local function vPoly(c, v) return U24(c.N.vi, v * VI + 9), U24(c.N.vi, v * VI + 12) end
local function vLocal(c, v) return U16(c.N.vi, v * VI + 15) end
local function vIx(c, v, level)
    local i = U16(c.N.vi, v * VI + (level == "c" and 17 or 19))
    if i == 65535 then return -1 end
    return i
end
local function vGroup(c, v, level)
    if level == "c" then return vCell(c, v) end
    return vZone(c, v)
end

local function edgeRange(c, u) return U32(c.N.es, u * 4), U32(c.N.es, u * 4 + 4) end
local function edgeDst(c, j) return U24(c.N.ed, j * 4) end
local function edgeKind(c, j) return sbyte(c.N.ed, j * 4 + 4) end

-- The query's price of edge j: a + OFFROAD[band] * b, in the band of the edge's zone (ez).
local function edgePrice(q, j, u)
    local t = q.c.dropTier[j]
    if t and t > q.tierOf[sbyte(q.ez, j + 1)] then return huge end     -- a drop taller than the zone's tier
    local s = q.ep
    local a1, a2, b1, b2 = sbyte(s, j * 4 + 1, j * 4 + 4)
    return ((a1 + a2 * 256) + q.offOf[sbyte(q.ez, j + 1)] * (b1 + b2 * 256)) / q.c.scale
end

-- ------------------------------------------------------------------------------------------------ regions and polygons

local function regionZone(c, r) return sbyte(c.N.rz, r + 1) end
local function regionCell(c, r) return U16(c.N.rc, r * 2) end
local function regionFirst(c, r) return U24(c.N.rp, r * 3) end

-- The region of a polygon (binary search over rp).
local function polyRegion(c, p)
    local rp = c.N.rp
    local lo, hi = 0, c.R - 1
    while lo < hi do
        local mid = (lo + hi + 1 - (lo + hi + 1) % 2) / 2
        if U24(rp, mid * 3) <= p then lo = mid else hi = mid - 1 end
    end
    return lo
end

-- The decoded regions' least recently used go first: each region is stamped with the query that last read it.
local useTick = 0

-- Drops decoded regions, least recently used first, until their estimated bytes are under `target`.
-- hard: the running query's regions go too (it holds more than QUERY_BYTES), the oldest-decoded of them first. Left
-- with nothing more to drop for this query, c.evictHeld stops the next decodes asking again (each would sort the cache).
function NavGround.UseTick() return useTick end      -- tests

function NavGround.Evict(c, target, hard)
    local list = {}
    for _, R in pairs(c.rcache) do list[#list + 1] = R end
    table.sort(list, function(a, b)
        if a.used ~= b.used then return a.used < b.used end
        return (a.seq or 0) < (b.seq or 0)
    end)
    local p2r = c.p2r
    for _, R in ipairs(list) do
        -- the query running now keeps what it decoded (dropped, a long walk's drawing decoded each region two or three
        -- times: 794 decodes of 342 regions, Mount Hyjal); it's dropped when idle (Trim) or by the next query
        if c.rbytes <= target then break end
        if R.used >= useTick and not hard then
            c.evictHeld = useTick
            break
        end
        c.rcache[R.r] = nil
        c.rbytes = c.rbytes - R.bytes
        c.rcount = c.rcount - 1
        for i = 0, R.np - 1 do
            local p = R.p0 + i
            local B = p2r[(p - p % 256) / 256]
            if B and B[p % 256] == R then B[p % 256] = nil end
        end
    end
end

-- Every continent's decoded regions dropped (no job left to read them: NavGround's runs call it when the last ends).
function NavGround:Trim()
    for _, c in pairs(continents) do
        c.rcache, c.p2r, c.rcount, c.rbytes = {}, {}, 0, 0
    end
    dropBlocks()
end

-- A region's polygons, decoded: { p0, np, x, y, z (corner coordinates), pc[i] = class, cv (every polygon's corners,
-- in turn; polygon i's are cv[co[i] + 1 .. co[i + 1]]), ls (every polygon's links, 2 numbers each: the neighbour,
-- then flags + 256 * bmin + 65536 * bmax, the flags byte as packed (its low 3 bits the edge); polygon i's are links
-- lo[i] .. lo[i + 1] - 1, link k at ls[k * 2 + 1], ls[k * 2 + 2]) }, polygon p = p0 + i - 1.
local function region(c, r)
    local R = c.rcache[r]
    if R then return R end
    local tdec = clock()
    local o = U32(c.N.ro, r * 4)
    local o1 = U32(c.N.ro, r * 4 + 4)
    R = { r = r, p0 = regionFirst(c, r), np = 0, x = {}, y = {}, z = {}, cv = {}, co = { 0 }, pc = {}, ls = {},
        lo = { 0 }, cen = {}, px = {}, py = {}, pz = {} }
    if o1 > o then
        local sc = c.scale
        local fine
        fine, o = piece(c.N.fine, o, o1)
        local nc, np = U16(fine, o), U16(fine, o + 2)
        local x0, y0, z0 = I24(fine, o + 4), I24(fine, o + 7), I16(fine, o + 10)
        o = o + 12
        local X, Y, Z = R.x, R.y, R.z
        for i = 1, nc do
            local a1, a2, b1, b2, c1, c2 = sbyte(fine, o + 1, o + 6)
            X[i] = (x0 + a1 + a2 * 256) / sc
            Y[i] = (y0 + b1 + b2 * 256) / sc
            Z[i] = (z0 + c1 + c2 * 256) / sc
            o = o + 6
            if i % 32 == 0 then Tick() end
        end
        local wide = nc >= 256
        R.np = np
        local est = 400 + nc * 48
        -- flat: a polygon's corners and links in one array each for the region, not a table per polygon (half the
        -- garbage a drawn line made, 2026-12-15)
        local CV, CO, LS, LO, PC = R.cv, R.co, R.ls, R.lo, R.pc
        local nco, nlk = 0, 0
        for i = 1, np do
            local h = sbyte(fine, o + 1)
            o = o + 1
            local nv = h % 8
            PC[i] = (h - nv) / 8
            if wide then
                for k = 1, nv do
                    CV[nco + k] = U16(fine, o) + 1
                    o = o + 2
                end
            else
                for k = 1, nv do CV[nco + k] = sbyte(fine, o + k) + 1 end
                o = o + nv
            end
            nco = nco + nv
            CO[i + 1] = nco
            local nl = sbyte(fine, o + 1)
            o = o + 1
            for k = 0, nl - 1 do
                local fl, n1, n2, n3 = sbyte(fine, o + 1, o + 4)
                local nb = n1 + n2 * 256 + n3 * 65536
                o = o + 4
                local bmin, bmax = 0, 0
                if fl >= 32 then
                    bmin, bmax = sbyte(fine, o + 1, o + 2)
                    o = o + 2
                end
                local b = (nlk + k) * 2
                LS[b + 1], LS[b + 2] = nb, fl + 256 * bmin + 65536 * bmax
            end
            nlk = nlk + nl
            LO[i + 1] = nlk
            est = est + 16 + (nv + 2 * nl) * 16
            Tick()
        end
        R.bytes = est * NavGround.REGION_BYTE_SCALE
    else
        R.bytes = 400
    end
    R.used = useTick
    c.rcount = c.rcount + 1
    c.rbytes = (c.rbytes or 0) + R.bytes
    c.rcache[r] = R
    c.rseq = (c.rseq or 0) + 1
    R.seq = c.rseq
    if c.rbytes > NavGround.QUERY_BYTES then
        NavGround.Evict(c, NavGround.QUERY_BYTES * 0.75, true)
    elseif c.rbytes > NavGround.REGION_BYTES and c.evictHeld ~= useTick then
        NavGround.Evict(c, NavGround.REGION_BYTES * 0.75)
    end
    -- polygon -> region, in tables of 256 polygons: one table of a million entries would be marked by the garbage
    -- collector in one go (Lua 5.1 traverses a table atomically), a frame's worth of time on its own
    local p2r, p0 = c.p2r, R.p0
    for i = 0, R.np - 1 do
        local p = p0 + i
        local k = (p - p % 256) / 256
        local B = p2r[k]
        if not B then
            B = {}
            p2r[k] = B
        end
        B[p % 256] = R
        if i % 64 == 63 then Tick() end
    end
    phase.decodeMs = (phase.decodeMs or 0) + (clock() - tdec)
    phase.decoded = (phase.decoded or 0) + 1
    Tick()
    return R
end
NavGround.Region = region

-- Polygon p's region record and local index.
local function poly(c, p)
    local B = c.p2r[(p - p % 256) / 256]
    local R = B and B[p % 256]
    if not R then R = region(c, polyRegion(c, p)) end
    R.used = useTick
    return R, p - R.p0 + 1
end

-- Polygon p's corner coordinates: xs, ys, zs arrays, kept with its region (callers only read them).
local function polyVerts(c, p)
    local B = c.p2r[(p - p % 256) / 256]
    local R = B and B[p % 256]
    if not R then R = region(c, polyRegion(c, p)) end
    local i = p - R.p0 + 1
    R.used = useTick
    local xs = R.px[i]
    if xs then return xs, R.py[i], R.pz[i] end
    local c0, CV = R.co[i], R.cv
    local nv = R.co[i + 1] - c0
    local more = (192 + nv * 48) * NavGround.REGION_BYTE_SCALE
    R.bytes = R.bytes + more
    c.rbytes = (c.rbytes or 0) + more
    local ys, zs = {}, {}
    xs = {}
    local X, Y, Z = R.x, R.y, R.z
    for k = 1, nv do
        local v = CV[c0 + k]
        xs[k], ys[k], zs[k] = X[v], Y[v], Z[v]
    end
    R.px[i], R.py[i], R.pz[i] = xs, ys, zs
    return xs, ys, zs
end

-- The region of polygon p, without decoding it.
local function regionOf(c, p)
    local B = c.p2r[(p - p % 256) / 256]
    local R = B and B[p % 256]
    if R then return R.r end
    return polyRegion(c, p)
end

local function polyClass(c, p)
    local R, i = poly(c, p)
    return R.pc[i]
end

local function polyCentre(c, p)
    local R, i = poly(c, p)
    local cen = R.cen[i]
    if not cen then
        local c0, CV = R.co[i], R.cv
        local nv = R.co[i + 1] - c0
        local sx, sy, sz = 0, 0, 0
        for k = 1, nv do
            local v = CV[c0 + k]
            sx, sy, sz = sx + R.x[v], sy + R.y[v], sz + R.z[v]
        end
        cen = { sx / nv, sy / nv, sz / nv }
        R.cen[i] = cen
    end
    return cen
end
NavGround.PolyCentre = polyCentre        -- for tests

-- Polygon p's links: its region's flat list (ls) and the range of its links, k0 .. k1 - 1 (link k: neighbour ls[k * 2 + 1], linkMeta ls[k * 2 + 2]).
local function polyLinks(c, p)
    local R, i = poly(c, p)
    return R.ls, R.lo[i], R.lo[i + 1]
end

-- Polygon i's corners e and e + 1 (0-based, wrapping) in region R: corner indexes into R.x, R.y, R.z.
local function edgeCorners(R, i, e)
    local c0 = R.co[i]
    local nv = R.co[i + 1] - c0
    return R.cv[c0 + e + 1], R.cv[c0 + (e + 1) % nv + 1]
end

-- The portal of link k (0-based) of polygon p, as Detour's getPortalPoints gives it: left, right (x, y, z each).
local function linkPortal(c, p, ls, k)
    local R, i = poly(c, p)
    local e = ls[k * 2 + 2] % 8
    local va, vb = edgeCorners(R, i, e)
    local ax, ay, az, bx, by, bz = R.x[va], R.y[va], R.z[va], R.x[vb], R.y[vb], R.z[vb]
    local fl = ls[k * 2 + 2] % 256
    if fl >= 32 then
        local t0, t1 = floor(ls[k * 2 + 2] / 256) % 256 / 255, floor(ls[k * 2 + 2] / 65536) / 255
        return ax + (bx - ax) * t0, ay + (by - ay) * t0, az + (bz - az) * t0,
            ax + (bx - ax) * t1, ay + (by - ay) * t1, az + (bz - az) * t1
    end
    return ax, ay, az, bx, by, bz
end

-- Detour's getPortalPoints(from, to): the first link of `from` to `to`.
local function portal(c, from, to)
    local ls, k0, k1 = polyLinks(c, from)
    for k = k0, k1 - 1 do
        if ls[k * 2 + 1] == to then return linkPortal(c, from, ls, k) end
    end
    return nil
end

-- The point graph.py prices a polygon pair's portal at (the owner link's): an internal link's first corner (its
-- export has bmin = bmax = 0), a whole tile-border link's middle, a partial one's middle of its part.
local function portalMid(c, p, q)
    for pass = 1, 2 do
        local a, b = p, q
        if pass == 2 then a, b = q, p end
        local ls, k0, k1 = polyLinks(c, a)
        for k = k0, k1 - 1 do
            local fl = ls[k * 2 + 2] % 256
            if ls[k * 2 + 1] == b and fl % 16 >= 8 then
                local R, i = poly(c, a)
                local va, vb = edgeCorners(R, i, ls[k * 2 + 2] % 8)
                local t
                if fl % 32 < 16 then
                    t = 0
                elseif fl >= 32 then
                    t = (floor(ls[k * 2 + 2] / 256) % 256 + floor(ls[k * 2 + 2] / 65536)) / 510
                else
                    t = 0.5
                end
                return R.x[va] + (R.x[vb] - R.x[va]) * t, R.y[va] + (R.y[vb] - R.y[va]) * t,
                    R.z[va] + (R.z[vb] - R.z[va]) * t
            end
        end
    end
    return nil
end

-- ------------------------------------------------------------------------------------------------ prices

local OFF_DEFAULT = { 1.0, 1.67, 2.33, 3.0 }

-- A yard's price of polygon class cls in band b (0-3) for faction f ("A" / "H"): routegraph.class_price.
-- C_UP: what an uphill yard costs on top. mult: a straight uphill yard's price multiplied by (q.mult; nil: 1).
local function classPrice(c, b, f, cls, mult)
    local off = c.off or OFF_DEFAULT
    if cls == C_UP then return ((mult or 1.0) - 1.0) * off[b + 1] end
    local p = (cls % 4 >= 2) and 1.0 or off[b + 1]
    if cls % 2 == 1 then p = p * 1.5 end
    if (f == "A" and cls % 8 >= 4) or (f == "H" and cls >= 8) then p = p * 10.0 end
    return p
end
NavGround.ClassPrice = classPrice

-- The way uphill over each code of c.up: unit vectors.
local UPX, UPY = {}, {}
for k = 1, 255 do
    local a = (k - 1) * 2 * math.pi / 255
    UPX[k], UPY[k] = math.cos(a), math.sin(a)
end

-- The uphill share of a move towards (dx, dy), l yards long, over polygon p: the cosine between them on rough ground,
-- 0 along the slope, down it or on other ground.
local function upShare(c, p, dx, dy, l)
    local k = c.up and sbyte(c.up, p + 1) or 0
    if k == 0 or l < 1e-6 then return 0 end
    local u = (dx * UPX[k] + dy * UPY[k]) / l
    return u > 0 and u or 0
end

-- The price of class yards (cls[0..15], C_UP) in a zone's band.
local function priceOf(q, cls, zone)
    local b = q.bandOf[zone] or 0
    local t = 0
    for k = 0, C_UP do
        local y = cls[k]
        if y and y ~= 0 then t = t + y * classPrice(q.c, b, q.f, k, q.mult) end
    end
    return t
end

-- ------------------------------------------------------------------------------------------------ geometry

-- 2D distance from (x, y) to polygon p (0 inside) and the polygon's height there (graph.Graph.dist2d).
local function dist2d(c, p, x, y)
    local xs, ys, zs = polyVerts(c, p)
    local n = #xs
    local pos, neg = true, true
    for k = 1, n do
        local k2 = k % n + 1
        local cr = (xs[k2] - xs[k]) * (y - ys[k]) - (ys[k2] - ys[k]) * (x - xs[k])
        if cr < 0 then pos = false end
        if cr > 0 then neg = false end
    end
    if pos or neg then
        for k = 2, n - 1 do
            local v0x, v0y = xs[k] - xs[1], ys[k] - ys[1]
            local v1x, v1y = xs[k + 1] - xs[1], ys[k + 1] - ys[1]
            local v2x, v2y = x - xs[1], y - ys[1]
            local den = v0x * v1y - v1x * v0y
            if abs(den) >= 1e-12 then
                local u = (v2x * v1y - v1x * v2y) / den
                local w = (v0x * v2y - v2x * v0y) / den
                if u >= -1e-6 and w >= -1e-6 and u + w <= 1 + 1e-6 then
                    return 0, zs[1] + u * (zs[k] - zs[1]) + w * (zs[k + 1] - zs[1])
                end
            end
        end
        local s = 0
        for k = 1, n do s = s + zs[k] end
        return 0, s / n
    end
    local best, bz, bx, by = huge, 0, x, y
    for k = 1, n do
        local k2 = k % n + 1
        local ax, ay, bx2, by2 = xs[k], ys[k], xs[k2], ys[k2]
        local dx, dy = bx2 - ax, by2 - ay
        local t = ((x - ax) * dx + (y - ay) * dy) / max(dx * dx + dy * dy, 1e-12)
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        local qx, qy = ax + dx * t, ay + dy * t
        local d = sqrt((qx - x) ^ 2 + (qy - y) ^ 2)
        if d < best then best, bz, bx, by = d, zs[k] + (zs[k2] - zs[k]) * t, qx, qy end
    end
    return best, bz, bx, by
end
NavGround.Dist2D = dist2d

-- Detour's dtDistancePtSegSqr2D on world (x, y): squared distance and t.
local function ptSegSqr(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local ex, ey = px - ax, py - ay
    local d = dx * dx + dy * dy
    local t = dx * ex + dy * ey
    if d > 0 then t = t / d end
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    ex, ey = ax + t * dx - px, ay + t * dy - py
    return ex * ex + ey * ey, t
end

-- Detour's closestPointOnPolyBoundary: the point itself when inside the polygon (2D), else the nearest point on its edges.
local function closestOnPoly(c, p, x, y, z)
    local xs, ys, zs = polyVerts(c, p)
    local n = #xs
    local inside = false
    local dmin, imin, tmin = huge, 1, 0
    local j = n
    for i = 1, n do
        -- even-odd crossing test in Detour's axes (x across world y, z across world x)
        local vix, viz, vjx, vjz = ys[i], xs[i], ys[j], xs[j]
        if ((viz > x) ~= (vjz > x)) and (y < (vjx - vix) * (x - viz) / (vjz - viz) + vix) then inside = not inside end
        local d, t = ptSegSqr(x, y, xs[j], ys[j], xs[i], ys[i])
        if d < dmin then dmin, imin, tmin = d, j, t end
        j = i
    end
    if inside then return x, y, z end
    local a, b = imin, imin % n + 1
    return xs[a] + (xs[b] - xs[a]) * tmin, ys[a] + (ys[b] - ys[a]) * tmin, zs[a] + (zs[b] - zs[a]) * tmin
end

-- Detour's dtTriArea2D in its axes (x = world y, z = world x).
local function triArea(ax, ay, bx, by, cx, cy)
    return (cy - ay) * (bx - ax) - (by - ay) * (cx - ax)
end

local EQ = (1 / 16384) ^ 2
local function vequal(ax, ay, az, bx, by, bz)
    return (ax - bx) ^ 2 + (ay - by) ^ 2 + (az - bz) ^ 2 < EQ
end

-- Detour's findStraightPath (no crossings) along a polygon corridor (an array of polygons) from point a to point b:
-- points { {x, y, z, poly}, ... } (poly: the polygon the corner leads into, nil at the end), and true when the
-- corridor was followed to its end.
local function straight(c, cor, ax, ay, az, bx, by, bz)
    local n = #cor
    local sx, sy, sz = closestOnPoly(c, cor[1], ax, ay, az)
    local ex, ey, ez = closestOnPoly(c, cor[n], bx, by, bz)
    local out = {}
    local function append(x, y, z, ref)
        local last = out[#out]
        if last and vequal(last[1], last[2], last[3], x, y, z) then
            last[4] = ref
            return
        end
        out[#out + 1] = { x, y, z, ref }
    end
    append(sx, sy, sz, cor[1])
    local full = true
    if n > 1 then
        local apx, apy, apz = sx, sy, sz
        local lx, ly, lz, rx, ry, rz = sx, sy, sz, sx, sy, sz
        local apexIndex, leftIndex, rightIndex = 1, 1, 1
        local leftRef, rightRef = cor[1], cor[1]
        local i = 1
        while i <= n do
            local plx, ply, plz, prx, pry, prz
            local skip = false
            if i < n then
                plx, ply, plz, prx, pry, prz = portal(c, cor[i], cor[i + 1])
                if not plx then
                    ex, ey, ez = closestOnPoly(c, cor[i], bx, by, bz)
                    full = false
                    break
                end
                if i == 1 and ptSegSqr(apx, apy, plx, ply, prx, pry) < 0.001 ^ 2 then skip = true end
            else
                plx, ply, plz, prx, pry, prz = ex, ey, ez, ex, ey, ez
            end
            local restart = false
            if not skip then
                -- right vertex
                if triArea(apx, apy, rx, ry, prx, pry) <= 0 then
                    if vequal(apx, apy, apz, rx, ry, rz) or triArea(apx, apy, lx, ly, prx, pry) > 0 then
                        rx, ry, rz = prx, pry, prz
                        rightRef = (i < n) and cor[i + 1] or nil
                        rightIndex = i
                    else
                        apx, apy, apz = lx, ly, lz
                        apexIndex = leftIndex
                        append(apx, apy, apz, leftRef)
                        lx, ly, lz, rx, ry, rz = apx, apy, apz, apx, apy, apz
                        leftIndex, rightIndex = apexIndex, apexIndex
                        i = apexIndex
                        restart = true
                    end
                end
                -- left vertex
                if not restart and triArea(apx, apy, lx, ly, plx, ply) >= 0 then
                    if vequal(apx, apy, apz, lx, ly, lz) or triArea(apx, apy, rx, ry, plx, ply) < 0 then
                        lx, ly, lz = plx, ply, plz
                        leftRef = (i < n) and cor[i + 1] or nil
                        leftIndex = i
                    else
                        apx, apy, apz = rx, ry, rz
                        apexIndex = rightIndex
                        append(apx, apy, apz, rightRef)
                        lx, ly, lz, rx, ry, rz = apx, apy, apz, apx, apy, apz
                        leftIndex, rightIndex = apexIndex, apexIndex
                        i = apexIndex
                    end
                end
            end
            i = i + 1
            Tick()
        end
    end
    append(ex, ey, ez, nil)
    return out, full
end
NavGround.Straight = straight

-- Detour's dtIntersectSegmentPoly2D in its axes: tmin, tmax, segMin, segMax (edge indexes 0-based, -1 none), or nil.
local function segPoly(ax, ay, bx, by, xs, ys)
    local EPS = 0.000001
    local tmin, tmax, smin, smax = 0, 1, -1, -1
    local dx, dz = by - ay, bx - ax           -- Detour x = world y, z = world x
    local n = #xs
    local j = n
    for i = 1, n do
        local ex, ez = ys[i] - ys[j], xs[i] - xs[j]
        local fx, fz = ay - ys[j], ax - xs[j]
        local num = ez * fx - ex * fz           -- dtVperp2D(edge, diff) = edge.z * diff.x - edge.x * diff.z
        local den = dz * ex - dx * ez           -- dtVperp2D(dir, edge)
        if abs(den) < EPS then
            if num < 0 then return nil end
        else
            local t = num / den
            if den < 0 then
                if t > tmin then
                    tmin, smin = t, j - 1
                    if tmin > tmax then return nil end
                end
            else
                if t < tmax then
                    tmax, smax = t, j - 1
                    if tmax < tmin then return nil end
                end
            end
        end
        j = i
    end
    return tmin, tmax, smin, smax
end

-- navbridge's clipSeg: the part [t0, t1] of a-b inside the convex polygon (2D), or nil.
local function clipSeg(ax, ay, bx, by, xs, ys)
    local t0, t1 = 0, 1
    local dx, dz = by - ay, bx - ax
    local n = #xs
    local area = 0
    local j = n
    for i = 1, n do
        area = area + ys[j] * xs[i] - ys[i] * xs[j]
        j = i
    end
    local s = area > 0 and 1 or -1
    j = n
    for i = 1, n do
        local px, pz, qx, qz = ys[j], xs[j], ys[i], xs[i]
        local ex, ez = qx - px, qz - pz
        local num = s * (ex * (ax - pz) - ez * (ay - px))
        local den = s * (ex * dz - ez * dx)
        if abs(den) < 1e-9 then
            if num < -1e-4 then return nil end
        else
            local t = -num / den
            if den > 0 then t0 = max(t0, t) else t1 = min(t1, t) end
            if t0 > t1 + 1e-6 then return nil end
        end
        j = i
    end
    return t0, t1
end

-- One step of Detour's raycast: the ray a-b leaves polygon cur by edge smax at tmax; the polygon it goes on into, or
-- nil (a wall).
local function rayNext(c, cur, ax, ay, bx, by, tmax, smax)
    do
        local ls, k0, k1 = polyLinks(c, cur)
        local nxt
        for k = k0, k1 - 1 do
            if ls[k * 2 + 2] % 8 == smax then
                local fl = ls[k * 2 + 2] % 256
                if fl % 32 < 16 or fl < 32 then
                    nxt = ls[k * 2 + 1]
                    break
                end
                -- a partial tile-border link: the hit must fall inside its part of the edge
                local R, i = poly(c, cur)
                local va, vb = edgeCorners(R, i, smax)
                local s0, s1 = floor(ls[k * 2 + 2] / 256) % 256 / 255, floor(ls[k * 2 + 2] / 65536) / 255
                local lx, ly, rx, ry = R.x[va], R.y[va], R.x[vb], R.y[vb]
                local hx, hy = ax + (bx - ax) * tmax, ay + (by - ay) * tmax
                -- Detour compares along the edge's axis (tile borders are axis-aligned)
                local lo, hi, h
                if abs(rx - lx) > abs(ry - ly) then
                    lo, hi, h = lx + (rx - lx) * s0, lx + (rx - lx) * s1, hx
                else
                    lo, hi, h = ly + (ry - ly) * s0, ly + (ry - ly) * s1, hy
                end
                if lo > hi then lo, hi = hi, lo end
                if h >= lo and h <= hi then
                    nxt = ls[k * 2 + 1]
                    break
                end
            end
        end
        return nxt
    end
end

-- Detour's raycast from point a on polygon sp towards b: reached (the ray got to b without leaving the mesh), the
-- polygons visited, and the last polygon.
local function raycast(c, sp, ax, ay, bx, by, maxPath)
    maxPath = maxPath or 1024
    local path = {}
    local cur = sp
    while cur do
        local xs, ys = polyVerts(c, cur)
        local tmin, tmax, smin, smax = segPoly(ax, ay, bx, by, xs, ys)
        if not tmin then return false, path end
        if #path >= maxPath then return false, path end
        path[#path + 1] = cur
        phase.raySteps = (phase.raySteps or 0) + 1
        if smax == -1 then return true, path end
        cur = rayNext(c, cur, ax, ay, bx, by, tmax, smax)
        Tick()
    end
    return false, path
end
NavGround.Raycast = raycast

-- legClasses with a price limit: the ray a-b from sp, its class yards priced as it goes (prices[class]); given up as
-- soon as they pass `limit`. Returns ok, the last polygon, class yards, price (ok false: no way, or too dear).
local function rayPriced(c, sp, a, b, prices, limit, maxPath)
    local ok, path = raycast(c, sp, a[1], a[2], b[1], b[2], maxPath)
    if not ok then return false end
    local ax, ay, bx, by = a[1], a[2], b[1], b[2]
    local L = sqrt((ax - bx) ^ 2 + (ay - by) ^ 2 + (a[3] - b[3]) ^ 2)
    local cls, total = {}, 0
    local dx, dy = bx - ax, by - ay
    local flat = sqrt(dx * dx + dy * dy)
    for k = 1, #path do
        local p = path[k]
        local xs, ys = polyVerts(c, p)
        local t0, t1 = clipSeg(ax, ay, bx, by, xs, ys)
        if t0 then
            local cl = polyClass(c, p)
            local y = (t1 - t0) * L
            cls[cl] = (cls[cl] or 0) + y
            total = total + y * prices[cl]
            local up = upShare(c, p, dx, dy, flat)
            if up > 0 then
                cls[C_UP] = (cls[C_UP] or 0) + y * up
                total = total + y * up * prices[C_UP]
            end
            if total > limit then return false end
        end
        Tick()
    end
    return true, path[#path], cls, total
end

-- The class yards along leg a-b (3D), as navbridge's nb_raycast splits them: each visited polygon's share.
local function legClasses(c, sp, a, b, into)
    local ok, path = raycast(c, sp, a[1], a[2], b[1], b[2])
    if not ok then return false end
    local L = sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
    local dx, dy = b[1] - a[1], b[2] - a[2]
    local flat = sqrt(dx * dx + dy * dy)
    for k = 1, #path do
        local xs, ys = polyVerts(c, path[k])
        local t0, t1 = clipSeg(a[1], a[2], b[1], b[2], xs, ys)
        if t0 then
            local cl = polyClass(c, path[k])
            into[cl] = (into[cl] or 0) + (t1 - t0) * L
            local up = upShare(c, path[k], dx, dy, flat)
            if up > 0 then into[C_UP] = (into[C_UP] or 0) + (t1 - t0) * L * up end
        end
        Tick()
    end
    return true, path[#path]
end

-- The polygons a corner lies in (2D, within 0.05 yd): polygon p and those of its neighbours under the point.
local function ends(c, p, x, y)
    local set = { [p] = true }
    local ls, k0, k1 = polyLinks(c, p)
    for k = k0, k1 - 1 do
        local nb = ls[k * 2 + 1]
        if dist2d(c, nb, x, y) < 0.05 then set[nb] = true end
    end
    return set
end

local function addCls(into, cls)
    for k, y in pairs(cls) do into[k] = (into[k] or 0) + y end
end

-- router.leg_rays: a leg's class yards, raycast from its corner's polygon sp, or (when that ray fails) from another
-- polygon under the corner. Returns true and the polygon that worked, or false.
local function legRay(c, sp, a, b, into)
    local cls = {}
    if legClasses(c, sp, a, b, cls) then
        addCls(into, cls)
        return true, sp
    end
    for p in pairs(ends(c, sp, a[1], a[2])) do
        if p ~= sp then
            cls = {}
            if legClasses(c, p, a, b, cls) then
                addCls(into, cls)
                return true, p
            end
        end
    end
    return false, sp
end

-- router.c_classify: class yards of a drawn line (each leg raycast from its corner's polygon; a leg the ray can't
-- finish counts whole, in 2D, for its start polygon's class).
-- The share of a leg's class yards that is swum (0 to 1). Kept on the leg's first point as `sw` (travel colours:
-- Navigation's arrow, the minimap's line).
local function swimShare(cls)
    local s, t = 0, 0
    for k, y in pairs(cls) do
        if k ~= C_UP then t = t + y end         -- (uphill yards are other classes' again)
        if k % 2 == 1 then s = s + y end
    end
    return t > 0 and s / t or 0
end

local function classify(c, pts, pa)
    local cls = {}
    for k = 1, #pts - 1 do
        local sp = pts[k][4] or pa
        local leg = {}
        local ok, from = legRay(c, sp, pts[k], pts[k + 1], leg)
        if ok then sp = from else
            local cl = polyClass(c, sp)
            leg[cl] = (leg[cl] or 0) + sqrt((pts[k][1] - pts[k + 1][1]) ^ 2 + (pts[k][2] - pts[k + 1][2]) ^ 2)
        end
        pts[k].sw, pts[k].poly = swimShare(leg), sp
        addCls(cls, leg)
    end
    return cls
end
NavGround.Classify = classify

-- ------------------------------------------------------------------------------------------------ locating

-- Polygons near (x, y) within r: the regions under the locate index's tiles, then each polygon tested.
local function regionsNear(c, x, y, r)
    local T = c.N.tile
    local out, seen = {}, {}
    local a0, a1 = floor((x - r - T.x0) / T.size), floor((x + r - T.x0) / T.size)
    local b0, b1 = floor((y - r - T.y0) / T.size), floor((y + r - T.y0) / T.size)
    a0, b0 = max(a0, 0), max(b0, 0)
    a1, b1 = min(a1, T.nx - 1), min(b1, T.ny - 1)
    local ts, tl = c.N.ts, c.N.tl
    for a = a0, a1 do
        for b = b0, b1 do
            local k = a * T.ny + b
            for i = U24(ts, k * 3), U24(ts, k * 3 + 3) - 1 do
                local reg = U24(tl, i * 3)
                if not seen[reg] then
                    seen[reg] = true
                    out[#out + 1] = reg
                end
            end
        end
    end
    return out
end

-- The terrain's height where floors stack (pack.py's floor hints), or nil.
local function groundHint(c, x, y)
    local H = c.N.hint
    if not H then return nil end
    local key = floor((x - H.x0) / H.size) * H.ny + floor((y - H.y0) / H.size)
    local hk = c.N.hk
    local lo, hi = 0, #hk / 4 - 1
    while lo <= hi do
        local mid = (lo + hi - (lo + hi) % 2) / 2
        local k = U32(hk, mid * 4)
        if k == key then return I16(c.N.hz, mid * 2) / 4 end
        if k < key then lo = mid + 1 else hi = mid - 1 end
    end
    return nil
end

-- Candidates within r: { {d, dz, p, h}, ... } sorted as annotations.Resolver.poly sorts ends without a height (the
-- nearest, then the floor nearest the terrain), or with one (distance plus height difference).
local function candidates(c, x, y, z, r)
    local out = {}
    local gz = z or groundHint(c, x, y)
    for _, reg in ipairs(regionsNear(c, x, y, r)) do
        local R = region(c, reg)
        -- each polygon's box, worked out once a region: most polygons of the regions near are nowhere near
        local B = R.box
        if not B then
            B = {}
            local X, Y = R.x, R.y
            for i = 1, R.np do
                local c0, CV = R.co[i], R.cv
                local x0, x1, y0, y1 = huge, -huge, huge, -huge
                for k = c0 + 1, R.co[i + 1] do
                    local vx, vy = X[CV[k]], Y[CV[k]]
                    if vx < x0 then x0 = vx end
                    if vx > x1 then x1 = vx end
                    if vy < y0 then y0 = vy end
                    if vy > y1 then y1 = vy end
                end
                local o = i * 4
                B[o + 1], B[o + 2], B[o + 3], B[o + 4] = x0, x1, y0, y1
                if i % 32 == 0 then Tick() end
            end
            R.box = B
        end
        for i = 1, R.np do
            local o = i * 4
            if x >= B[o + 1] - r and x <= B[o + 2] + r and y >= B[o + 3] - r and y <= B[o + 4] + r then
                local p = R.p0 + i - 1
                local d, h = dist2d(c, p, x, y)
                if d <= r and (z == nil or abs(h - z) <= 4) then
                    out[#out + 1] = { d, gz and abs(h - gz) or 0, p, h }
                end
                Tick()
            end
        end
    end
    if z then
        table.sort(out, function(a, b)
            if a[1] + a[2] ~= b[1] + b[2] then return a[1] + a[2] < b[1] + b[2] end
            return a[3] < b[3]
        end)
    else
        table.sort(out, function(a, b)
            local ra, rb = floor(a[1] * 10 + 0.5), floor(b[1] * 10 + 0.5)
            if ra ~= rb then return ra < rb end
            if a[2] ~= b[2] then return a[2] < b[2] end
            return a[3] < b[3]
        end)
    end
    return out
end

-- An end on the ground: polygon, point { x, y, z }, 2D distance; nil off the mesh. `prefer`: a polygon the player was
-- on, kept when it's still under them, else one of its neighbours (continuity on stacked floors).
function NavGround:Snap(c, x, y, z, prefer, far)
    if prefer then
        local d, h = dist2d(c, prefer, x, y)
        if d < 0.05 then return prefer, { x, y, h }, 0 end
        local ls, k0, k1 = polyLinks(c, prefer)
        for k = k0, k1 - 1 do
            local nb = ls[k * 2 + 1]
            local d2, h2 = dist2d(c, nb, x, y)
            if d2 < 0.05 then return nb, { x, y, h2 }, 0 end
        end
    end
    local radii = { self.SNAP[1], self.SNAP[2] }
    if far ~= false then radii[3] = self.FAR_SNAP end
    for _, r in ipairs(radii) do
        local cand = candidates(c, x, y, z, r)
        if cand[1] then
            local d, _, p = cand[1][1], cand[1][2], cand[1][3]
            local d2, h, qx, qy = dist2d(c, p, x, y)
            if d < 0.05 then return p, { x, y, h }, d end
            return p, { qx, qy, h }, d
        end
    end
    return nil
end

-- The zone (uiMapID) the ground at a spot is tagged with, or nil off the mesh (tools: where a walk crosses a border).
function NavGround:ZoneAt(c, x, y, z)
    local p = self:Snap(c, x, y, z)
    return p and c.zones[regionZone(c, regionOf(c, p)) + 1]
end

-- ------------------------------------------------------------------------------------------------ walks in a region

-- graph.py's centre-to-portal-to-centre weight of the pair p-q (swum halves at 1.5).
local function fineWeight(c, p, q)
    local mx, my, mz = portalMid(c, p, q)
    if not mx then return nil end
    local a, b = polyCentre(c, p), polyCentre(c, q)
    local da = sqrt((a[1] - mx) ^ 2 + (a[2] - my) ^ 2 + (a[3] - mz) ^ 2)
    local db = sqrt((b[1] - mx) ^ 2 + (b[2] - my) ^ 2 + (b[3] - mz) ^ 2)
    local fa = polyClass(c, p) % 2 == 1 and 1.5 or 1
    local fb = polyClass(c, q) % 2 == 1 and 1.5 or 1
    return da * fa + db * fb
end

-- navgraph.restricted_path: the polygon corridor from s to t inside region r (Dijkstra on fineWeight), or nil.
-- t nil: the whole tree from s (prev), for corridors to every polygon of the region.
local function regionCorridor(c, r, s, t)
    local R = region(c, r)
    local lo, hi = R.p0, R.p0 + R.np - 1
    local dist, prev = { [s] = 0 }, { [s] = -1 }
    local H = newHeap()
    H:push(0, s, s)
    while H.n > 0 do
        local d, _, u = H:pop()
        if u == t then break end
        if d <= dist[u] then
            local ls, k0, k1 = polyLinks(c, u)
            for k = k0, k1 - 1 do
                local v = ls[k * 2 + 1]
                if v >= lo and v <= hi then
                    local w = c.fw and c.fw[u * 4194304 + v]
                    if not w then
                        w = fineWeight(c, u, v)
                        if c.fw then c.fw[u * 4194304 + v] = w end
                    end
                    if w then
                        local nd = d + w
                        if nd < (dist[v] or huge) then
                            dist[v], prev[v] = nd, u
                            H:push(nd, v, v)
                        end
                    end
                end
            end
            Tick()
        end
    end
    if not t then return prev end
    if not prev[t] then return nil end
    local out = { t }
    while prev[out[#out]] ~= -1 do out[#out + 1] = prev[out[#out]] end
    local n = #out
    for i = 1, n / 2 - (n / 2) % 1 do out[i], out[n - i + 1] = out[n - i + 1], out[i] end
    return out
end

-- The corridor from the tree's root to t (reverse: from t to the root), or nil.
local function treePath(prev, t, reverse)
    if not prev[t] then return nil end
    local out = { t }
    while prev[out[#out]] ~= -1 do out[#out + 1] = prev[out[#out]] end
    if not reverse then
        local n = #out
        for i = 1, n / 2 - (n / 2) % 1 do out[i], out[n - i + 1] = out[n - i + 1], out[i] end
    end
    return out
end

-- Router.Continent.walk: the string-pulled walk inside region r from a (polygon pa) to b (pb): points, class yards.
local function walk(c, r, pa, a, pb, b)
    local cor = regionCorridor(c, r, pa, pb)
    if not cor then return nil end
    local pts = straight(c, cor, a[1], a[2], a[3], b[1], b[2], b[3])
    if not pts then return nil end
    return pts, classify(c, pts, pa)
end
NavGround.Walk = walk

-- Router.Continent.attach: the end's region and { [vertex] = { points, class yards } } for each of its vertices.
-- One search from the end's polygon gives every vertex's corridor (fineWeight is the same both ways, so the goal
-- side's corridors are the same ones walked backwards).
local function attach(c, p, pt, reverse)
    local r = regionOf(c, p)
    local out = {}
    local N = c.N
    local tree = regionCorridor(c, r, p, nil)
    for k = U24(N.rvs, r * 3), U24(N.rvs, r * 3 + 3) - 1 do
        local v, vp = U24(N.rv, k * 6), U24(N.rv, k * 6 + 3)
        local vx, vy, vz = VertexXY(c, v)
        local cor = treePath(tree, vp, reverse)
        if cor then
            local pts
            if reverse then
                pts = straight(c, cor, vx, vy, vz, pt[1], pt[2], pt[3])
                if pts then out[v] = { pts, classify(c, pts, vp) } end
            else
                pts = straight(c, cor, pt[1], pt[2], pt[3], vx, vy, vz)
                if pts then out[v] = { pts, classify(c, pts, p) } end
            end
        end
    end
    return r, out
end

NavGround.Attach = attach        -- for tests

-- ------------------------------------------------------------------------------------------------ bands

-- routegraph.band_for: a character of `level` in a zone of levels { lo, hi } (nil: free).
function NavGround.BandFor(level, range)
    if not range or not level then return 0 end
    local lo, hi = range[1], range[2]
    local mid = (lo + hi) / 2
    if level >= hi - 2 then return 0 end
    if level < mid then return 3 end
    local t = (level - mid) / max(hi - 2 - mid, 1e-9)
    return t < 0.5 and 2 or 1
end

-- Drop tiers (routegraph.DROP_TIERS): the tallest drop a walk takes in each. Safe drops do no harm; at about 65 yd a
-- fall kills at full health. Health isn't checked: Forever's UnitHealth is always a secret number, and players
-- should know better than to jump at low health (Shaun, 2026-12-15).
NavGround.DROP_TIERS = { 15, 35, 55 }
NavGround.DROP_SETTING = { safe = 0, some = 1, trust = 2 }     -- the groundDrops option, bar "auto"

-- routegraph.tier_for: under the zone's middle level safe (0), up to its top some (1), at or over it trust me (2).
function NavGround.TierFor(level, range)
    if not level then return 0 end
    if not range then return 1 end
    local lo, hi = range[1], range[2]
    if level >= hi then return 2 end
    if level < (lo + hi) / 2 then return 0 end
    return 1
end

local CFG_DIGITS = "0123456789ab"

-- Each zone index's band for a query: mode "auto" (by level), "fastest" (all free) or "safest" (all roads); and its
-- drop tier: `drops` { tier = the player's fixed tier (nil: by level) }. Returns
-- bands, the configuration key (a character per zone, pack.py's cfg), configurations (band + 4 x tier) and tiers.
function NavGround:Bands(c, level, mode, drops)
    local out, key, cfg, tiers = {}, {}, {}, {}
    local levels = addon.ZoneLevels or {}
    local fixed = drops and drops.tier
    local tiered = (c.ncfg or 4) > 4
    for i, m in ipairs(c.zones) do
        local b
        if mode == "fastest" then b = 0
        elseif mode == "safest" then b = 3
        else b = NavGround.BandFor(level, levels[m]) end
        local t = 0
        if tiered then t = fixed or NavGround.TierFor(level, levels[m]) end
        out[i - 1], cfg[i - 1], tiers[i - 1] = b, b + 4 * t, t
        key[i] = CFG_DIGITS:sub(b + 4 * t + 1, b + 4 * t + 1)
    end
    return out, table.concat(key), cfg, tiers
end

-- ------------------------------------------------------------------------------------------------ the search

-- A query's prices: c, the faction's strings, each zone's band and its off-road price.
local function newQuery(c, opts)
    useTick = useTick + 1
    local f = opts.faction and factionLetter(opts.faction) or c.faction
    local F, rough, mult, mode = pricesOf(c, f, opts.rough, opts.mode)
    if not F then error("NavGround: no " .. f .. " prices loaded") end
    local bands, key, cfgs, tiers = NavGround:Bands(c, opts.level, mode, opts.drops)
    local off = c.off or OFF_DEFAULT
    local offOf = {}
    for z, b in pairs(bands) do offOf[z] = off[b + 1] end
    return { c = c, f = f, F = F, ep = F.ep, ez = c.N.ez, bandOf = bands, offOf = offOf, cfgOf = cfgs, tierOf = tiers,
             cfg = key, rough = rough, mult = mult, stats = {} }
end

NavGround.NewQuery, NavGround.PriceOf = newQuery, priceOf     -- for tests

-- An overlay row: (string, entries offset in it, count) of boundary vertex index bi in group g's block at level l ("c" / "z"), in
-- configuration cfg (band + 4 x drop tier).
local function overlayRow(q, l, g, cfg, bi)
    local F, N = q.F, q.c.N
    local po = U32(F[l .. "ix"], (g * q.c.ncfg + cfg) * 4)
    if po == NONE32 then return nil end
    local bs = N[l .. "bs"]
    local k = U16(bs, g * 2 + 2) - U16(bs, g * 2)
    local pool = F[l .. "pool"]
    local s, o = piece(pool, po + bi * 3, po + bi * 3 + 6)
    local r0, r1 = U24(s, o), U24(s, o + 3)
    if r0 == r1 then return s, o, 0, k end
    s, o = piece(pool, po + (k + 1) * 3 + r0 * 5, po + (k + 1) * 3 + r1 * 5)
    return s, o, r1 - r0, k
end

local function boundary(c, l, g, i) return U24(c.N[l .. "bv"], (U16(c.N[l .. "bs"], g * 2) + i) * 3) end
local function boundaryCount(c, l, g) return U16(c.N[l .. "bs"], g * 2 + 2) - U16(c.N[l .. "bs"], g * 2) end

-- End table entry: cell cc, band, the vertex's local index row, boundary column col. kind "et" forward, "rt" reversed.
-- Returns the step count (255 none) and the cell's step.
local function tableBlock(q, kind, cc, band)
    local F = q.F
    local s = F[kind]
    local o = (cc * 4 + band) * 8
    local off = U32(s, o)
    if off == NONE32 then return nil end
    return off, U32(s, o + 4) / 65536
end

-- A plain Dijkstra on the region graph from seeds { [v] = cost } over vertices `allowed(v)`, stopping at target
-- (navbridge's ng_search without a heuristic): dist, pred.
local function searchMasked(q, seeds, allowed, target, reverse)
    local c = q.c
    local dist, pred = {}, {}
    local H = newHeap()
    for v, d in pairs(seeds) do
        if d < (dist[v] or huge) then
            dist[v] = d
            pred[v] = -1
            H:push(d, v, v)
        end
    end
    local done = {}
    while H.n > 0 do
        local d, _, u = H:pop()
        if not done[u] then
            done[u] = true
            if u == target then break end
            if reverse then
                local ins = reverse(u)
                for k = 1, #ins, 2 do
                    local v, j = ins[k], ins[k + 1]
                    if allowed(v) then
                        local nd = d + edgePrice(q, j, v)
                        if nd < (dist[v] or huge) then
                            dist[v], pred[v] = nd, u
                            H:push(nd, v, v)
                        end
                    end
                end
            else
                local j0, j1 = edgeRange(c, u)
                for j = j0, j1 - 1 do
                    local v = edgeDst(c, j)
                    if allowed(v) then
                        local nd = d + edgePrice(q, j, u)
                        if nd < (dist[v] or huge) then
                            dist[v], pred[v] = nd, u
                            H:push(nd, v, v)
                        end
                    end
                end
            end
            Tick()
        end
    end
    return dist, pred
end

-- The cheapest edge u -> v (router: the parallel edge with the least price).
local function cheapestEdge(q, u, v)
    local c = q.c
    local best, bj = huge, nil
    local j0, j1 = edgeRange(c, u)
    for j = j0, j1 - 1 do
        if edgeDst(c, j) == v then
            local w = edgePrice(q, j, u)
            if w < best then best, bj = w, j end
        end
    end
    return bj
end

-- Edges into each vertex from cell cc's vertices and the extra ones (for the goal side's reversed searches):
-- a function v -> { src, edge, ... }.
local function inEdges(q, cc, extra)
    local c = q.c
    local ins = {}
    local N = c.N
    local from = {}
    for k = U24(N.cvs, cc * 3), U24(N.cvs, cc * 3 + 3) - 1 do from[#from + 1] = U24(N.cv, k * 3) end
    for v in pairs(extra or {}) do
        if vCell(c, v) ~= cc then from[#from + 1] = v end
    end
    for _, u in ipairs(from) do
        local j0, j1 = edgeRange(c, u)
        for j = j0, j1 - 1 do
            local v = edgeDst(c, j)
            local l = ins[v]
            if not l then l = {}; ins[v] = l end
            l[#l + 1] = u
            l[#l + 1] = j
        end
        Tick()
    end
    return function(v) return ins[v] or {} end
end

-- router.Router.unpack: an overlay hop (u to v across group ref at level l) as region edges, by a search held to
-- the group; appended to out as { u, v, edge }.
local function unpackBase(q, u, v, l, ref, out)
    local c = q.c
    local allowed = function(x) return vGroup(c, x, l) == ref end
    local _, pred = searchMasked(q, { [u] = 0 }, allowed, v)
    local seq = { v }
    while seq[#seq] ~= u and pred[seq[#seq]] and pred[seq[#seq]] >= 0 do seq[#seq + 1] = pred[seq[#seq]] end
    for i = #seq, 2, -1 do
        local a, b = seq[i], seq[i - 1]
        out[#out + 1] = { a, b, cheapestEdge(q, a, b) }
    end
    q.stats.unpackSearches = (q.stats.unpackSearches or 0) + 1
end

-- router.Router.unpack_h2: a zone hop by a search over the zone's cell overlay, then every cell hop on the base graph.
local function unpack(q, chain)
    local c = q.c
    local cells = {}
    for _, hop in ipairs(chain) do
        local u, v, kind, ref = hop[1], hop[2], hop[3], hop[4]
        if kind ~= "z" then
            cells[#cells + 1] = hop
        else
            local dist, prev = { [u] = 0 }, { [u] = false }
            local H = newHeap()
            H:push(0, u, u)
            while H.n > 0 do
                local d, _, x = H:pop()
                if d <= dist[x] then
                    if x == v then break end
                    local cx = vCell(c, x)
                    local bi = vIx(c, x, "c")
                    if bi >= 0 then
                        local pool, o, cnt = overlayRow(q, "c", cx, q.cfgOf[vZone(c, x)] or 0, bi)
                        if pool then
                            for e = 0, cnt - 1 do
                                local col = U16(pool, o + e * 5)
                                local w = U24(pool, o + e * 5 + 2) / c.scale
                                local y = boundary(c, "c", cx, col)
                                local nd = d + w
                                if nd < (dist[y] or huge) then
                                    dist[y], prev[y] = nd, { x, "c", cx }
                                    H:push(nd, y, y)
                                end
                            end
                        end
                    end
                    local j0, j1 = edgeRange(c, x)
                    for j = j0, j1 - 1 do
                        local y = edgeDst(c, j)
                        if vCell(c, y) ~= cx and vZone(c, y) == ref then
                            local nd = d + edgePrice(q, j, x)
                            if nd < (dist[y] or huge) then
                                dist[y], prev[y] = nd, { x, "e", j }
                                H:push(nd, y, y)
                            end
                        end
                    end
                    Tick()
                end
            end
            if prev[v] == nil then
                cells[#cells + 1] = hop
            else
                local seq = {}
                local y = v
                while prev[y] do
                    local p = prev[y]
                    seq[#seq + 1] = { p[1], y, p[2], p[3] }
                    y = p[1]
                end
                for i = #seq, 1, -1 do cells[#cells + 1] = seq[i] end
            end
        end
    end
    local out = {}
    for _, hop in ipairs(cells) do
        Tick()
        if hop[3] == "e" then
            out[#out + 1] = { hop[1], hop[2], hop[4] }
        else
            unpackBase(q, hop[1], hop[2], hop[3], hop[4], out)
        end
    end
    return out
end

-- ------------------------------------------------------------------------------------------------ drawing

-- Detour findPath's own search over the given polygons (navbridge ng_dsearch): a polygon's position is the portal
-- point it was first reached by; an edge costs the 3D distance from there to the next portal point at the two
-- polygons' mean price. Returns the corridor or nil.
-- guide (optional): { [region] = { x, y, z, rest } }, where the coarse route leaves each region it crosses and the yards
-- from there to b along it. The heuristic is then the way left along the coarse route, not the straight line to b,
-- which on a winding walk (Mount Hyjal's terraces) sent the search into every region of the corridor.
local function dsearch(q, regs, pa, a, pb, b, band, guide)
    local c = q.c
    -- Per-polygon state in pages of 256 polygons (a long walk's search reaches tens of thousands: one hash table that
    -- size rehashes in one go, a frame's worth). Page[li * 8 + 1..8]: cost, polygon before, portal point x, y, z,
    -- settled, inside the regions searched (true/false, nil not yet asked), price.
    local S = {}
    local function slot(p)
        local li = p % 256
        local pg = (p - li) / 256
        local P = S[pg]
        if not P then
            P = {}
            S[pg] = P
        end
        return P, li * 8
    end
    local function pp(p)
        local P, o = slot(p)
        local v = P[o + 8]
        if not v then
            local z = regionZone(c, regionOf(c, p))
            local cl = polyClass(c, p)
            -- as router.detour_walk: a swum polygon's price counts its swimming twice (class price and base.swim)
            v = classPrice(c, band[z] or 0, q.f, cl) * (cl % 2 == 1 and 1.5 or 1)
            P[o + 8] = v
        end
        return v
    end
    do
        local P, o = slot(pa)
        P[o + 1], P[o + 3], P[o + 4], P[o + 5], P[o + 7] = 0, a[1], a[2], a[3], true
        P, o = slot(pb)
        P[o + 7] = true
    end
    local H = newHeap()
    local function d3(x1, y1, z1, x, y, z) return sqrt((x1 - x) ^ 2 + (y1 - y) ^ 2 + (z1 - z) ^ 2) end
    local bx, by, bz = b[1], b[2], b[3]
    -- What climbing adds from (x, y) to (mx, my), l yards, over polygon p. (Rough ground is never road or water, so p's
    -- price is its zone's off-road one.)
    local steep = c.up and q.mult > 1 and q.mult - 1 or nil
    local function climb(p, x, y, mx, my, l)
        local up = upShare(c, p, mx - x, my - y, sqrt((mx - x) ^ 2 + (my - y) ^ 2))
        return up > 0 and l * up * steep * pp(p) or 0
    end
    local HW = NavGround.HWEIGHT
    local function h(v, x, y, z)
        local gd = guide and guide[regionOf(c, v)]
        if gd then return d3(x, y, z, gd[1], gd[2], gd[3]) + gd[4] end
        return d3(x, y, z, bx, by, bz)
    end
    H:push(HW * h(pa, a[1], a[2], a[3]), pa, pa)
    local settled, relaxed = 0, 0
    while H.n > 0 do
        local _, _, u = H:pop()
        local PU, ou = slot(u)
        if not PU[ou + 6] then
            PU[ou + 6] = true
            settled = settled + 1
            if u == pb then break end
            local ls, k0, k1 = polyLinks(c, u)
            local ux, uy, uz, gu = PU[ou + 3], PU[ou + 4], PU[ou + 5], PU[ou + 1]
            for k = k0, k1 - 1 do
                local v = ls[k * 2 + 1]
                local PV, ov = slot(v)
                if not PV[ov + 6] then
                    local inside = PV[ov + 7]
                    if inside == nil then
                        inside = regs[regionOf(c, v)] == true
                        PV[ov + 7] = inside
                    end
                    if inside then
                        relaxed = relaxed + 1
                        local mx, my, mz = PV[ov + 3], PV[ov + 4], PV[ov + 5]
                        if not PV[ov + 1] then
                            mx, my, mz = portalMid(c, u, v)
                            PV[ov + 3], PV[ov + 4], PV[ov + 5] = mx, my, mz
                        end
                        local l = d3(ux, uy, uz, mx, my, mz)
                        local cost = gu + l * 0.5 * (pp(u) + pp(v))
                        if steep then cost = cost + 0.5 * (climb(u, ux, uy, mx, my, l) + climb(v, ux, uy, mx, my, l)) end
                        if v == pb then
                            l = d3(mx, my, mz, bx, by, bz)
                            cost = cost + l * pp(v)
                            if steep then cost = cost + climb(v, mx, my, bx, by, l) end
                        end
                        if cost < (PV[ov + 1] or huge) then
                            PV[ov + 1], PV[ov + 2] = cost, u
                            H:push(cost + (v == pb and 0 or HW * h(v, mx, my, mz)), v, v)
                        end
                    end
                end
            end
            Tick()
        end
    end
    q.stats.drawSettled = (q.stats.drawSettled or 0) + settled
    q.stats.drawRelaxed = (q.stats.drawRelaxed or 0) + relaxed
    local function predOf(p)
        local P, o = slot(p)
        return P[o + 2]
    end
    if pb ~= pa and not predOf(pb) then return nil end
    local rev = { pb }
    while rev[#rev] ~= pa do
        rev[#rev + 1] = predOf(rev[#rev])
        if #rev % 64 == 0 then Tick() end
    end
    local cor = {}
    for i = #rev, 1, -1 do cor[#cor + 1] = rev[i] end
    return cor
end

-- router.shortcut_line: from each corner the farthest later corner a ray reaches, if the straight leg costs no more
-- at the band's prices than the line it replaces. Returns points and class yards.
local function shortcuts(q, pts, pa, band)
    local c = q.c
    local n = #pts
    if n < 3 then return pts, classify(c, pts, pa) end
    pts[1][4] = pts[1][4] or pa
    local function legPrice(sp, cls)
        local z = regionZone(c, regionOf(c, sp))
        local b = band[z] or 0
        local t = 0
        for k, y in pairs(cls) do t = t + y * classPrice(c, b, q.f, k, q.mult) end
        return t
    end
    -- each class's price in the band of polygon sp's zone
    local priceTabs = {}
    local function pricesAt(sp)
        local b = band[regionZone(c, regionOf(c, sp))] or 0
        local t = priceTabs[b]
        if not t then
            t = {}
            for k = 0, C_UP do t[k] = classPrice(c, b, q.f, k, q.mult) end
            priceTabs[b] = t
        end
        return t
    end
    local cum = { [1] = 0 }
    local legs, gi = {}, {}
    for k = 1, n - 1 do
        local cls = {}
        local ok, sp = legRay(c, pts[k][4] or pa, pts[k], pts[k + 1], cls)
        gi[k] = sp
        if ok then
            legs[k] = cls
            cum[k + 1] = cum[k] + legPrice(sp, cls)
        else
            local d = sqrt((pts[k][1] - pts[k + 1][1]) ^ 2 + (pts[k][2] - pts[k + 1][2]) ^ 2)
            cum[k + 1] = cum[k] + d * classPrice(c, band[regionZone(c, regionOf(c, sp))] or 0, q.f, polyClass(c, sp))
        end
    end
    local out, ocls = { pts[1] }, {}
    local i = 1
    while i < n do
        local sp = gi[i]
        local j, best = i + 1, legs[i]
        -- the straight leg i-jj if a ray gets there and it costs no more than the corners it replaces
        local prices = pricesAt(sp)
        local function try(jj)
            Tick()
            phase.rays = (phase.rays or 0) + 1
            local ok, last, cls = rayPriced(c, sp, pts[i], pts[jj], prices, cum[jj] - cum[i] + 1e-3)
            if ok then
                local want = ends(c, pts[jj][4] or last, pts[jj][1], pts[jj][2])
                if want[last] then return cls end
            end
            return nil
        end
        -- galloping out (i+2, i+3, i+5, i+9, ...) to the first corner that fails, then halving back between the last
        -- that held and it: a few rays a corner, where router.shortcut_line tries all WINDOW from the far end down
        local hi = min(n, i + 1 + NavGround.WINDOW)
        local good, bad, gap = nil, nil, 1
        local jj = i + 2
        if NavGround.fullScan then
            for k = hi, i + 2, -1 do
                local cls = try(k)
                if cls then good, best = k, cls break end
            end
            jj = hi + 1
        end
        while jj <= hi do
            local cls = try(jj)
            if not cls then bad = jj break end
            good, best = jj, cls
            if jj == hi then break end
            gap = gap * 2
            jj = min(i + 1 + gap, hi)
        end
        if good and bad then
            local lo = good
            while bad - lo > 1 do
                local mid = floor((lo + bad) / 2)
                local cls = try(mid)
                if cls then lo, best = mid, cls else bad = mid end
            end
            good = lo
        end
        -- then a coarse look further on (every STRIDE corners from the far end back): a line that bends round
        -- something and straightens again can often still be cut beyond where galloping stopped
        local stride = NavGround.STRIDE
        if stride and stride > 0 and not NavGround.fullScan then
            local floorK = (good or i + 1) + 1
            local k = hi
            while k > floorK + 1 do
                local cls = try(k)
                if cls then
                    local lo, top = k, min(k + stride, hi + 1)
                    best = cls
                    while top - lo > 1 do
                        local mid = floor((lo + top) / 2)
                        local c2 = try(mid)
                        if c2 then lo, best = mid, c2 else top = mid end
                    end
                    good = lo
                    break
                end
                k = k - stride
            end
        end
        if good then j = good else best = legs[i] end
        if not best then
            best = {}
            best[polyClass(c, sp)] = sqrt((pts[i][1] - pts[j][1]) ^ 2 + (pts[i][2] - pts[j][2]) ^ 2)
        end
        addCls(ocls, best)
        pts[i].sw, pts[i].poly = swimShare(best), sp
        out[#out + 1] = pts[j]
        i = j
    end
    return out, ocls
end

-- router.detour_walk + shortcut_line for one stretch, over the polygons of `regs` (a set of regions).
local function drawStretch(q, regs, pa, a, pb, b, band, guide)
    local c = q.c
    if pa == pb then
        local pts = { { a[1], a[2], a[3], pa }, { b[1], b[2], b[3] } }
        return pts, classify(c, pts, pa)
    end
    local t1 = clock()
    local cor = dsearch(q, regs, pa, a, pb, b, band, NavGround.GUIDE and guide or nil)
    addPhase("dsearchMs", t1)
    if not cor then return nil end
    t1 = clock()
    local pts = straight(c, cor, a[1], a[2], a[3], b[1], b[2], b[3])
    addPhase("funnelMs", t1)
    t1 = clock()
    local o1, o2 = shortcuts(q, pts, pa, band)
    -- Then again over the line's own corners, the RESCAN ahead tried from the far one back: galloping stops at the
    -- first corner a ray can't take (one that would cost more, or a rock in the way) and missed farther ones it could,
    -- so open ground drew as a zigzag (Desolace, 2026-12-19). 147 corpus walks (harness): a quarter fewer corners,
    -- median 1.4% shorter (up to 20%), the search's cost unchanged, about 1% more time; 16 or 32 ahead gained almost
    -- nothing more for 14% / 25% more time.
    if NavGround.RESCAN and NavGround.RESCAN > 0 and #o1 >= 3 then
        local was, window = NavGround.fullScan, NavGround.WINDOW
        NavGround.fullScan, NavGround.WINDOW = true, NavGround.RESCAN
        o1, o2 = shortcuts(q, o1, pa, band)
        NavGround.fullScan, NavGround.WINDOW = was, window
    end
    addPhase("shortcutMs", t1)
    return o1, o2
end

-- router.draw: the line of a route, each stretch between jumps drawn over the regions it crosses (and, if cheaper,
-- with RING rings of their neighbours). hops: { u, v, edge }. Returns points, class yards, jumps; nil if a stretch
-- has no way. onStretch(points so far): called as each stretch is drawn.
local function draw(q, hops, sp, spt, tp, tpt, rs, rt, onStretch)
    local c = q.c
    local segs, jumps = {}, {}
    local curP, curPt, regs = sp, spt, { [rs] = true }
    local exits = {}        -- this stretch's region crossings in order: { region, x, y, z } where each is left
    for _, h in ipairs(hops) do
        local u, v, j = h[1], h[2], h[3]
        local k = edgeKind(c, j)
        if k == 0 then
            local u0, u1 = vReg(c, u)
            local v0, v1 = vReg(c, v)
            local r
            if u0 == v0 or u0 == v1 then r = u0 else r = u1 end
            regs[r] = true
            local vx, vy, vz = VertexXY(c, v)
            exits[#exits + 1] = { r, vx, vy, vz }
        elseif k == KIND_CUT then
            regs[(vReg(c, u))] = true
            regs[(vReg(c, v))] = true
        else
            regs[(vReg(c, u))] = true
            local ux, uy, uz = VertexXY(c, u)
            local vx, vy, vz = VertexXY(c, v)
            segs[#segs + 1] = { curP, curPt, (vPoly(c, u)), { ux, uy, uz }, regs, exits }
            jumps[#jumps + 1] = { { ux, uy, uz }, { vx, vy, vz }, k, j }
            curP, curPt, regs, exits = (vPoly(c, v)), { vx, vy, vz }, { [(vReg(c, v))] = true }, {}
        end
    end
    regs[rt] = true
    segs[#segs + 1] = { curP, curPt, tp, tpt, regs, exits }
    -- each crossed region's way out and the coarse route's yards from there to the stretch's end (dsearch's guide);
    -- a region crossed twice keeps its later way out
    for _, s in ipairs(segs) do
        local ex, guide = s[6], {}
        local rest, nx, ny, nz = 0, s[4][1], s[4][2], s[4][3]
        for i = #ex, 1, -1 do
            local e = ex[i]
            rest = rest + sqrt((e[2] - nx) ^ 2 + (e[3] - ny) ^ 2 + (e[4] - nz) ^ 2)
            nx, ny, nz = e[2], e[3], e[4]
            if not guide[e[1]] then guide[e[1]] = { e[2], e[3], e[4], rest } end
        end
        s[6] = guide
    end
    local band = q.bandOf
    local bz = band[regionZone(c, regionOf(c, segs[1][1]))] or 0
    local parts, cls = {}, {}
    for si, s in ipairs(segs) do
        local pa, a, pb, b, rr, guide = s[1], s[2], s[3], s[4], s[5], s[6]
        local best
        local rings = { 0 }
        if NavGround.RING > 0 then rings[2] = NavGround.RING end
        for _, ring in ipairs(rings) do
            local all = {}
            for r in pairs(rr) do all[r] = true end
            for _ = 1, ring do
                local add = {}
                for r in pairs(all) do
                    local N = c.N
                    for k = U24(N.ras, r * 3), U24(N.ras, r * 3 + 3) - 1 do add[U24(N.ra, k * 3)] = true end
                end
                for r in pairs(add) do all[r] = true end
            end
            local pts, pcls = drawStretch(q, all, pa, a, pb, b, band, guide)
            if pts then
                local cost = 0
                for k, y in pairs(pcls) do cost = cost + y * classPrice(c, bz, q.f, k, q.mult) end
                if not best or cost < best[1] then best = { cost, pts, pcls } end
            end
        end
        if not best then return nil end
        parts[#parts + 1] = best[2]
        addCls(cls, best[3])
        if onStretch then onStretch(si, best[2], jumps[si]) end
    end
    local pts = {}
    for k, part in ipairs(parts) do
        for _, p in ipairs(part) do
            pts[#pts + 1] = p
            Tick()
        end
        local jmp = jumps[k]
        if jmp then
            pts[#pts + 1] = { jmp[1][1], jmp[1][2], jmp[1][3] }
            pts[#pts + 1] = { jmp[2][1], jmp[2][2], jmp[2][3] }
        end
    end
    return pts, cls, jumps
end

-- ------------------------------------------------------------------------------------------------ one to many

-- The search from point a to each target point (router.Router.one_to_many). opts: { level, mode, faction, draw (true:
-- draw the lines, default), z, zs (ends' heights), prefer (the start's polygon hint), onStretch }. Returns one result
-- per target: { status = "ok", cost, points = { {x, y, z}, ... }, yards, swum, seconds, drops, lifts, jumps,
-- snapFrom, snapTo } or { status = "start off the mesh" / "goal off the mesh" / "noroute" }.
-- The detour cap (Shaun, 2026-12-13): the road preference may make a walk cost at most DETOUR_CAP times what the
-- same walk costs with none (all zones free). Past that, the walk is the free one. Checked by price, which needs no
-- yards: every price is at least a yard a yard, so a banded walk within the cap is also within it in yards. A walk
-- whose banded cost is within DETOUR_CAP of the straight line can't break it (the free walk is no shorter than that),
-- so the free search runs only for the targets past that: rarely, and then once for all of them
-- (router.Router.one_to_many, pack.py's hub tables alike).
NavGround.DETOUR_CAP = 1.5

local oneToMany, capped
function NavGround:OneToMany(instance, a, targets, opts)
    opts = opts or {}
    cpu = {}
    setPhase("search")
    local res = capped(self, instance, a, targets, opts)
    setPhase(nil)
    if self.lastStats then self.lastStats.cpu = cpu end
    return res
end

capped = function(self, instance, a, targets, opts)
    local res = oneToMany(self, instance, a, targets, opts)
    if opts.mode == "fastest" or opts.noCap then return res end
    local CAP = NavGround.DETOUR_CAP
    local again, idx = {}, {}
    for i, r in ipairs(res) do
        local t = targets[i]
        if r.status == "ok" and r.cost > CAP * sqrt((t[1] - a[1]) ^ 2 + (t[2] - a[2]) ^ 2) then
            again[#again + 1] = t
            idx[#idx + 1] = i
        end
    end
    if #again == 0 then return res end
    local stats = self.lastStats
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    o.mode, o.noCap, o.enough = "fastest", true, nil
    if o.zs then
        o.zs = {}
        for k, i in ipairs(idx) do o.zs[k] = opts.zs[i] end
    end
    if o.caps then                  -- per target, as zs: unmapped, a target lost its cap or took another's
        o.caps = {}
        for k, i in ipairs(idx) do o.caps[k] = opts.caps[i] end
    end
    setPhase("search")
    local free = oneToMany(self, instance, a, again, o)
    for k, i in ipairs(idx) do
        local f = free[k]
        if f.status == "ok" and res[i].cost > CAP * f.cost then
            f.capped = res[i].cost
            res[i] = f
        end
    end
    if stats and self.lastStats then
        for key, v in pairs(stats) do
            if type(v) == "number" and type(self.lastStats[key]) == "number" then stats[key] = v + self.lastStats[key] end
        end
        stats.capSearches = #again
        self.lastStats = stats
    end
    return res
end

oneToMany = function(self, instance, a, targets, opts)
    local t0 = clock()
    local c = type(instance) == "table" and instance or self:Continent(instance)
    if not c then
        local out = {}
        for i = 1, #targets do out[i] = { status = "no data" } end
        return out
    end
    local q = newQuery(c, opts)
    local stats = q.stats
    phase = {}
    q.phase = phase
    local results = {}
    local sp, spt, sd = self:Snap(c, a[1], a[2], opts.z, opts.prefer)
    if not sp then
        for i = 1, #targets do results[i] = { status = "start off the mesh" } end
        return results
    end
    local band = q.bandOf
    local function price(cls, zone) return priceOf(q, cls, zone) end
    local rs, satt = attach(c, sp, spt)
    local goals = {}
    for i, t in ipairs(targets) do
        local tp, tpt, td = self:Snap(c, t[1], t[2], opts.zs and opts.zs[i])
        if tp then
            local rt, tatt = attach(c, tp, tpt, true)
            goals[i] = { tp, tpt, td, rt, tatt }
        else
            goals[i] = false
        end
    end
    phase.locateMs = clock() - t0
    local cs, zs = { [regionCell(c, rs)] = true }, { [regionZone(c, rs)] = true }
    for i = 1, #targets do
        local gl = goals[i]
        if gl then
            cs[regionCell(c, gl[4])] = true
            zs[regionZone(c, gl[4])] = true
        end
    end
    local rsZone = regionZone(c, rs)
    -- a direct walk inside one region
    local direct = {}
    for i = 1, #targets do
        local gl = goals[i]
        if gl and gl[4] == rs then
            local pts, cls = walk(c, rs, sp, spt, gl[1], gl[2])
            if pts then direct[i] = { price(cls, rsZone), pts, cls } end
        end
    end
    -- goal attachments: vertex -> { goal, cost, ... }
    local tcost = {}
    local function addT(v, i, cost)
        local l = tcost[v]
        if not l then l = {}; tcost[v] = l end
        l[#l + 1] = i
        l[#l + 1] = cost
    end
    for i = 1, #targets do
        local gl = goals[i]
        if gl then
            local gz = regionZone(c, gl[4])
            for v, w in pairs(gl[5]) do addT(v, i, price(w[2], gz)) end
        end
    end
    local best = {}
    for i, d in pairs(direct) do best[i] = { d[1], nil } end
    -- the A* bound: straight line to the nearest goal, or via a waypoint (a long fixed edge)
    local gx, gy = {}, {}
    for i = 1, #targets do
        local gl = goals[i]
        if gl then gx[#gx + 1], gy[#gy + 1] = gl[2][1], gl[2][2] end
    end
    local via = {}
    local A, B, CC = c.viaA, c.viaB, c.viaC
    if #gx > 0 and #A > 0 then
        local lb = {}
        for w = 1, #B do
            local m = huge
            for k = 1, #gx do m = min(m, sqrt((B[w][1] - gx[k]) ^ 2 + (B[w][2] - gy[k]) ^ 2)) end
            lb[w] = m
        end
        for _ = 1, #A do
            local changed = false
            local nl = {}
            for w = 1, #B do
                local m = lb[w]
                for x = 1, #A do
                    local d = sqrt((B[w][1] - A[x][1]) ^ 2 + (B[w][2] - A[x][2]) ^ 2) + CC[x] + lb[x]
                    if d < m then m = d end
                end
                nl[w] = m
                if abs(m - lb[w]) > 1e-8 * max(1, abs(m)) then changed = true end
                Tick()
            end
            lb = nl
            if not changed then break end
        end
        for w = 1, #A do via[w] = CC[w] + lb[w] end
    end
    -- Per-vertex working state in pages of 256 vertices: a hash table of 100,000 keys rehashes (and is marked by the
    -- garbage collector) in one go, tens of ms. HP[page][i] the A* bound; DP[page][i * 4 + 1..4] the distance, the
    -- vertex before (false: a start; "table": through the start cell's table), how ("e" an edge, "c"/"z" a cell or
    -- zone overlay) and which.
    local HP, DP = {}, {}
    local ngoal, nA = #gx, #A
    -- the waypoints by their bound, lowest first: once a waypoint's own bound is no lower than the best so far, none
    -- after it can be lower either (the same bound, found sooner)
    local VX, VY, VW = {}, {}, {}
    if nA > 0 and ngoal > 0 then
        local order = {}
        for w = 1, nA do order[w] = w end
        table.sort(order, function(p1, p2) return via[p1] < via[p2] end)
        for k = 1, nA do
            local w = order[k]
            VX[k], VY[k], VW[k] = A[w][1], A[w][2], via[w]
        end
    end
    local function h(v)
        local li = v % 256
        local T = HP[(v - li) / 256]
        local d = T and T[li]
        if d then return d end
        if ngoal == 0 then return 0 end
        local x, y = VertexXY(c, v)
        d = huge
        for k = 1, ngoal do
            local e = sqrt((gx[k] - x) ^ 2 + (gy[k] - y) ^ 2)
            if e < d then d = e end
        end
        for k = 1, nA do
            local vw = VW[k]
            if vw >= d then break end
            local e = sqrt((VX[k] - x) ^ 2 + (VY[k] - y) ^ 2) + vw
            if e < d then d = e end
        end
        if not T then
            T = {}
            HP[(v - li) / 256] = T
        end
        T[li] = d
        return d
    end
    local function distOf(v)
        local li = v % 256
        local P = DP[(v - li) / 256]
        return P and P[li * 4 + 1] or huge
    end
    local function reach(v, d, p, k, j)
        local li = v % 256
        local P = DP[(v - li) / 256]
        if not P then
            P = {}
            DP[(v - li) / 256] = P
        end
        local o = li * 4
        P[o + 1], P[o + 2], P[o + 3], P[o + 4] = d, p, k, j
    end
    local function prevOf(v)
        local li = v % 256
        local P = DP[(v - li) / 256]
        if not P then return nil end
        local o = li * 4
        return P[o + 2], P[o + 3], P[o + 4]
    end
    local H = newHeap()
    for v, w in pairs(satt) do
        local d = price(w[2], rsZone)
        if d < distOf(v) then
            reach(v, d, false)
            H:push(d + h(v), d, v)
        end
    end
    local ends = { c = cs, z = zs }
    local baseCells = cs
    local cS = regionCell(c, rs)
    local startTable, goalTables = nil, {}
    -- (packs since Stage 3b ship no end tables: the cells round the ends are searched on the region graph, which
    -- in the Lua search costs about what reading the tables did, and saves some 30 MB)
    local useTables = not NavGround.noTables and q.F.et ~= nil
    for i = 1, #targets do
        local gl = goals[i]
        if gl and regionCell(c, gl[4]) == cS then useTables = false end
    end
    stats.tableLookups = 0
    if useTables and next(satt) then
        -- End tables (router.one_to_many's endtab): the start cell's boundary priced from the start's vertices, each
        -- goal cell's boundary priced to its goal's vertices, read from the 1-byte tables; the search then runs
        -- between the two boundaries. An end vertex on another cell's side (a gate shared with it) has no row in
        -- this cell's table: it is seeded as it is, and its cell searched on the base graph.
        baseCells = {}
        local seeds = {}
        for v in pairs(satt) do seeds[v] = distOf(v) end
        local off, step = tableBlock(q, "et", cS, band[regionZone(c, rs)] or 0)
        local k = boundaryCount(c, "c", cS)
        H = newHeap()
        local seeded = {}
        if off then
            local pool = q.F.etpool
            for v, sdv in pairs(seeds) do
                if vCell(c, v) == cS then
                    local row = off + vLocal(c, v) * k
                    for col = 0, k - 1 do
                        local e = sbyte(pool, row + col + 1)
                        if e ~= 255 then
                            local b = boundary(c, "c", cS, col)
                            local val = sdv + e * step
                            if val < (seeded[b] or huge) then seeded[b] = val end
                        end
                        Tick()
                    end
                    stats.tableLookups = stats.tableLookups + k
                end
            end
        end
        for v, d in pairs(seeds) do
            if vCell(c, v) ~= cS then
                baseCells[vCell(c, v)] = true
                if not seeded[v] then seeded[v] = d end
            end
        end
        for b, d in pairs(seeded) do
            reach(b, d, (seeds[b] and vCell(c, b) ~= cS) and false or "table")
            H:push(d + h(b), d, b)
        end
        startTable = { seeds = seeds, cell = cS }
        for i = 1, #targets do
            local gl = goals[i]
            if gl then
                local cG = regionCell(c, gl[4])
                local gz = regionZone(c, gl[4])
                local gseeds = {}
                for v, w in pairs(gl[5]) do
                    gseeds[v] = price(w[2], gz)
                    if vCell(c, v) ~= cG then baseCells[vCell(c, v)] = true end
                end
                local goff, gstep = tableBlock(q, "rt", cG, band[gz] or 0)
                local kg = boundaryCount(c, "c", cG)
                if goff then
                    local pool = q.F.rtpool
                    local vals = {}
                    for v, sdv in pairs(gseeds) do
                        if vCell(c, v) == cG then
                            local row = goff + vLocal(c, v) * kg
                            for col = 0, kg - 1 do
                                local e = sbyte(pool, row + col + 1)
                                if e ~= 255 then
                                    local b = boundary(c, "c", cG, col)
                                    -- a seed's own entry: it is already priced by its attachment
                                    if b ~= v then
                                        local val = sdv + e * gstep
                                        if val < (vals[b] or huge) then vals[b] = val end
                                    end
                                end
                                Tick()
                            end
                            stats.tableLookups = stats.tableLookups + kg
                        end
                    end
                    for b, val in pairs(vals) do
                        if not gseeds[b] or val < gseeds[b] then addT(b, i, val) end
                    end
                end
                goalTables[i] = { seeds = gseeds, cell = cG }
            end
        end
    end
    phase.preMs = clock() - t0 - phase.locateMs
    local tsearch = clock()
    -- the search (relaxations written out: this loop is most of a long walk's time)
    local N, vi, es, ed, ep, ez, offOf, scale = c.N, c.N.vi, c.N.es, c.N.ed, q.ep, q.ez, q.offOf, c.scale
    local dropTier, tierOf = c.dropTier, q.tierOf
    local settled, relaxed = 0, 0
    local open = 0
    for i = 1, #targets do if goals[i] then open = open + 1 end end
    local nbest = 0
    for _ in pairs(best) do nbest = nbest + 1 end
    -- opts.caps[i]: target i isn't wanted at more than this (WalkPrices): once the search is past every unreached
    -- target's cap, it stops
    local caps = opts.caps
    local capLimit = huge
    local function capsLeft()
        local m = -huge
        for i = 1, #targets do
            if goals[i] and not best[i] then
                local cp = caps[i] or huge
                if cp > m then m = cp end
            end
        end
        for _, bb in pairs(best) do if bb[1] > m then m = bb[1] end end
        return m
    end
    if caps then capLimit = capsLeft() end
    local enough = opts.enough               -- target i: when it's reached, so is everything wanted (WalkPrices)
    while H.n > 0 do
        local key, d, u = H:pop()
        if enough and best[enough] and key >= best[enough][1] then break end
        if caps and key > capLimit then
            capLimit = capsLeft()
            if key > capLimit then break end
        end
        if d <= distOf(u) then
            if nbest > 0 and nbest >= open then
                local mx = 0
                for _, bb in pairs(best) do if bb[1] > mx then mx = bb[1] end end
                if key >= mx then break end
            end
            settled = settled + 1
            local tl = tcost[u]
            if tl then
                for k = 1, #tl, 2 do
                    local i, tc = tl[k], tl[k + 1]
                    if not best[i] then nbest = nbest + 1 end
                    if d + tc < (best[i] and best[i][1] or huge) then best[i] = { d + tc, u } end
                end
            end
            local vio = u * VI
            local cu = U16(vi, vio)
            local zu = sbyte(vi, vio + 3)
            local lvl
            if baseCells[cu] then
                lvl = nil
            elseif zs[zu] then
                lvl = "c"
            else
                lvl = "z"
            end
            local j0, j1 = U32(es, u * 4), U32(es, u * 4 + 4)
            local gu
            if lvl then
                gu = (lvl == "c") and cu or zu
                local bi = U16(vi, vio + (lvl == "c" and 17 or 19))
                if bi ~= 65535 then
                    local pool, o, cnt = overlayRow(q, lvl, gu, q.cfgOf[zu] or 0, bi)
                    if pool then
                        local bv = N[lvl .. "bv"]
                        local b0 = U16(N[lvl .. "bs"], gu * 2)
                        for e = 0, cnt - 1 do
                            local oe = o + e * 5
                            local c1, c2, w1, w2, w3 = sbyte(pool, oe + 1, oe + 5)
                            local v = U24(bv, (b0 + c1 + c2 * 256) * 3)
                            local nd = d + (w1 + w2 * 256 + w3 * 65536) / scale
                            relaxed = relaxed + 1
                            local li = v % 256
                            local P = DP[(v - li) / 256]
                            local o = li * 4
                            if nd < (P and P[o + 1] or huge) then
                                if not P then
                                    P = {}
                                    DP[(v - li) / 256] = P
                                end
                                P[o + 1], P[o + 2], P[o + 3], P[o + 4] = nd, u, lvl, gu
                                H:push(nd + h(v), nd, v)
                            end
                            if e % 8 == 7 then Tick() end
                        end
                    end
                end
            end
            for j = j0, j1 - 1 do
                local v = U24(ed, j * 4)
                local skip = false
                if lvl == "c" then
                    skip = U16(vi, v * VI) == gu
                elseif lvl == "z" then
                    skip = sbyte(vi, v * VI + 3) == gu
                end
                local t = dropTier[j]
                if t and t > tierOf[sbyte(ez, j + 1)] then skip = true end      -- a drop taller than the zone's tier
                if not skip then
                    local a1, a2, b1, b2 = sbyte(ep, j * 4 + 1, j * 4 + 4)
                    local nd = d + ((a1 + a2 * 256) + offOf[sbyte(ez, j + 1)] * (b1 + b2 * 256)) / scale
                    relaxed = relaxed + 1
                    local li = v % 256
                    local P = DP[(v - li) / 256]
                    local o = li * 4
                    if nd < (P and P[o + 1] or huge) then
                        if not P then
                            P = {}
                            DP[(v - li) / 256] = P
                        end
                        P[o + 1], P[o + 2], P[o + 3], P[o + 4] = nd, u, "e", j
                        H:push(nd + h(v), nd, v)
                    end
                end
            end
            Tick()
        end
    end
    stats.settled, stats.relaxed = settled, relaxed + stats.tableLookups
    stats.searchMs = clock() - t0
    phase.heapMs = clock() - tsearch
    for k, v in pairs(phase) do stats[k] = v end
    self.lastStats = stats
    if opts.searchOnly then
        for i = 1, #targets do
            local gl = goals[i]
            if not gl then results[i] = { status = "goal off the mesh" }
            elseif not best[i] then results[i] = { status = "noroute" }
            else results[i] = { status = "ok", cost = best[i][1] } end
        end
        return results
    end
    for i = 1, #targets do
        local gl = goals[i]
        if not gl then
            results[i] = { status = "goal off the mesh" }
        elseif not best[i] then
            results[i] = { status = "noroute", settled = settled }
        else
            local cost, endv = best[i][1], best[i][2]
            setPhase("unpack")
            local tu = clock()
            local hops = {}
            local pts, cls, jumps
            if endv then
                -- the chain back to the start
                local chain = {}
                local v = endv
                local first
                while true do
                    local p, pkv, pjv = prevOf(v)
                    if p == false or p == nil then first = v; break end
                    if p == "table" then
                        -- the start cell's part, by a search held to the cell from the start's vertices
                        local seeds = startTable.seeds
                        local cell = startTable.cell
                        local _, pred = searchMasked(q, seeds, function(x) return vCell(c, x) == cell or seeds[x] ~= nil end, v)
                        local seq = { v }
                        while pred[seq[#seq]] and pred[seq[#seq]] >= 0 do seq[#seq + 1] = pred[seq[#seq]] end
                        for k = 1, #seq - 1 do chain[#chain + 1] = { seq[k + 1], seq[k], "e", cheapestEdge(q, seq[k + 1], seq[k]) } end
                        first = seq[#seq]
                        break
                    end
                    chain[#chain + 1] = { p, v, pkv, pjv }
                    v = p
                end
                local ordered = {}
                for k = #chain, 1, -1 do ordered[#ordered + 1] = chain[k] end
                -- the goal cell's part: from the boundary vertex the search ended at to the goal's vertices
                local gt = goalTables[i]
                if gt and not gl[5][endv] then
                    local cell, gseeds = gt.cell, gt.seeds
                    local revIn = inEdges(q, cell, gseeds)
                    local _, gpred = searchMasked(q, gseeds, function(x) return vCell(c, x) == cell or gseeds[x] ~= nil end, endv, revIn)
                    local x = endv
                    while gpred[x] and gpred[x] >= 0 do
                        local y = gpred[x]
                        ordered[#ordered + 1] = { x, y, "e", cheapestEdge(q, x, y) }
                        x = y
                    end
                    endv = x
                elseif gt and gl[5][endv] then
                    -- ended on a goal vertex itself
                end
                hops = unpack(q, ordered)
                stats.unpackMs = clock() - tu
                setPhase("draw")
                local td = clock()
                pts, cls, jumps = draw(q, hops, sp, spt, gl[1], gl[2], rs, gl[4], opts.onStretch)
                stats.drawMs = clock() - td
                if not pts then
                    -- the attach walks and region walks, as the search priced them
                    pts, cls, jumps = {}, {}, {}
                    for _, p in ipairs(satt[first][1]) do pts[#pts + 1] = p end
                    addCls(cls, satt[first][2])
                    for _, p in ipairs(gl[5][endv][1]) do pts[#pts + 1] = p end
                    addCls(cls, gl[5][endv][2])
                end
            else
                setPhase("draw")
                local td = clock()
                pts, cls, jumps = draw(q, {}, sp, spt, gl[1], gl[2], rs, gl[4], opts.onStretch)
                stats.drawMs = clock() - td
                if not pts then pts, cls, jumps = direct[i][2], direct[i][3], {} end
            end
            results[i] = NavGround.Result(q, pts, cls, cost, hops, gl, sd, settled, jumps)
        end
    end
    setPhase(nil)
    for k, v in pairs(phase) do stats[k] = v end
    return results
end

-- router._result: points with repeats dropped, yards (2D), swum yards, seconds at RUN (a swum yard 1.5), drops, lifts.
function NavGround.Result(q, pts, cls, cost, hops, gl, sd, settled, jumps)
    local c = q.c
    local out = {}
    for _, p in ipairs(pts) do
        local last = out[#out]
        if not last or sqrt((p[1] - last[1]) ^ 2 + (p[2] - last[2]) ^ 2) > 0.01 then
            out[#out + 1] = { p[1], p[2], p[3], sw = p.sw, poly = p.poly }
        elseif p.sw then
            last.sw, last.poly = p.sw, p.poly          -- a stretch's first point after a jump's landing: its leg's swim share
        end
        Tick()
    end
    local yards = 0
    for k = 2, #out do yards = yards + sqrt((out[k][1] - out[k - 1][1]) ^ 2 + (out[k][2] - out[k - 1][2]) ^ 2) end
    local swum = 0
    for k, y in pairs(cls) do if k % 2 == 1 then swum = swum + y end end
    local lift, drops, lifts = 0, 0, 0
    for _, h in ipairs(hops) do
        local k = edgeKind(c, h[3])
        if k == 2 then
            lift = lift + (U16(q.ep, h[3] * 4) / c.scale) / NavGround.RUN
            lifts = lifts + 1
        elseif k == 1 then
            drops = drops + 1
        end
    end
    return {
        status = "ok", cost = cost, points = out, yards = yards, swum = swum,
        seconds = (yards + 0.5 * swum) / NavGround.RUN + lift, drops = drops, lifts = lifts, jumps = jumps or {},
        snapFrom = sd, snapTo = gl[3], settled = settled, poly = gl[1], hops = hops,
        classes = cls,                -- yards per polygon class (bits: 1 swim, 2 road, 4 hostile to Alliance, 8 to Horde,
                                      -- 16: uphill yards over rough ground on top, with an offroading level loaded)
    }
end

-- One route from a to b: OneToMany's single result.
function NavGround:Route(instance, a, b, opts)
    local o = {}
    for k, v in pairs(opts or {}) do o[k] = v end
    if o.zb then o.zs = { o.zb } end
    return self:OneToMany(instance, a, { b }, o)[1]
end

-- ------------------------------------------------------------------------------------------------ hubs

-- The hub-to-hub walk prices for a band configuration: hub index -> { [target index] = cost }, decoded once per key.
function NavGround:HubPrices(c, level, mode, faction, drops, rough)
    local f = faction and factionLetter(faction) or c.faction
    local F, r, _, asked = pricesOf(c, f, rough, mode)
    local _, key = self:Bands(c, level, asked, drops)
    c.hubCache = c.hubCache or {}
    local ck = f .. key .. "r" .. r
    if c.hubCache.key == ck then return c.hubCache.prices end
    local s = F and F.hp and F.hp[key]
    if not s then return nil end
    local N = c.N
    local out = {}
    local H = #(N.hubs or {})
    for h = 0, H - 1 do
        local row = {}
        for k = U16(N.hps, h * 2), U16(N.hps, h * 2 + 2) - 1 do
            local t = U16(N.hpt, k * 2)
            local v = U24(s, k * 3)
            if v ~= NONE24 then row[t] = v / c.scale end
        end
        out[h] = row
        Tick()
    end
    c.hubCache = { key = ck, prices = out }
    return out
end

-- How long a walk really takes, in yards on foot, from its price and the price of the quickest way there (Fastest, any
-- climbing, the same drops). The price picks which way to walk: off-road ground up to 3x on Safest, steep climbs more.
-- Compared with a flight or a hearthstone it made walks look slower than they are (Shaun, 2026-12-30: compare the way's
-- real time; enemy ground keeps its price in both). The way's own yards aren't in the packed tables, but they lie
-- between the two prices, near the quickest's (TIME_SHARE), less what straightening the line saves (LINE_SHARE): a
-- search crosses regions at fixed points, and over 1,874 walks between random spots its yards were 13% over the drawn
-- line's time (2026-12-31).
NavGround.TIME_SHARE = 0.25
NavGround.LINE_SHARE = 0.89
local function timeYards(price, quickest, straight)
    if quickest and quickest < price then price = quickest + (price - quickest) * NavGround.TIME_SHARE end
    return max(price * NavGround.LINE_SHARE, min(price, straight or 0))
end
NavGround.TimeYards = timeYards

-- Whether a query's prices are anything but the quickest way's.
local function preferring(self, c, opts)
    if (opts.rough or 0) > 0 then return true end
    for _, b in pairs((self:Bands(c, opts.level, opts.mode, opts.drops))) do
        if b > 0 then return true end
    end
    return false
end

local function quickestOpts(opts)
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    o.mode, o.rough, o.enough = "fastest", 0, nil
    return o
end

-- A short walk's time is its drawn line's: crossing regions at fixed points overprices it most, up to 3x in a city's
-- small rooms. Ironforge's nearest vendor was the innkeeper 120 yd off, not the armory 70 yd up some stairs (Shaun,
-- 2026-12-31). Within LINED yards, for the walks priced over LINED_OVER times the straight line.
NavGround.LINED = 150
NavGround.LINED_OVER = 1.2
local function lineTimes(self, c, a, targets, opts, res)
    local near, idx = {}, {}
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    o.searchOnly, o.enough, o.caps = nil, nil, {}
    for i, r in ipairs(res) do
        local t = targets[i]
        local straight = sqrt((t[1] - a[1]) ^ 2 + (t[2] - a[2]) ^ 2)
        if r.status == "ok" and straight <= self.LINED and r.cost > self.LINED_OVER * straight then
            near[#near + 1], idx[#idx + 1] = t, i
            o.caps[#near] = r.price
        end
    end
    if #near == 0 then return res end
    for k, l in ipairs(self:OneToMany(c, a, near, o)) do
        if l.status == "ok" then
            local time = l.seconds * self.RUN                       -- swimming and lifts in it
            local bit = (opts.faction and factionLetter(opts.faction) or c.faction) == "H" and 8 or 4
            for cls, y in pairs(l.classes) do
                if cls < 16 and cls % (bit * 2) >= bit then time = time + 9 * y end    -- enemy ground keeps its price
            end
            local r = res[idx[k]]
            r.cost = min(r.cost, time)
        end
    end
    return res
end

-- OneToMany's costs as time (timeYards, lineTimes): { status, cost = yards on foot, price = the search's cost }. A second search,
-- for the quickest ways, where the character prefers some ground to other.
function NavGround:OneToManyTimes(c, a, targets, opts)
    local res = self:OneToMany(c, a, targets, opts)
    local function time(i, quickest)
        local r, t = res[i], targets[i]
        r.price = r.cost
        r.cost = timeYards(r.cost, quickest, sqrt((t[1] - a[1]) ^ 2 + (t[2] - a[2]) ^ 2))
    end
    if not preferring(self, c, opts) then
        for i, r in ipairs(res) do if r.status == "ok" then time(i) end end
        return lineTimes(self, c, a, targets, opts, res)
    end
    local o = quickestOpts(opts)
    local again, idx = {}, {}
    o.caps, o.searchOnly = {}, true
    for i, r in ipairs(res) do
        if r.status == "ok" then
            again[#again + 1], idx[#idx + 1] = targets[i], i
            o.caps[#again] = r.cost                 -- never dearer than the way picked
        end
    end
    if #again == 0 then return res end
    for k, q in ipairs(self:OneToMany(c, a, again, o)) do
        time(idx[k], q.status == "ok" and q.cost or nil)
    end
    return lineTimes(self, c, a, targets, opts, res)
end

-- HubPrices as time, alike.
function NavGround:HubTimes(c, opts)
    local quick = preferring(self, c, opts)
        and self:HubPrices(c, opts.level, "fastest", opts.faction, opts.drops, 0) or nil
    local prices = self:HubPrices(c, opts.level, opts.mode, opts.faction, opts.drops, opts.rough)
    if not prices then return nil end
    local out, at = {}, self:Hubs(c)
    for h, row in pairs(prices) do
        local m, q, a = {}, quick and quick[h] or {}, at[h + 1]
        for t, v in pairs(row) do
            local b = at[t + 1]
            m[t] = timeYards(v, q[t], sqrt((b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2))
        end
        out[h] = m
        Tick()
    end
    return out
end

-- The hub ids and their positions: { { id, x, y }, ... } (index + 1).
function NavGround:Hubs(c)
    local out = {}
    local N = c.N
    for i, id in ipairs(N.hubs or {}) do
        out[i] = { id, I24(N.hx, (i - 1) * 6) / c.scale, I24(N.hx, (i - 1) * 6 + 3) / c.scale }
    end
    return out
end

-- ------------------------------------------------------------------------------------------------ sliced runs

-- Jobs run one at a time, in order, each a coroutine resumed once a frame until its BUDGET_MS is spent (Tick yields).
-- sliceStats: how many resumes, and the longest (ms), for the tests' check that no frame does more than its share.
local runs = {}
local driver
NavGround.sliceStats = { n = 0, max = 0 }

-- Nothing left to read the decoded regions: their memory goes back, after IDLE_TRIM seconds with no job (a re-plan
-- soon after, the panel's or the trip's, reads the same regions again).
local idleSince = 0
NavGround.idleAt, NavGround.trimmedAt = nil, nil     -- GetTime() the last job ended, and of the last idle Trim
local function trimWhenIdle()
    idleSince = idleSince + 1
    NavGround.idleAt = GetTime and GetTime() or nil
    if not (C_Timer and C_Timer.After) then return NavGround:Trim() end
    local mark = idleSince
    local function check()
        if mark ~= idleSince or #runs ~= 0 then return end
        -- While a trip is followed its re-plans read the same regions again (a cold one cost 40% more time and 2.5x
        -- the garbage): kept, up to REGION_BYTES, until the trip ends
        local Nav = addon.Navigation
        if Nav and Nav.IsActive and Nav:IsActive() then
            for _, c in pairs(continents) do
                if (c.rbytes or 0) > NavGround.REGION_BYTES then NavGround.Evict(c, NavGround.REGION_BYTES, true) end
            end
            C_Timer.After(NavGround.IDLE_TRIM, check)
            return
        end
        NavGround:Trim()
        NavGround.trimmedAt = GetTime and GetTime() or nil
    end
    C_Timer.After(NavGround.IDLE_TRIM, check)
end

local function step()
    if #runs == 0 then
        if driver then driver:SetScript("OnUpdate", nil) end
        trimWhenIdle()
        return false
    end
    idleSince = idleSince + 1
    NavGround.idleAt = nil
    local run = runs[1]
    -- a job not yet started that nobody wants any more (a line for a step a newer plan replaced) is dropped
    while run and not run.started and run.alive and not run.alive() do
        table.remove(runs, 1)
        run = runs[1]
    end
    if not run then return true end
    run.started = true
    -- a bigger slice while the player waits on the open map for a line, not in combat (the map is a heavy frame anyway)
    local W = WorldMapFrame
    local mapOpen = W and W.IsShown and W:IsShown() and not (InCombatLockdown and InCombatLockdown())
    sliceBudget = mapOpen and NavGround.BUDGET_MAP_MS or NavGround.BUDGET_MS
    slicing = true
    sliceStart = clock()
    sliceId = sliceId + 1
    segStart = sliceStart
    nextCheck = work + CHECK
    local ok, err = coroutine.resume(run.co)
    local took = clock() - sliceStart
    slicing = false
    local st = NavGround.sliceStats
    st.n = st.n + 1
    if took > st.max then st.max, st.maxJob = took, run.name end
    if run.name ~= "load" and took > (st.maxWork or 0) then st.maxWork, st.maxWorkJob = took, run.name end
    if not ok then
        table.remove(runs, 1)
        if run.onError then run.onError(err) end
    elseif coroutine.status(run.co) == "dead" then
        table.remove(runs, 1)
    end
    return true
end

-- Runs fn() over frames (BUDGET_MS of work each), then calls done(results...). Without a frame to drive it, runs at
-- once (tests), unless NavGround.manual is set: then the jobs wait for NavGround:Drain().
-- `alive`, if given, is asked before the job starts: false drops it. Lines (name "line") go ahead of the jobs that
-- haven't started: they're what the player is looking at.
local function finish(done, ...)
    if slicing and clock() - sliceStart > sliceBudget * 0.5 then coroutine.yield() end
    return done(...)
end
function NavGround:Sliced(fn, done, onError, name, alive)
    local co = coroutine.create(function() finish(done, fn()) end)
    if self.sync or (not self.manual and not (CreateFrame and debugprofilestop)) then
        local ok, err = coroutine.resume(co)
        if not ok and onError then onError(err) end
        return
    end
    local run = { co = co, onError = onError, name = name, alive = alive }
    local at = #runs + 1
    if name == "line" then
        at = 1
        while runs[at] and (runs[at].started or runs[at].name == "line") do at = at + 1 end
    end
    tinsert(runs, at, run)
    if self.manual then return end
    if not driver then driver = CreateFrame("Frame") end
    if driver.SetScript then driver:SetScript("OnUpdate", step) end
end

-- For tests (NavGround.manual): runs the queued jobs to the end, a slice at a time as frames would.
function NavGround:Drain()
    while step() do end
end

-- For tests: one slice, as one frame would run.
function NavGround:Step() return step() end

-- Jobs still queued (tests).
function NavGround:Pending() return #runs, runs[1] and runs[1].name end

-- A route over frames: done(result) when finished; opts.onStretch(i, points) as each stretch is drawn, so the first
-- leg can show before the rest.
function NavGround:RouteAsync(instance, a, b, opts, done)
    self:Sliced(function() return self:Route(instance, a, b, opts) end, done, nil, "route")
end

-- ------------------------------------------------------------------------------------------------ in the addon

-- Behind the development option groundRouter (Options.lua): TravelGraph prices walks with these, MapRoute and
-- Navigation draw and follow a walk step's line from StepLine. Nothing here searches while the planner waits: every
-- answer is what an earlier job worked out over frames, or nil (the option off, another client, a continent without
-- data, an end off the mesh, or not worked out yet). On nil the caller does what it did before, and a job is queued;
-- when a job that was missed finishes, the trip being followed is planned again (Ready).

NavGround.WALK_DETOUR = 1.5          -- a walk over a zone border (WalkPrices' capFrom) is priced up to this times its straight yards
NavGround.REACH = 2000            -- yd: walks priced by a search only this far (pack.py's HUB_REACH)
NavGround.FAR = 6000              -- yd: ... but the trip's own walk, start to destination, over borders this far
NavGround.FAR_DETOUR = 5          -- ... priced up to this times its straight yards, as a ride's walk past REACH is
NavGround.OFF_LINE = 25           -- yd off a step's line before Navigation plans again (40 felt slow to react, 2026-12-19)
NavGround.NEAR = 60               -- yd: walk prices worked out from where the player was are used this close to it
NavGround.NEAR_FIXED = 5          -- yd: ... and those of a place that stays put (a destination) only this close: 60 yd
                                  -- away can be the foot of its cliff
NavGround.KEEP_LINE = 300         -- yd: a drawn line stands in for a new one starting this close to it, while that's drawn
NavGround.PRICE_CACHE = 24        -- walk-price answers kept
NavGround.REPLAN_GAP = 5          -- s: at most one re-plan for new ground answers this often

-- Nodes only ever walked to, never through, with the ground router on (pack.py's DEST_PREFIXES: not hubs).
local DEST_PREFIXES = { "TRAINER", "BANK", "AUCTION", "BATTLEMASTER", "BOOK", "REAGENT", "REPAIR", "VENDOR", "TRADE",
                        "STABLE", "RANKQUEST", "MANKRIKS" }
function NavGround.DestinationOnly(id)
    if type(id) ~= "string" then return false end
    for _, p in ipairs(DEST_PREFIXES) do
        if id:sub(1, #p) == p then return true end
    end
    return false
end

-- Where a ride leaves or arrives: walks to and from these are priced past REACH in their own zone. The Hinterlands' one
-- flight master, 2,400 yd off, was priced by way of the zone's border and lost to a walk 2.5 minutes slower (2026-12-31).
local RIDE_PREFIXES = { "TAXI_", "DOCK_", "ZEPPELIN_", "PORTAL_", "TRAM_" }
local GATE_PREFIXES = { "BORDER_", "ENTRANCE_", "PASS_", "CITY_", "UNDERCITY_" }    -- between two zones, or a zone and a city
local function prefixed(id, prefixes)
    if type(id) ~= "string" then return false end
    for _, p in ipairs(prefixes) do
        if id:sub(1, #p) == p then return true end
    end
    return false
end
function NavGround.Ride(id) return prefixed(id, RIDE_PREFIXES) end
function NavGround.Gate(id) return prefixed(id, GATE_PREFIXES) end

function NavGround:Active()
    return addon.RULESET == "forever" and addon.Options ~= nil and addon.Options:Get("groundRouter") == true
end

-- The query options for a character: its level and faction, and the road preference (Options:WalkMode: the
-- options page's or the route picker's Auto, Safest or Fastest).
function NavGround:QueryOpts(ctx)
    local mode = addon.Options:WalkMode()
    -- A ghost takes no fall damage and nothing attacks it: no reason to keep to roads (Shaun, 2026-12-13). Enemy
    -- ground is still priced as the faction's (the packed tables carry it).
    if ctx and ctx.ghost then mode = "fastest" end
    -- The drop tier: each zone's by the level, or the one the player fixed (groundDrops). A ghost takes no fall
    -- damage: every drop.
    local drops = { tier = NavGround.DROP_SETTING[addon.Options:Get("groundDrops") or "auto"] }
    if ctx and ctx.ghost then drops.tier = 2 end
    -- Offroading: how much steep climbing. It's about the attention a walk takes, not its risk, so a ghost keeps to it
    -- too (Shaun, 2026-12-21).
    local rough = NavGround.ROUGH_SETTING[addon.Options:Get("groundRough") or "any"] or 0
    return { level = ctx and ctx.level, mode = mode, faction = ctx and ctx.faction, drops = drops, rough = rough }
end

local function worldOf(place)
    local TG = addon.TravelGraph
    if place.world then return place.world.x, place.world.y, place.world.continent end
    if TG and TG.WorldPosition then return TG.WorldPosition(place) end
end

-- Whether the ground router answers for walks at a place (a node or { world }): on, and on a continent it has data
-- for. There, until its answers are in, the old fallbacks that build RoadNet's road and trail graphs and hops (tens of
-- MB) aren't used: walks are the straight line times the path factor meanwhile, and a step's line its two ends.
function NavGround:Covers(place)
    if not self:Active() or not place then return false end
    local _, _, inst = worldOf(place)
    return inst ~= nil and CONTINENTS[inst] ~= nil and self:DataAddon(inst) ~= nil
end

-- Why a walk step has no line, for the notices on the panel and the navigator: "missing" (its continent's data addon
-- isn't there or is turned off) and that addon's title, "noline" (no way found between its ends), or nil (it has one,
-- it's still coming, or it's short enough that straight there will do).
NavGround.SHORT_WALK = 40        -- yards
function NavGround:LineProblem(step)
    local path = step and step.method == "walk" and step.path
    if not (path and #path >= 2 and self:Covers(path[1])) then return nil end
    local x, y, inst = worldOf(path[1])
    local tx, ty = worldOf(path[#path])
    if x and tx and (x - tx) ^ 2 + (y - ty) ^ 2 < self.SHORT_WALK ^ 2 then return nil end
    if loadFailed[inst] then
        local name = self:DataAddon(inst)
        local title = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(name, "Title")
        return "missing", title or name
    end
    local g = step.ground
    return g and g.failed and not g.interim and "noline" or nil
end

-- A line, or a continent's data, came to nothing: the panel's route says so (the navigator looks each update).
local function lineFailed()
    if addon.Panel and addon.Panel.LinesFailed then addon.Panel:LinesFailed() end
end

-- A planner call that got nil because a job had to be queued: when one finishes, the trip is planned again with it.
local missed = false
local lastReady = -huge
local function now() return (GetTime and GetTime()) or os.time() end

-- What happened to the drawn lines, for /mzr ground draw: { t, event, text } newest last, the last 60. Events: line
-- (queued, with the step), nodata (its continent not loaded yet: asked again when it is), landed, failed, dropped,
-- stale (a newer plan's step), loaded (a continent), ready, and MapRoute's and RouteLines' redraws.
NavGround.drawTrace = {}
function NavGround.Trace(event, text)
    local t = NavGround.drawTrace
    t[#t + 1] = { t = now(), event = event, text = text }
    if #t > 60 then table.remove(t, 1) end
end

local retryQueued = false
local pricePending, hubPending = {}, nil      -- walk-price jobs and the hub walks' key, queued or running
local held = false                            -- Ready waited for them
local loading = {}                            -- continents being loaded: "quiet" (a preload), or true: a plan waits on it
local atOnce = 0                              -- re-plans of the panel's route still free of REPLAN_GAP (RouteShown)
local function loadWanted()
    for _, how in pairs(loading) do
        if how == true then return true end
    end
    return false
end

-- Whether answers a plan asked for are still on their way: the route on the panel says it may change.
function NavGround:Settling()
    return #pricePending > 0 or hubPending ~= nil or loadWanted() or retryQueued
end

-- The panel shows a route the player asked for (not one planned again for new answers): its first re-plans don't wait
-- for REPLAN_GAP, which is there for a route planned again and again as the player moves.
NavGround.AT_ONCE = 3
function NavGround:RouteShown() atOnce = self.AT_ONCE end

local function settled()
    if not NavGround:Settling() and addon.Panel and addon.Panel.GroundSettled then addon.Panel:GroundSettled() end
end

function NavGround:Ready()
    if not missed then return settled() end
    -- More answers on their way: planned again once, with all of them. Planned on the first one in, the trip missed
    -- the rest, and by the next re-plan (REPLAN_GAP later) a mounted player was too far on to use them.
    -- A continent being loaded too: the plan made meanwhile has none of its walks.
    if #pricePending > 0 or hubPending or loadWanted() then
        held = true
        return
    end
    held = false
    local Nav = addon.Navigation
    local trip = Nav and Nav.IsActive and Nav:IsActive()
    local function retry()
        if retryQueued or not (C_Timer and C_Timer.After) then return end
        retryQueued = true
        C_Timer.After(self.REPLAN_GAP, function()
            retryQueued = false
            NavGround:Ready()
        end)
    end
    -- Navigation's guard holds every re-plan nobody asked for: none on a taxi, a boat, a step that isn't a walk or
    -- through a loading screen (then the answers wait for the next plan: the trip goes on as it is), and one every
    -- few seconds from any source.
    if trip and Nav.MayReplan then
        local sample = self.sampleFn and self.sampleFn() or (Nav.Sample and Nav:Sample())
        local ok, why = Nav:MayReplan(sample)
        if not ok then
            if why == "gap" or why == "loading" then retry() else missed = false end
            return settled()
        end
    end
    if now() - lastReady < self.REPLAN_GAP then
        if trip or atOnce <= 0 then
            retry()
            return
        end
        atOnce = atOnce - 1
    end
    missed = false
    lastReady = now()
    NavGround.Trace("ready", trip and "trip" or "no trip")
    -- Lines a draw asked for before their continent was in are asked for again (the open map redraws).
    if addon.MapRoute and addon.MapRoute.LinesChanged then addon.MapRoute.LinesChanged() end
    if self.onReady then return self.onReady() end
    local Navigator = addon.Navigator
    if trip and Navigator and Navigator.Refine then Navigator:Refine("ground") end
    -- A route only shown on the panel (nothing followed) is planned again with the answers: it kept the estimates.
    if not trip and addon.Panel and addon.Panel.GroundReady then addon.Panel:GroundReady() end
    settled()
end

-- Loading a continent: its data addon (one call: the client reads the files) and then its own set-up over frames.
-- quiet (a preload): nobody is waiting on it, so nothing is planned again when it's in. rough: the offroading level
-- whose prices are wanted with it, loaded in the same job; the continent isn't handed out until they're in (or there
-- are none).
function NavGround:Ensure(instance, quiet, rough)
    rough = rough or 0
    local have = continents[instance]
    if have and roughReady(have, rough) then return have end
    if loadFailed[instance] or not CONTINENTS[instance] then return nil end
    -- Asked for while it loads (by a preload or for an earlier plan): this plan waits on it too. Not noted, a route
    -- planned again for other answers meanwhile was never planned with this continent's walks (Shaun, 2026-12-31).
    if not quiet then missed = true end
    if loading[instance] then
        if not quiet then loading[instance] = true end
        return nil
    end
    loading[instance] = quiet and "quiet" or true
    self:Sliced(function()
        local c = self:Continent(instance)
        if c then
            Tick()                          -- another file read: not in the same frame if this one's spent
            -- a level that isn't there (its addon turned off): the plain prices instead
            if not self:LoadRough(c, rough) and rough > 0 then self:LoadRough(c, 0) end
        end
        return c
    end, function()
        loading[instance] = nil
        if not continents[instance] then
            loadFailed[instance] = true
            NavGround.Trace("failed", "load " .. tostring(CONTINENTS[instance]) .. ": no data")
            lineFailed()
            if held then self:Ready() else settled() end    -- the others' answers were waiting on this one
            return
        end
        NavGround.Trace(quiet and "preload" or "loaded", ("%s %.0f ms"):format(CONTINENTS[instance],
            NavGround.loadMs[instance] or 0))
        self:Ready()
        -- Ready may hold its re-plan back (a gap, a flight): the lines asked for meanwhile are asked for again anyway.
        if addon.MapRoute and addon.MapRoute.LinesChanged then addon.MapRoute.LinesChanged() end
    end, function(err)
        loading[instance] = nil
        NavGround.Trace("failed", "load " .. tostring(CONTINENTS[instance]) .. ": " .. tostring(err))
        if held then self:Ready() else settled() end
    end, "load")
    have = continents[instance]              -- worked out at once only where nothing drives frames
    return have and roughReady(have, rough) and have or nil
end

-- The continent's data for a place's world position, with the player's faction's prices: c, x, y. Not loaded yet:
-- nil, and the load is queued.
local function hubSpot(c, place, x, y)
    local h = place.id and c.hubIndex[place.id]
    if h and place.id:find("^BORDER_") then
        return I24(c.N.hx, h * 6) / c.scale, I24(c.N.hx, h * 6 + 3) / c.scale
    end
    return x, y
end

NavGround.HubSpot = hubSpot          -- tools: where the pack put a border point

local function continentAt(place, ctx)
    local x, y, inst = worldOf(place)
    if not (x and inst and CONTINENTS[inst]) then return nil end
    local c = NavGround:Ensure(inst, nil, NavGround:QueryOpts(ctx).rough)
    if not (c and c.fac[factionLetter(ctx and ctx.faction)]) then return nil end
    -- a hub stands where the pack put it: a border crossing on a ledge the walkable ground doesn't reach was moved
    -- onto the nearest walkable ground (pack.py hubs)
    x, y = hubSpot(c, place, x, y)
    return c, x, y
end

-- Walk prices (yards on foot, OneToManyTimes: what a walk is compared with other ways to travel by) from place `from` to each of `places`
-- within REACH on its continent: { [index] = yards }, or nil when there's no answer (yet: the search is queued, and
-- the trip planned again when it's done). An answer worked out from a spot within NEAR yards is used: the player
-- moves while it's worked out. A search asked for more places answers for any of them: the start's search takes the
-- destinations along (TravelGraph departure), so the walk straight from the start to one costs no search of its own.
local priceCache = {}
-- How close to a spot asked from before its answer still holds. fixed: a place that stays put (a destination, a stop).
-- The player's own: at least as far as they ride until the next re-plan may use it (an epic mount does 70 yd in
-- REPLAN_GAP: each re-plan's prices were out of reach by the next one, which asked again, for as long as they rode).
local function nearOf(self, from, fixed)
    if fixed then return self.NEAR_FIXED end
    local speed = type(from.id) == "string" and from.id:find("^YOU_") and addon.PlayerRunSpeed and addon.PlayerRunSpeed()
    return max(self.NEAR, (speed or 0) * (self.REPLAN_GAP + 2))
end
-- The walks to one spot from each of `froms` (ids alike): OneToMany's results. A search from each: priced outwards from
-- the spot, as they once were, a drop off a cliff counted as a way up it and a climb as a way down, and 1 walk in 4 to 2
-- came out over 140 yd wrong (red-team finding 1, measured 2026-12-30). A place that is only ever walked to
-- (DestinationOnly) is left by a tour or a round trip alone: those are still one search outwards.
function NavGround:PricesInto(c, to, froms, ids, opts)
    local out, only, at = {}, {}, {}
    for k, from in ipairs(froms) do
        if NavGround.DestinationOnly(ids[k]) then
            only[#only + 1], at[#at + 1] = from, k
        else
            out[k] = self:OneToManyTimes(c, from, { to }, opts)[1]
        end
    end
    if #only > 0 then
        for j, r in ipairs(self:OneToManyTimes(c, to, only, opts)) do out[at[j]] = r end
    end
    return out
end
local function covers(e, ids)
    local stopped                       -- whether the place its search stopped at is asked for
    for _, id in ipairs(ids) do
        if not e.asked[id] then return false end
        if id == e.enough then stopped = true end
    end
    if e.enough and not stopped then
        for _, id in ipairs(ids) do
            if not (e.prices and e.prices[id]) then return false end
        end
    end
    return true
end
-- into: the walks from each of `places` to `from` instead (PricesInto).
function NavGround:WalkPrices(ctx, from, places, fixed, into)
    if not self:Active() then return nil end
    local c, fx, fy = continentAt(from, ctx)
    if not c then return nil end
    local targets, ids = {}, {}
    local r2, f2 = self.REACH * self.REACH, self.FAR * self.FAR
    -- places.far: priced past REACH too (one search to one place, AddDestination's walk straight there): true however
    -- far, "border" (over a zone border) within FAR and up to FAR_DETOUR times the straight distance.
    -- places.capFrom: the places from this index on (destinations over a zone border, TravelGraph departure) are
    -- priced only up to WALK_DETOUR times their straight distance: one over a ridge, reached only the long way round,
    -- would keep the search going over half the zone; the trip goes through the nodes between instead
    -- places.enough: once the place at this index is reached the search stops: anywhere further off is no use on the way
    -- to it, and counts as answered for a question with that place in it
    local caps, anyCap, enough = {}, false, nil
    for i, p in ipairs(places) do
        local x, y, inst = worldOf(p)
        if x and inst == c.instance then x, y = hubSpot(c, p, x, y) end
        local d2 = x and inst == c.instance and (x - fx) ^ 2 + (y - fy) ^ 2
        local over = d2 and d2 > r2
        local ride = over and not places.far and self.Ride(p.id)
        if d2 and (not over or ride or places.far == true or (places.far and d2 <= f2)) then
            targets[#targets + 1] = { x, y }
            ids[#ids + 1] = p.id or (x .. "," .. y)
            if places.enough == i then enough = #ids end
            if places.capFrom and i >= places.capFrom then
                caps[#targets] = self.WALK_DETOUR * math.max(sqrt(d2), self.NEAR)
                anyCap = true
            elseif over and places.far ~= true then
                caps[#targets] = self.FAR_DETOUR * sqrt(d2)
                anyCap = true
            end
        end
    end
    if #targets == 0 then return nil end
    local opts = self:QueryOpts(ctx)
    local _, bandKey = self:Bands(c, opts.level, opts.mode, opts.drops)
    local sig = c.instance .. "|" .. factionLetter(opts.faction) .. bandKey .. "r" .. opts.rough .. (into and "<" or "")
    local near2 = nearOf(self, from, fixed) ^ 2
    for k = #priceCache, 1, -1 do
        local e = priceCache[k]
        if e.sig == sig and (e.x - fx) ^ 2 + (e.y - fy) ^ 2 <= near2 and covers(e, ids) then
            local out, any = {}, false
            for i, p in ipairs(places) do
                local x, y = worldOf(p)
                local v = e.prices[p.id or (tostring(x) .. "," .. tostring(y))]
                if v then out[i], any = v, true end
            end
            return any and out or nil
        end
    end
    missed = true
    for _, e in ipairs(pricePending) do
        if e.sig == sig and (e.x - fx) ^ 2 + (e.y - fy) ^ 2 <= near2 and covers(e, ids) then return nil end
    end
    local asked = {}
    for _, id in ipairs(ids) do asked[id] = true end
    local job = { sig = sig, x = fx, y = fy, asked = asked, enough = enough and ids[enough] }
    pricePending[#pricePending + 1] = job
    opts.searchOnly, opts.enough = true, enough
    if anyCap then opts.caps = caps end
    local function finish(res)
        for k, e in ipairs(pricePending) do
            if e == job then table.remove(pricePending, k) break end
        end
        if not res then
            if held then self:Ready() else settled() end    -- the others' answers were waiting on this one
            return
        end
        local prices = {}
        for k, r in ipairs(res) do
            if r.status == "ok" then prices[ids[k]] = r.cost end
        end
        priceCache[#priceCache + 1] = { sig = sig, x = fx, y = fy, prices = prices, asked = asked, enough = job.enough }
        if #priceCache > self.PRICE_CACHE then table.remove(priceCache, 1) end
        self:Ready()
    end
    self:Sliced(function()
        if into then return self:PricesInto(c, { fx, fy }, targets, ids, opts) end
        return self:OneToManyTimes(c, { fx, fy }, targets, opts)
    end, finish,
        function() finish(nil) end, "prices")
    local e = priceCache[#priceCache]
    if e and e.sig == sig and e.x == fx and e.y == fy then return self:WalkPrices(ctx, from, places, fixed, into) end
    return nil                                  -- queued (worked out at once only where nothing drives frames)
end

-- The player's continent, its load queued (so the hub walks are there for the first route).
function NavGround:LoadPlayerContinent(quiet)
    if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition and C_Map.GetWorldPosFromMapPos) then return end
    local mapID = C_Map.GetBestMapForUnit("player")
    local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return end
    local ok, inst = pcall(C_Map.GetWorldPosFromMapPos, mapID, pos)
    if ok and CONTINENTS[inst] then self:Ensure(inst, quiet, self:QueryOpts().rough) end
end

-- The player's continent's data, loaded PRELOAD_DELAY s after a loading screen (login, /reload, a new continent) and
-- out of combat (Shaun, 2026-12-13): reading the data addon's file is one frame of a few hundred ms, which then falls
-- in the login rather than in the first route there. A trip to another continent still pays it once.
NavGround.PRELOAD_DELAY = 5
local preloadWanted = false
function NavGround:Preload()
    if not self:Active() then return end
    if InCombatLockdown and InCombatLockdown() then
        preloadWanted = true            -- PLAYER_REGEN_ENABLED
        return
    end
    preloadWanted = false
    self:LoadPlayerContinent(true)
end
function NavGround:OnPreloadEvent(event)
    if event == "PLAYER_REGEN_ENABLED" then
        if preloadWanted then self:Preload() end
    elseif C_Timer and C_Timer.After then
        C_Timer.After(self.PRELOAD_DELAY, function() NavGround:Preload() end)
    end
end
if CreateFrame then
    local f = CreateFrame("Frame")
    if f and f.RegisterEvent and f.SetScript then
        f:RegisterEvent("PLAYER_ENTERING_WORLD")
        f:RegisterEvent("PLAYER_REGEN_ENABLED")
        f:SetScript("OnEvent", function(_, event) NavGround:OnPreloadEvent(event) end)
    end
end

-- Hub-to-hub walk prices (as time, HubTimes) on every continent loaded, for a character: { [fromID] = { [toID] = yards } } and a key that
-- changes when they do (TravelGraph's edge cache), or nil. A new key's prices are decoded over frames (nil till then).
local hubWalks = {}
function NavGround:HubWalks(ctx)
    if not self:Active() then return nil end
    self:LoadPlayerContinent()
    local opts = self:QueryOpts(ctx)
    local f = factionLetter(opts.faction)
    local keys, list = {}, {}
    local insts = {}
    for inst in pairs(continents) do insts[#insts + 1] = inst end      -- (Ensure may add to continents)
    for _, inst in ipairs(insts) do
        local c = self:Ensure(inst, nil, opts.rough)
        if c and c.fac[f] then
            local _, k = self:Bands(c, opts.level, opts.mode, opts.drops)
            keys[#keys + 1] = inst .. ":" .. f .. k .. "r" .. opts.rough
            list[#list + 1] = c
        end
    end
    if #keys == 0 then return nil end
    table.sort(keys)
    local key = table.concat(keys, ",")
    if hubWalks.key == key then return hubWalks.walks, key end
    missed = true
    if hubPending ~= key then
        hubPending = key
        self:Sliced(function()
            local out = {}
            for _, c in ipairs(list) do
                local prices = self:HubTimes(c, opts)
                if prices then
                    local hubs = c.N.hubs
                    for h, row in pairs(prices) do
                        local m = out[hubs[h + 1]] or {}
                        for t, v in pairs(row) do m[hubs[t + 1]] = v end
                        out[hubs[h + 1]] = m
                        Tick()
                    end
                end
            end
            return out
        end, function(out)
            if hubPending == key then hubPending = nil end
            hubWalks = { key = key, walks = out }
            self:Ready()
        end, function()
            if hubPending == key then hubPending = nil end
            if held then self:Ready() else settled() end
        end, "hubs")
    end
    if hubWalks.key == key then return hubWalks.walks, key end
    return nil
end

-- Each point's climb: height gained per yard on the ground (negative going down) from it over the next CLIMB_RUN
-- yards of the line, or up to a jump (a drop, a lift, a door), whichever is first; a jump's own start point has none.
-- A single short leg's heights are too jumpy to colour by. For the travel colours (MapRoute.TravelColor).
NavGround.CLIMB_RUN = 12
function NavGround.Climbs(pts)
    local n = #pts
    for i = 1, n do
        local p = pts[i]
        p.climb = nil
        if p.z and not p.jump and i < n then
            local run, j = 0, i
            while j < n do
                local a, b = pts[j], pts[j + 1]
                run = run + sqrt((b.world.x - a.world.x) ^ 2 + (b.world.y - a.world.y) ^ 2)
                j = j + 1
                if run >= NavGround.CLIMB_RUN or b.jump then break end
            end
            local zj = pts[j].z
            if zj and run > 0.5 then p.climb = (zj - p.z) / run end
        end
    end
    return pts
end

-- The ground's heights under a straight leg a-b that starts in polygon sp: { yards along, z, ... } where it crosses
-- from one polygon to the next, ends included; nil when the leg leaves the mesh.
local function legHeights(c, sp, a, b)
    local ok, path = raycast(c, sp, a[1], a[2], b[1], b[2])
    if not ok then return nil end
    local dx, dy = b[1] - a[1], b[2] - a[2]
    local yards = sqrt(dx * dx + dy * dy)
    local out = { 0, a[3] }
    for k = 1, #path - 1 do
        local xs, ys, zs = polyVerts(c, path[k])
        local _, t = clipSeg(a[1], a[2], b[1], b[2], xs, ys)
        if t and t * yards > out[#out - 1] then
            -- the height where it leaves this polygon, on the edge it leaves by (the nearest one)
            local x, y = a[1] + dx * t, a[2] + dy * t
            local best, z = huge, nil
            local j = #xs
            for i = 1, #xs do
                local ex, ey = xs[i] - xs[j], ys[i] - ys[j]
                local len = ex * ex + ey * ey
                local u = len > 0 and max(0, min(1, ((x - xs[j]) * ex + (y - ys[j]) * ey) / len)) or 0
                local d = (xs[j] + ex * u - x) ^ 2 + (ys[j] + ey * u - y) ^ 2
                if d < best then best, z = d, zs[j] + (zs[i] - zs[j]) * u end
                j = i
            end
            out[#out + 1], out[#out + 2] = t * yards, z
        end
        Tick()
    end
    out[#out + 1], out[#out + 2] = yards, b[3]
    return out
end

-- Where a leg's ground changes how steeply it climbs: { x, y, z } spots between a and b, for the travel colours. A leg
-- is often hundreds of yards, straight over hills, and one climb for the whole of it coloured the way down a hill by
-- the way up (Shaun, 2026-12-21). Measured every CLIMB_RUN yards; stretches within about CLIMB_BAND of each other, and
-- everything flat or going down, stay in one piece.
NavGround.CLIMB_BAND = 0.1
local function climbSpots(c, sp, a, b)
    local run, band = NavGround.CLIMB_RUN, NavGround.CLIMB_BAND
    local yards = sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
    if yards < 2 * run then return nil end
    local h = legHeights(c, sp, a, b)
    if not h then return nil end
    local out, k, z0, was = {}, 1, a[3], nil
    local n = floor(yards / run)
    for i = 1, n do
        local s = i == n and yards or i * run           -- the last piece takes what's left over
        while h[k + 2] < s and h[k + 4] do k = k + 2 end
        local s0, s1 = h[k], h[k + 2]
        local z = s1 > s0 and h[k + 1] + (h[k + 3] - h[k + 1]) * min(1, (s - s0) / (s1 - s0)) or h[k + 3]
        local from = (i - 1) * run
        local level = floor(max(0, (z - z0) / (s - from)) / band + 0.5)
        if was and level ~= was then
            local t = from / yards
            out[#out + 1] = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, z0 }
        end
        was, z0 = level, z
    end
    return out
end
NavGround.ClimbSpots = climbSpots

-- A walk step's line on the ground: its points { world = { continent, x, y }, drop = true at a drop's edge, z, swim
-- (the leg from it is mostly swum), jump (a drop, lift or door starts there), climb (NavGround.Climbs) }, its
-- seconds at RUN and its priced cost; nil until drawn. The first call starts the drawing over frames (each part of
-- the step's path in turn); onDrawn() is called when it's done. A step drawn again after the options change is
-- drawn afresh (the key).
local recentLines = {}       -- the last few lines drawn, newest first (StepLine's stand-ins, and reused as they are)
local RECENT = 8             -- lines kept: a trip's walks, with a few to spare
local REUSE = 1              -- yd: a line between spots this close to a drawn one's ends is that line

-- The points to draw for a walk step: its ground line once drawn, else the one standing in for it, else nil.
function NavGround:LinePoints(step)
    local g = step.ground
    if not g then return nil end
    return g.done and g.points or g.interim
end

function NavGround:StepLine(step, ctx, onDrawn)
    if not (self:Active() and step.method == "walk" and step.path and #step.path >= 2) then return nil end
    ctx = ctx or { level = UnitLevel and UnitLevel("player"), faction = UnitFactionGroup and UnitFactionGroup("player"),
                   ghost = UnitIsGhost and UnitIsGhost("player") or nil }
    local opts = self:QueryOpts(ctx)
    local key = ("%s|%s|%s|%s|%d|%d"):format(tostring(opts.level), opts.mode, tostring(opts.faction),
        tostring(opts.drops and opts.drops.tier), opts.rough, #step.path)
    local g = step.ground
    if g and g.key == key then return g.done and g or nil end
    local settings = key:match("^(.*)|")        -- without the path's length: a line depends on its two ends only
    -- One search from the step's first point to its last. The planner's nodes between them are only how its graph
    -- got there: walking through each would walk through any town on the way, a hostile one too (Camp Mojache for an
    -- Alliance player, Stage 3 in-game test), where the ground router prices and keeps out of it by itself.
    local parts = {}
    for _, i in ipairs({ 1, #step.path }) do
        local c, x, y = continentAt(step.path[i], ctx)
        if not c then                           -- no data here, or its load is queued: asked again when it's in
            NavGround.Trace("nodata", step.text)
            return nil
        end
        if parts[1] and parts[1][1] ~= c then return nil end
        parts[#parts + 1] = { c, x, y }
    end
    g = { key = key }
    step.ground = g
    -- Until it's drawn, the last line drawn to the same end from close by stands in for it. Navigation plans again as
    -- the player walks on, and every new plan's steps are new: without this, the road's way (RoadNet, which knows
    -- nothing of hostile towns) was what showed most of the time (Camp Mojache, Stage 3 in-game test).
    local sx, sy, ex, ey = parts[1][2], parts[1][3], parts[#parts][2], parts[#parts][3]
    -- A line already drawn between the same two spots, in the same settings, is this one: a re-plan makes new steps
    -- for walks whose ends didn't move (every walk after the first), and each was searched and drawn again.
    for _, old in ipairs(recentLines) do
        if old.settings == settings and old.c == parts[1][1] and abs(old.sx - sx) < REUSE and abs(old.sy - sy) < REUSE
            and abs(old.ex - ex) < REUSE and abs(old.ey - ey) < REUSE then
            g.points, g.seconds, g.cost, g.done = old.points, old.seconds, old.cost, true
            NavGround.Trace("reused", step.text)
            if onDrawn then
                if C_Timer and C_Timer.After then C_Timer.After(0, function()
                    if step.ground == g then onDrawn(step) end
                end) else onDrawn(step) end
            end
            return g
        end
    end
    for _, old in ipairs(recentLines) do
        if old.settings == settings and old.c == parts[1][1] and abs(old.ex - ex) < 5 and abs(old.ey - ey) < 5 then
            -- From this step's start (the player, on a re-plan) to the spot on the old line nearest it, then on along that
            -- line (to its nearest corner, the arrow pointed back at one far behind; Shaun, 2026-12-23): drawn as it was,
            -- it began where the old walk did, away from the player, and the walked part is only cut off when the player
            -- stands on the line, which they don't after leaving it (the minimap after a re-plan, Badlands, 2026-12-19).
            local pts, best, bestD, bx, by = old.points, 1, huge, nil, nil
            for i = 1, #pts - 1 do
                local p, q = pts[i].world, pts[i + 1].world
                local dx, dy = q.x - p.x, q.y - p.y
                local len = dx * dx + dy * dy
                local t = len > 0 and max(0, min(1, ((sx - p.x) * dx + (sy - p.y) * dy) / len)) or 0
                local x, y = p.x + dx * t, p.y + dy * t
                local d = (x - sx) ^ 2 + (y - sy) ^ 2
                if d < bestD then best, bestD, bx, by = i, d, x, y end
            end
            -- Close to the line, however far along it: measured from where it began, a long walk lost its stand-in.
            if bestD <= NavGround.KEEP_LINE ^ 2 then
                -- the way there and the rest of that leg have the leg's own swim and climb (the travel colours)
                local at, inst = pts[best], parts[1][1].instance
                local interim = { { world = { continent = inst, x = sx, y = sy }, swim = at.swim, climb = at.climb } }
                if bestD > REUSE * REUSE then
                    interim[2] = { world = { continent = inst, x = bx, y = by }, swim = at.swim, climb = at.climb }
                end
                for i = best + 1, #pts do interim[#interim + 1] = pts[i] end
                g.interim = interim
                break
            end
        end
    end
    NavGround.Trace("line", ("%s (%d points of path, key %s)"):format(tostring(step.text), #step.path, key))
    self:Sliced(function()
        local pts, seconds, cost = {}, 0, 0
        for i = 2, #parts do
            local a, b = parts[i - 1], parts[i]
            if a[1] ~= b[1] then return nil end
            local r = self:Route(a[1], { a[2], a[3] }, { b[2], b[3] }, opts)
            if r.status ~= "ok" then return nil end
            local drops, jumpAt = {}, {}
            for _, j in ipairs(r.jumps) do
                local at = floor(j[1][1] * 10 + 0.5) .. ":" .. floor(j[1][2] * 10 + 0.5)
                if j[3] == 1 then drops[at] = true end
                jumpAt[at] = true
            end
            for k, p in ipairs(r.points) do
                local last = pts[#pts]
                if not (last and abs(last.world.x - p[1]) < 0.01 and abs(last.world.y - p[2]) < 0.01) then
                    local at = floor(p[1] * 10 + 0.5) .. ":" .. floor(p[2] * 10 + 0.5)
                    pts[#pts + 1] = {
                        world = { continent = a[1].instance, x = p[1], y = p[2] },
                        drop = drops[at] or nil,
                        z = p[3], swim = p.sw and p.sw >= 0.5 or nil, jump = jumpAt[at] or nil,
                    }
                end
                local here, nextP = pts[#pts], r.points[k + 1]
                if nextP and p.poly and not here.jump and not here.swim then
                    for _, m in ipairs(climbSpots(a[1], p.poly, p, nextP) or {}) do
                        pts[#pts + 1] = { world = { continent = a[1].instance, x = m[1], y = m[2] }, z = m[3] }
                    end
                end
                Tick()
            end
            NavGround.Climbs(pts)
            seconds = seconds + r.seconds
            cost = cost + r.cost
        end
        return pts, seconds, cost
    end, function(pts, seconds, cost)
        if step.ground ~= g then
            NavGround.Trace("stale", step.text)
            return
        end
        if not pts then
            g.failed = true
            NavGround.Trace("failed", tostring(step.text) .. ": no route")
            lineFailed()
            return
        end
        NavGround.Trace("landed", ("%s: %d points, %.0f yd"):format(tostring(step.text), #pts, cost))
        g.points, g.seconds, g.cost, g.done = pts, seconds, cost, true
        g.interim = nil
        -- The last few lines drawn, in the saved variables (written on /reload or logout), so an in-game report can
        -- be replayed offline: ends, character, mode, and what it cost.
        if MapzerothRebuildDB then
            local log = MapzerothRebuildDB.groundLines or {}
            MapzerothRebuildDB.groundLines = log
            local st = self.lastStats or {}
            tinsert(log, 1, {
                at = date and date("%Y-%m-%d %H:%M:%S") or nil, instance = parts[1][1].instance,
                from = { sx, sy }, to = { ex, ey }, level = opts.level, mode = opts.mode, faction = opts.faction,
                rough = opts.rough,
                text = step.text, cost = cost, seconds = seconds, points = #pts,
                settled = st.settled, drawSettled = st.drawSettled,
            })
            log[6] = nil
        end
        tinsert(recentLines, 1, { settings = settings, c = parts[1][1], sx = sx, sy = sy, ex = ex, ey = ey, points = pts,
            seconds = seconds, cost = cost })
        recentLines[RECENT + 1] = nil
        if onDrawn then onDrawn(step) end
    end, function(err)
        g.failed = true
        NavGround.Trace("failed", tostring(step.text) .. ": " .. tostring(err))
        lineFailed()
    end, "line", function()
        local alive = step.ground == g
        if not alive then NavGround.Trace("dropped", step.text) end
        return alive
    end)
    return g.done and g or nil
end

-- For tests: forget the walk-price answers, the hub walks and the queued jobs.
-- For tests: the queued jobs' names, in the order they'll run.
function NavGround:JobNames()
    local out = {}
    for i, run in ipairs(runs) do out[i] = run.name or "?" end
    return out
end

function NavGround:ResetJobs()
    for k in pairs(priceCache) do priceCache[k] = nil end
    for k in pairs(pricePending) do pricePending[k] = nil end
    for k in pairs(runs) do runs[k] = nil end
    hubWalks, hubPending, missed, lastReady, retryQueued, held, atOnce = {}, nil, false, -huge, false, false, 0
    for k in pairs(loading) do loading[k] = nil end
    for k in pairs(recentLines) do recentLines[k] = nil end
end
