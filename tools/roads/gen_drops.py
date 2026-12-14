"""Generate Data/Forever/Drops.lua: one-way drops, short falls off a ledge that a walk can go down but never up.

    python tools/roads/gen_drops.py            # all continents, from the shipped Blocked.lua (run after gen_blocked.py)
    python tools/roads/gen_drops.py --report   # also tools/drops_report.txt: every drop kept, in map coordinates

Blocked.lua's cells are walls both ways: a cliff a player can step off is as closed as one they can't climb, so a walk
goes the long way round (under the bridge by Stranglethorn's Rebel Camp, 2026-12-11). Here, on the same 4.17 yd cells:

  * a drop's top T is an open cell beside blocked ground; going straight out from it (8 directions), past 1 to MAX_GAP
    blocked cells, the first open cell is its foot B;
  * T stands MIN_DROP to MAX_DROP yd above B (terrain ground heights, quads.py). Falls up to SAFE_DROP hurt little or
    nothing; taller ones (TIERS) hurt more, and the addon takes each only when the character can stand it (a fall of
    about 65 yd kills at full health): NavGround picks the tallest per zone from the level, RoadNet keeps to SAFE_DROP;
  * nothing in the way: the blocked cells between are terrain no higher than T's lip (a cliff face, not a ridge),
    and no model collision stands more than CLEAR yd out of the ground at T, B or between (a wall, a fence, a rock
    on the face, a building on the edge, or a ledge that is a model's floor: all left out);
  * it saves walking: B can't be reached from T over open cells within SAVE yd (or SAVE_GAPS times the gap);
  * and one per stretch of cliff: kept drops are at least SPACING cells apart, top and foot both. The safe drops are
    thinned first, exactly as before the taller ones existed, then each taller tier among what's left, so a tall drop
    never pushes out a safe one nearby.

Each end is then joined to the nearest trail point (Blocked.lua's trails) by the way over open cells, pulled tight, so
the addon joins a drop to its graph with no line tests of its own; a drop with no trail point within REACH either end
is left out. No jumping up, no slow fall, no water landings (a deep landing is blocked ground). RoadNet.lua walks the
fall one way only.

Output: addon.RoadDrops = { [instance] = { "drop", ... } }: each the top cell (row, column, absolute, as Blocked.lua's),
the step to the foot (zigzag: 2v, or -2v - 1 below 0) and the fall in whole yards, in gen_steep.number's digits.
"""
import os
import re
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)
sys.path.insert(0, TOOLS)

import quads                     # noqa: E402
import models                    # noqa: E402
import gen_steep as gs           # noqa: E402

BLOCKED = os.path.join(REPO, "Data", "Forever", "Blocked.lua")
OUT = os.path.join(REPO, "Data", "Forever", "Drops.lua")
REPORT = os.path.join(TOOLS, "drops_report.txt")
CELL = quads.SP          # Blocked.lua's cells (~4.17 yd)
ORIGIN = quads.ORIGIN
MIN_DROP = 2.0           # yd: less is a step the cells should have let through (left to them)
SAFE_DROP = 15.0         # yd: WoW's fall damage starts about here (14.6); a few yards over costs little
TIERS = (15.0, 35.0, 55.0)   # yd: the tallest fall of each tier (NavGround.DROP_TIERS, routegraph.DROP_TIERS)
MAX_DROP = TIERS[-1]
MAX_GAP = 4              # cells (~17 yd straight, ~24 diagonal) of blocked ground from the lip to the foot (safe drops)
MAX_GAP_TALL = 8         # cells (~33 yd straight): a taller cliff's face is wider; for drops over SAFE_DROP
LIP = 1.0                # yd: blocked ground between may stand this much over the top (the lip's rounding)
CLEAR = 0.5              # yd: model collision over B's ground by more than this, at T, B or between, is in the way
SAVE = 25                # cells (~100 yd): a foot reachable within this on open ground needs no drop
SAVE_GAPS = 4            # ... or within this many times the gap
SPACING = 8              # cells (~33 yd)
REACH = 60               # cells (~250 yd): a drop's end this far over open ground from any trail point is left out
DIRS = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)]


