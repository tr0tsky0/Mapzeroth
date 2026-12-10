"""Decks: walkable model surfaces that carry a walk over deep water, a gorge or through a ridge (prototype, offline).

    python tools/roads/decks.py [instance]      # build (or load) the cache, print sizes, draw the sites (audit_cache/)

The blocked map (gen_blocked.py) is flat: one answer per cell. Where a walk goes at two heights it's wrong: a pier
over deep water or a bridge over a gorge is blocked (or swum) because of what's under it, and a tunnel is blocked
because of the mountain over it. This finds the walkable top surfaces of placed models (WMO and M2 collision, the same
triangles as models.py), per terrain quad (~4.17 yd):

  * a walkable triangle faces up and is no steeper than LIMIT degrees; its samples (about every SAMPLE yd) go into
    the quad they fall in, as heights. A quad's heights make layers (gaps over GAP yd split them);
  * a layer is reached when it steps (STEP yd or less, 8-way) from open ground or from another reached layer. A layer
    in the ground (UNDER yd below the terrain) is only entered through a hole in the terrain (a tunnel mouth);
  * a reached layer is deck over deep water, RAISE yd over the terrain with nothing solid under it (a span), SINK yd
    under the terrain (a tunnel), or on blocked steep ground (a bridge's ends, a ramp). A floor at ground level and a
    roof (nothing steps up onto it) aren't;
  * pieces of deck over deep water are kept (piers); any other piece only where two of its mouths are DETOUR times
    further apart over open ground, or not joined at all, and no wider on average than MAX_WIDTH (bridges, tunnels;
    not caves, mines, rock tops or a town's raised floor: Dalaran's, reached over its ramparts, crossed its wall).

Each piece's middle lines (cells, as gen_blocked's trails) are what the planner would use: roads over the decks,
added without clearing the blocked map, so a tunnel can't open the mountain above it. Cached in
audit_cache/decks_<instance>.npz (gitignored).
"""
import os
import struct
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
from casc import Casc            # noqa: E402

SP, ORIGIN = quads.SP, quads.ORIGIN
LIMIT = 50          # degrees: steepest walkable model surface (ramps and stairs' collision slopes)
SAMPLE = 1.5        # yd between samples on a triangle
ZB = 0.5            # yd per height bin
GAP = 1.5           # yd: heights in a quad further apart than this are separate layers
STEP = 2.5          # yd up or down between neighbouring quads (a ramp at ~30 degrees, or a step and a jump)
RAISE = 2.0         # yd over the terrain: a deck (a pier, a bridge)
SINK = 3.0          # yd under the terrain: a tunnel floor
DEEP = 1.5          # yd of water: swum
UNDER = 1.0         # yd under the terrain: inside the ground (a tunnel, or a buried rock)
DETOUR = 2.0        # a crossing's mouths are this many times further apart over open ground (or not joined)
MARGIN = 60         # quads round a piece searched for the way over open ground
WET = 0.2           # of a piece's quads over deep water: a pier, kept whatever its shape
MAX_WIDTH = 10      # quads (~42 yd): a crossing is a bridge or a tunnel, long and narrow (area over length)
APART = 10          # quads (~42 yd) between two mouths of a crossing
HIGH = 20           # yd: a span's middle this high over the ground is a high bridge (crossings)
HIGH_SPAN = 0.85    # of a high bridge's quads over air
MIN_DECK = 8        # quads: smaller pieces of deck go (a rock's top on a slope)
VERSION = 11
UP = 1              # +1 / -1: which winding faces up (picked by checking the sites; see main)


