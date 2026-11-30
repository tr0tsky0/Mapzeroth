"""Bridges from the models placed in the game's map files: each bridge's centre-line across its gap, in world yards.

    python tools/roads/bridges.py [instance] [--yaw N]   # lists the bridges found (gen_roads.py imports it)

Texture roads stop at every bridge (a bridge is a model, not painted ground), so a road that crosses a river or a
canyon came out as two pieces until a link was drawn by hand. This reads every tile's placed models (obj0 ADT:
MDDF for M2 doodads, MODF for WMOs), keeps the bridges, and gives each one's long axis as a line.

Which models are bridges: an M2 whose own name (MD20 header) has "bridge" in it, or a WMO whose every group name
(MOGN) has it. A WMO with other groups as well (Thunder Bluff's mesas, Maraudon) is a building with a bridge in it,
not a crossing: left out.

The line: the model's collision box (M2; its bounding box if that's empty) or bounding box (WMO MOHD), in model space,
scaled and turned by the placement's yaw, its longer side as the line between the two ends.
"""
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from adt import Wdt, chunks, TILE   # noqa: E402

ORIGIN = 32 * TILE
WORD = "bridge"
YAW = 0          # degrees added to the placement's yaw (picked by checking the lines against the roads; see main)


def m2_info(d):
    """(name, (minx, miny, minz, maxx, maxy, maxz)) from an M2 file, or None."""
    base = 8 if d[:4] == b"MD21" else 0
    if d[base:base + 4] != b"MD20":
        return None
    ln, ofs = struct.unpack_from("<II", d, base + 8)
    name = d[base + ofs:base + ofs + ln].rstrip(b"\0").decode("latin1")
    bounds = struct.unpack_from("<6f", d, base + 160)
    coll = struct.unpack_from("<6f", d, base + 188)
    box = coll if any(abs(v) > 1e-3 for v in coll) else bounds
    return name, box


def wmo_info(d):
    """(group names, bounding box) from a WMO root file, or None."""
    names, box = [], None
    for cid, p, s in chunks(d):
        if cid == "MOGN":
            names = [x.decode("latin1") for x in d[p:p + s].split(b"\0") if x]
        elif cid == "MOHD":
            box = struct.unpack_from("<6f", d, p + 36)
    return (names, box) if box else None


def placements(c, wdt_id):
    """Every placed model: (kind, fdid, world x, world y, z, yaw degrees, scale)."""
    w = Wdt(c.read_fdid(wdt_id))
    for (_, _), e in sorted(w.maid.items()):
        if len(e) < 2 or not e[1]:
            continue
        d = c.read_fdid(e[1])
        if not d:
            continue
        for cid, p, s in chunks(d):
            if cid == "MDDF":
                for k in range(s // 36):
                    nid, _, px, py, pz, rx, ry, rz, sc, fl = struct.unpack_from("<II6fHH", d, p + 36 * k)
                    if fl & 0x40:
                        yield "m2", nid, ORIGIN - pz, ORIGIN - px, py, ry, sc / 1024
            elif cid == "MODF":
                for k in range(s // 64):
                    nid, _, px, py, pz, rx, ry, rz = struct.unpack_from("<II6f", d, p + 64 * k)
                    fl, _, _, sc = struct.unpack_from("<HHHH", d, p + 64 * k + 56)
                    if fl & 0x8:
                        yield "wmo", nid, ORIGIN - pz, ORIGIN - px, py, ry, (sc / 1024 if fl & 0x4 else 1.0)


def find(c, wdt_id, yaw=None):
    """The bridges on one continent: [{name, x1, y1, x2, y2, length, width}], each placement once."""
    import math
    yaw = YAW if yaw is None else yaw
    info, out, seen = {}, [], set()
    for kind, fid, x, y, z, ry, sc in placements(c, wdt_id):
        key = (kind, fid)
        if key not in info:
            d = c.read_fdid(fid)
            got = None
            if d and kind == "m2":
                m = m2_info(d)
                if m and WORD in m[0].lower():
                    got = m
            elif d:
                m = wmo_info(d)
                if m and m[0] and all(WORD in n.lower() for n in m[0]):
                    got = (m[0][0], m[1])
            info[key] = got
        got = info[key]
        if not got:
            continue
        spot = (kind, fid, round(x, 1), round(y, 1), round(z, 1))
        if spot in seen:            # a placement on a tile edge is listed by both tiles
            continue
        seen.add(spot)
        name, (x0, y0, _, x1, y1, _) = got
        cx, cy = (x0 + x1) / 2 * sc, (y0 + y1) / 2 * sc
        ex, ey = (x1 - x0) / 2 * sc, (y1 - y0) / 2 * sc
        half, width = (ex, 2 * ey) if ex >= ey else (ey, 2 * ex)
        ax, ay = (1.0, 0.0) if ex >= ey else (0.0, 1.0)
        a = math.radians(ry + yaw)
        ca, sa = math.cos(a), math.sin(a)

        def turn(u, v):
            return x + u * ca - v * sa, y + u * sa + v * ca
        mx, my = turn(cx, cy)
        dx, dy = ax * ca - ay * sa, ax * sa + ay * ca
        out.append({"name": name, "x1": mx - dx * half, "y1": my - dy * half, "x2": mx + dx * half,
                    "y2": my + dy * half, "length": 2 * half, "width": width, "z": z})
    return out


def main():
    from casc import Casc
    import gen_roads
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    yaw = int(sys.argv[sys.argv.index("--yaw") + 1]) if "--yaw" in sys.argv else None
    c = Casc()
    for wdt_id, instance, name, _ in gen_roads.CONTINENTS:
        if args and int(args[0]) != instance:
            continue
        found = find(c, wdt_id, yaw)
        print("%s: %d bridges" % (name, len(found)))
        for b in found:
            print("  %-24s %7.1f %7.1f -> %7.1f %7.1f  %4.0f x %3.0f yd" % (
                b["name"], b["x1"], b["y1"], b["x2"], b["y2"], b["length"], b["width"]))


if __name__ == "__main__":
    main()