def read_blocked(instance, shape, q0r, q0c):
    """The shipped Blocked.lua's cells for one continent, as a bool array on the quads' grid."""
    text = open(BLOCKED, encoding="utf-8").read()
    body = text[:text.index("addon.RoadTrails")]
    m = re.search(r"\[%d\] = \{ r0 = (\d+),[^\n]*\n(.*?)\n    \}," % instance, body, re.S)
    if not m:
        raise SystemExit("no blocked rows for instance %d" % instance)
    r0 = int(m.group(1))
    rows = re.findall(r'"([^"]*)"', m.group(2))
    digit = {ch: i for i, ch in enumerate(gs.DIGITS)}
    out = np.zeros(shape, bool)
    for k, s in enumerate(rows):
        r = r0 + k - q0r
        nums, v, mul = [], 0, 1
        for ch in s:
            d = digit[ch]
            if d >= 32:
                v += (d - 32) * mul
                mul *= 32
            else:
                nums.append(v + d * mul)
                v, mul = 0, 1
        col = 0
        for i in range(0, len(nums) - 1, 2):
            col += nums[i]
            a = col - q0c
            col += nums[i + 1]
            if 0 <= r < shape[0]:
                out[r, max(a, 0):max(col - q0c, 0)] = True
    return out


def reach_within(free, r, c, steps, tr, tc):
    """Whether (tr, tc) is reached from (r, c) over free cells (8-way) within `steps` steps, in a window round them."""
    R = steps + 1
    r0, r1, c0, c1 = max(r - R, 0), min(r + R + 1, free.shape[0]), max(c - R, 0), min(c + R + 1, free.shape[1])
    f = free[r0:r1, c0:c1]
    seen = np.zeros_like(f)
    seen[r - r0, c - c0] = True
    goal = (tr - r0, tc - c0)
    if not (0 <= goal[0] < f.shape[0] and 0 <= goal[1] < f.shape[1]):
        return False
    for _ in range(steps):
        g = seen.copy()
        g[1:] |= seen[:-1]
        g[:-1] |= seen[1:]
        g[:, 1:] |= seen[:, :-1]
        g[:, :-1] |= seen[:, 1:]
        g[1:, 1:] |= seen[:-1, :-1]
        g[1:, :-1] |= seen[:-1, 1:]
        g[:-1, 1:] |= seen[1:, :-1]
        g[:-1, :-1] |= seen[1:, 1:]
        g &= f
        if g[goal]:
            return True
        if (g == seen).all():
            return False
        seen = g
    return False


def read_trail_vertices(instance, shape, q0r, q0c):
    """Every trail point (a vertex of RoadNet's graph) of one continent in the shipped Blocked.lua, as a bool array."""
    text = open(BLOCKED, encoding="utf-8").read()
    body = text[text.index("addon.RoadTrails"):]
    m = re.search(r"\[%d\] = \{[^\n]*\n(.*?)\n    \}," % instance, body, re.S)
    out = np.zeros(shape, bool)
    if not m:
        return out
    digit = {ch: i for i, ch in enumerate(gs.DIGITS)}
    for st in re.findall(r'"([^"]*)"', m.group(1)):
        nums, v, mul = [], 0, 1
        for ch in st:
            d = digit[ch]
            if d >= 32:
                v += (d - 32) * mul
                mul *= 32
            else:
                nums.append(v + d * mul)
                v, mul = 0, 1
        r, c = nums[0], nums[1]
        pts = [(r, c)]
        for i in range(2, len(nums) - 1, 2):
            r += unzig(nums[i])
            c += unzig(nums[i + 1])
            pts.append((r, c))
        for r, c in pts:
            if 0 <= r - q0r < shape[0] and 0 <= c - q0c < shape[1]:
                out[r - q0r, c - q0c] = True
    return out


def unzig(v):
    return v // 2 if v % 2 == 0 else -(v + 1) // 2


def clear_line(free, a, b):
    """Whether the straight line between two cells' centres stays on free cells (sampled every quarter cell)."""
    n = max(1, int(4 * max(abs(b[0] - a[0]), abs(b[1] - a[1]))))
    for k in range(n + 1):
        t = k / n
        if not free[int(round(a[0] + (b[0] - a[0]) * t)), int(round(a[1] + (b[1] - a[1]) * t))]:
            return False
    return True