def walk_samples(v, idx):
    """Model-space samples of the triangles facing up at LIMIT degrees or less."""
    t = v[idx]
    a, b, c = t[:, 0], t[:, 1], t[:, 2]
    n = np.cross(b - a, c - a)
    ln = np.linalg.norm(n, axis=1)
    ok = (ln > 1e-9) & (UP * n[:, 2] >= np.cos(np.radians(LIMIT)) * ln)
    if not ok.any():
        return None
    a, b, c = a[ok], b[ok], c[ok]
    L = np.maximum(np.maximum(np.linalg.norm(b - a, axis=1), np.linalg.norm(c - a, axis=1)),
                   np.linalg.norm(c - b, axis=1))
    n_of = np.minimum((L / SAMPLE).astype(np.int64), 300)
    pts = [a, b, c, (a + b + c) / 3]
    for k in np.unique(n_of):
        if k < 1:
            continue
        sel = n_of == k
        i, j = np.meshgrid(np.arange(k + 1), np.arange(k + 1))
        m = i + j <= k
        u, w = i[m] / k, j[m] / k
        A, B, C = a[sel], b[sel], c[sel]
        pts.append((A[:, None, :] + u[None, :, None] * (B - A)[:, None, :]
                    + w[None, :, None] * (C - A)[:, None, :]).reshape(-1, 3))
    return np.concatenate(pts).astype(np.float32)


def candidates(instance, log):
    """(q, cand, open): cand = blocked or deep-water quads; open = the rest (walkable ground)."""
    import gen_parts
    import gen_blocked
    import dump_geometry
    q = quads.load(instance, log=log)
    pts = dump_geometry.node_points().get(instance, ())
    rc = [((ORIGIN - x) / SP - q["q0r"], (ORIGIN - y) / SP - q["q0c"]) for x, y in pts]
    gen_parts.NODE_CLEAR = gen_blocked.NODE_CLEAR
    q, free = gen_parts.walkable(instance, gen_parts.LIMIT, rc, log)
    # The same without roads cleared, for the crossing test: a hand-drawn link or a bridge's road over a gorge clears
    # the cliff under it, and then the bridge it stands for looked like a way the ground already gives (Thousand
    # Needles' rope bridges between the mesas, drawn as links, all dropped).
    saved = gen_parts.gs.road_polys
    gen_parts.gs.road_polys = lambda instance: []
    try:
        _, bare = gen_parts.walkable(instance, gen_parts.LIMIT, rc, log)
    finally:
        gen_parts.gs.road_polys = saved
    with np.errstate(invalid="ignore"):
        deep = (q["water"] - q["ground"]) > DEEP
    cand = ~free | deep
    BARE[instance] = bare & ~deep
    return q, cand, free & ~deep, deep


def dilate(m, n):
    out = m.copy()
    for _ in range(n):
        o = out.copy()
        o[1:] |= out[:-1]
        o[:-1] |= out[1:]
        o[:, 1:] |= out[:, :-1]
        o[:, :-1] |= out[:, 1:]
        out = o
    return out


def layers_of(c, wdt_id, q, keep, log):
    """Unique (quad flat index, height bin) of walkable model samples in `keep` quads."""
    H, W = keep.shape
    cache, keys, used = {}, [], 0
    t0 = time.time()
    acc = []
    for n, (kind, fid, (px, py, pz), ry, sc) in enumerate(models.placements(c, wdt_id)):
        key = (kind, fid)
        if key not in cache:
            d = c.read_fdid(fid)
            geo = d and (models.m2_collision(d) if kind == "m2" else models.wmo_collision(c, d))
            cache[key] = walk_samples(*geo) if geo and len(geo[1]) else None
        pts = cache[key]
        if pts is None:
            continue
        a = np.radians(ry + 180)
        ca, sa = np.cos(a), np.sin(a)
        X, Y, Z = ORIGIN - pz, ORIGIN - px, py
        lx, ly = pts[:, 0] * sc, pts[:, 1] * sc
        wx, wy, wz = X + lx * ca - ly * sa, Y + lx * sa + ly * ca, Z + pts[:, 2] * sc
        r = np.floor((ORIGIN - wx) / SP).astype(np.int64) - q["q0r"]
        k = np.floor((ORIGIN - wy) / SP).astype(np.int64) - q["q0c"]
        ok = (r >= 0) & (r < H) & (k >= 0) & (k < W)
        if not ok.any():
            continue
        r, k, wz = r[ok], k[ok], wz[ok]
        ok = keep[r, k]
        if not ok.any():
            continue
        used += 1
        flat = r[ok] * W + k[ok]
        zb = np.floor(wz[ok] / ZB).astype(np.int64) + 20000
        acc.append(flat * 65536 + zb)
        if sum(len(x) for x in acc) > 20_000_000:
            keys.append(np.unique(np.concatenate(acc)))
            acc = []
        if n % 50000 == 49999:
            log("  decks: %d placements (%.0fs)" % (n + 1, time.time() - t0))
    if acc:
        keys.append(np.unique(np.concatenate(acc)))
    keys = np.unique(np.concatenate(keys)) if keys else np.zeros(0, np.int64)
    log("  decks: %d placements with walkable surface near candidates, %d samples bins (%.0fs)"
        % (used, len(keys), time.time() - t0))
    return keys


