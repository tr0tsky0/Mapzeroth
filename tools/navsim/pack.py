"""Stage 3: a continent's ground routing data packed for the addon's NavGround.lua, as LoadOnDemand data addons.

    python tools/navsim/pack.py [instance ...]     # all three continents by default
    python tools/navsim/pack.py sizes              # print the sizes of the last build

Writes navdata/Mapzeroth-Dev_Nav<Name>/ (git-ignored: rebuilt from tools/navsim/cache) with a dev TOC and the data
files, its plain prices in <Name>Rough0/ beside it (Pack.split), Data/Forever/ZoneLevels.lua (the zone level ranges, from tools/corpus/ZoneLevels.lua) and
cache/pack_sizes.json. tools/package.py renames the folders and TOCs for a release (Mapzeroth_Nav<Name>).

Everything ships as packed strings, little-endian fixed-width integers, read in place by NavGround.lua with
string.byte: no Lua table is built per vertex or polygon, so resident memory is the strings' bytes. Each faction's
prices are separate strings; NavGround drops the other faction's after loading. The layout (offsets 0-based, sizes in
bytes; i24 is two's complement; coordinates and yards in eighths unless said otherwise):

  Region graph (router.py's search graph)
    vx     V x [x i24][y i24][z i16]                         vertex positions
    vi     V x [cell u16][zone u8][reg0 u24][reg1 u24][poly0 u24][poly1 u24][local u16][ixc u16][ixz u16]
           reg1/poly1 0xFFFFFF for none; local = index among its cell's vertices; ixc/ixz = index in its cell's /
           zone's boundary list (0xFFFF none)
    es     (V + 1) x u32                                       first edge of each vertex
    ed     E x [dst u24][kind u8]                              kind: 0 walk in a region, 1 drop, 2 lift, 3 door,
                                                               4 transition, 9 cut (free, between cells)
    ez     E x u8                                              the zone index whose band prices the edge (its
                                                               region's; a jump's: its source vertex's)
    ep_A / ep_H   E x [a u16][b u16]                          price in band k = a + OFFROAD[k] * b (eighths);
                                                               an annotation edge's fixed yards are its a
    dt     D x [edge u32][tier u8]                             drops taller than a safe one: the least drop tier
                                                               (routegraph.DROP_TIERS) that takes each
  Regions
    rz     R x u8 zone index;  rc  R x u16 cell;  rp  (R + 1) x u24 first fine polygon
    rvs    (R + 1) x u24 into rv;  rv  [vertex u24][polygon u24] the region's vertices and their polygons
    ras    (R + 1) x u24 into ra;  ra  u24 neighbouring regions (gates and cuts)
    ro     (R + 1) x u32 into fine
    fine   (kept compressed, COMPRESSED: Blocks) per region: [nc u16][np u16][x0 i24][y0 i24][z0 i16], nc x [dx u16][dy u16][dz u16] corners, then per
           polygon [nv u8 | class << 3][nv corner indexes, u8 (nc < 256) or u16][nl u8], nl links x
           [edge u8 | owner 8 | tile 16 | partial 32][neighbour u24] (+ [bmin u8][bmax u8] when partial).
           owner: the link whose portal point prices the pair (graph.py: the lower Detour polygon's first link);
           tile: a link over a tile border (Detour's side != 0xff); partial: one covering part of the edge.
  Overlays, per level ("c" cell, "z" zone)
    <l>bs  (n + 1) x u16 into <l>bv;  <l>bv  u24 boundary vertices
    <l>ix_A / _H  (n x ncfg) x u32 offset into <l>pool_A / _H (0xFFFFFFFF none); configuration k = band + 4 x drop
                  tier (routegraph.cfg_for), ncfg 12 (4 before drop tiers)
    <l>pool_*  blocks: (k + 1) x u24 row starts (entries), then entries [column u16][price u24]  (pruned, 2%)
  End tables (cells)
    cvs    (C + 1) x u24 into cv;  cv  u24 the cell's vertices in local order
    et_A / et_H   (C x 4) x [offset u32][step u32 (1/65536 yd)]  (offset 0xFFFFFFFF none)
    etpool_*      (vertices x boundary vertices) bytes: ceil(cost / step), 255 none
    rt_* / rtpool_*  the same on the reversed graph (boundary vertex to vertex), for the goal's cell
  Hubs (the planner's transport points and towns: hub to hub walks priced offline)
    hubs   list of node ids;  hx  H x [x i24][y i24]
    hps    (H + 1) x u16 into hpt;  hpt  u16 targets (hub indexes within HUB_REACH yd, or in the same zone)
    cfg    list of configurations (a character per zone index: its band + 4 x drop tier, "0-9ab"); hp_A / hp_H: one per
           configuration, a u24 price (eighths) per (hub, target) pair in hps order, 0xFFFFFF none
  Locating
    tile   { size, x0, y0, nx, ny };  ts  (nx * ny + 1) x u24 into tl;  tl  u24 regions whose polygons touch
    hint   { size, x0, y0, nx };  hk  u32 sorted tile keys;  hz  i16 terrain height (quarter yards): where floors
           stack, the floor nearest the terrain wins (annotations.Resolver's rule for ends with no height)
"""
import hashlib
import json
import math
import os
import re
import struct
import sys
import time
import zlib
from concurrent.futures import ThreadPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, HERE)

import graph                  # noqa: E402
import navgraph as N          # noqa: E402
import routegraph as RG       # noqa: E402

