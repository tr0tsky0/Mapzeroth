"""Stage 2: the routing graph (regions, gates, annotation edges) with its costs and level-aware overlays.

    python tools/navsim/routegraph.py build [instance]   # -> cache/w<instance>_dt/route.pkl, sizes in route_sizes.json

The graph is navgraph.py's region option (the trial's winner; see stage2_report.txt): kept polygons grown into
regions of one zone, at most radius_of yd from their seed; one vertex per neighbouring region pair (a gate on their
widest shared portal) and one at each end of an annotation edge (drops one way, lifts and transitions timed both
ways). Within a region every vertex is joined to every other by the string-pulled walk through the region's own
polygons; each such edge keeps its yards per polygon class (swim, road, hostile to Alliance, hostile to Horde), so
its price in any band is exact for the line drawn.

Bands (one per zone and query): a yard of road costs 1, a yard off the road OFFROAD[band] (free 1 ... roads 3), a
swum yard 1.5 times that, and a yard of hostile-town ground HOSTILE times all that. Lifts, drops and transitions cost
their fixed yards in every band. Which band a zone gets comes from the character's level (band_for).

Drop tiers: a drop taller than DROP_TIERS[tier] isn't taken (tier_for: by the level, as the bands; the player's setting
can fix it). Every price below is per configuration k = band + 4 * tier (NCFG of them, cfg_for), so the overlays hold
each tier's walks; a configuration's class prices are its band's (k % 4).

Overlays (customizable route planning): each zone's regions are grown into cells of about CELL_POLYS polygons; a
gate between two cells is split in two, one per side, joined by a free edge (the cut). For every cell and every
(band, faction), the cheapest price between each pair of its boundary vertices; then the same per zone. A query
searches the base graph only in the start's and goal's cells, the cell overlays in the rest of their zones and the
zone overlays everywhere else (router.py).
"""
import json
import math
import os
import pickle
import re
import sys
import time
from collections import defaultdict, deque

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import graph                 # noqa: E402
import navgraph as N         # noqa: E402

RADIUS = 60.0
RADII = {1: 40.0}                      # Kalimdor: keeps to roads better (Shaun, 2026-12-31); its files are route_r40.pkl ...
DISTRICT_CELLS = int(os.environ.get("NAVSIM_DISTRICT_CELLS", 0))   # >0: a third level, cells grouped by zone
CELL_POLYS = int(os.environ.get("NAVSIM_CELL_POLYS", 2000))
ROUTE_TAG = os.environ.get("NAVSIM_ROUTE_TAG", "")   # a variant's graph files (route<tag>.pkl), for trials
BANDS = ("free", "light", "firm", "roads")
OFFROAD = (1.0, 1.67, 2.33, 3.0)       # off-road yard's price in each band (road yard 1)
SWIM = 1.5
HOSTILE = 10.0
FACTIONS = ("Alliance", "Horde")
DROP_TIERS = (15.0, 35.0, 55.0)        # yd: the tallest drop each tier takes (safe, some, trust me; gen_drops.TIERS)
NCFG = len(BANDS) * len(DROP_TIERS)
BIG = 1.0e7                            # a drop over the tier's height: priced out, and any price over BIG / 2 is none


def radius_of(instance):
    return RADII.get(instance, RADIUS)


def route_tag(instance):
    """The graph files' tag: a trial's, or the radius where it isn't RADIUS, so files of another radius aren't read."""
    r = radius_of(instance)
    return ROUTE_TAG or ("" if r == RADIUS else "_r%g" % r)


def zone_levels():
    text = open(os.path.join(TOOLS, "corpus", "ZoneLevels.lua"), encoding="utf-8").read()
    return {int(m): (int(a), int(b)) for m, a, b in re.findall(r"\[(\d+)\] = \{ (\d+), (\d+) \}", text)}


def band_for(level, lohi):
    """The band index for a character of `level` in a zone of level range lohi (None: free)."""
    if lohi is None or level is None:
        return 0
    lo, hi = lohi
    mid = (lo + hi) / 2.0
    if level >= hi - 2:
        return 0
    if level < mid:
        return 3
    t = (level - mid) / max(hi - 2 - mid, 1e-9)
    return 2 if t < 0.5 else 1