def build(instance, log=print):
    c = Casc()
    q, cand, opn, deep = candidates(instance, log)
    H, W = cand.shape
    keep = np.isfinite(q["ground"])
    wdt_id = next(w for w, i, _ in quads.CONTINENTS if i == instance)
    keys = layers_of(c, wdt_id, q, keep, log)
    lo, _ = models.load(instance, c, log)
    flat, zb = keys // 65536, keys % 65536 - 20000
    # layers: runs of bins in a quad with gaps no wider than GAP; a layer's height is its top
    brk = np.ones(len(keys), bool)
    brk[1:] = (flat[1:] != flat[:-1]) | (zb[1:] - zb[:-1] > GAP / ZB)
    last = np.r_[brk[1:], True]
    lf = flat[last]
    lz = (zb[last] + 1) * ZB
    nl = len(lf)
    log("  %d layers" % nl)
    g = q["ground"].ravel()
    # reached: flood over layers by 8-way steps, seeded from open ground
    start = np.searchsorted(lf, np.arange(H * W + 1))        # lf is sorted already (keys sorted by flat)
    reached = np.zeros(nl, bool)
    opn_f = opn.ravel()
    ldr, ldc = lf // W, lf % W
    stack = []
    for dr in (-1, 0, 1):
        for dc in (-1, 0, 1):
            rr, cc = ldr + dr, ldc + dc
            ok = (rr >= 0) & (rr < H) & (cc >= 0) & (cc < W)
            nf = np.where(ok, rr * W + cc, 0)
            seed = ok & opn_f[nf] & (np.abs(lz - g[nf]) <= STEP)
            reached |= seed
    with np.errstate(invalid="ignore"):
        under = (lz - g[lf]) < -UNDER          # in the ground: only reached through a hole in the terrain
    holes = q["hole"].ravel()
    reached &= ~under
    stack = list(np.nonzero(reached)[0])
    while stack:
        i = stack.pop()
        f, z = lf[i], lz[i]
        r, k = divmod(int(f), W)
        for dr in (-1, 0, 1):
            for dc in (-1, 0, 1):
                if not (dr or dc):
                    continue
                rr, cc = r + dr, k + dc
                if not (0 <= rr < H and 0 <= cc < W):
                    continue
                nf = rr * W + cc
                for j in range(start[nf], start[nf + 1]):
                    if not reached[j] and abs(lz[j] - z) <= STEP and (
                            not under[j] or under[i] or holes[nf] or holes[f]):
                        reached[j] = True
                        stack.append(j)
    with np.errstate(invalid="ignore"):
        rel = lz - g[lf]
        air = (lo.ravel()[lf] >= models.FOOT)     # nothing solid under it: a span, not the top of a rock
        steep = ~(q["slope"] <= gen_parts_limit()).ravel()[lf] & cand.ravel()[lf]
        deck_l = reached & (((rel >= RAISE) & air) | deep.ravel()[lf] | (rel <= -SINK) | (steep & (rel >= -UNDER)))
    for what, m in (("over deep water", deep.ravel()[lf]), ("raised over air", (rel >= RAISE) & air),
                    ("under the terrain", rel <= -SINK), ("over steep ground", steep & (rel >= -UNDER))):
        log("    %s: %d quads" % (what, len(np.unique(lf[deck_l & m]))))
    kind = np.zeros(H * W, np.uint8)
    for bit, m in ((1, deep.ravel()[lf]), (2, (rel >= RAISE) & air), (4, rel <= -SINK), (8, steep & (rel >= -UNDER))):
        np.bitwise_or.at(kind, lf[deck_l & m], bit)
    KIND[instance] = kind.reshape(H, W)
    rise = np.full(H * W, -np.inf, np.float32)      # a deck quad's top over the terrain under it
    with np.errstate(invalid="ignore"):
        np.maximum.at(rise, lf[deck_l], np.nan_to_num(rel[deck_l], nan=-np.inf))
    deck = np.zeros(H * W, bool)
    deck[lf[deck_l]] = True
    deck = deck.reshape(H, W)
    import gen_steep as gs
    lab = gs.label(deck)
    deck &= np.bincount(lab.ravel())[lab] >= MIN_DECK
    # mouths: deck quads where the deck meets open ground (a step from the ground of a quad next to it)
    mouth = np.zeros(H * W, bool)
    di = np.nonzero(deck_l)[0]
    for dr in (-1, 0, 1):
        for dc in (-1, 0, 1):
            rr, cc = ldr[di] + dr, ldc[di] + dc
            ok = (rr >= 0) & (rr < H) & (cc >= 0) & (cc < W)
            nf = np.where(ok, rr * W + cc, 0)
            with np.errstate(invalid="ignore"):
                hit = ok & opn_f[nf] & (np.abs(lz[di] - g[nf]) <= STEP)
            mouth[lf[di[hit]]] = True
    mouth = mouth.reshape(H, W) & deck
    MOUTH[instance] = mouth
    deck = crossings(deck, KIND[instance], opn, BARE.pop(instance), rise.reshape(H, W), mouth, log)
    log("  reached %d layers, deck quads %d" % (reached.sum(), deck.sum()))
    return q, cand, deep, deck


