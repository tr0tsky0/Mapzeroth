"""Audit: where a straight walk inside one container would cross ground the terrain says is cut off.

    python tools/roads/audit_detours.py                     # every continent, writes tools/detours_report.txt
    python tools/roads/audit_detours.py --limit 45          # steep from 45 degrees instead of gen_steep's 50
    python tools/roads/audit_detours.py --ignore-regions    # the drawn regions (Containers.lua) left out: a check
                                                            # that the audit finds the cut-offs already drawn
    python tools/roads/audit_detours.py --only 0            # one continent (instance id)
    python tools/roads/audit_detours.py --images            # also each flagged zone's map art with the pieces marked (audit_cache/, gitignored)

Why: the planner walks straight between any two places in one container (a zone, or a cut-off part of one with a
region drawn in Containers.lua). Where the terrain makes the real way much longer than the straight line, that is a
route over a ridge (Riverglades' western highlands, Redridge's east strip, Rut'theran, all found by players).

How: steep ground as gen_steep.py makes it (the same cleaning: hilltops filled, specks dropped, roads cleared), at
--limit degrees, on its 8.33-yd cells; each cell's zone from the terrain's own area id (the MCNK header's area, walked
up the AreaTable to its zone). A container's ground is its zone's cells (and inside its region, or outside its
zone's regions). From every outdoor node of a container, walking distance over its free cells (8-way Dijkstra) is
compared with the straight line to every cell of its ground. A cell counts as cut off from a node when the walk is
RATIO times the line or more (or there's none) and the line is at least MIN_LINE yd. Cells cut off from a node are
grouped into pieces; each piece of MIN_PIECE cells or more is reported with the nodes it is cut off from (more than
half its cells), as long as some other node reaches it (under a tenth cut off). Only ground on the container's own map
counts. Reading it: a piece cut off from one node usually means that node stands somewhere odd (a cave mouth, a gap the
raster closes); a piece cut off from a group of nodes and reached from another group is a split worth checking.

What it can't see: the steep raster only knows terrain over LIMIT degrees at 8.33 yd, so a thin ridge with a gap in
the raster reads as passable (the Riverglades ridge leaks at 50 degrees: 1,219 yd round by the gap against the real
way's ~3,000). Models (rocks, buildings) and water don't count. So a piece it reports is a lead to check on the map,
and a ridge it misses can still be there.
"""
import collections
import io
import multiprocessing
import os
import struct
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)
sys.path.insert(0, TOOLS)
sys.path.insert(0, os.path.join(REPO, "tests"))

import gen_steep as gs          # noqa: E402
from adt import Wdt, chunks     # noqa: E402
from casc import Casc           # noqa: E402
import wdc5                     # noqa: E402

CACHE = os.path.join(HERE, "audit_cache")
REPORT = os.path.join(TOOLS, "detours_report.txt")
AREA_TABLE = 1353545            # DBFilesClient/AreaTable.db2
RATIO = 1.6                     # walk / straight line at or over this: cut off from that node
MIN_LINE = 200.0                # yd: nearer cells aren't judged (a walk round a rock is no detour)
MIN_PIECE = 300                 # cells (~21,000 sq yd): smaller cut-off pieces aren't reported
CELL, ORIGIN, CPT = gs.CELL, gs.ORIGIN, gs.CPT


def arg(name, default=None):
    if name in sys.argv:
        i = sys.argv.index(name)
        return sys.argv[i + 1]
    return default


# --- terrain: steep cells and each cell's zone ----------------------------------------------------------------------

def zone_of_area():
    """area id -> its zone's area id (walked up the AreaTable's parents)."""
    parent = {r["id"]: r["vals"][3] for r in wdc5.read(Casc().read_fdid(AREA_TABLE))}

    def top(a):
        seen = 0
        while parent.get(a) and seen < 10:
            a, seen = parent[a], seen + 1
        return a
    return {a: top(a) for a in parent}