def tier_for(level, lohi):
    """The drop tier for a character of `level` in a zone of level range lohi: under the range's middle safe (0), up to
    its top some (1), at or over it trust me (2). A zone with no range: some; no level: safe. NavGround.TierFor."""
    if level is None:
        return 0
    if lohi is None:
        return 1
    lo, hi = lohi
    if level >= hi:
        return 2
    if level < (lo + hi) / 2.0:
        return 0
    return 1


def cfg_for(level, lohi, mode="auto", tier=None):
    """The configuration (band + 4 * tier) of a zone for a query: mode "auto" / "fastest" / "safest" as NavGround's,
    tier the player's fixed drop tier (None: by level)."""
    b = 0 if mode == "fastest" else 3 if mode == "safest" else band_for(level, lohi)
    t = tier_for(level, lohi) if tier is None else tier
    return b + len(BANDS) * t


CFG_DIGITS = "0123456789ab"            # a configuration as one character of a hub configuration key


def class_price(band, faction):
    """16-vector: the price of a yard of each polygon class (navgraph.C_* bits) in this band, for this faction."""
    out = np.zeros(16, np.float64)
    for c in range(16):
        p = 1.0 if c & N.C_ROAD else OFFROAD[band % len(BANDS)]
        if c & N.C_SWIM:
            p *= SWIM
        host = N.C_HOST_A if faction == "Alliance" else N.C_HOST_H
        if c & host:
            p *= HOSTILE
        out[c] = p
    return out


NO_ZONE = (0, 1414, 1415)        # ground the zone grid gives to no zone, or to the continent's own map


def fold_zones(base, g):
    """Each kept polygon's zone, with polygons of no zone (coastal water, gaps between the zone grid's cells) given the
    zone of the nearest zoned ground over the mesh: left alone they form thin ribbons along every coast whose borders
    with every zone made the zone overlay's boundaries balloon (Eastern Kingdoms: 1,560 boundary vertices in one)."""
    zone = base.zone.astype(np.int64).copy()
    k = base.kept_edge
    a = np.concatenate([g.ea[k], g.eb[k]])
    b = np.concatenate([g.eb[k], g.ea[k]])
    lost = np.isin(zone, NO_ZONE) & base.keep
    for _ in range(10000):
        m = lost[a] & ~lost[b]
        if not m.any():
            break
        zone[a[m]] = zone[b[m]]
        lost[a[m]] = False
    return zone


def route_path(instance):
    return os.path.join(graph.mesh_dir(instance), "route%s.pkl" % route_tag(instance))