def spread(start, mask, cap):
    """Steps (8-way) from start over mask, up to cap (-1: not reached)."""
    dist = np.full(mask.shape, -1, np.int32)
    cur = start & mask
    dist[cur] = 0
    seen = cur.copy()
    for n in range(1, cap + 1):
        nxt = dilate8(cur) & mask & ~seen
        if not nxt.any():
            break
        dist[nxt] = n
        seen |= nxt
        cur = nxt
    return dist


def dilate8(m):
    o = m.copy()
    o[1:] |= m[:-1]
    o[:-1] |= m[1:]
    o2 = o.copy()
    o2[:, 1:] |= o[:, :-1]
    o2[:, :-1] |= o[:, 1:]
    return o2


def gen_parts_limit():
    import gen_parts
    return gen_parts.LIMIT


def crossings(deck, kind, opn, bare, rise, mouth, log):
    """Keep a piece of deck over deep water (a pier is a dead end, and still the way to the ship), and any other piece
    only where it's a way across that the ground doesn't give: two of its mouths (where it meets open ground) that a
    walk over open ground can't join within DETOUR times the walk through it (a bridge over a gorge, a tunnel through
    a ridge). A cave or a mine (one mouth, or mouths in the same valley) or a rock's top crosses nothing, and in the
    flat map would only open the mountain above it.

    A high span (a bridge high over the ground: most of it over air, HIGH yd up or more) is tested on `bare`, the
    open ground with no roads cleared: a road drawn along a bridge (Thousand Needles' links between the mesas)
    clears the cliff under it, and isn't a way round the bridge. Other pieces keep the roads: a town's raised walks
    and ruins sit among roads that do go round them."""
    import gen_steep as gs
    t0 = time.time()
    lab = gs.label(deck)
    n = lab.max()
    near = mouth
    ent = gs.label(dilate8(near) & deck)
    H, W = deck.shape
    keep = np.zeros(n + 1, bool)
    wet = np.zeros(n + 1, bool)
    # a pier: a good part of it over deep water (Dalaran's floor has one quad over its fountain)
    wet_n = np.bincount(lab[((kind & 1) > 0) & deck], minlength=n + 1)
    wet[:] = (wet_n > 0) & (wet_n >= WET * np.bincount(lab.ravel(), minlength=n + 1))
    wet[0] = False
    sl = ndfind(lab, n)
    size = np.bincount(lab.ravel(), minlength=n + 1)
    for p in range(1, n + 1):
        if wet[p] or sl[p] is None:
            continue
        r0, r1, c0, c1 = sl[p]
        if (r1 - r0) + (c1 - c0) < APART:
            continue
        if size[p] / np.hypot(r1 - r0, c1 - c0) > MAX_WIDTH:     # a town's floor (Dalaran), a cave's chambers
            continue
        R0, R1, C0, C1 = max(r0 - MARGIN, 0), min(r1 + MARGIN, H), max(c0 - MARGIN, 0), min(c1 + MARGIN, W)
        piece = lab[R0:R1, C0:C1] == p
        mouth_lab = np.where(piece & near[R0:R1, C0:C1], ent[R0:R1, C0:C1], 0)
        ids = [i for i in np.unique(mouth_lab) if i]
        if len(ids) < 2:
            continue
        pk, pr = kind[R0:R1, C0:C1][piece], rise[R0:R1, C0:C1][piece]
        high = ((pk & 2) > 0).mean() >= HIGH_SPAN and np.median(pr) >= HIGH
        o = (bare if high else opn)[R0:R1, C0:C1]
        for i in ids[:8]:
            mi = mouth_lab == i
            dd = spread(mi, piece, 4 * (r1 - r0 + c1 - c0))
            od = spread(dilate8(mi) & o, o, 3 * (r1 - r0 + c1 - c0) + 2 * MARGIN)
            for j in ids:
                if j == i:
                    continue
                mj = mouth_lab == j
                dj = dd[mj]
                dj = dj[dj >= 0]
                if not len(dj) or dj.min() < APART:
                    continue
                oj = od[dilate8(mj) & o]
                oj = oj[oj >= 0]
                if not len(oj) or oj.min() > DETOUR * dj.min() + 10:
                    keep[p] = True
                    break
            if keep[p]:
                break
    keep |= wet
    keep[0] = False
    log("  pieces: %d, kept %d (%d over deep water) (%.0fs)" % (n, keep.sum(), wet[1:].sum(), time.time() - t0))
    return deck & keep[lab]