def raster(wdt_id, instance, limit):
    """(steep, zone, r0, c0): gen_steep's cleaned steep cells at `limit` degrees, and each cell's zone area id."""
    os.makedirs(CACHE, exist_ok=True)
    path = os.path.join(CACHE, "terrain_%d_%d.npz" % (instance, limit))
    if os.path.exists(path):
        z = np.load(path)
        return z["steep"], z["zone"], int(z["r0"]), int(z["c0"])
    gs.LIMIT = limit
    areas = {}
    real_tile = gs.tile_steep

    def tile_steep(d):                      # also each chunk's area id, 4x4 cells per chunk
        a = np.zeros((CPT, CPT), np.int32)
        for cid, p, s in chunks(d):
            if cid == "MCNK":
                ix, iy = struct.unpack_from("<II", d, p + 4)
                a[iy * 4:iy * 4 + 4, ix * 4:ix * 4 + 4] = struct.unpack_from("<I", d, p + 0x34)[0]
        areas[id(d)] = a
        return real_tile(d)

    real_terrain = gs.terrain
    zone_tiles = {}

    def terrain(c, wdt):                    # gen_steep's own, keeping each tile's areas by place
        w = Wdt(c.read_fdid(wdt))
        tiles = [k for k, e in w.maid.items() if e[0]]
        xs, ys = [k[0] for k in tiles], [k[1] for k in tiles]
        tx0, ty0 = min(xs), min(ys)
        W, H = (max(xs) - tx0 + 1) * CPT, (max(ys) - ty0 + 1) * CPT
        steep = np.zeros((H, W), bool)
        ground = np.full((2 * H, 2 * W), np.nan, np.float32)
        zone = np.zeros((H, W), np.int32)
        for (x, y) in tiles:
            d = c.read_fdid(w.maid[(x, y)][0])
            if d:
                r, k = (y - ty0) * CPT, (x - tx0) * CPT
                steep[r:r + CPT, k:k + CPT], ground[2 * r:2 * r + gs.Q, 2 * k:2 * k + gs.Q] = tile_steep(d)
                zone[r:r + CPT, k:k + CPT] = areas.pop(id(d))
        zone_tiles["zone"] = zone
        return steep, ground, ty0, tx0, len(tiles)

    gs.terrain = terrain
    try:
        steep, r0, c0 = gs.continent(Casc(), wdt_id, instance, lambda s: print(s, flush=True))
    finally:
        gs.terrain = real_terrain
    top = zone_of_area()
    zone = zone_tiles["zone"]
    zone = np.vectorize(lambda a: top.get(int(a), int(a)), otypes=[np.int32])(zone) if zone.size else zone
    np.savez_compressed(path, steep=steep, zone=zone, r0=r0, c0=c0)
    return steep, zone, r0, c0


# --- the addon's places ---------------------------------------------------------------------------------------------

NODES = r"""
local ignoreRegions = ...
if ignoreRegions then
    for _, own in pairs(addon.Containers or {}) do own.region = nil end
end
addon.World:Build()
local cityMap = {}
for _, city in pairs(addon.Cities or {}) do if not city.area then cityMap[city.mapID] = true end end
local out = {}
addon.World:ForEachNode(function(n)
    local c = addon.World:GetNodeContainer(n.id)
    local path = c.path
    if ignoreRegions then
        -- a part that is only a region's (its nodes placed there by the region or a [sub] mark) counts as its zone
        local own = addon.Containers and addon.Containers[path]
        if own and own.__region then path = c.parent.path end
    end
    if n.mapID and n.x and n.y then
        out[#out + 1] = table.concat({ n.id, path, n.mapID, n.x, n.y,
            (addon.World:GetFlag(c, "indoor") or cityMap[n.mapID]) and 1 or 0 }, "\t")
    end
end)
local regions = {}
for path, own in pairs(addon.Containers or {}) do
    local r = own.__region or own.region
    if r and not ignoreRegions then
        local pts = {}
        for i = 1, #r do pts[i] = r[i] end
        regions[#regions + 1] = path .. "\t" .. r.mapID .. "\t" .. table.concat(pts, ",")
    end
end
return table.concat(out, "\n"), table.concat(regions, "\n")
"""

MARK_REGIONS = r"""
for _, own in pairs(addon.Containers or {}) do own.__region = own.region end
"""


def addon_places(ignore_regions):
    import harness
    lua = harness.new_runtime()
    lua.execute(harness.PRELUDE)
    lua.execute(MARK_REGIONS)
    nodes_text, regions_text = lua.execute(NODES, ignore_regions)
    nodes = []
    for line in (nodes_text or "").splitlines():
        i, path, m, x, y, indoor = line.split("\t")
        nodes.append(dict(id=i, container=path, mapID=int(m), x=float(x), y=float(y), indoor=indoor == "1"))
    regions = []
    for line in (regions_text or "").splitlines():
        path, m, pts = line.split("\t")
        v = [float(t) for t in pts.split(",")]
        regions.append(dict(container=path, mapID=int(m), pts=list(zip(v[0::2], v[1::2]))))
    return nodes, regions


