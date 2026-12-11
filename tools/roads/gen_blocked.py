"""Generate Data/Forever/Blocked.lua: ground a walk can't cross, and trails, the ways round it, per continent.

    python tools/roads/gen_blocked.py               # all continents (run after gen_roads.py: roads are kept open)
    python tools/roads/gen_blocked.py --check       # also the known cases (CHECKS) on the shipped cells

Blocked ground comes from the game's own files at full resolution (gen_parts.walkable: terrain over gen_parts.LIMIT
degrees or missing, and model collision standing on the ground, with roads and the ground round nodes kept open),
then goes to CELL-yd cells (2x2 quads): a cell is blocked when at least CELL_RULE of its 4 quads are. Blocked pieces
under MIN_CELLS go (rocks and trees are walked round within a cell), and open pockets of up to FILL cells that
blocked ground rings are filled (a hilltop or a ledge no walk reaches).

Trails: the middle lines of the open ground (Zhang-Suen thinning of the open cells, traced into a graph, spurs under
MIN_SPUR and loops under LOOP pruned, Douglas-Peucker with DP_EPS) and roads' hops, kept only where they keep at
least CLEAR yd from blocked ground... RoadNet adds them to the continent's roads: the way round a ridge where no
road goes. Piers, bridges and tunnels (decks.py: walkable model surfaces) go in as trails too. In choosing the way a yard of trail scores as a yard of open ground does.

Output: addon.RoadBlocked = { cell, origin, [instance] = { r0 = first row, "row", ... } } in the same run format
as Steep.lua was (gen_steep.encode), and addon.RoadTrails = { [instance] = { "trail", ... } }: each trail's cells,
the first (row, column) and then each step zigzagged (encode_trail), in gen_steep.number's digits.
"""
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)
sys.path.insert(0, TOOLS)
sys.path.insert(0, os.path.join(REPO, "tests"))

import quads                     # noqa: E402
import gen_parts                 # noqa: E402
import gen_steep as gs           # noqa: E402
import gen_roads as gr           # noqa: E402
from raster import thin, dilate  # noqa: E402

OUT = os.path.join(REPO, "Data", "Forever", "Blocked.lua")
CELL = 2 * quads.SP     # ~8.33 yd
ORIGIN = quads.ORIGIN
CELL_RULE = 2           # of a cell's 4 quads blocked: the cell is blocked
MIN_CELLS = 6           # blocked pieces smaller than this go
FILL = 60               # cells: enclosed open pockets up to this are filled
TRAIL_SPECK = 150       # cells (~10,000 sq yd): blocked pieces smaller than this are left out of the trails' ground
                        # (a trail would ring every rock field; a walk crosses them by the open-leg test)
MIN_SPUR = 30           # cells (~250 yd): dead-end trail stubs shorter than this go
LOOP = 150              # cells: closed trail loops shorter than this go
MIN_COMP = 200          # cells: trail pieces shorter than this in all go
SHORT = 1               # cells: junction-to-junction edges this short are contracted
DP_EPS = 1.5            # cells
DEEP = 1.5              # yd of water over the ground: swum
# --fine (trial, 2026-12-10): one quad per cell (~4.17 yd) instead of 2x2, the sizes below scaled to match, and
# --out <path> to write somewhere other than the shipped file.
FINE = "--fine" in sys.argv
if FINE:
    CELL = quads.SP
    MIN_CELLS, FILL, TRAIL_SPECK = MIN_CELLS * 4, FILL * 4, TRAIL_SPECK * 4
    MIN_SPUR, LOOP, MIN_COMP, SHORT, DP_EPS = MIN_SPUR * 2, LOOP * 2, MIN_COMP * 2, SHORT * 2, DP_EPS * 2
# --detour <window> (2026-12-10): inside that navsim window's zone (or, for "world", every continent's mesh:
# tools/navsim/detour.py world), a quad is open where the Detour navmesh's main ground covers it and blocked where it
# doesn't; deep water keeps the old rule (tools/navsim/detour.py cover()).
DETOUR = sys.argv[sys.argv.index("--detour") + 1] if "--detour" in sys.argv else None
if "--out" in sys.argv:
    OUT = os.path.abspath(sys.argv[sys.argv.index("--out") + 1])