def ndfind(lab, n):
    """Bounding box (r0, r1, c0, c1) per label."""
    out = [None] * (n + 1)
    rr, cc = np.nonzero(lab)
    ll = lab[rr, cc]
    r0, c0 = np.full(n + 1, 1 << 30), np.full(n + 1, 1 << 30)
    r1, c1 = np.full(n + 1, -1), np.full(n + 1, -1)
    np.minimum.at(r0, ll, rr)
    np.maximum.at(r1, ll, rr + 1)
    np.minimum.at(c0, ll, cc)
    np.maximum.at(c1, ll, cc + 1)
    for p in range(1, n + 1):
        if r1[p] >= 0:
            out[p] = (int(r0[p]), int(r1[p]), int(c0[p]), int(c1[p]))
    return out


def load(instance, log=print):
    path = os.path.join(quads.CACHE, "decks_%d.npz" % instance)
    if os.path.exists(path):
        z = np.load(path)
        if int(z["version"]) == VERSION and int(z["up"]) == UP:
            q = quads.load(instance, log=log)
            KINDS[instance] = z["kind"]
            return q, z["cand"], z["deep"], z["deck"]
    q, cand, deep, deck = build(instance, log)
    KINDS[instance] = KIND[instance] * deck
    np.savez_compressed(path, version=VERSION, up=UP, cand=cand, deep=deep, deck=deck, kind=KINDS[instance])
    return q, cand, deep, deck