def world(bounds, mapID, x, y):
    b = bounds.get(mapID)
    if not b:
        return None
    minX, minY, maxX, maxY, inst = b
    return inst, maxX - y * (maxX - minX), maxY - x * (maxY - minY)


def map_xy(bounds, mapID, X, Y):
    minX, minY, maxX, maxY, _ = bounds[mapID]
    return (maxY - Y) / (maxY - minY), (maxX - X) / (maxX - minX)


# --- the walk -------------------------------------------------------------------------------------------------------

def dijkstra(free, src):
    """8-way walking distance in cells over `free` from src (row, col); inf where there's no way."""
    import heapq
    H, W = free.shape
    dist = np.full(free.shape, np.inf)
    dist[src] = 0.0
    heap = [(0.0, src[0], src[1])]
    steps = ((-1, 0, 1.0), (1, 0, 1.0), (0, -1, 1.0), (0, 1, 1.0),
             (-1, -1, 1.41421), (-1, 1, 1.41421), (1, -1, 1.41421), (1, 1, 1.41421))
    pop, push = heapq.heappop, heapq.heappush
    while heap:
        d, r, c = pop(heap)
        if d > dist[r, c]:
            continue
        for dr, dc, w in steps:
            rr, cc = r + dr, c + dc
            if 0 <= rr < H and 0 <= cc < W and free[rr, cc]:
                nd = d + w
                if nd < dist[rr, cc]:
                    dist[rr, cc] = nd
                    push(heap, (nd, rr, cc))
    return dist


def snap(free, r, c, reach=6):
    best = None
    for rr in range(max(r - reach, 0), min(r + reach + 1, free.shape[0])):
        for cc in range(max(c - reach, 0), min(c + reach + 1, free.shape[1])):
            if free[rr, cc]:
                d = (rr - r) ** 2 + (cc - c) ** 2
                if best is None or d < best[0]:
                    best = (d, rr, cc)
    return best and (best[1], best[2])


def pieces(mask):
    lab = gs.label(mask)
    sizes = np.bincount(lab.ravel())
    return lab, sizes


