"""The "Offroading" setting's data: one LoadOnDemand addon per continent and level, beside pack.py's (trial).

    python tools/navsim/roughpack.py [instance ...]    # navdata/Mapzeroth-Dev_Nav<Name>Rough1 and Rough2

Run it after pack.py: the regions, vertices, edges and polygons are pack.py's own, and only what the prices change is
here (rough.py says what counts as rough and what each level charges). The strings have pack.py's layouts:
  base       the hash of the pack.py data it goes with: NavGround.lua takes no other
  rough      what a straight uphill yard over rough ground's price is multiplied by
  up         a byte per polygon (pack.py's order): 0, or for rough ground 1 + the way uphill in 255ths of a turn
  ep_*, cix_*, cpool_*, zix_*, zpool_*, hp_*    the edge prices, overlays and hub tables at this level
"""
import json
import os
import re
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import navgraph as N          # noqa: E402
import pack                   # noqa: E402
import rough                  # noqa: E402
import routegraph as RG       # noqa: E402

OWN = re.compile(r"^(ep|cix|cpool|zix|zpool|hp)_[AH]$")


class RoughPack(pack.Pack):
    """One continent, its levels packed in turn by build_levels."""

    def key(self):
        return b'"%dr%d"' % (self.instance, self.level)

    def base_file(self, name):
        folder = os.path.join(pack.OUT, "%s_Nav%s" % (pack.DEV_ADDON, pack.NAMES[self.instance]))
        with open(os.path.join(folder, name), "rb") as f:
            return f.read()

    def check_base(self):
        """The shipped data comes from the same build as the cache: the same polygons, edges and prices."""
        rg = self.rg
        kept = np.nonzero(self.base.keep)[0]
        order = kept[np.lexsort((kept, rg.region[kept].astype(np.int64)))]
        rp = np.searchsorted(rg.region[order].astype(np.int64), np.arange(rg.R + 1))
        small = self.base_file("Nav1.lua").decode("latin-1")
        folder = os.path.join(pack.OUT, "%s_Nav%s" % (pack.DEV_ADDON, pack.NAMES[self.instance]))
        want = {k: pack.lua_bytes(v) for k, v in (("rp", pack.u24(rp).tobytes()), ("ep_A", self.edge_prices(0, 0)))}
        for fn in sorted(os.listdir(folder)):
            if want and fn.endswith(".lua"):
                data = self.base_file(fn)
                want = {k: v for k, v in want.items() if (b"N." + k.encode() + b" = " + v + b"\n") not in data}
        if want:
            raise SystemExit("navdata's %s isn't this cache's: run pack.py %d first" % (", ".join(want), self.instance))
        self.order = order
        return re.search(r'^N\.hash = "(\w+)"', small, re.M).group(1)

    def edge_prices(self, f, level):
        rg = self.rg
        cls = np.arange(16)
        road = (cls & N.C_ROAD) > 0
        host = N.C_HOST_A if f == 0 else N.C_HOST_H
        sw = np.where(cls & N.C_SWIM, RG.SWIM, 1.0) * np.where(cls & host, RG.HOSTILE, 1.0)
        off = rg.ecls @ (sw * ~road) + ((rough.ROUGH_PRICE[level] - 1) * self.yards if level else 0)
        return pack.rec(pack.u16(pack.q(rg.ecls @ (sw * road) + rg.efix)), pack.u16(pack.q(off)))

    def pruned(self):
        return RG.prune_levels(self.rg, pack.PRUNE)

    def attach(self, poly, pt, reverse=False):
        """c.attach, its walks kept: every level asks for the same ones."""
        k = (int(poly), float(pt[0]), float(pt[1]), reverse)
        if k not in self.walks:
            self.walks[k] = self.c.attach(poly, pt, reverse=reverse)
        return self.walks[k]

    def class_price(self, cfg, faction):
        p = RG.class_price(cfg, faction)
        p[rough.UP] = (rough.ROUGH_PRICE[self.level] - 1) * RG.OFFROAD[cfg % len(RG.BANDS)]
        return p

    def build_levels(self):
        rg = self.rg
        t = time.time()
        for L in rg.levels.values():            # the level 0 overlays: hundreds of MB, worked out again below
            L["mats"], L["hops"] = {}, {}
        self.zones = sorted(rg.zone_ids, key=lambda z: rg.zone_ids[z])
        base_hash = self.check_base()
        code = rough.codes(self.base, self.instance)
        ways = rough.ways(code)
        self.yards = rough.edge_yards(rg, self.base, ways)
        self.c.mesh.set_up(ways)
        self.walks = {}
        up = code[self.order].tobytes()
        self.log("  rough: %.1f%% of the ground; uphill yards: %.1f%% of the edges' (%.0fs)" % (
            100 * (code[self.base.keep] > 0).mean(), 100 * self.yards.sum() / rg.ecls.sum(), time.time() - t))
        W0 = rg.W
        sizes = {}
        for level in range(1, len(rough.ROUGH_PRICE)):
            t = time.time()
            self.level, self.SUFFIX, self.TITLE = level, "Rough%d" % level, " (less offroading %d)" % level
            self.out, self.sizes = {}, {}
            rg.W = W0.copy()
            for b in range(RG.NCFG):
                rg.W[b] += (rough.ROUGH_PRICE[level] - 1) * RG.OFFROAD[b % len(RG.BANDS)] * self.yards
            for f in range(2):
                self.put("ep_" + pack.FACS[f], self.edge_prices(f, level), "edge prices" if f == 0 else "other")
            rg.overlays(self.log)
            t1 = time.time()
            self.overlays()
            self.log("  overlays pruned and packed (%.0fs)" % (time.time() - t1))
            t1 = time.time()
            self.hubs()
            self.log("  hubs (%.0fs)" % (time.time() - t1))
            self.out = {k: v for k, v in self.out.items() if OWN.match(k)}
            self.out.update(base=base_hash, rough=rough.ROUGH_PRICE[level], up=up)
            h = pack.hashlib.sha1()
            for k in sorted(self.out):
                h.update(k.encode() + pack.lua_value(self.out[k]))
            self.out["hash"] = h.hexdigest()[:12]
            self.write()
            for L in rg.levels.values():
                L["mats"], L["hops"] = {}, {}
            sizes[level] = dict(self.sizes)
            self.log("  level %d written (%.0fs): %s" % (level, time.time() - t, json.dumps(self.sizes)))
        return sizes


def main():
    for inst in [int(a) for a in sys.argv[1:]] or [2991, 0, 1]:
        print(pack.TITLES[inst], flush=True)
        RoughPack(inst, log=lambda s: print(s, flush=True)).build_levels()


if __name__ == "__main__":
    main()