OUT = os.path.join(REPO, "navdata")
SIZES = os.path.join(graph.CACHE, "pack_sizes.json")
NAMES = {0: "EasternKingdoms", 1: "Kalimdor", 2991: "ZephrasIsle"}
TITLES = {0: "Eastern Kingdoms", 1: "Kalimdor", 2991: "Zephras Isle"}
DEV_ADDON = "Mapzeroth-Dev"
SCALE = 8                     # coordinate and price units a yard
TILE = 64.0                   # yd: the locate index's tiles
HINT = 8.0                    # yd: the floor hints' tiles
HUB_REACH = 2000.0            # yd: hub pairs priced offline
BORDER_SNAP = 100.0           # yd: a border crossing with no main ground within FAR_SNAP is moved onto the nearest this close
VIA_SAVES = 20.0              # yd: fixed edges saving more ground than this are waypoints of the A* bound (NavGround.SHORTCUT)
PRUNE = 0.02
HUB_THREADS = int(os.environ.get("NAVSIM_HUB_THREADS", 8))
NONE24 = 0xFFFFFF
NONE32 = 0xFFFFFFFF
DEST_PREFIXES = ("TRAINER", "BANK", "AUCTION", "BATTLEMASTER", "BOOK", "REAGENT", "REPAIR", "VENDOR", "TRADE",
                 "STABLE", "RANKQUEST", "MANKRIKS")
MAX_LEVEL = 60
FACS = ("A", "H")


# ------------------------------------------------------------------------------------------------ bytes

def _le(a, width, signed=False):
    a = np.asarray(a, np.int64).ravel()
    lo, hi = (-(1 << (8 * width - 1)), 1 << (8 * width - 1)) if signed else (0, 1 << (8 * width))
    if len(a) and (a.min() < lo or a.max() >= hi):
        raise ValueError("value out of range for %d bytes%s: %d..%d" % (width, " signed" if signed else "",
                                                                       a.min(), a.max()))
    u = (a & ((1 << (8 * width)) - 1)).astype("<u8")
    return u.view(np.uint8).reshape(-1, 8)[:, :width]


def u8(a):
    return _le(a, 1)


def u16(a):
    return _le(a, 2)


def u24(a):
    return _le(a, 3)


def i24(a):
    return _le(a, 3, True)


def i16(a):
    return _le(a, 2, True)


def u32(a):
    return _le(a, 4)


def rec(*cols):
    """Columns of (n, w) bytes -> one string of n records."""
    return np.ascontiguousarray(np.hstack(cols)).tobytes()


def q(a):
    """Yards -> eighths (rounded)."""
    return np.rint(np.asarray(a, np.float64) * SCALE).astype(np.int64)


_SPECIAL = re.compile(rb'[\\"\n\r\x00\x1a]')


def lua_bytes(b):
    """A Lua 5.1 string literal holding exactly these bytes: raw, but for the quote, backslash, line breaks, NUL and
    ^Z, written as decimal escapes. The shortest one ("\0" for a NUL) only where the next byte is ASCII and no digit:
    Lua would read a following digit as part of the escape, and lupa's Lua 5.1 read a byte over 0x7F as one too
    ("escape sequence too large"). The files come out a fifth smaller and load about 15% faster (2026-12-15)."""
    n = len(b)

    def esc(m):
        v, at = m.group()[0], m.end()
        nxt = b[at] if at < n else 0x22
        if nxt < 0x80 and not (0x30 <= nxt <= 0x39):
            return b"\\%d" % v
        return b"\\%03d" % v
    return b'"' + _SPECIAL.sub(esc, b) + b'"'


class Blocks:
    """A string the addon keeps compressed (NavGround.lua's piece), each `size` bytes of it on their own: raw Deflate,
    which C_EncodingUtil.DecompressString reads."""

    def __init__(self, b, size):
        self.size, self.bytes, self.blocks = size, len(b), []
        for at in range(0, len(b), size):
            z = zlib.compressobj(9, zlib.DEFLATED, -15)
            self.blocks.append(z.compress(b[at:at + size]) + z.flush())

    def __len__(self):
        return sum(len(x) for x in self.blocks)


# The strings kept compressed, and the bytes a block holds (a power of two over what a read usually spans).
COMPRESSED = {"fine": 16384, "cpool": 16384, "zpool": 16384}


def lua_value(v):
    if isinstance(v, Blocks):
        return b"{ size = %d, bytes = %d, " % (v.size, v.bytes) + b", ".join(lua_bytes(x) for x in v.blocks) + b" }"
    if isinstance(v, bytes):
        return lua_bytes(v)
    if isinstance(v, bool):
        return b"true" if v else b"false"
    if isinstance(v, (int, np.integer)):
        return b"%d" % int(v)
    if isinstance(v, (float, np.floating)):
        return repr(float(v)).encode()
    if isinstance(v, str):
        return b'"' + v.replace("\\", "\\\\").replace('"', '\\"').encode() + b'"'
    if isinstance(v, (list, tuple)):
        return b"{ " + b", ".join(lua_value(x) for x in v) + b" }"
    if isinstance(v, dict):
        return b"{ " + b", ".join(b"[" + lua_value(k) + b"] = " + lua_value(x) if not isinstance(k, str) or
                                  not re.match(r"^[A-Za-z_]\w*$", k) else k.encode() + b" = " + lua_value(x)
                                  for k, x in v.items()) + b" }"
    raise TypeError(type(v))