def audit_container(job):
    """One container: its ground's cells cut off from each of its nodes, grouped into pieces."""
    name, ground, free, sources = job
    H, W = ground.shape
    rows, cols = np.mgrid[0:H, 0:W]
    cut = np.zeros(ground.shape, np.int32)           # how many nodes each cell is cut off from
    by = collections.defaultdict(list)                # piece -> node ids, filled below
    per_node = []
    for nid, (r, c) in sources:
        s = snap(free, r, c)
        if not s:
            per_node.append((nid, None))
            continue
        dist = dijkstra(free, s) * CELL
        line = np.hypot(rows - r, cols - c) * CELL
        off = ground & free & (line >= MIN_LINE) & ~(dist < RATIO * line)
        cut += off
        per_node.append((nid, off))
    lab, sizes = pieces(cut > 0)
    out = []
    marks = np.zeros(ground.shape, np.int16)          # reported pieces, numbered as listed
    for p in np.nonzero(sizes >= MIN_PIECE)[0]:
        if p == 0:
            continue
        cells = lab == p
        n = int(cells.sum())
        from_nodes = [nid for nid, off in per_node if off is not None and (off & cells).sum() > n // 2]
        # Ground no node walks to well is left out: land the zone's own cells can't reach at all (a plateau, a shore
        # reached through the next zone) is where nobody stands. A piece some nodes reach and others only by a long
        # way round is a ridge the straight walks cross.
        reach = [nid for nid, off in per_node if off is not None and (off & cells).sum() < n // 10]
        if not from_nodes or not reach:
            continue
        rr, cc = np.nonzero(cells)
        out.append(dict(size=n, reach=len(reach), r=float(rr.mean()), c=float(cc.mean()),
                        r_lo=int(rr.min()), r_hi=int(rr.max()), c_lo=int(cc.min()), c_hi=int(cc.max()),
                        nodes=from_nodes, unreached=int(sum(1 for nid, off in per_node if off is not None)),
                        label=int(p)))
    out.sort(key=lambda d: -d["size"])
    for i, d in enumerate(out):
        marks[lab == d["label"]] = i + 1
    return name, out, [nid for nid, off in per_node if off is None], marks


def map_art(mapID):
    """The map's own world map art (UiMapXMapArt -> UiMapArtTile), 1002 x 668 for its 0-1."""
    import io as _io
    from PIL import Image
    c = Casc()
    art = [r["vals"][1] for r in wdc5.read(c.read_fdid(1957217)) if r["parent"] == mapID]
    if not art:
        return None
    tiles = [r["vals"] for r in wdc5.read(c.read_fdid(1957210)) if r["parent"] == art[0] and r["vals"][2] == 0]
    rows, cols = max(t[0] for t in tiles) + 1, max(t[1] for t in tiles) + 1
    tw, th = Image.open(_io.BytesIO(c.read_fdid(tiles[0][3]))).size
    mosaic = Image.new("RGB", (cols * tw, rows * th))
    for row, col, _, fid in tiles:
        mosaic.paste(Image.open(_io.BytesIO(c.read_fdid(fid))).convert("RGB"), (col * tw, row * th))
    return mosaic.crop((0, 0, 1002, 668))


def picture(path, mapID, bounds, job, marks, found, steep, rabs, cabs, R0, C0):
    """The zone's map with what the audit saw on it: steep ground darkened, reported pieces in red and numbered as
    in the report, the container's nodes as blue dots."""
    from PIL import Image, ImageDraw
    art = map_art(mapID)
    if art is None:
        return
    W, H = art.size
    minX, minY, maxX, maxY, _ = bounds[mapID]
    py, px = np.mgrid[0:H, 0:W]
    X = maxX - (py + 0.5) / H * (maxX - minX)
    Y = maxY - (px + 0.5) / W * (maxY - minY)
    r = np.floor((ORIGIN - X) / CELL).astype(int) - (rabs - R0)
    c = np.floor((ORIGIN - Y) / CELL).astype(int) - (cabs - C0)
    a = np.asarray(art).astype(np.float32)
    ok = (r >= 0) & (r < steep.shape[0]) & (c >= 0) & (c < steep.shape[1])
    st = np.zeros((H, W), bool)
    st[ok] = steep[r[ok], c[ok]]
    a[st] *= 0.55
    rs, cs = r - R0, c - C0
    ok2 = (rs >= 0) & (rs < marks.shape[0]) & (cs >= 0) & (cs < marks.shape[1])
    mk = np.zeros((H, W), np.int16)
    mk[ok2] = marks[rs[ok2], cs[ok2]]
    a[mk > 0] = a[mk > 0] * 0.4 + np.array([255, 40, 40]) * 0.6
    img = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(img)
    _, _, _, sources = job
    for _, (sr, sc) in sources:
        Xn = ORIGIN - (sr + rabs + 0.5) * CELL
        Yn = ORIGIN - (sc + cabs + 0.5) * CELL
        u, v = (maxY - Yn) / (maxY - minY) * W, (maxX - Xn) / (maxX - minX) * H
        d.ellipse((u - 4, v - 4, u + 4, v + 4), fill=(40, 90, 255), outline=(255, 255, 255))
    for i in range(len(found)):
        ys, xs = np.nonzero(mk == i + 1)
        if len(xs):
            x, y = float(xs.mean()), float(ys.mean())
            d.rectangle((x - 9, y - 9, x + 11, y + 11), fill=(0, 0, 0))
            d.text((x - 4, y - 6), str(i + 1), fill=(255, 255, 0))
    img.save(os.path.join(CACHE, "detours_%s.png" % path.replace(".", "_")))


def in_poly(pts, x, y):
    inside, j = False, len(pts) - 1
    for i in range(len(pts)):
        (xi, yi), (xj, yj) = pts[i], pts[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
            inside = not inside
        j = i
    return inside


def main():
    import dump_geometry
    limit = int(arg("--limit", gs.LIMIT))
    only = arg("--only")
    ignore = "--ignore-regions" in sys.argv
    t0 = time.time()
    bounds = dump_geometry.map_bounds()
    nodes, regions = addon_places(ignore)
    lines = ["Detour audit (tools/roads/audit_detours.py), steep from %d degrees, ratio %.1f, line %d yd, piece %d cells%s"
             % (limit, RATIO, MIN_LINE, MIN_PIECE, ", regions left out" if ignore else ""), ""]
    for wdt_id, instance, cname in gs.CONTINENTS:
        if only is not None and int(only) != instance:
            continue
        print("%s: terrain" % cname, flush=True)
        steep, zone, r0, c0 = raster(wdt_id, instance, limit)
        H, W = steep.shape

        def cell(X, Y):
            return int((ORIGIN - X) / CELL) - r0, int((ORIGIN - Y) / CELL) - c0

        # Containers on this continent: their outdoor nodes, and their zone (the area most of their nodes stand in).
        by_container = collections.defaultdict(list)
        for n in nodes:
            w = world(bounds, n["mapID"], n["x"], n["y"])
            if not w or w[0] != instance or n["indoor"]:
                continue
            r, c = cell(w[1], w[2])
            if 0 <= r < H and 0 <= c < W:
                by_container[n["container"]].append((n["id"], (r, c), n))
        jobs, meta = [], {}
        for path, members in sorted(by_container.items()):
            zones = collections.Counter(int(zone[r, c]) for _, (r, c), _ in members if zone[r, c])
            if not zones:
                continue
            z = zones.most_common(1)[0][0]
            ground = zone == z
            # A drawn region: its container's ground is the region; its zone's is the rest.
            for reg in regions:
                b = bounds.get(reg["mapID"])
                if not b or b[4] != instance:
                    continue
                mine = reg["container"] == path
                parentOf = reg["container"].rsplit(".", 1)[0] == path
                if not (mine or parentOf):
                    continue
                rr, cc = np.nonzero(ground)
                if not len(rr):
                    continue
                X = ORIGIN - (rr + r0 + 0.5) * CELL
                Y = ORIGIN - (cc + c0 + 0.5) * CELL
                u, v = map_xy(bounds, reg["mapID"], X, Y)
                inside = np.array([in_poly(reg["pts"], a, bb) for a, bb in zip(u, v)], bool)
                keep = inside if mine else ~inside
                g2 = np.zeros_like(ground)
                g2[rr[keep], cc[keep]] = True
                ground = g2
            # Only the ground on the container's map (the zone's area runs past its map in places).
            mapID = collections.Counter(m["mapID"] for _, _, m in members).most_common(1)[0][0]
            rr, cc = np.nonzero(ground)
            if len(rr):
                u, v = map_xy(bounds, mapID, ORIGIN - (rr + r0 + 0.5) * CELL, ORIGIN - (cc + c0 + 0.5) * CELL)
                keep = (u >= 0) & (u <= 1) & (v >= 0) & (v <= 1)
                ground = np.zeros_like(ground)
                ground[rr[keep], cc[keep]] = True
            if not ground.any():
                continue
            rr, cc = np.nonzero(ground)
            R0, R1, C0, C1 = rr.min(), rr.max() + 1, cc.min(), cc.max() + 1
            sub = ground[R0:R1, C0:C1]
            free = sub & ~steep[R0:R1, C0:C1]
            sources = [(nid, (r - R0, c - C0)) for nid, (r, c), _ in members if R0 <= r < R1 and C0 <= c < C1]
            if not sources:
                continue
            jobs.append((path, sub, free, sources))
            meta[path] = (R0, C0, mapID, z)
        print("%s: %d containers, %d nodes (%.0fs)" % (cname, len(jobs), sum(len(j[3]) for j in jobs), time.time() - t0),
              flush=True)
        jobs.sort(key=lambda j: -j[1].sum() * len(j[3]))
        with multiprocessing.Pool(max(1, (os.cpu_count() or 2) - 2)) as pool:
            results = pool.map(audit_container, jobs, chunksize=1)
        lines.append("== %s ==" % cname)
        flagged = 0
        for path, found, unsnapped, marks in sorted(results, key=lambda t: t[0]):
            R0, C0, mapID, z = meta[path]
            if unsnapped:
                lines.append("%s: nodes on no walkable ground (left out): %s" % (path, ", ".join(unsnapped)))
            for i, p in enumerate(found):
                flagged += 1
                X = ORIGIN - (p["r"] + R0 + r0 + 0.5) * CELL
                Y = ORIGIN - (p["c"] + C0 + c0 + 0.5) * CELL
                u, v = map_xy(bounds, mapID, X, Y)
                lines.append("%s: piece %d, %d cells (%d sq yd) round %.1f, %.1f on map %d, cut off from %d of %d nodes (reached from %d): %s"
                             % (path, i + 1, p["size"], p["size"] * CELL * CELL, 100 * u, 100 * v, mapID,
                                len(p["nodes"]), p["unreached"], p["reach"], ", ".join(p["nodes"][:8])
                                + (" ..." if len(p["nodes"]) > 8 else "")))
            if "--images" in sys.argv and found:
                job = next(j for j in jobs if j[0] == path)
                picture(path, mapID, bounds, job, marks, found, steep, R0 + r0, C0 + c0, R0, C0)
        lines.append("%d pieces flagged" % flagged)
        lines.append("")
    with open(REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote %s (%.0fs)" % (os.path.relpath(REPORT, REPO), time.time() - t0))


if __name__ == "__main__":
    main()