# yd round a node where models (buildings, roosts, piers) don't block: wider than gen_parts' own 30, or a town's
# buildings left a flight master or a dock with no walk out (Ratchet, Morgan's Vigil, Thorium Point, 2026-12-07).
NODE_CLEAR = 60.0


def detour_override(instance, q, b, log):
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "navsim"))
    import json
    import audit_detours
    import compare
    world = DETOUR == "world"
    d = os.path.join(compare.CACHE, ("w%d" % instance if world else DETOUR) + "_dt")
    if not os.path.exists(os.path.join(d, "cover.npz")) or \
            json.load(open(os.path.join(d, "meta.json")))["instance"] != instance:
        return b
    z = np.load(os.path.join(d, "cover.npz"))
    cov, R0, C0 = z["cover"], int(z["r0"]) - q["q0r"], int(z["c0"]) - q["q0c"]
    H, W = cov.shape
    rs, cs = slice(max(R0, 0), min(R0 + H, b.shape[0])), slice(max(C0, 0), min(C0 + W, b.shape[1]))
    c = cov[rs.start - R0:rs.stop - R0, cs.start - C0:cs.stop - C0]
    if world:       # everywhere the mesh's map tiles reach
        inzone = np.ones(c.shape, bool)
    else:
        zone_of = audit_detours.zone_of_area()
        areas = compare.ZONES[DETOUR][0]
        ids = [int(i) for i in np.unique(q["area"]) if zone_of.get(int(i), int(i)) in areas]
        inzone = np.isin(q["area"][rs, cs], ids)
    old = b[rs, cs]
    # Deep water (swim only, 2) keeps the old map's say: RoadNet doesn't price swimming outside its hand-drawn
    # RoadWater, so opening every lake and channel would have routes "walk" across them at running speed.
    new = np.where(inzone & (c != 2), c != 1, old)
    log("  detour %s: %d quads in the zone, blocked %d -> %d (opened %d, closed %d)" % (
        DETOUR, inzone.sum(), (old & inzone).sum(), (new & inzone).sum(), (old & ~new).sum(), (~old & new).sum()))
    b = b.copy()
    b[rs, cs] = new
    return b


