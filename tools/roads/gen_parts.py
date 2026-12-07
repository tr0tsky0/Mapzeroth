"""Walkable parts of each zone, generated from the game's own terrain and models (phase 1: report and pictures).

    python tools/roads/gen_parts.py                 # every continent, writes tools/parts_report.txt
    python tools/roads/gen_parts.py --only 0        # one continent (instance id)
    python tools/roads/gen_parts.py --images        # also each split zone's map art with its parts (audit_cache/)
    python tools/roads/gen_parts.py --limit 50      # slope limit in degrees (default LIMIT)

Ground is blocked, per terrain quad (~4.17 yd), where:
  * the terrain is steeper than LIMIT degrees (quads.py: the steepest of the quad's four triangles), or missing;
  * a model's collision stands on it (models.py: walls, buildings, big rocks).
Then cleared again: a corridor along every road in Roads.lua (a road is walkable whatever its banks), and model
blocking within NODE_CLEAR yd of a node (trainers stand in buildings, flight masters on roost models). Water is
walkable here (swum): deep water is a cost for the drawn walk, not a wall between parts.

A zone's ground is the quads whose terrain area (the MCNK header's, walked up the AreaTable) is the zone, widened by
ZONE_PAD quads so a corridor along the zone's edge isn't cut by the chunk-sized area boundary. Its walkable ground is
split into 8-connected parts; each outdoor node (indoor containers and capitals' own maps left out) goes to the part
it stands in, or the nearest within SNAP yd. A zone with nodes in more than one part is split: the parts are walls
apart, and the only way between them is a pass node (a tunnel, a gate, a lift) or another zone.

The hand-drawn regions (Containers.lua) are what this has to reproduce: the report says for each whether its nodes
came out in a part of their own.
"""
import collections
import os
import sys
import time

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)
sys.path.insert(0, TOOLS)
sys.path.insert(0, os.path.join(REPO, "tests"))

import quads                     # noqa: E402
import models                    # noqa: E402
import gen_steep as gs           # noqa: E402
import audit_detours as ad       # noqa: E402
from raster import dilate        # noqa: E402

REPORT = os.path.join(TOOLS, "parts_report.txt")
LIMIT = 45              # degrees: steeper terrain can't be walked up. 50 let Coldridge Valley out over its ring of
                        # mountains (a 120-yd climb at 43-50 degrees from the valley to the Kharanos side); 45 holds it
ROAD_CLEAR = 6.0        # yd either side of a road's centre-line
NODE_CLEAR = 30.0       # yd round a node where models don't block
ZONE_PAD = 4            # quads
SNAP = 40.0             # yd: a node off walkable ground joins the nearest part this near
MIN_PART = 50           # quads (~870 sq yd): smaller parts with a node are reported as "boxed in" (a node in a nook)
SP, ORIGIN = quads.SP, quads.ORIGIN


def arg(name, default=None):
    if name in sys.argv:
        return sys.argv[sys.argv.index(name) + 1]
    return default


def disc(shape, centres, radius):
    """Bool mask of discs (quad units) round (row, col) centres."""
    img = Image.new("L", (shape[1], shape[0]), 0)
    d = ImageDraw.Draw(img)
    for r, c in centres:
        d.ellipse((c - radius, r - radius, c + radius, r + radius), fill=255)
    return np.asarray(img) > 0


def walkable(instance, limit, node_rc, log=print):
    q = quads.load(instance, log=log)
    lo, hi = models.load(instance, log=log)
    with np.errstate(invalid="ignore"):
        steep = ~(q["slope"] <= limit)                # nan (no terrain) counts as blocked
    model = models.blocked(lo, hi)
    model &= ~disc(model.shape, node_rc, NODE_CLEAR / SP)
    blocked = steep | model
    img = Image.new("L", (blocked.shape[1], blocked.shape[0]), 0)
    d = ImageDraw.Draw(img)
    width = max(1, round(2 * ROAD_CLEAR / SP)) + 1
    for p in gs.road_polys(instance):
        d.line([((ORIGIN - wy) / SP - q["q0c"], (ORIGIN - wx) / SP - q["q0r"]) for wx, wy in p], fill=255, width=width)
    road = np.asarray(img) > 0
    blocked &= ~road
    log("  blocked: %.1f%% steep, %.2f%% models, %.2f%% after clearing" % (
        100 * steep.mean(), 100 * model.mean(), 100 * blocked.mean()))
    return q, ~blocked