def quickest(ix, pool):
    """An overlay index and pool with only band 0's blocks left (each drop tier's), in the same layout."""
    at = np.frombuffer(ix, "<u4")
    starts = np.unique(at[at != NONE32])
    ends = dict(zip(starts.tolist(), starts[1:].tolist() + [len(pool)]))
    out, moved, size = [], {}, 0
    new = np.full(len(at), NONE32, np.int64)
    for i in range(len(at)):
        o = int(at[i])
        if i % RG.NCFG % 4 or o == NONE32:
            continue
        if o not in moved:
            moved[o] = size
            out.append(pool[o:ends[o]])
            size += ends[o] - o
        new[i] = moved[o]
    return u32(new).tobytes(), b"".join(out)


# ------------------------------------------------------------------------------------------------ the pack

class Pack:
    def __init__(self, instance, log=print):
        import router
        t0 = time.time()
        self.instance = instance
        self.log = log
        self.r = router.Router()
        c = self.c = self.r.continent(instance)
        self.rg, self.g, self.base = c.rg, c.g, c.base
        self.out = {}
        self.sizes = {}
        log("  loaded (%.0fs)" % (time.time() - t0))

    def put(self, key, value, group):
        self.out[key] = value
        n = len(value) if isinstance(value, bytes) else (sum(len(x) for x in value.values()
                                                            if isinstance(x, bytes)) if isinstance(value, dict) else 0)
        self.sizes[group] = self.sizes.get(group, 0) + n

    # -------------------------------------------------------------- polygons

    def polygons(self):
        rg, g, base = self.rg, self.g, self.base
        keep = base.keep
        kept = np.nonzero(keep)[0]
        reg = rg.region[kept].astype(np.int64)
        o = np.lexsort((kept, reg))
        order = kept[o]
        self.order = order
        newid = np.full(g.P, -1, np.int64)
        newid[order] = np.arange(len(order))
        self.newid = newid
        self.rp = np.searchsorted(rg.region[order].astype(np.int64), np.arange(rg.R + 1))
        assert len(order) < (1 << 21), "polygon ids need 21 bits"
        # Links kept: both polygons kept, and linked both ways (graph.py drops one-sided links).
        src = np.repeat(np.arange(g.P), np.diff(g.lstart))
        dst = g.nb.astype(np.int64)
        fwd = src * g.P + dst
        back = dst * g.P + src
        fs = np.sort(fwd)
        pos = np.minimum(np.searchsorted(fs, back), len(fs) - 1)
        ok = (fs[pos] == back) & keep[src] & keep[dst]
        # owner: graph.py's first link (in link order) of each unordered pair, which is the lower polygon's first
        a, b = np.minimum(src, dst), np.maximum(src, dst)
        key = a * g.P + b
        kk = np.where(ok, key, -1)
        idx = np.nonzero(ok)[0]
        _, first = np.unique(kk[idx], return_index=True)
        owner = np.zeros(len(src), bool)
        owner[idx[first]] = True
        tile = ~((g.bmin == 0) & (g.bmax == 0))
        partial = tile & ~((g.bmin == 0) & (g.bmax == 255))
        cls = base.cls().tolist()
        recs, ro = [], [0]
        nverts = g.nverts
        corners_total = 0
        lstart = g.lstart.tolist()
        okl = ok.tolist()
        flag = (g.ledge.astype(np.int64) | np.where(owner, 8, 0) | np.where(tile, 16, 0) |
                np.where(partial, 32, 0)).tolist()
        nbid = newid[g.nb].tolist()
        partl = partial.tolist()
        bminl, bmaxl = g.bmin.tolist(), g.bmax.tolist()
        for r in range(rg.R):
            ps = order[self.rp[r]:self.rp[r + 1]]
            if len(ps) == 0:
                recs.append(b"")
                ro.append(ro[-1])
                continue
            nv = nverts[ps]
            vi = np.repeat(g.vstart[ps], nv) + (np.arange(int(nv.sum())) - np.repeat(np.cumsum(nv) - nv, nv))
            qv = q(g.verts[vi])
            uq, inv = np.unique(qv, axis=0, return_inverse=True)
            inv = inv.ravel()
            org = uq.min(0)
            loc = uq - org
            if loc.max() >= 65536:
                raise ValueError("region %d spans too far" % r)
            nc = len(uq)
            corners_total += nc
            head = rec(u16([nc]), u16([len(ps)]), i24([org[0]]), i24([org[1]]), i16([org[2]]))
            body = [head, rec(u16(loc[:, 0]), u16(loc[:, 1]), u16(loc[:, 2]))]
            invl = inv.tolist()
            wide = nc >= 256
            ci = 0
            out = bytearray()
            for p in ps.tolist():
                n = int(nverts[p])
                out.append(n | (cls[p] << 3))
                if wide:
                    out += struct.pack("<%dH" % n, *invl[ci:ci + n])
                else:
                    out += bytes(invl[ci:ci + n])
                ci += n
                ls = [k for k in range(lstart[p], lstart[p + 1]) if okl[k]]
                out.append(len(ls))
                for k in ls:
                    out.append(flag[k])
                    out += nbid[k].to_bytes(3, "little")
                    if partl[k]:
                        out.append(bminl[k])
                        out.append(bmaxl[k])
            body.append(bytes(out))
            blob = b"".join(body)
            recs.append(blob)
            ro.append(ro[-1] + len(blob))
        fine = b"".join(recs)
        self.put("fine", fine, "fine polygons")
        self.put("ro", u32(ro).tobytes(), "fine polygons")
        self.put("rp", u24(self.rp).tobytes(), "regions")
        self.stats_poly = dict(polygons=int(len(order)), corners=int(corners_total))

    # -------------------------------------------------------------- the region graph

    def region_graph(self):
        rg, c = self.rg, self.c
        V = rg.V
        none = lambda a: np.where(a >= 0, a, NONE24)     # noqa: E731
        self.put("vx", rec(i24(q(rg.vpt[:, 0])), i24(q(rg.vpt[:, 1])), i16(q(rg.vpt[:, 2]))), "region graph")
        zi = np.array([rg.zone_ids[int(z)] for z in rg.vzone], np.int64)
        # each vertex's index among its cell's vertices (ascending ids)
        o = np.lexsort((np.arange(V), rg.vcell))
        cvs = np.searchsorted(rg.vcell[o], np.arange(rg.C + 1))
        local = np.zeros(V, np.int64)
        local[o] = np.arange(V) - np.repeat(cvs[:-1], np.diff(cvs))
        self.cv, self.cvs, self.local = o, cvs, local
        ixc = np.where(c.ix["cell"] >= 0, c.ix["cell"], 0xFFFF)
        ixz = np.where(c.ix["zone"] >= 0, c.ix["zone"], 0xFFFF)
        p0 = self.newid[rg.vpoly[:, 0]]
        p1 = np.where(rg.vpoly[:, 1] >= 0, self.newid[np.maximum(rg.vpoly[:, 1], 0)], -1)
        self.put("vi", rec(u16(rg.vcell), u8(zi), u24(rg.vreg[:, 0]), u24(none(rg.vreg[:, 1])), u24(p0),
                           u24(none(p1)), u16(local), u16(ixc), u16(ixz)), "region graph")
        self.put("es", u32(rg.start).tobytes(), "region graph")
        self.put("ed", rec(u24(rg.dst), u8(rg.ekind)), "region graph")
        self.put("ez", u8([rg.zone_ids[int(z)] for z in rg.ezone]).tobytes(), "region graph")
        et = rg.edge_tier() if hasattr(rg, "efall") else np.zeros(rg.E, np.int8)
        tall = np.nonzero(et > 0)[0]
        self.put("dt", rec(u32(tall), u8(et[tall])) if len(tall) else b"", "region graph")
        cls = np.arange(16)
        road = (cls & N.C_ROAD) > 0
        for f, fac in enumerate(RG.FACTIONS):
            host = N.C_HOST_A if fac == "Alliance" else N.C_HOST_H
            sw = np.where(cls & N.C_SWIM, RG.SWIM, 1.0) * np.where(cls & host, RG.HOSTILE, 1.0)
            A = rg.ecls @ (sw * road) + rg.efix
            B = rg.ecls @ (sw * ~road)
            self.put("ep_" + FACS[f], rec(u16(q(A)), u16(q(B))), "edge prices, one faction" if f == 0 else "other")
            if f == 0:
                qa = q(A)
        # the A* bound's waypoints: drops, lifts, doors and transitions that save more ground than they cost, worked
        # out here from the packed (rounded) values just as NavGround did on loading before
        qv = q(rg.vpt[:, :2])
        src = np.repeat(np.arange(V), np.diff(rg.start))
        kind = rg.ekind.astype(np.int64)
        span = np.hypot(*(qv[src] - qv[rg.dst]).T) / SCALE
        via = np.nonzero((kind >= 1) & (kind <= 4) & (span - qa / SCALE > VIA_SAVES))[0]
        self.put("va", rec(i24(qv[src[via], 0]), i24(qv[src[via], 1]), i24(qv[rg.dst[via], 0]), i24(qv[rg.dst[via], 1]),
                           u24(qa[via])) if len(via) else b"", "region graph")
        self.put("cvs", u24(cvs).tobytes(), "end tables")
        self.put("cv", u24(o).tobytes(), "end tables")
        # regions
        self.put("rz", u8(rg.rzone_idx if hasattr(rg, "rzone_idx") else
                          [rg.zone_ids.get(int(z), 0) for z in rg.rzone]).tobytes(), "regions")
        self.put("rc", u16(np.maximum(rg.cell, 0)).tobytes(), "regions")
        self.put("rvs", u24(rg.rstart).tobytes(), "regions")
        self.put("rv", rec(u24(rg.rverts), u24(self.newid[rg.rpolys])), "regions")
        ras, ra = [0], []
        for r in range(rg.R):
            nb = sorted(c.radj[r])
            ra += nb
            ras.append(len(ra))
        self.put("ras", u24(ras).tobytes(), "regions")
        self.put("ra", u24(ra).tobytes(), "regions")
        self.zones = sorted(rg.zone_ids, key=lambda z: rg.zone_ids[z])
        self.out["zones"] = [int(z) for z in self.zones]
        self.out["V"], self.out["E"], self.out["R"], self.out["C"] = int(V), int(rg.E), int(rg.R), int(rg.C)

    # -------------------------------------------------------------- overlays

    # What roughpack.py's levels do differently: the overlays, an end's walks to its region's vertices, class prices.
    def pruned(self):
        return RG.pruned(self.rg, PRUNE)

    def attach(self, poly, pt, reverse=False):
        return self.c.attach(poly, pt, reverse=reverse)

    def class_price(self, cfg, faction):
        return RG.class_price(cfg, faction)

    def overlays(self):
        rg = self.rg
        P = self.pruned()
        for name, letter in (("cell", "c"), ("zone", "z")):
            L = rg.levels[name]
            self.put(letter + "bs", u16(L["bstart"]).tobytes(), "overlays")
            self.put(letter + "bv", u24(L["bv"]).tobytes(), "overlays")
            self.out[letter + "n"] = int(L["n"])
            for f in range(2):
                pool, seen, ix = [], {}, []
                size = 0
                for gi in range(L["n"]):
                    k = int(L["cnt"][gi])
                    for b in range(RG.NCFG):
                        if k == 0:
                            ix.append(NONE32)
                            continue
                        blk = P[name][(b, f)][L["boff"][gi]:L["boff"][gi] + k * k].reshape(k, k)
                        ii, jj = np.nonzero(blk > 0)
                        rows = np.searchsorted(ii, np.arange(k + 1))
                        data = rec(u24(rows)) + rec(u16(jj), u24(q(blk[ii, jj])))
                        h = hashlib.sha1(data).digest()
                        if h not in seen:
                            seen[h] = size
                            pool.append(data)
                            size += len(data)
                        ix.append(seen[h])
                grp = "overlays, one faction" if f == 0 else "other"
                self.put(letter + "ix_" + FACS[f], u32(ix).tobytes(), grp)
                self.put(letter + "pool_" + FACS[f], b"".join(pool), grp)

    # -------------------------------------------------------------- end tables

    def end_tables(self):
        """Both ways for every cell: the forward table (vertex to boundary) for the start's cell, the reversed one
        (boundary to vertex) for the goal's. Stage 3 found the two can't stand for each other: away from
        annotation edges a cell's entries still differ (Zephras Isle: 1 in 4, by up to 77 steps)."""
        rg, c = self.rg, self.c
        C = rg.C
        self.stats_end = dict(entries=0, overflow=0)
        for f in range(2):
            pools = {"et": ([], {}, [0]), "rt": ([], {}, [0])}
            idx = {"et": [], "rt": []}
            for b in range(len(RG.BANDS)):
                step = c.cell_step(b, f)
                for kind in ("et", "rt"):
                    out, toff, vc, k, _, _ = c.cell_tables(b, f, kind == "rt")
                    if f == 0 and b == 0 and kind == "et":
                        self.stats_end["entries"] = int((vc * k).sum())
                    for cc in range(C):
                        n = int(vc[cc] * k[cc])
                        if n == 0:
                            idx[kind].append((NONE32, 0))
                            continue
                        e = out[toff[cc]:toff[cc] + n]
                        qq = np.where(e >= 0, np.ceil(e / step[cc] - 1e-6), 255).astype(np.int64)
                        over = (e >= 0) & (qq > 254)
                        self.stats_end["overflow"] += int(over.sum())
                        qq[over] = 254
                        data = u8(qq).tobytes()
                        pool, seen, size = pools[kind]
                        h = hashlib.sha1(data).digest()
                        if h not in seen:
                            seen[h] = size[0]
                            pool.append(data)
                            size[0] += len(data)
                        idx[kind].append((seen[h], int(round(step[cc] * 65536))))
            grp = "end tables, one faction" if f == 0 else "other"
            for kind in ("et", "rt"):
                ix = np.array(idx[kind], np.int64)
                ix = ix.reshape(len(RG.BANDS), C, 2).transpose(1, 0, 2).reshape(-1, 2)    # [cell][band]
                self.put(kind + "_" + FACS[f], rec(u32(ix[:, 0]), u32(ix[:, 1])), grp)
                self.put(kind + "pool_" + FACS[f], b"".join(pools[kind][0]), grp)

    # -------------------------------------------------------------- hubs

    def hubs(self):
        import router
        rg, c, r = self.rg, self.c, self.r
        nodes = [n for n in r.nodes if n["instance"] == self.instance and not n["id"].startswith(DEST_PREFIXES)]
        hubs, att_out, att_in = [], [], []
        missed = []
        moved = {}
        for n in nodes:
            s = c.snap(n["x"], n["y"], None)
            if s is None and n["id"].startswith("BORDER_"):
                # The border point stands on a ledge or ridge piece the main ground doesn't reach (Un'Goro to
                # Silithus, Hyjal to Winterspring...): the hub moves onto the nearest main ground, and NavGround
                # walks a step to or from the border there (hx holds where it moved to).
                p = c.res.poly(n["x"], n["y"], None, r=BORDER_SNAP)
                if p is not None:
                    poly, dist, _ = p
                    pt = c.on_poly(poly, n["x"], n["y"])
                    if not np.all(np.isfinite(pt[:2])) or math.hypot(pt[0] - n["x"], pt[1] - n["y"]) > BORDER_SNAP * 1.5:
                        # on_poly finds no mesh point within its small box of a far spot and answers (0, 0, 0):
                        # Hyjal's side of the Winterspring crossing was a hub at the world's origin, with no walks
                        pt = c.g.centre[poly]
                    s = (poly, pt, dist)
                    moved[n["id"]] = (float(pt[0]), float(pt[1]), round(float(dist)))
            if s is None:
                missed.append(n["id"])
                continue
            hubs.append(dict(n, x=moved[n["id"]][0], y=moved[n["id"]][1]) if n["id"] in moved else n)
            sp, spt, _ = s
            rs, satt = self.attach(sp, spt)
            rt, tatt = self.attach(sp, spt, reverse=True)
            att_out.append((rs, {v: cls for v, (pts, cls) in satt.items()}))
            att_in.append((rt, {v: cls for v, (pts, cls) in tatt.items()}))
        H = len(hubs)
        xy = np.array([[n["x"], n["y"]] for n in hubs]) if H else np.zeros((0, 2))
        d = np.hypot(xy[:, None, 0] - xy[None, :, 0], xy[:, None, 1] - xy[None, :, 1]) if H else np.zeros((0, 0))
        # Any two hubs of one zone too: the planner joins them (TravelGraph's geometry), and a pair left out is priced
        # as its own estimate there, 10% under the ground router's (Everlook to the Hyjal border, 2026-12-30).
        zone = np.array([n["map"] for n in hubs])
        near = (d <= HUB_REACH) | (zone[:, None] == zone[None, :])
        tg = [[j for j in range(H) if j != i and near[i, j]] for i in range(H)]
        hps = np.concatenate([[0], np.cumsum([len(t) for t in tg])]).astype(np.int64)
        self.out["hubs"] = [n["id"] for n in hubs]
        self.put("hx", rec(i24(q(xy[:, 0])), i24(q(xy[:, 1]))) if H else b"", "hubs")
        self.put("hps", u16(hps).tobytes(), "hubs")
        self.put("hpt", u16([j for t in tg for j in t]).tobytes(), "hubs")
        # configurations: per level, mode (by level, Fastest, Safest) and drop tier (by level, or the one the player fixed)
        levels = RG.zone_levels()
        cfgs = []
        for lv in range(1, MAX_LEVEL + 1):
            for mode in ("auto", "fastest", "safest"):
                for tier in (None, 0, 1, 2):
                    cfgs.append("".join(RG.CFG_DIGITS[RG.cfg_for(lv, levels.get(int(z)), mode, tier)] for z in self.zones))
        cfgs += ["0" * len(self.zones)]
        cfgs = sorted(set(cfgs))
        self.out["cfg"] = cfgs
        xyv = N.f32(rg.vpt[:, :2])
        t0 = time.time()
        capped = 0
        # the search stops once every vertex a target hangs on is settled
        want = [N.i32(sorted({v for j in t for v in att_in[j][1]})) for t in tg]
        workers = ThreadPoolExecutor(HUB_THREADS)      # (navbridge's searches run outside Python's lock)
        for f, fac in enumerate(RG.FACTIONS):
            pr = np.array([self.class_price(b, fac) for b in range(RG.NCFG)])
            per = {}
            free_cfg = "0" * len(self.zones)
            free_vals = None
            # the free configuration first: every other one's pairs are capped by it (router.DETOUR_CAP)
            for cfg in [free_cfg] + [x for x in cfgs if x != free_cfg]:
                bands = {z: RG.CFG_DIGITS.index(ch) for z, ch in zip(self.zones, cfg)}
                W = N.f32(rg.weights(bands, fac))
                def row(i):
                    """Hub i's prices to its targets (its own arrays, so hubs run side by side)."""
                    rs, sa = att_out[i]
                    zb = bands.get(int(rg.rzone[rs]), 0)
                    sv = list(sa)
                    sd = [float(sa[v] @ pr[zb]) for v in sv]
                    dist = np.zeros(rg.V, np.float32)
                    pred = np.zeros(rg.V, np.int32)
                    if sv and len(want[i]):
                        c.mesh.lib.ng_search(rg.V, N.LL(rg.start), N.I(rg.dst), N.F(W), N.F(xyv), len(sv),
                                             N.I(N.i32(sv)), N.F(N.f32(sd)), None, len(want[i]), N.I(want[i]),
                                             0.0, 0.0, 0.0, N.F(dist), N.I(pred))
                    else:
                        dist[:] = 1e30
                    out = []
                    for j in tg[i]:
                        rt, ta = att_in[j]
                        zt = bands.get(int(rg.rzone[rt]), 0)
                        best = 1e30
                        for v, cls in ta.items():
                            if dist[v] < RG.BIG / 2:
                                best = min(best, float(dist[v]) + float(cls @ pr[zt]))
                        out.append(NONE24 if best >= 1e29 else min(int(round(best * SCALE)), NONE24 - 1))
                    return out
                vals = [v for r_ in workers.map(row, range(H)) for v in r_]
                if cfg == free_cfg:
                    free_vals = list(vals)
                elif router.DETOUR_CAP:
                    for k, v in enumerate(vals):
                        fv = free_vals[k]
                        if v != NONE24 and fv != NONE24 and v > router.DETOUR_CAP * fv:
                            vals[k] = fv
                            capped += 1
                per[cfg] = u24(vals).tobytes()
            self.put("hp_" + FACS[f], per, "hub tables, one faction" if f == 0 else "other")
        self.stats_hub = dict(hubs=H, pairs=int(hps[-1]), configs=len(cfgs), missed=missed, moved=moved, capped=capped,
                              seconds=round(time.time() - t0, 1))

    # -------------------------------------------------------------- locating

    def locate(self):
        rg, g = self.rg, self.g
        order = self.order
        lo, hi = g.lo[order], g.hi[order]
        reg = rg.region[order].astype(np.int64)
        x0, y0 = math.floor(lo[:, 0].min() / TILE) * TILE, math.floor(lo[:, 1].min() / TILE) * TILE
        nx = int((hi[:, 0].max() - x0) // TILE) + 1
        ny = int((hi[:, 1].max() - y0) // TILE) + 1
        # each region's box
        rlo = np.full((rg.R, 2), np.inf)
        rhi = np.full((rg.R, 2), -np.inf)
        np.minimum.at(rlo, reg, lo)
        np.maximum.at(rhi, reg, hi)
        keys, regs = [], []
        for r in range(rg.R):
            if not np.isfinite(rlo[r, 0]):
                continue
            a0, a1 = int((rlo[r, 0] - x0) // TILE), int((rhi[r, 0] - x0) // TILE)
            b0, b1 = int((rlo[r, 1] - y0) // TILE), int((rhi[r, 1] - y0) // TILE)
            for a in range(a0, a1 + 1):
                for b in range(b0, b1 + 1):
                    keys.append(a * ny + b)
                    regs.append(r)
        keys, regs = np.array(keys, np.int64), np.array(regs, np.int64)
        o = np.lexsort((regs, keys))
        keys, regs = keys[o], regs[o]
        ts = np.searchsorted(keys, np.arange(nx * ny + 1))
        self.out["tile"] = dict(size=TILE, x0=x0, y0=y0, nx=nx, ny=ny)
        self.put("ts", u24(ts).tobytes(), "locating")
        self.put("tl", u24(regs).tobytes(), "locating")
        # floor hints: 8 yd tiles where two kept polygons' boxes overlap with heights apart
        import stage1
        ground, _ = stage1.ground_fn(self.instance)
        zlo = np.full(len(order), np.inf)
        zhi = np.full(len(order), -np.inf)
        pid = np.repeat(np.arange(len(order)), g.nverts[order])
        vi = np.repeat(g.vstart[order], g.nverts[order]) + (np.arange(int(g.nverts[order].sum())) -
                                                            np.repeat(np.cumsum(g.nverts[order]) - g.nverts[order],
                                                                      g.nverts[order]))
        np.minimum.at(zlo, pid, g.verts[vi, 2])
        np.maximum.at(zhi, pid, g.verts[vi, 2])
        hx0, hy0 = math.floor(lo[:, 0].min() / HINT) * HINT, math.floor(lo[:, 1].min() / HINT) * HINT
        hny = int((hi[:, 1].max() - hy0) // HINT) + 1
        a0 = ((lo[:, 0] - hx0) // HINT).astype(np.int64)
        a1 = ((hi[:, 0] - hx0) // HINT).astype(np.int64)
        b0 = ((lo[:, 1] - hy0) // HINT).astype(np.int64)
        b1 = ((hi[:, 1] - hy0) // HINT).astype(np.int64)
        na, nb = a1 - a0 + 1, b1 - b0 + 1
        cnt = na * nb
        P_ = np.repeat(np.arange(len(order)), cnt)
        off = np.arange(int(cnt.sum())) - np.repeat(np.cumsum(cnt) - cnt, cnt)
        ka = np.repeat(a0, cnt) + off // np.repeat(nb, cnt)
        kb = np.repeat(b0, cnt) + off % np.repeat(nb, cnt)
        key = ka * hny + kb
        o = np.argsort(key, kind="stable")
        key, P_ = key[o], P_[o]
        starts = np.flatnonzero(np.r_[True, key[1:] != key[:-1]])
        mx_lo = np.maximum.reduceat(zlo[P_], starts)
        mn_hi = np.minimum.reduceat(zhi[P_], starts)
        stacked = mx_lo - mn_hi > 1.0
        hk = key[starts][stacked]
        hz = []
        for k_ in hk.tolist():
            a, b = divmod(k_, hny)
            gz = ground(hx0 + (a + 0.5) * HINT, hy0 + (b + 0.5) * HINT)
            hz.append(gz)
        hz = np.array(hz)
        okz = np.isfinite(hz)
        self.out["hint"] = dict(size=HINT, x0=hx0, y0=hy0, ny=hny)
        self.put("hk", u32(hk[okz]).tobytes(), "locating")
        self.put("hz", i16(np.rint(hz[okz] * 4)).tobytes(), "locating")

    # -------------------------------------------------------------- write

    def build(self):
        t = time.time()
        # (no end tables since Stage 3b: NavGround searches the end cells itself, as fast, and they were 30 MB)
        steps = (("polygons", self.polygons), ("region graph", self.region_graph), ("overlays", self.overlays),
                 ("hubs", self.hubs), ("locating", self.locate))
        for name, fn in steps:
            t0 = time.time()
            fn()
            self.log("  %s (%.0fs)" % (name, time.time() - t0))
        self.out["version"] = 1
        self.out["instance"] = self.instance
        self.out["scale"] = SCALE
        self.out["offroad"] = list(RG.OFFROAD)
        self.out["ncfg"] = RG.NCFG
        self.out["dropTiers"] = list(RG.DROP_TIERS)
        self.out["swim"] = RG.SWIM
        self.out["hostile"] = RG.HOSTILE
        h = hashlib.sha1()
        for k in sorted(self.out):
            h.update(k.encode() + lua_value(self.out[k]))
        self.out["hash"] = h.hexdigest()[:12]
        self.split()
        self.log("  written (%.0fs total)" % (time.time() - t))

    def split(self):
        """Writes the data in two: the overlays and hub tables of the quickest way alone (band 0, every drop tier) with
        everything else, and all of them in an addon of their own, <name>Rough0, for the Offroading setting's Any. With
        Some or Little on, the plain prices only time a walk against the quickest way (NavGround's quickestOpts), and
        the rest of them was 22 MB of Lua memory for nothing. The hash is the whole data's, so roughpack.py's levels
        go with it either way."""
        full = {"base": self.out["hash"], "rough": 1.0, "hash": self.out["hash"]}
        for fac in FACS:
            for letter in "cz":
                ixk, poolk = "%six_%s" % (letter, fac), "%spool_%s" % (letter, fac)
                full[ixk], full[poolk] = self.out[ixk], self.out[poolk]
                self.out[ixk], self.out[poolk] = quickest(full[ixk], full[poolk])
            hp = "hp_" + fac
            full[hp] = self.out[hp]
            self.out[hp] = {k: v for k, v in full[hp].items() if all(RG.CFG_DIGITS.index(ch) % 4 == 0 for ch in k)}
        self.out["quickest"] = True
        self.write()
        whole, sizes = self.out, self.sizes
        self.out, self.sizes, self.SUFFIX, self.TITLE = full, {}, "Rough0", " (any offroading)"
        self.write()
        sizes["disk0"] = self.sizes["disk"]
        self.out, self.sizes, self.SUFFIX, self.TITLE = whole, sizes, "", ""

    SUFFIX = ""                   # after the continent's name in the folder's
    TITLE = ""                    # after its title

    def key(self):
        """The Lua key of this data in MapzerothNav."""
        return b'"%dr0"' % self.instance if self.SUFFIX else b"%d" % self.instance

    def write(self):
        name = NAMES[self.instance] + self.SUFFIX
        folder = os.path.join(OUT, "%s_Nav%s" % (DEV_ADDON, name))
        os.makedirs(folder, exist_ok=True)
        for old in os.listdir(folder):
            if old.endswith(".lua") or old.endswith(".toc"):
                os.remove(os.path.join(folder, old))
        # Big strings in files of about 16 MB each, small values in the first.
        files, cur, cur_n = [], [], 0
        out = {k: Blocks(v, COMPRESSED[re.sub("_[AH]$", "", k)]) if re.sub("_[AH]$", "", k) in COMPRESSED else v
               for k, v in self.out.items()}
        small = {k: v for k, v in out.items() if not isinstance(v, (bytes, dict, Blocks)) or
                 (isinstance(v, dict) and not any(isinstance(x, bytes) for x in v.values()))}
        big = [(k, v) for k, v in out.items() if k not in small]
        big.sort(key=lambda kv: kv[0])
        for k, v in big:
            n = sum(len(x) for x in v.values()) if isinstance(v, dict) else len(v)
            if cur and cur_n + n > 16_000_000:
                files.append(cur)
                cur, cur_n = [], 0
            cur.append((k, v))
            cur_n += n
        if cur:
            files.append(cur)
        head = (b"-- Generated by tools/navsim/pack.py (Stage 3 ground routing data for NavGround.lua). Don't edit.\n"
                b"MapzerothNav = MapzerothNav or {}\n"
                b"local N = MapzerothNav[%s] or {}\n"
                b"MapzerothNav[%s] = N\n") % (self.key(), self.key())
        names = []
        for i, chunk in enumerate([list(small.items())] + files):
            fn = "Nav%d.lua" % (i + 1)
            names.append(fn)
            with open(os.path.join(folder, fn), "wb") as f:
                f.write(head)
                for k, v in chunk:
                    f.write(b"N." + k.encode() + b" = " + lua_value(v) + b"\n")
        names.append("NavDone.lua")
        with open(os.path.join(folder, "NavDone.lua"), "wb") as f:
            f.write(head + b"N.loaded = true\n")
        toc = ["## Interface: 16001",
               "## Title: Mapzeroth (dev) ground data: %s" % (TITLES[self.instance] + self.TITLE),
               "## Notes: Walking routes for Mapzeroth's ground router. Loaded on demand.",
               "## Author: tr0tsky",
               "## Version: %s" % self.out["hash"],
               "## LoadOnDemand: 1",
               "## Dependencies: %s" % DEV_ADDON,
               ""] + names + [""]
        with open(os.path.join(folder, "%s_Nav%s.toc" % (DEV_ADDON, name)), "w", encoding="utf-8",
                  newline="\n") as f:
            f.write("\n".join(toc))
        disk = sum(os.path.getsize(os.path.join(folder, x)) for x in os.listdir(folder))
        self.sizes["disk"] = disk
        self.sizes["files"] = len(names)


def write_zone_levels():
    src = os.path.join(TOOLS, "corpus", "ZoneLevels.lua")
    text = open(src, encoding="utf-8").read().replace("\r\n", "\n")
    body = text[text.index("return {") + len("return {"):text.rindex("}")]
    out = ("-- Generated by tools/navsim/pack.py from tools/corpus/ZoneLevels.lua. Don't edit: change that file.\n"
           "-- Forever zone level ranges, [uiMapID] = { lowest, highest }: C_Map.GetMapLevels returns 0 0 0 0 on Forever.\n"
           "-- NavGround.lua picks each zone's road preference from them (the level-aware ground costs).\n"
           "local _, addon = ...\n"
           "addon.ZoneLevels = {" + body + "}\n")
    with open(os.path.join(REPO, "Data", "Forever", "ZoneLevels.lua"), "w", encoding="utf-8", newline="\n") as f:
        f.write(out)


def main():
    args = sys.argv[1:]
    if args[:1] == ["sizes"]:
        print(json.dumps(json.load(open(SIZES)), indent=1))
        return
    which = [int(a) for a in args] or [2991, 0, 1]
    sizes = json.load(open(SIZES)) if os.path.isfile(SIZES) else {}
    write_zone_levels()
    for inst in which:
        print(TITLES[inst], flush=True)
        p = Pack(inst)
        p.build()
        s = dict(p.sizes)
        s.update(getattr(p, "stats_poly", {}))
        s["end"] = getattr(p, "stats_end", {})
        s["hub"] = getattr(p, "stats_hub", {})
        s["hash"] = p.out["hash"]
        sizes[str(inst)] = s
        print(json.dumps(s, indent=1), flush=True)
        with open(SIZES, "w", encoding="utf-8", newline="\n") as f:
            json.dump(sizes, f, indent=1)


if __name__ == "__main__":
    main()