def to_cells(m):
    H, W = m.shape
    H2, W2 = H // 2 * 2, W // 2 * 2
    return m[:H2, :W2].reshape(H2 // 2, 2, W2 // 2, 2).any(axis=(1, 3))


NODES = {}
MOUTH = {}
BARE = {}        # instance -> open ground with no roads cleared (candidates -> crossings)
KIND = {}
KINDS = {}       # instance -> per quad, the kinds of deck it is (bits: 1 deep water, 2 span, 4 underground, 8 steep)
UNDERGROUND = 4

# Sites to draw: (file name, uiMap, x, y (0..100), half-width in yd)
SITES = [
    ("auberdine", 1439, 33.0, 42.5, 260, 1),
    ("feathermoon_pier", 1444, 31.0, 41.1, 160, 1),
    ("forgotten_coast_pier", 1444, 44.2, 42.8, 160, 1),
    ("menethil", 1437, 7.0, 59.5, 260, 0),
    ("thandol_span", 1437, 51.0, 10.0, 260, 0),
    ("coldridge_pass", 1426, 33.5, 66.5, 330, 0),
    ("loch_modan_tunnel", 1432, 19.0, 77.0, 300, 0),
]


def lines(deck, q, log):
    """Each deck piece's middle lines (cells, 8.33 yd), as gen_blocked's trails: [[(abs row, abs col), ...], ...]."""
    import gen_roads as gr
    from raster import thin
    cells = to_cells(deck)
    sk = thin(cells)
    saved = gr.SHORT, gr.MIN_SPUR, gr.LOOP, gr.MIN_COMP
    gr.SHORT, gr.MIN_SPUR, gr.LOOP, gr.MIN_COMP = 1, 3, 12, 3
    try:
        g = gr.trace(set(zip(*np.nonzero(sk))))
        gr.contract_short(g)
        gr.merge_deg2(g)
        gr.drop_loops(g)
        gr.prune_spurs(g)
        gr.drop_small(g)
        gr.merge_deg2(g)
    finally:
        gr.SHORT, gr.MIN_SPUR, gr.LOOP, gr.MIN_COMP = saved
    r0, c0 = q["q0r"] // 2, q["q0c"] // 2
    out = []
    for p in g.edges.values():
        pts = [(r + r0, c + c0) for r, c in gr.dp(p, 1.0)]
        pts = [v for i, v in enumerate(pts) if i == 0 or v != pts[i - 1]]
        if len(pts) >= 2:
            out.append(pts)
    return out


def draw(instance, q, cand, deep, deck, bounds, log, polys=()):
    """Each site as a picture: terrain shaded, blocked ground red, deep water blue, decks yellow; 3 px a quad."""
    for name, mapID, mx, my, half, inst in SITES:
        if inst != instance:
            continue
        minX, minY, maxX, maxY, _ = bounds[mapID]
        X, Y = maxX - my / 100 * (maxX - minX), maxY - mx / 100 * (maxY - minY)
        r0 = int((ORIGIN - X - half) / SP) - q["q0r"]
        c0 = int((ORIGIN - Y - half) / SP) - q["q0c"]
        n = int(2 * half / SP)
        sl = (slice(r0, r0 + n), slice(c0, c0 + n))
        gr = q["ground"][sl].astype(np.float64)
        gr = np.where(np.isfinite(gr), gr, np.nanmin(gr))
        dy, dx = np.gradient(gr)
        shade = np.clip(0.6 + 0.12 * (dx - dy), 0.25, 1.0)
        img = np.stack([shade * 200] * 3, -1)
        cm, dm, km = cand[sl] & ~deep[sl], deep[sl], deck[sl]
        img[cm] = img[cm] * 0.45 + np.array([220, 40, 40]) * 0.55
        img[dm] = img[dm] * 0.35 + np.array([40, 90, 230]) * 0.65
        img[km] = np.array([255, 225, 0])
        im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).resize((n * 3, n * 3), Image.NEAREST)
        dr = ImageDraw.Draw(im)
        for p in polys:
            xy = [((c * 2 + 1 - q["q0c"] - c0) * 3, (r * 2 + 1 - q["q0r"] - r0) * 3) for r, c in p]
            dr.line(xy, fill=(200, 0, 160), width=3)
        for x, y in NODES.get(instance, ()):
            u, v = ((ORIGIN - y) / SP - q["q0c"] - c0) * 3, ((ORIGIN - x) / SP - q["q0r"] - r0) * 3
            if 0 <= u < n * 3 and 0 <= v < n * 3:
                dr.ellipse((u - 5, v - 5, u + 5, v + 5), outline=(0, 0, 0), fill=(255, 255, 255))
        ImageDraw.Draw(im).text((6, 6), "%s  (%d yd across)  yellow: deck  red: blocked  blue: deep water"
                                % (name, 2 * half), fill=(255, 255, 255))
        path = os.path.join(quads.CACHE, "decks_%s.png" % name)
        im.save(path)
        log("  drew %s: %d deck quads" % (path, km.sum()))


