"""Lift candidates: every placed model on the continents whose name looks like a lift.

    python tools/navsim/lift_scan.py            # -> cache/lift_candidates.json (stage2.py lists them in its report)

Reads each continent's obj0 ADTs: M2 doodads (MDDF; the M2's own name from its MD20 header), WMOs (MODF; the WMO's
group names, MOGN) and the M2 doodads inside each placed WMO (MODD, file ids in MODI; placed with the WMO's turn).
A model is a candidate when its name holds one of WORDS. Lift cars themselves are server-side transports
(GameObjects), not in the client's map files, so what turns up here is mostly the shafts, towers and housings built
round them; a lift with no such model needs finding from the mesh (two floors stacked within a few yards).
"""
import json
import os
import re
import struct
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(TOOLS, "roads"))

import geom                                      # noqa: E402
from adt import Wdt, chunks                      # noqa: E402
from bridges import m2_info, wmo_info            # noqa: E402

WORDS = re.compile(r"elevator|lift|gondola|cablecar|cable_car|funicular|winch|pulley", re.I)
OUT = os.path.join(HERE, "cache", "lift_candidates.json")


def wmo_doodads(d):
    """[(fdid, (x, y, z) in WMO space)] of a WMO root's doodads."""
    modi, modd = [], []
    for cid, p, s in chunks(d):
        if cid == "MODI":
            modi = list(struct.unpack_from("<%dI" % (s // 4), d, p))
        elif cid == "MODD":
            for k in range(s // 40):
                ni, x, y, z = struct.unpack_from("<I3f", d, p + 40 * k)
                modd.append((ni & 0xFFFFFF, (x, y, z)))
    return [(modi[i], v) for i, v in modd if i < len(modi)]


def scan(c, wdt_id, instance, log=print):
    w = Wdt(c.read_fdid(wdt_id))
    ys = [y for _, y in w.maid]
    xs = [x for x, _ in w.maid]
    pls = geom.placements(c, None, w, min(ys) + 1, max(ys) - 1, min(xs) + 1, max(xs) - 1)
    log("  %d placements" % len(pls))
    m2name, wmo, out = {}, {}, []

    def name_of_m2(fid):
        if fid not in m2name:
            d = c.read_fdid(fid)
            m = m2_info(d) if d else None
            m2name[fid] = m[0] if m else ""
        return m2name[fid]

    for pl in pls:
        if pl["kind"] == "m2":
            n = name_of_m2(pl["fid"])
            if WORDS.search(n):
                X, Y, Z = geom.to_world(np.zeros((1, 3)), pl)[0]
                out.append(dict(instance=instance, kind="m2", fid=pl["fid"], name=n, x=X, y=Y, z=Z))
            continue
        if pl["fid"] not in wmo:
            d = c.read_fdid(pl["fid"])
            info = wmo_info(d) if d else None
            wmo[pl["fid"]] = (info[0] if info else [], wmo_doodads(d) if d else [])
        groups, doods = wmo[pl["fid"]]
        hit = [g for g in groups if WORDS.search(g)]
        if hit:
            X, Y, Z = geom.to_world(np.zeros((1, 3)), pl)[0]
            out.append(dict(instance=instance, kind="wmo", fid=pl["fid"], name="; ".join(sorted(set(hit))),
                            x=X, y=Y, z=Z))
        for fid, v in doods:
            n = name_of_m2(fid)
            if WORDS.search(n):
                X, Y, Z = geom.to_world(np.array([v]), pl)[0]
                out.append(dict(instance=instance, kind="wmo doodad (in WMO %d)" % pl["fid"], fid=fid, name=n,
                                x=X, y=Y, z=Z))
    # one entry per spot (a doodad set can repeat a model)
    seen, uniq = set(), []
    for o in out:
        k = (o["fid"], round(o["x"]), round(o["y"]), round(o["z"]))
        if k not in seen:
            seen.add(k)
            uniq.append(o)
    return uniq


def main():
    import quads
    from casc import Casc
    c = Casc()
    found = []
    for wdt, instance, cname in quads.CONTINENTS:
        print(cname, flush=True)
        f = scan(c, wdt, instance)
        print("  %d candidates" % len(f), flush=True)
        found += f
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(found, f, indent=1)
    for o in found:
        print("%5d %-28s %-40s %8.1f %8.1f %7.1f" % (o["instance"], o["kind"][:28], o["name"][:40], o["x"], o["y"], o["z"]))


if __name__ == "__main__":
    main()