def leg(free, targets, r, c):
    """The way over free cells (8-way) from (r, c) to the nearest target cell within REACH steps, as cells from
    (r, c) to the target, pulled tight (each straight piece clear); None when there is none."""
    R = REACH
    r0, r1, c0, c1 = max(r - R, 0), min(r + R + 1, free.shape[0]), max(c - R, 0), min(c + R + 1, free.shape[1])
    f, tg = free[r0:r1, c0:c1], targets[r0:r1, c0:c1] & free[r0:r1, c0:c1]
    dist = np.full(f.shape, -1, np.int32)
    seen = np.zeros(f.shape, bool)
    seen[r - r0, c - c0] = True
    dist[r - r0, c - c0] = 0
    hit = (r - r0, c - c0) if tg[r - r0, c - c0] else None
    for step in range(1, R + 1):
        if hit is not None:
            break
        g = seen.copy()
        g[1:] |= seen[:-1]
        g[:-1] |= seen[1:]
        g[:, 1:] |= seen[:, :-1]
        g[:, :-1] |= seen[:, 1:]
        g[1:, 1:] |= seen[:-1, :-1]
        g[1:, :-1] |= seen[:-1, 1:]
        g[:-1, 1:] |= seen[1:, :-1]
        g[:-1, :-1] |= seen[1:, 1:]
        g &= f
        new = g & ~seen
        if not new.any():
            return None
        dist[new] = step
        seen = g
        found = np.argwhere(new & tg)
        if len(found):
            k = int(np.argmin((found[:, 0] - (r - r0)) ** 2 + (found[:, 1] - (c - c0)) ** 2))
            hit = (int(found[k, 0]), int(found[k, 1]))
    if hit is None:
        return None
    path = [hit]
    while dist[path[-1]] > 0:
        pr, pc = path[-1]
        d = dist[pr, pc]
        for dr, dc in DIRS:
            nr, nc = pr + dr, pc + dc
            if 0 <= nr < f.shape[0] and 0 <= nc < f.shape[1] and dist[nr, nc] == d - 1:
                path.append((nr, nc))
                break
    path.reverse()                                  # from (r, c) to the target
    path = [(a + r0, b + c0) for a, b in path]
    out, i = [path[0]], 0
    while i < len(path) - 1:
        j = len(path) - 1
        while j > i + 1 and not clear_line(free, path[i], path[j]):
            j -= 1
        out.append(path[j])
        i = j
    if len(out) == 1:
        out.append(out[0])                          # (r, c) is a trail point itself: a leg of no length
    return out