def main():
    import dump_geometry
    log = lambda s: print(s, flush=True)     # noqa: E731
    args = [int(a) for a in sys.argv[1:] if not a.startswith("--")]
    bounds = dump_geometry.map_bounds()
    NODES.update(dump_geometry.node_points())
    for _, inst, name in quads.CONTINENTS:
        if args and inst not in args:
            continue
        log(name)
        q, cand, deep, deck = load(inst, log)
        cells = to_cells(deck)
        bc = to_cells(cand & ~deep)
        log("  deck cells %d (%d over blocked ground)" % (cells.sum(), (cells & bc).sum()))
        import gen_blocked
        polys = lines(deck, q, log)
        enc = [gen_blocked.encode_trail(p) for p in polys]
        log("  deck lines: %d, %d points, %.1f KB as trail strings" % (
            len(polys), sum(len(p) for p in polys), sum(len(e) + 4 for e in enc) / 1024))
        draw(inst, q, cand, deep, deck, bounds, log, polys)
        overview(inst, q, cand, deep, deck, log)


def overview(instance, q, cand, deep, deck, log, f=8):
    """The whole continent, f quads a pixel: land grey, deep water blue, deck yellow (any quad of the pixel)."""
    H, W = deck.shape
    H2, W2 = H // f * f, W // f * f

    def pool(m, how):
        return getattr(m[:H2, :W2].reshape(H2 // f, f, W2 // f, f), how)(axis=(1, 3))
    land = pool(np.isfinite(q["ground"]), "any")
    img = np.zeros((H2 // f, W2 // f, 3))
    img[land] = (90, 90, 90)
    img[pool(deep, "mean") > 0.5] = (30, 60, 140)
    img[pool(deck, "any")] = (255, 225, 0)
    rr, cc = np.nonzero(land)
    img = img[rr.min():rr.max() + 1, cc.min():cc.max() + 1]
    path = os.path.join(quads.CACHE, "decks_overview_%d.png" % instance)
    Image.fromarray(img.astype(np.uint8)).save(path)
    log("  drew %s" % path)


if __name__ == "__main__":
    main()