def zone_grid(q, top):
    ids, inv = np.unique(q["area"], return_inverse=True)
    lut = np.array([top.get(int(a), int(a)) for a in ids], np.int32)
    return lut[inv].reshape(q["area"].shape)


def snap(lab, r, c, reach):
    H, W = lab.shape
    r0, r1, c0, c1 = max(r - reach, 0), min(r + reach + 1, H), max(c - reach, 0), min(c + reach + 1, W)
    win = lab[r0:r1, c0:c1]
    rr, cc = np.nonzero(win)
    if not len(rr):
        return 0
    d = (rr + r0 - r) ** 2 + (cc + c0 - c) ** 2
    i = int(np.argmin(d))
    return int(win[rr[i], cc[i]])


def picture(path, mapID, bounds, lab, R0, C0, q, parts, members):
    art = ad.map_art(mapID)
    if art is None:
        return
    W, H = art.size
    minX, minY, maxX, maxY, _ = bounds[mapID]
    py, px = np.mgrid[0:H, 0:W]
    X = maxX - (py + 0.5) / H * (maxX - minX)
    Y = maxY - (px + 0.5) / W * (maxY - minY)
    r = np.floor((ORIGIN - X) / SP).astype(int) - q["q0r"] - R0
    c = np.floor((ORIGIN - Y) / SP).astype(int) - q["q0c"] - C0
    ok = (r >= 0) & (r < lab.shape[0]) & (c >= 0) & (c < lab.shape[1])
    L = np.zeros((H, W), np.int64)
    L[ok] = lab[r[ok], c[ok]]
    a = np.asarray(art).astype(np.float32)
    a[(L == 0) & ok] *= 0.45
    pal = [(255, 60, 60), (60, 200, 255), (255, 210, 40), (120, 255, 90), (230, 90, 255), (255, 140, 0),
           (0, 255, 200), (255, 255, 255)]
    for i, p in enumerate(parts):
        m = L == p
        a[m] = a[m] * 0.55 + np.array(pal[i % len(pal)]) * 0.45
    img = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(img)
    for n, part in members:
        u, v = n["x"] * W, n["y"] * H
        col = pal[parts.index(part) % len(pal)] if part in parts else (0, 0, 0)
        d.ellipse((u - 5, v - 5, u + 5, v + 5), fill=col, outline=(0, 0, 0))
    img.save(os.path.join(quads.CACHE, "parts_%s.png" % path.replace(".", "_")))