def drops(instance, log):
    q = quads.load(instance, log=log)
    lo, hi = models.load(instance, log=log)
    ground = q["ground"]
    H, W = ground.shape
    blocked = read_blocked(instance, (H, W), q["q0r"], q["q0c"])
    free = ~blocked
    with np.errstate(invalid="ignore"):
        top_model = np.where(np.isfinite(hi), ground + hi, -np.inf)     # highest model collision, absolute
    t0 = time.time()
    # Candidate tops: open cells with blocked ground next to them.
    edge = np.zeros((H, W), bool)
    P = np.pad(blocked, 1)
    for dr, dc in DIRS:
        edge |= P[1 + dr:1 + dr + H, 1 + dc:1 + dc + W]
    del P
    edge &= free & np.isfinite(ground)
    tr, tc = np.nonzero(edge)
    log("  %d open cells on an edge (%.0fs)" % (len(tr), time.time() - t0))
    cand = []
    for dr, dc in DIRS:
        ok = np.ones(len(tr), bool)
        hT = ground[tr, tc]
        lip = hT + LIP
        found = np.full(len(tr), -1)
        for s in range(1, MAX_GAP_TALL + 2):
            r, c = tr + dr * s, tc + dc * s
            inside = (r >= 0) & (r < H) & (c >= 0) & (c < W)
            ok &= inside
            r, c = np.clip(r, 0, H - 1), np.clip(c, 0, W - 1)
            open_ = free[r, c]
            if s == 1:
                ok &= ~open_                                    # the next cell out must be blocked
            else:
                found[ok & (found < 0) & open_] = s
            between = ok & (found < 0) & ~open_                 # still on blocked ground: must be a clean cliff face
            g = ground[r, c]
            with np.errstate(invalid="ignore"):
                ok &= ~between | (np.isfinite(g) & (g <= lip))
        good = ok & (found > 0)
        idx = np.nonzero(good)[0]
        for i in idx:
            s = int(found[i])
            r, c = int(tr[i]), int(tc[i])
            br, bc = r + dr * s, c + dc * s
            fall = float(ground[r, c] - ground[br, bc])
            if not (MIN_DROP <= fall <= MAX_DROP) or not np.isfinite(ground[br, bc]):
                continue
            # Model collision standing out of the ground at the top, the foot or between: a wall, a fence, a rock
            # on the face, a deck.
            if any(top_model[r + dr * k, c + dc * k] > max(ground[r + dr * k, c + dc * k], ground[br, bc]) + CLEAR
                   for k in range(0, s + 1)):
                continue
            cand.append((r, c, br, bc, s, fall))
    log("  %d drops off a ledge (%.0fs)" % (len(cand), time.time() - t0))
    # Cheapest first: a short gap, then a short fall. Thin to one per stretch, then test what each saves. In passes: the
    # safe drops as they always were (gap up to MAX_GAP), safe falls over a longer gap, then each taller tier.
    cand.sort(key=lambda d: (d[4] * (1.41 if d[0] != d[2] and d[1] != d[3] else 1.0), d[5]))

    def pass_of(d):
        if d[5] <= SAFE_DROP:
            return 0 if d[4] <= MAX_GAP + 1 else 1      # d[4]: the foot's step out (gap + 1)
        return 1 + next(k for k, t in enumerate(TIERS) if d[5] <= t)
    cand = sorted(cand, key=pass_of)          # stable: the order above within each pass
    kept, tops = [], {}
    B = SPACING
    for d in cand:
        r, c, br, bc = d[:4]
        key = (r // B, c // B)
        near = False
        for kr in (key[0] - 1, key[0], key[0] + 1):
            for kc in (key[1] - 1, key[1], key[1] + 1):
                for e in tops.get((kr, kc), ()):
                    if max(abs(e[0] - r), abs(e[1] - c)) < SPACING and max(abs(e[2] - br), abs(e[3] - bc)) < SPACING:
                        near = True
                        break
                if near:
                    break
            if near:
                break
        if near:
            continue
        steps = max(SAVE, SAVE_GAPS * d[4])
        if reach_within(free, r, c, steps, br, bc):
            continue
        kept.append(d)
        tops.setdefault(key, []).append(d)
    # Each end joined to the trails: the way over open cells to the nearest trail point, top and foot alike. A drop
    # either end of which has none within REACH is no use to a walk.
    targets = read_trail_vertices(instance, (H, W), q["q0r"], q["q0c"])
    out = []
    for r, c, br, bc, s, fall in kept:
        up = leg(free, targets, r, c)
        down = up and leg(free, targets, br, bc)
        if up and down:
            up = [(a + q["q0r"], b + q["q0c"]) for a, b in reversed(up)]        # trail point ... top
            down = [(a + q["q0r"], b + q["q0c"]) for a, b in down]               # foot ... trail point
            out.append((up, down, s, fall))
    log("  %d drops kept, %d joined to the trails (%.0fs)" % (len(kept), len(out), time.time() - t0))
    return out


def zig(v):
    return 2 * v if v >= 0 else -2 * v - 1


def encode(d):
    up, down, _, fall = d
    pts = up + down
    s = gs.number(int(round(fall))) + gs.number(len(up)) + gs.number(pts[0][0]) + gs.number(pts[0][1])
    for (r1, c1), (r2, c2) in zip(pts, pts[1:]):
        s += gs.number(zig(r2 - r1)) + gs.number(zig(c2 - c1))
    return s


def main():
    t0 = time.time()
    log = lambda s: print(s, flush=True)     # noqa: E731
    L = [
        "-- Drops.lua (Forever) -- GENERATED by tools/roads/gen_drops.py from the game's own terrain and models and",
        "-- Blocked.lua, do not hand-edit.",
        "-- RoadDrops: falls off a ledge (%d to %d yd) a walk can take down but never up, each with the ways"
        % (MIN_DROP, MAX_DROP),
        "-- over open ground from a trail point to its top and from its foot to a trail point. Each a string: the fall in",
        "-- yards, how many cells lead up to the top (the top the last of them, the foot the next), then the cells, the",
        "-- first (row, column, absolute, as Blocked.lua's) and each step from the one before (zigzag: 2v, or -2v - 1",
        "-- below 0); each number base 32, low digit first, \"0-9A-V\" a last digit and \"W-Za-z-_\" one with more.",
        "",
        "local addonName, addon = ...",
        "",
        "addon.RoadDrops = {",
    ]
    report = []
    for _, instance, name in quads.CONTINENTS:
        log(name)
        ds = drops(instance, log)
        enc = [encode(d) for d in ds]
        L.append("    [%d] = {   -- %s" % (instance, name))
        for k in range(0, len(enc), 10):
            L.append("        " + " ".join('"%s",' % e for e in enc[k:k + 10]))
        L.append("    },")
        for up, down, s, fall in ds:
            r, c = up[-1]
            x, y = ORIGIN - (r + 0.5) * CELL, ORIGIN - (c + 0.5) * CELL
            report.append("%d\t%.1f\t%.1f\tgap %d\tfall %.1f" % (instance, x, y, s, fall))
    L.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(L) + "\n")
    if "--report" in sys.argv:
        with open(REPORT, "w", encoding="utf-8", newline="\n") as f:
            f.write("instance\tworld x\tworld y\tgap\tfall\n" + "\n".join(report) + "\n")
    log("wrote %s (%.0f KB) in %.0fs" % (os.path.relpath(OUT, REPO), os.path.getsize(OUT) / 1024, time.time() - t0))


if __name__ == "__main__":
    main()