def cells(instance, log):
    """(blocked cells, r0, c0) for one continent: r0/c0 the absolute cell row/col of [0, 0]."""
    import dump_geometry
    q = quads.load(instance, log=log)
    pts = dump_geometry.node_points().get(instance, ())
    rc = [((ORIGIN - x) / quads.SP - q["q0r"], (ORIGIN - y) / quads.SP - q["q0c"]) for x, y in pts]
    gen_parts.NODE_CLEAR = NODE_CLEAR
    q, free = gen_parts.walkable(instance, gen_parts.LIMIT, rc, log)
    b = ~free
    if DETOUR:
        b = detour_override(instance, q, b, log)
    # Piers (decks.py) are open ground on the flat map: nothing stands over them. Tunnels aren't cleared: that would
    # open the mountain over them (their trails are the way through).
    import decks
    _, _, _, deck = decks.load(instance, log)
    kind = decks.KINDS.get(instance)
    # Only a deck over deep water (a pier) is cleared: Dalaran's floor over its steep ramparts is a deck too, and
    # clearing that opened the city's wall all round. A bridge over a gorge needs no clearing: its trail is the way.
    b &= ~(deck & ((kind & 1) != 0) & ((kind & decks.UNDERGROUND) == 0))
    H, W = b.shape
    H2, W2 = H // 2 * 2, W // 2 * 2
    if FINE:
        blocked = b.copy()
    else:
        n = b[:H2, :W2].reshape(H2 // 2, 2, W2 // 2, 2).sum(axis=(1, 3))
        blocked = n >= CELL_RULE
    lab = gs.label(blocked)
    blocked &= np.bincount(lab.ravel())[lab] >= MIN_CELLS
    bg = gs.label(~blocked)
    edge = np.unique(np.concatenate([bg[0], bg[-1], bg[:, 0], bg[:, -1]]))
    sizes = np.bincount(bg.ravel())
    blocked |= (bg > 0) & (sizes[bg] <= FILL) & ~np.isin(bg, edge)
    with np.errstate(invalid="ignore"):
        deep = (q["water"] - q["ground"]) > DEEP
    if FINE:
        return blocked, deep, q["q0r"], q["q0c"]
    deep = deep[:H2, :W2].reshape(H2 // 2, 2, W2 // 2, 2).sum(axis=(1, 3)) >= 2
    return blocked, deep, q["q0r"] // 2, q["q0c"] // 2


def trails(blocked, deep, r0, c0, log):
    """Middle lines of the open ground out of deep water, as world-yard polylines."""
    t0 = time.time()
    m = blocked.copy()
    lab = gs.label(m)
    m &= np.bincount(lab.ravel())[lab] >= TRAIL_SPECK
    sk = thin(~m & ~deep)
    log("  thinned: %d cells (%.0fs)" % (sk.sum(), time.time() - t0))
    pixels = set(zip(*np.nonzero(sk)))
    saved = gr.SHORT, gr.MIN_SPUR, gr.LOOP, gr.MIN_COMP
    gr.SHORT, gr.MIN_SPUR, gr.LOOP, gr.MIN_COMP = SHORT, MIN_SPUR, LOOP, MIN_COMP
    try:
        g = gr.trace(pixels)
        gr.contract_short(g)
        gr.merge_deg2(g)
        gr.drop_loops(g)
        gr.prune_spurs(g)
        gr.drop_loops(g)
        gr.drop_small(g)
        gr.merge_deg2(g)
    finally:
        gr.SHORT, gr.MIN_SPUR, gr.LOOP, gr.MIN_COMP = saved
    out = []
    for p in g.edges.values():
        q = [(r + r0, c + c0) for r, c in gr.dp(p, DP_EPS)]
        q = [v for i, v in enumerate(q) if i == 0 or v != q[i - 1]]
        if len(q) >= 2:
            out.append(q)
    log("  trails: %d lines, %d points (%.0fs)" % (len(out), sum(len(p) for p in out), time.time() - t0))
    return out


def deck_lines(instance, log):
    """Piers, bridges and tunnels (decks.py) as more trails: the ways over deep water, a gorge or through a ridge
    that the flat blocked map can't show. They go in as trails, not roads, so the blocked map isn't cleared along them
    (a tunnel would open the mountain over it)."""
    import decks
    q, _, _, deck = decks.load(instance, log)
    out = decks.lines(deck, q, log)
    if FINE:                                    # decks.lines gives 2x2-quad cells
        out = [[(2 * r, 2 * c) for r, c in p] for p in out]
    log("  decks: %d lines, %d points" % (len(out), sum(len(p) for p in out)))
    return out


def zig(v):
    return 2 * v if v >= 0 else -2 * v - 1


def encode_trail(p):
    """A trail's cells (absolute row, col) as one string: the first cell, then each step from the one before
    (zigzag: 2v for v >= 0, -2v - 1 below), each number as gen_steep.number writes them."""
    s = gs.number(p[0][0]) + gs.number(p[0][1])
    for (r1, c1), (r2, c2) in zip(p, p[1:]):
        s += gs.number(zig(r2 - r1)) + gs.number(zig(c2 - c1))
    return s


# Known cases, from a node or map spot to another, on the shipped cells (8-way, inside a box round the two with
# MARGIN yd to spare): (map, ax, ay, bx, by, what it should be). "none": no way at all within the box; "walk": a way
# under 3 straight lines.
CHECKS = [
    (1426, 28.8, 69.0, 46.5, 52.0, "none", "Coldridge Valley to Kharanos: ringed by mountains, the way is the tunnel"),
    (2548, 25.4, 71.6, 39.5, 75.5, "walk", "Riverglades road to the valley: the way north and down (walked 2026-12-08)"),
    # The cells find a way round by the Burning Steppes (about 2000 yd); not yet checked in game.
    (1433, 85.0, 32.0, 26.5, 45.0, "walk", "Redridge's east strip to Lakeshire, round the ring of mountains"),
    (1438, 55.9, 89.5, 55.5, 52.5, "none", "Rut'theran to Dolanaar: up the tree"),
    (1416, 18.0, 65.0, 22.0, 82.0, "walk", "Dalaran's square to outside its south gate"),
]
MARGIN = 600


def check(blocked, r0, c0, instance, log):
    import heapq
    import dump_geometry
    bounds = dump_geometry.map_bounds()
    for mapID, ax, ay, bx, by, want, what in CHECKS:
        minX, minY, maxX, maxY, inst = bounds[mapID]
        if inst != instance:
            continue

        def cell(x, y):
            X, Y = maxX - y / 100 * (maxX - minX), maxY - x / 100 * (maxY - minY)
            return int((ORIGIN - X) / CELL) - r0, int((ORIGIN - Y) / CELL) - c0
        (sr, sc), (tr, tc) = cell(ax, ay), cell(bx, by)
        m = int(MARGIN / CELL)
        R0, R1 = max(min(sr, tr) - m, 0), min(max(sr, tr) + m + 1, blocked.shape[0])
        C0, C1 = max(min(sc, tc) - m, 0), min(max(sc, tc) + m + 1, blocked.shape[1])
        free = ~blocked[R0:R1, C0:C1]
        s, t = (sr - R0, sc - C0), (tr - R0, tc - C0)
        for p in (s, t):                       # an end on blocked ground starts from the nearest open cell
            if not free[p]:
                rr, cc = np.nonzero(free)
                k = int(np.argmin((rr - p[0]) ** 2 + (cc - p[1]) ** 2))
                free[p] = True
                free[rr[k], cc[k]] = True
        dist = {s: 0.0}
        heap = [(0.0, s)]
        found = None
        while heap:
            d, u = heapq.heappop(heap)
            if u == t:
                found = d
                break
            if d > dist[u]:
                continue
            for dr in (-1, 0, 1):
                for dc in (-1, 0, 1):
                    v = (u[0] + dr, u[1] + dc)
                    if (dr or dc) and 0 <= v[0] < free.shape[0] and 0 <= v[1] < free.shape[1] and free[v]:
                        nd = d + (1.4142 if dr and dc else 1.0)
                        if nd < dist.get(v, 1e18):
                            dist[v] = nd
                            heapq.heappush(heap, (nd, v))
        line = np.hypot(sr - tr, sc - tc)
        got = "none" if found is None else ("walk" if found < 3 * line else "detour")
        log("  check %s: %s (%s%s)" % ("ok" if got == want else "FAILED", what, got,
                                       "" if found is None else ", %.0f yd, straight %.0f" % (found * CELL, line * CELL)))


def main():
    t0 = time.time()
    log = lambda s: print(s, flush=True)     # noqa: E731
    L = [
        "-- Blocked.lua (Forever) -- GENERATED by tools/roads/gen_blocked.py from the game's own terrain and models, do not",
        "-- hand-edit.",
        "-- RoadBlocked: ground a walk can't cross (terrain over %d degrees, walls, buildings, big rocks). Rows of %.4f-yd"
        % (gen_parts.LIMIT, CELL),
        "-- cells from world X %.4f southward; each row its blocked runs, (gap, length) in cells from world Y %.4f" % (ORIGIN, ORIGIN),
        "-- eastward, each number base 32, low digit first, \"0-9A-V\" a last digit and \"W-Za-z-_\" one with more to come.",
        "-- RoadTrails: the middle lines of the open ground, the ways round it where no road goes. Each a string of cells:",
        "-- the first (row, column, absolute), then each step from the one before, zigzag (2v, or -2v - 1 below 0).",
        "",
        "local addonName, addon = ...",
        "",
        "addon.RoadBlocked = {",
        "    cell = %.6f, origin = %.6f," % (CELL, ORIGIN),
    ]
    T = ["", "addon.RoadTrails = {"]
    for _, instance, name in quads.CONTINENTS:
        log(name)
        blocked, deep, r0, c0 = cells(instance, log)
        if "--check" in sys.argv:
            check(blocked, r0, c0, instance, log)
        first, rows = gs.encode(blocked, r0, c0)
        L.append("    [%d] = { r0 = %d,   -- %s" % (instance, first, name))
        for k in range(0, len(rows), 8):
            L.append("        " + " ".join('"%s",' % s for s in rows[k:k + 8]))
        L.append("    },")
        polys = trails(blocked, deep, r0, c0, log)
        polys += deck_lines(instance, log)
        T.append("    [%d] = {   -- %s" % (instance, name))
        enc = [encode_trail(p) for p in polys]
        for k in range(0, len(enc), 6):
            T.append("        " + " ".join('"%s",' % e for e in enc[k:k + 6]))
        T.append("    },")
    L.append("}")
    T.append("}")
    text = "\n".join(L + T) + "\n"
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    log("wrote %s (%.0f KB, trails %.0f KB) in %.0fs" % (os.path.relpath(OUT, REPO), len(text) / 1024,
                                                     len("\n".join(T)) / 1024, time.time() - t0))


if __name__ == "__main__":
    main()