class RouteGraph:
    def __init__(self, instance, radius=None, cell_polys=CELL_POLYS, log=print):
        t0 = time.time()
        radius = radius or radius_of(instance)
        self.instance = instance
        g = graph.Graph(instance)
        base = N.Base(instance, g)
        mesh = N.Mesh(instance, exclude=np.nonzero(~base.keep)[0])
        mesh.set_class(base.cls())
        start, to, w, _ = base.fine_csr(False)
        P = g.P
        # Regions.
        region = np.zeros(P, np.int32)
        zone = fold_zones(base, g)
        self.zone = zone
        R = mesh.lib.ng_regions(P, N.LL(start), N.I(to), N.LL(np.ascontiguousarray(zone, np.int64)),
                                N.F(N.f32(g.centre)), N.UB(np.ascontiguousarray(~base.keep, np.uint8)), radius,
                                N.I(region))
        rzone = np.zeros(R, np.int32)
        rzone[region[base.keep]] = zone[base.keep]
        rcount = np.bincount(region[base.keep], minlength=R)
        # Gates (one per neighbouring region pair, widest portal).
        k = base.kept_edge
        ea, eb, mid, wid = g.ea[k], g.eb[k], g.emid[k], g.ewidth[k]
        ra, rb = region[ea], region[eb]
        cross = ra != rb
        ea, eb, mid, wid, ra, rb = ea[cross], eb[cross], mid[cross], wid[cross], ra[cross], rb[cross]
        pair = np.minimum(ra, rb).astype(np.int64) * R + np.maximum(ra, rb)
        o = np.lexsort((-wid, pair))
        first = np.ones(len(o), bool)
        first[1:] = pair[o][1:] != pair[o][:-1]
        sel = o[first]
        gpt, ga, gb = mid[sel], ea[sel], eb[sel]
        gra, grb = region[ga], region[gb]
        # Cells: per zone, regions grown (over gates) to about cell_polys polygons each.
        radj = defaultdict(list)
        for a_, b_ in zip(gra.tolist(), grb.tolist()):
            radj[a_].append(b_)
            radj[b_].append(a_)
        cell = np.full(R, -1, np.int32)
        C = 0
        for r0 in range(R):
            if cell[r0] >= 0 or rcount[r0] == 0:
                continue
            cell[r0] = C
            size = rcount[r0]
            dq = deque([r0])
            while dq and size < cell_polys:
                u = dq.popleft()
                for v in radj[u]:
                    if cell[v] < 0 and rzone[v] == rzone[r0] and size < cell_polys:
                        cell[v] = C
                        size += rcount[v]
                        dq.append(v)
            C += 1
        # Greedy growth leaves crumbs (regions boxed in by finished cells): fold each cell under a quarter of the
        # target into its smallest neighbour in the same zone, smallest first, then renumber.
        size = np.bincount(cell[cell >= 0], weights=rcount[cell >= 0], minlength=C)
        members = defaultdict(list)
        for r_ in np.nonzero(cell >= 0)[0].tolist():
            members[int(cell[r_])].append(r_)
        for c0 in sorted(range(C), key=lambda c: size[c]):
            if size[c0] >= cell_polys / 4 or not members[c0]:
                continue
            nbr = {int(cell[v]) for r_ in members[c0] for v in radj[r_]
                   if cell[v] != c0 and rzone[v] == rzone[members[c0][0]]}
            if not nbr:
                continue
            c1 = min(nbr, key=lambda c: size[c])
            for r_ in members[c0]:
                cell[r_] = c1
            members[c1] += members[c0]
            members[c0] = []
            size[c1] += size[c0]
            size[c0] = 0
        used = np.unique(cell[cell >= 0])
        remap = np.full(C, -1, np.int32)
        remap[used] = np.arange(len(used))
        cell[cell >= 0] = remap[cell[cell >= 0]]
        C = len(used)
        # Vertices: a gate inside one cell is one vertex in both its regions; across cells, two (one per side).
        vpt, vpoly, vreg = [], [], []
        reg_list = defaultdict(list)          # region -> [vertex]
        cut_a, cut_b = [], []
        for i in range(len(sel)):
            r_a, r_b = int(gra[i]), int(grb[i])
            if cell[r_a] == cell[r_b]:
                v = len(vpt)
                vpt.append(gpt[i])
                vpoly.append((ga[i], gb[i]))
                vreg.append((r_a, r_b))
                reg_list[r_a].append((v, int(ga[i])))
                reg_list[r_b].append((v, int(gb[i])))
            else:
                v = len(vpt)
                vpt += [gpt[i], gpt[i]]
                vpoly += [(ga[i], -1), (gb[i], -1)]
                vreg += [(r_a, -1), (r_b, -1)]
                reg_list[r_a].append((v, int(ga[i])))
                reg_list[r_b].append((v + 1, int(gb[i])))
                cut_a += [v, v + 1]
                cut_b += [v + 1, v]
        n_gate_v = len(vpt)
        # Annotation edges: a vertex at each end, in its region.
        ann_a, ann_b, ann_w, ann_k, ann_name, ann_fall = [], [], [], [], [], []
        for a_, b_, w_, k_, nm in zip(base.xa, base.xb, base.xw, base.xk, base.xname):
            va, vb = len(vpt), len(vpt) + 1
            for v, p in ((va, int(a_)), (vb, int(b_))):
                vpt.append(g.centre[p])
                vpoly.append((p, -1))
                vreg.append((int(region[p]), -1))
                reg_list[int(region[p])].append((v, p))
            ann_a.append(va)
            ann_b.append(vb)
            ann_w.append(float(w_))
            ann_k.append(int(k_))
            ann_name.append(str(nm))
            m_ = re.match(r"drop (\d+) yd", str(nm))
            ann_fall.append(float(m_.group(1)) if m_ else 0.0)
        V = len(vpt)
        self.vpt = np.array(vpt, np.float64)
        self.vpoly = np.array(vpoly, np.int64)
        self.vreg = np.array(vreg, np.int64)
        self.vcell = cell[self.vreg[:, 0]]
        self.vzone = rzone[self.vreg[:, 0]]
        # Region cliques (string-pulled walks, per-class yards).
        rr = sorted(reg_list)
        rstart = np.zeros(R + 1, np.int64)
        for r_ in rr:
            rstart[r_ + 1] = len(reg_list[r_])
        rstart = np.cumsum(rstart)
        rverts = np.zeros(int(rstart[-1]), np.int64)
        rpolys = np.zeros(int(rstart[-1]), np.int64)
        for r_ in rr:
            lst = reg_list[r_]
            rverts[rstart[r_]:rstart[r_ + 1]] = [v for v, _ in lst]
            rpolys[rstart[r_]:rstart[r_ + 1]] = [p for _, p in lst]
        cnt = np.diff(rstart)
        goff = np.concatenate([[0], np.cumsum(cnt ** 2)[:-1]]).astype(np.int64)
        n = int((cnt ** 2).sum())
        clen = np.zeros(n, np.float32)
        ccls = np.zeros((n, 16), np.float32)
        cbend = np.zeros(n, np.int32)
        mesh.lib.nb_region_cliques(mesh.h, P, N.LL(start), N.I(to), N.F(w), N.I(region), R, N.I(N.i32(rstart)),
                                   N.I(N.i32(rpolys)), N.F(N.rc(self.vpt[rverts])), N.LL(goff), N.F(clen),
                                   N.F(ccls), N.I(cbend), N.THREADS)
        # Edges: clique entries (a != b, found), cuts (free, both ways), annotation edges (fixed).
        src, dst, ecls, efix, ekind, ereg = [], [], [], [], [], []
        for r_ in range(R):
            G = int(cnt[r_])
            if G < 2:
                continue
            vs = rverts[rstart[r_]:rstart[r_ + 1]]
            L = clen[goff[r_]:goff[r_] + G * G].reshape(G, G)
            ii, jj = np.nonzero((L >= 0) & ~np.eye(G, dtype=bool))
            src.append(vs[ii])
            dst.append(vs[jj])
            ecls.append(ccls[goff[r_]:goff[r_] + G * G][ii * G + jj])
            efix.append(np.zeros(len(ii)))
            ekind.append(np.zeros(len(ii), np.int8))
            ereg.append(np.full(len(ii), r_))
        nc = len(cut_a)
        src.append(np.array(cut_a, np.int64))
        dst.append(np.array(cut_b, np.int64))
        ecls.append(np.zeros((nc, 16), np.float32))
        efix.append(np.zeros(nc))
        ekind.append(np.full(nc, 9, np.int8))
        ereg.append(np.full(nc, -1))
        na = len(ann_a)
        src.append(np.array(ann_a, np.int64))
        dst.append(np.array(ann_b, np.int64))
        ecls.append(np.zeros((na, 16), np.float32))
        efix.append(np.array(ann_w))
        ekind.append(np.array(ann_k, np.int8))
        ereg.append(np.full(na, -1))
        src, dst = np.concatenate(src), np.concatenate(dst)
        efall = [np.zeros(len(src) - na), np.array(ann_fall, np.float64)]      # the annotation edges come last
        o = np.argsort(src, kind="stable")
        self.src, self.dst = src[o], dst[o].astype(np.int32)
        self.ecls = np.concatenate(ecls)[o]
        self.efix = np.concatenate(efix)[o].astype(np.float32)
        self.efall = np.concatenate(efall)[o].astype(np.float32)      # a drop's fall in yards, 0 for every other edge
        self.ekind = np.concatenate(ekind)[o]
        self.ereg = np.concatenate(ereg)[o]
        self.ezone = np.where(self.ereg >= 0, rzone[np.maximum(self.ereg, 0)], self.vzone[self.src])
        st = np.zeros(V + 1, np.int64)
        np.add.at(st, self.src + 1, 1)
        self.start = np.cumsum(st)
        self.ann_name = ann_name
        self.region, self.R, self.rzone, self.cell, self.C = region, R, rzone, cell, C
        self.rcount = rcount
        self.rstart, self.rverts, self.rpolys = rstart, rverts, rpolys
        self.cbend_total = int(np.maximum(cbend, 0).sum())
        self.n_clique = n
        self.V, self.E, self.n_gate_v = V, len(self.src), n_gate_v
        self.ann = dict(a=np.array(ann_a), b=np.array(ann_b), w=np.array(ann_w), k=np.array(ann_k))
        log("  routing graph: %d regions, %d cells, %d vertices (%d at gates, %d at annotation ends), %d edges "
            "(%d cuts) (%.0fs)" % (R, C, V, n_gate_v, V - n_gate_v, self.E, nc, time.time() - t0))
        self.costs()
        self.overlays(log)
        self.time = time.time() - t0
        mesh.close()

    # ------------------------------------------------------------------ prices

    def edge_tier(self):
        """Each edge's drop tier: the least tier that takes it (0 for every edge that isn't a drop)."""
        t = np.zeros(self.E, np.int8)
        for k, h in enumerate(DROP_TIERS[:-1]):
            t[self.efall > h] = k + 1
        return t

    def costs(self):
        """self.W[configuration, faction]: each edge's price; BIG for a drop over the configuration's tier."""
        if not hasattr(self, "efall"):
            self.efall = np.zeros(self.E, np.float32)
        self.W = np.zeros((NCFG, 2, self.E), np.float32)
        et = self.edge_tier()
        for b in range(NCFG):
            out = (et > b // len(BANDS)).astype(np.float32) * BIG
            for f, fac in enumerate(FACTIONS):
                self.W[b, f] = self.ecls @ class_price(b, fac).astype(np.float32) + self.efix + out

    def weights(self, zone_band, faction):
        """Per-edge prices for a query: each edge in its zone's band (zone_band: dict zone -> band, default free)."""
        f = FACTIONS.index(faction)
        zb = np.zeros(int(self.ezone.max()) + 2, np.int8)
        for z, b in zone_band.items():
            if 0 <= z < len(zb):
                zb[z] = b
        return np.ascontiguousarray(self.W[zb[self.ezone], f, np.arange(self.E)])

    # ------------------------------------------------------------------ overlays

    def overlays(self, log):
        t0 = time.time()
        lib = N.lib()
        V = self.V
        cut = self.vcell[self.src] != self.vcell[self.dst]
        bnd = np.zeros(V, bool)
        bnd[self.src[cut]] = True
        bnd[self.dst[cut]] = True
        zcut = self.vzone[self.src] != self.vzone[self.dst]
        zb = np.zeros(V, bool)
        zb[self.src[zcut]] = True
        zb[self.dst[zcut]] = True
        self.cell_bnd = bnd
        self.zone_bnd = zb
        self.levels = {}
        zones = sorted(set(self.vzone.tolist()))
        self.zone_ids = {z: i for i, z in enumerate(zones)}
        vz = np.array([self.zone_ids[z] for z in self.vzone], np.int32)
        todo = [("cell", self.vcell.astype(np.int32), bnd, self.C)]
        if DISTRICT_CELLS > 0:
            vd, nd = self.districts(DISTRICT_CELLS)
            dcut = vd[self.src] != vd[self.dst]
            db = np.zeros(V, bool)
            db[self.src[dcut]] = True
            db[self.dst[dcut]] = True
            self.vdist = vd
            todo.append(("district", vd, db, nd))
        todo.append(("zone", vz, zb, len(zones)))
        for name, lab, isb, n_ in todo:
            bv = np.nonzero(isb)[0]
            o = np.argsort(lab[bv], kind="stable")
            bv = bv[o]
            bstart = np.searchsorted(lab[bv], np.arange(n_ + 1)).astype(np.int32)
            cnt = np.diff(bstart).astype(np.int64)
            boff = np.concatenate([[0], np.cumsum(cnt ** 2)[:-1]]).astype(np.int64)
            tot = int((cnt ** 2).sum())
            mats, hops = {}, {}
            for b in range(NCFG):
                for f in range(2):
                    out = np.zeros(tot, np.float32)
                    hp = np.zeros(tot, np.int32)
                    w = np.ascontiguousarray(self.W[b, f])
                    lib.ng_cliques(V, N.LL(self.start), N.I(self.dst), N.F(w), N.I(lab), n_, N.I(bstart),
                                   N.I(N.i32(bv)), N.LL(boff), N.F(out), N.I(hp), N.THREADS)
                    hp[out >= BIG / 2] = 0
                    out[out >= BIG / 2] = -1.0            # only by a drop over the tier: none
                    mats[(b, f)] = out
                    hops[(b, f)] = hp
            self.levels[name] = dict(lab=lab, bv=bv, bstart=bstart, boff=boff, cnt=cnt, mats=mats, hops=hops, n=n_)
            log("  %s overlay: %d %ss, %d boundary vertices (max %d in one), %d entries per (band, faction) (%.0fs)" % (
                name, n_, name, len(bv), int(cnt.max()) if len(cnt) else 0, tot, time.time() - t0))

    def districts(self, per):
        """Third level: each zone's cells grouped into districts of about `per` cells by k-means on the cells'
        centres (a district needn't be connected: its clique just has no entry between parts it can't join inside).
        Returns (district per vertex int32, count)."""
        cz = np.full(self.C, -1, np.int64)
        cz[self.vcell] = self.vzone
        cxy = np.zeros((self.C, 2))
        n = np.bincount(self.vcell, minlength=self.C).astype(float)
        for d in range(2):
            cxy[:, d] = np.bincount(self.vcell, self.vpt[:, d], minlength=self.C) / np.maximum(n, 1)
        out = np.full(self.C, -1, np.int64)
        nd = 0
        rng = np.random.default_rng(0)
        for z in sorted(set(cz[cz >= 0].tolist())):
            cells = np.nonzero(cz == z)[0]
            k = max(1, int(round(len(cells) / per)))
            pts = cxy[cells]
            cen = pts[rng.choice(len(cells), k, replace=False)]
            for _ in range(30):
                lab = np.argmin(((pts[:, None, :] - cen[None]) ** 2).sum(-1), axis=1)
                for q in range(k):
                    if (lab == q).any():
                        cen[q] = pts[lab == q].mean(0)
            used = np.unique(lab)
            remap = {int(q): nd + i for i, q in enumerate(used)}
            out[cells] = [remap[int(q)] for q in lab]
            nd += len(used)
        return out[self.vcell].astype(np.int32), nd

    # ------------------------------------------------------------------ sizes

    def sizes(self):
        """Packed sizes (bytes), as stage2_report.txt explains."""
        V, E = self.V, self.E
        nz = (self.ecls > 0).sum(1)
        clique_e = self.ekind == 0
        out = {}
        # Graph: vertex x, y, z at 16 bits each in its region's local frame + its region(s) (3 B each);
        # per region its vertex list (3 B a vertex); per clique edge the classes present (a 16-bit mask) and 16-bit
        # decayards for each; annotation edges 3 + 3 + 2 B; drawn lines' interior corners (bends) 6 B each + 2 B count.
        out["vertices"] = V * (6 + 6)
        out["region lists"] = int(len(self.rverts)) * 3 + self.R * 4
        out["clique prices"] = int(clique_e.sum()) * 2 + int(nz[clique_e].sum()) * 2
        out["annotation edges"] = int(((self.ekind > 0) & (self.ekind < 9)).sum()) * 8
        out["drawn bends"] = self.cbend_total * 6 + int(clique_e.sum()) * 2
        out["graph"] = sum(out.values())
        for name in self.levels:
            L = self.levels[name]
            tot = int((L["cnt"] ** 2).sum())
            uniq = 0
            seen = set()
            for f in range(2):
                for b in range(NCFG):
                    m = L["mats"][(b, f)]
                    for c in range(L["n"]):
                        k = int(L["cnt"][c])
                        if k == 0:
                            continue
                        blk = m[L["boff"][c]:L["boff"][c] + k * k]
                        h = (c, blk.tobytes())
                        if h not in seen:
                            seen.add(h)
                            uniq += k * k
            hop = sum(int(L["hops"][(b, f)].sum()) for b in range(NCFG) for f in range(2))
            out["%s overlay, every band and faction" % name] = tot * NCFG * 2 * 2
            out["%s overlay, distinct matrices" % name] = uniq * 2
            out["%s overlay, one faction" % name] = tot * NCFG * 2
            out["%s overlay corridors (3 B a hop), every band and faction" % name] = hop * 3
            out["%s boundary lists" % name] = len(L["bv"]) * 3
        return out

    def save(self):
        with open(route_path(self.instance), "wb") as f:
            pickle.dump(self, f, protocol=4)


def load(instance):
    with open(route_path(instance), "rb") as f:
        return pickle.load(f)


def prune_block(m, tol=1e-4):
    """A k x k clique block (0 = no entry) with its dominated entries removed: (i, j) goes when some third
    boundary vertex k has M[i,k] + M[k,j] <= M[i,j], both strictly cheaper than M[i,j]. Distances over the pruned
    block equal the clique's (each removed entry has a strictly shorter-legged detour, so by induction on cost the
    detour survives). Returns the pruned block."""
    k = m.shape[0]
    if k < 3:
        return m
    a = np.where(m > 0, m, np.inf).astype(np.float64)
    np.fill_diagonal(a, np.inf)
    keep = np.isfinite(a)
    for i in range(k):
        row = a[i]                                     # M[i,k]
        via = row[:, None] + a                         # M[i,k] + M[k,j]
        ok = (row[:, None] < row[None, :]) & (a < row[None, :])
        dom = np.any(ok & (via <= row[None, :] * (1 + tol)), axis=0)
        keep[i] &= ~dom
    out = np.where(keep, m, 0).astype(m.dtype)
    return out


def pruned_path(instance, tol):
    return os.path.join(graph.mesh_dir(instance), "pruned%s_%g.pkl" % (route_tag(instance), tol))


def pruned(rg, tol=1e-4):
    """{level: {(band, faction): pruned flat matrix}}, cached beside route.pkl. With tol over 0, an entry also goes
    when the detour costs at most (1 + tol) times as much: an approximation, measured in stage2_report.txt."""
    path = pruned_path(rg.instance, tol)
    if os.path.isfile(path) and os.path.getmtime(path) >= os.path.getmtime(route_path(rg.instance)):
        with open(path, "rb") as f:
            return pickle.load(f)
    out = prune_levels(rg, tol)
    with open(path, "wb") as f:
        pickle.dump(out, f, protocol=4)
    return out


def prune_levels(rg, tol):
    """pruned's work, not cached."""
    out = {}
    for name in rg.levels:
        L = rg.levels[name]
        out[name] = {}
        done = {}
        for key, flat in L["mats"].items():
            res = np.zeros_like(flat)
            for c in range(L["n"]):
                k = int(L["cnt"][c])
                if k == 0:
                    continue
                o = int(L["boff"][c])
                blk = flat[o:o + k * k]
                h = (c, blk.tobytes())
                if h not in done:
                    done[h] = prune_block(blk.reshape(k, k), tol).ravel()
                res[o:o + k * k] = done[h]
            out[name][key] = res
    return out


def main():
    which = [int(a) for a in sys.argv[2:]] or list(graph.CONTINENTS)
    path = os.path.join(graph.CACHE, "route_sizes%s.json" % ROUTE_TAG)
    sizes = json.load(open(path)) if os.path.exists(path) else {}
    import routegraph as me        # pickle the class under its module's name, not __main__
    for inst in which:
        print(graph.CONTINENTS[inst], flush=True)
        rg = me.RouteGraph(inst)
        s = rg.sizes()
        s.update(regions=rg.R, cells=rg.C, vertices=rg.V, edges=rg.E, build_s=rg.time,
                 cell_boundary=int(rg.cell_bnd.sum()), zone_boundary=int(rg.zone_bnd.sum()),
                 annotation_edges=int(((rg.ekind > 0) & (rg.ekind < 9)).sum()))
        for k, v in s.items():
            print("  %-60s %s" % (k, v))
        sizes[str(inst)] = s
        rg.save()
        del rg
    with open(path, "w") as f:
        json.dump(sizes, f, indent=1)


if __name__ == "__main__":
    if sys.argv[1:2] == ["build"]:
        main()
    else:
        print(__doc__)