def main():
    import dump_geometry
    limit = float(arg("--limit", LIMIT))
    only = arg("--only")
    t0 = time.time()
    bounds = dump_geometry.map_bounds()
    nodes, _ = ad.addon_places(True)                  # containers as if no region were drawn
    real, regions = ad.addon_places(False)
    real_of = {n["id"]: n["container"] for n in real}
    region_paths = {r["container"] for r in regions}
    top = ad.zone_of_area()
    lines = ["Walkable parts (tools/roads/gen_parts.py): slope limit %g degrees, roads cleared %g yd, models cleared %g yd "
             "round nodes, snap %g yd" % (limit, ROAD_CLEAR, NODE_CLEAR, SNAP), ""]
    region_found = {}
    for wdt_id, instance, cname in quads.CONTINENTS:
        if only is not None and int(only) != instance:
            continue
        log = lambda s: print(s, flush=True)       # noqa: E731
        log("%s" % cname)
        q = quads.load(instance, log=log)
        H, W = q["slope"].shape
        placed = []
        for n in nodes:
            w = ad.world(bounds, n["mapID"], n["x"], n["y"])
            if not w or w[0] != instance or n["indoor"]:
                continue
            r = int((ORIGIN - w[1]) / SP) - q["q0r"]
            c = int((ORIGIN - w[2]) / SP) - q["q0c"]
            if 0 <= r < H and 0 <= c < W:
                placed.append((n, r, c))
        q, free = walkable(instance, limit, [(r, c) for _, r, c in placed], log)
        zone = zone_grid(q, top)
        by_container = collections.defaultdict(list)
        for n, r, c in placed:
            by_container[n["container"]].append((n, r, c))
        lines.append("== %s ==" % cname)
        split = 0
        for path, members in sorted(by_container.items()):
            zs = collections.Counter(int(zone[r, c]) for _, r, c in members if zone[r, c])
            if not zs:
                continue
            z = zs.most_common(1)[0][0]
            rr, cc = np.nonzero(zone == z)
            pad = ZONE_PAD + int(SNAP / SP) + 1
            R0, R1 = max(rr.min() - pad, 0), min(rr.max() + pad + 1, H)
            C0, C1 = max(cc.min() - pad, 0), min(cc.max() + pad + 1, W)
            ground = dilate(zone[R0:R1, C0:C1] == z, ZONE_PAD) & free[R0:R1, C0:C1]
            lab = gs.label(ground)
            sizes = np.bincount(lab.ravel())
            got = []
            for n, r, c in members:
                p = snap(lab, r - R0, c - C0, int(SNAP / SP))
                got.append((n, p))
            parts = collections.OrderedDict()
            for n, p in got:
                parts.setdefault(p, []).append(n)
            named = sorted((p for p in parts if p), key=lambda p: -sizes[p])
            big = [p for p in named if sizes[p] >= MIN_PART]
            for rp in region_paths:
                if rp.rsplit(".", 1)[0] == path:
                    ids = [n["id"] for n, _ in got if real_of.get(n["id"]) == rp]
                    pr = {p for n, p in got if real_of.get(n["id"]) == rp}
                    rest = {p for n, p in got if real_of.get(n["id"]) != rp}
                    region_found[rp] = (ids, pr, rest, sizes)
            if len(big) > 1 or parts.get(0):
                if len(big) > 1:
                    split += 1
                lines.append("%s (zone %d): %d parts with nodes" % (path, z, len(big)))
                for i, p in enumerate(big):
                    tag = "  part %d, %d quads (%d sq yd): " % (i + 1, sizes[p], sizes[p] * SP * SP)
                    lines.append(tag + ", ".join("%s%s" % (n["id"], " [%s]" % real_of[n["id"]].rsplit(".", 1)[1]
                                                          if real_of.get(n["id"]) != path else "")
                                                 for n in parts[p]))
                small = [n["id"] for p in named if p not in big for n in parts[p]]
                if small:
                    lines.append("  boxed in (part under %d quads): %s" % (MIN_PART, ", ".join(small)))
                if parts.get(0):
                    lines.append("  on no walkable ground within %g yd: %s" % (SNAP, ", ".join(n["id"] for n in parts[0])))
                if "--images" in sys.argv and len(big) > 1:
                    mapID = collections.Counter(n["mapID"] for n, _, _ in members).most_common(1)[0][0]
                    picture(path, mapID, bounds, lab, R0, C0, q, big, got)
        lines.append("%d zones split" % split)
        lines.append("")
        log("  done (%.0fs)" % (time.time() - t0))
    lines.append("== Hand-drawn regions ==")
    for rp in sorted(region_paths):
        if rp not in region_found:
            continue
        ids, pr, rest, sizes = region_found[rp]
        own = pr and not (pr & rest)
        lines.append("%s: %s (its nodes in part%s %s; %d other parts in the zone)" % (
            rp, "reproduced, a part of its own" if own else "NOT reproduced, shares a part with the rest of the zone",
            "s" if len(pr) > 1 else "", ", ".join(str(int(sizes[p])) + " quads" if p else "none" for p in pr),
            len(rest)))
    with open(REPORT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote %s (%.0fs)" % (os.path.relpath(REPORT, REPO), time.time() - t0))


if __name__ == "__main__":
    main()
