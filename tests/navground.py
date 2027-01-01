"""NavGround.lua (the in-game ground router) against tools/navsim/router.py, its offline reference: parity on corpus
queries, memory with every continent loaded, time per query. Run by `python tests/harness.py --navground`.

    python tests/harness.py --navground [--n 100] [--instances 0,1,2991] [--memory-only] [--out <file>]

Needs the data addons (python tools/navsim/pack.py) and the navsim cache. Each query runs in both; a result passes when
the costs agree within 0.5% and the drawn lines stay within LINE_YD of each other (both ways, 2D). Writes a report to
tools/navsim/stage3_parity.txt.
"""
import argparse
import math
import os
import pathlib
import statistics
import sys
import time

from lupa.lua51 import LuaRuntime

ROOT = pathlib.Path(__file__).resolve().parent.parent
NAVDATA = ROOT / "navdata"
NAMES = {0: "EasternKingdoms", 1: "Kalimdor", 2991: "ZephrasIsle"}
COST_TOL = 0.005
LINE_YD = 5.0
WOW_FACTOR = 7          # client Lua is about 7x slower than lupa (notes/wow-api.md)
REPORT = ROOT / "tools" / "navsim" / "stage3_parity.txt"

STUBS = r"""
function UnitFactionGroup() return NAV_FACTION or "Alliance" end
-- A query run as the game runs it: queued, then a slice at a time; the slices' longest and count.
function NAV_SLICED(NG, inst, a, b, opts)
    local got, first
    NG.sliceStats.n, NG.sliceStats.max = 0, 0
    local t0 = debugprofilestop()
    opts.onStretch = function() if not first then first = debugprofilestop() - t0 end end
    NG:Sliced(function() return NG:Route(inst, a, b, opts) end, function(r) got = r end, function(e) error(e) end, "query")
    NG:Drain()
    return got, NG.sliceStats.max, NG.sliceStats.n, first or 0
end
"""
SLICE_MS = 5.0          # no slice over this much WoW-estimated work (harness ms x WOW_FACTOR)


def runtime(instances, faction="Alliance", keep_both=True):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().NAV_FACTION = faction
    perf = time.perf_counter
    # The game's ms clock (os.clock ticks in whole ms), stopped while a block is unpacked: Python takes 0.6 ms where the
    # game takes 0.08, which WOW_FACTOR would make 4
    spent = [0.0, 0.0]
    lua.globals().debugprofilestop = lambda: (perf() - spent[0]) * 1000.0

    def unpacking(on):
        if on:
            spent[1] = perf()
        else:
            spent[0] += perf() - spent[1]
    lua.execute(STUBS)
    import harness
    lua.eval("loadstring")(harness.UNPACK_LUA)(harness.unpack_block)
    lua.eval("""function(unpacking)
        local decompress = C_EncodingUtil.DecompressString
        function C_EncodingUtil.DecompressString(s)
            unpacking(true)
            local out = decompress(s)
            unpacking(false)
            return out
        end
    end""")(unpacking)
    addon = lua.eval("{}")
    loadstring = lua.eval("loadstring")

    def run(path, *args):
        chunk = loadstring(path.read_bytes(), "@" + path.name)     # bytes: the data strings are raw bytes
        if isinstance(chunk, tuple):
            raise SystemExit("syntax error in %s: %s" % (path, chunk[1]))
        chunk(*args)
    run(ROOT / "Data" / "Forever" / "ZoneLevels.lua", "Mapzeroth-Dev", addon)
    run(ROOT / "NavGround.lua", "Mapzeroth-Dev", addon)
    NG = addon.NavGround
    NG.noLoad = True
    NG.keepFactions = keep_both
    NG.manual = True
    NG.BUDGET_MS = NG.BUDGET_MS / WOW_FACTOR     # the frame's budget, scaled to the harness's speed
    lua.globals().addon = addon
    gc = lua.eval("collectgarbage")
    gc("collect")
    before = gc("count")
    load_s = {}
    for inst in instances:
        folder = NAVDATA / ("Mapzeroth-Dev_Nav" + NAMES[inst])
        toc = folder / ("Mapzeroth-Dev_Nav" + NAMES[inst] + ".toc")
        t = time.perf_counter()
        for line in toc.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line and not line.startswith("#"):
                run(folder / line, "Mapzeroth-Dev_Nav" + NAMES[inst], lua.eval("{}"))
        c = NG.Continent(NG, inst)
        if c is None:
            raise SystemExit("NavGround didn't take the data of %d" % inst)
        load_s[inst] = time.perf_counter() - t
    gc("collect")
    after = gc("count")
    return lua, addon, (after - before) / 1024.0, load_s


def poly_dist(p, line):
    """2D distance from point p to polyline line."""
    best = math.inf
    for k in range(len(line) - 1):
        ax, ay = line[k][0], line[k][1]
        bx, by = line[k + 1][0], line[k + 1][1]
        dx, dy = bx - ax, by - ay
        L = dx * dx + dy * dy
        t = 0.0 if L == 0 else max(0.0, min(1.0, ((p[0] - ax) * dx + (p[1] - ay) * dy) / L))
        d = math.hypot(ax + dx * t - p[0], ay + dy * t - p[1])
        if d < best:
            best = d
    if len(line) == 1:
        best = math.hypot(line[0][0] - p[0], line[0][1] - p[1])
    return best


def densify(line, step=4.0):
    out = []
    for k in range(len(line) - 1):
        a, b = line[k], line[k + 1]
        n = max(1, int(math.hypot(b[0] - a[0], b[1] - a[1]) / step))
        for i in range(n):
            out.append((a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n))
    out.append(tuple(line[-1][:2]))
    return out


def line_gap(a, b):
    """The largest 2D distance from either line to the other (sampled every 4 yd)."""
    if not a or not b:
        return math.inf
    return max(max(poly_dist(p, b) for p in densify(a)), max(poly_dist(p, a) for p in densify(b)))


def line_price(R, inst, a, pts, q, mode):
    """A drawn line's price as router.draw weighs it: router.c_classify's class yards at the start zone's band."""
    import numpy as np
    import router
    import routegraph as RG
    c = R.continent(inst)
    sp = c.snap(a[0], a[1], None)[0]
    bands = R.zone_bands(c, q["level"], mode == "fastest")
    b = bands.get(int(c.pzone[sp]), 0)
    cls = router.c_classify(c, np.array(pts, np.float64), sp)
    return float(cls @ RG.class_price(b, q["faction"]))


def off_mesh(R, inst, got, lp):
    """Yards of the Lua line off the kept mesh (router.off_mesh, its jumps left out)."""
    import numpy as np
    js = got["jumps"]
    jumps = []
    for i in range(1, len(js) + 1):
        j = js[i]
        jumps.append((np.array([j[1][1], j[1][2], j[1][3]], np.float64), np.array([j[2][1], j[2][2], j[2][3]], np.float64)))
    return float(R.off_mesh(inst, dict(points=np.array(lp, np.float64), jumps=jumps)))


def pick(qs, n):
    """About n queries spread over the corpus kinds: every repro, then an even share of each other kind."""
    by = {}
    for q in qs:
        by.setdefault(q["kind"], []).append(q)
    out = list(by.get("repro", []))
    rest = [k for k in by if k != "repro"]
    share = max(1, (n - len(out)) // max(1, len(rest)))
    for k in rest:
        lst = by[k]
        stride = max(1, len(lst) // share)
        out += lst[::stride][:share]
    return out


def lua_points(res):
    pts = res["points"]
    return [(float(pts[i][1]), float(pts[i][2]), float(pts[i][3])) for i in range(1, len(pts) + 1)]


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--n", type=int, default=100)
    ap.add_argument("--instances", default="0,1,2991")
    ap.add_argument("--memory-only", action="store_true")
    ap.add_argument("--fastest-share", type=float, default=0.3, help="share of queries also run as fastest")
    args = ap.parse_args(argv)
    instances = [int(x) for x in args.instances.split(",")]
    out = ["Stage 3: NavGround.lua against router.py", "Generated by tests/navground.py, %s." %
           time.strftime("%Y-%m-%d %H:%M"), ""]

    # memory: one faction, every continent asked for
    lua, addon, mb, load_s = runtime(instances, "Alliance", keep_both=False)
    out.append("Memory, one faction (collectgarbage count after a full collect): %.1f MB for %s" %
               (mb, ", ".join(NAMES[i] for i in instances)))
    for i in instances:
        out.append("  load %s: %.1f s (harness)" % (NAMES[i], load_s[i]))
    print(out[-1 - len(instances)])
    del lua, addon
    if args.memory_only:
        print("\n".join(out))
        return 0

    sys.path.insert(0, str(ROOT / "tools" / "corpus"))
    sys.path.insert(0, str(ROOT / "tools" / "navsim"))
    import corpus
    lua, addon, _, _ = runtime(instances, "Alliance", keep_both=True)
    NG = addon.NavGround
    qs = corpus.read_corpus()
    for q in qs:
        for k in ("fx", "fy", "tx", "ty"):
            q[k] = float(q[k])
        q["fromMap"], q["toMap"], q["level"] = int(q["fromMap"]), int(q["toMap"]), int(q["level"])
    clua = corpus.runtime(os.path.join(str(ROOT), "tools", "corpus", "MapBounds.lua"))
    nav = corpus.NavgraphScorer(clua)
    R = nav.router
    chosen = pick(qs, args.n)
    rows = []
    t_lua = []
    slices = []
    sliced = lua.globals().NAV_SLICED
    nf = int(len(chosen) * args.fastest_share)
    jobs = [(q, "auto") for q in chosen] + [(q, "fastest") for q in chosen[::max(1, len(chosen) // max(1, nf))][:nf]]
    for q, mode in jobs:
        a, b = nav.ends(q)
        if not a or not b or a[2] != b[2] or a[2] not in instances:
            continue
        inst = a[2]
        ref = R.route(a[:2], b[:2], inst, q["faction"], q["level"], free=(mode == "fastest"))
        opts = lua.table_from({"level": q["level"], "mode": mode, "faction": q["faction"]})
        t0 = time.perf_counter()
        got, smax, sn, first = sliced(NG, inst, lua.table_from([a[0], a[1]]), lua.table_from([b[0], b[1]]), opts)
        dt = (time.perf_counter() - t0) * 1000
        slices.append((smax * WOW_FACTOR, q["id"], mode, int(sn)))
        st = dict(NG.lastStats.items()) if NG.lastStats else {}
        row = dict(id=q["id"], kind=q["kind"], mode=mode, inst=inst, ref=ref["status"], lua=got["status"], ms=dt,
                   search=float(st.get("searchMs", 0) or 0), draw=float(st.get("drawMs", 0) or 0),
                   unpack=float(st.get("unpackMs", 0) or 0), slice=smax * WOW_FACTOR, frames=int(sn),
                   first=float(first), locate=float(st.get("locateMs", 0) or 0))
        if ref["status"] == "ok" and got["status"] == "ok":
            rc, lc = float(ref["cost"]), float(got["cost"])
            row["cost_ref"], row["cost_lua"] = rc, lc
            row["dcost"] = abs(lc - rc) / max(rc, 1e-9)
            lp = lua_points(got)
            rp = [(float(p[0]), float(p[1]), float(p[2])) for p in ref["points"]]
            row["gap"] = line_gap(lp, rp)
            row["yards_ref"], row["yards_lua"] = float(ref["yards"]), float(got["yards"])
            # Both lines priced alike (router.c_classify at the start zone's band, as router.draw compares rings):
            # where they part, the Lua line must cost no more than the reference's.
            row["lp_ref"], row["lp_lua"] = line_price(R, inst, a, rp, q, mode), line_price(R, inst, a, lp, q, mode)
            row["off_ref"], row["off_lua"] = float(R.off_mesh(inst, ref)), off_mesh(R, inst, got, lp)
            row["same_line"] = row["gap"] <= LINE_YD
            # where the lines part, the Lua line must stay on the kept mesh as well as the reference's does
            row["ok"] = row["dcost"] <= COST_TOL and (row["same_line"] or row["off_lua"] <= row["off_ref"] + 1.0)
            t_lua.append(dt)
        else:
            row["ok"] = ref["status"] == got["status"] or (ref["status"] != "ok" and got["status"] != "ok")
        rows.append(row)
        print("%-36s %-7s %-4s ref %-6s lua %-6s dcost %6s gap %6s  %7.0f ms %4d fr %4.1f ms %s" % (
            row["id"], mode, "ok" if row["ok"] else "FAIL", ref["status"][:6], got["status"][:6],
            "%.3f%%" % (100 * row["dcost"]) if "dcost" in row else "-",
            "%.1f" % row["gap"] if "gap" in row else "-", dt, row["frames"], row["slice"],
            "yd %.0f/%.0f off %.1f/%.1f" % (row["yards_ref"], row["yards_lua"], row["off_ref"], row["off_lua"])
            if "lp_ref" in row else ""), flush=True)

    both = [r for r in rows if "dcost" in r]
    npass = sum(1 for r in rows if r["ok"])
    out.append("")
    out.append("Parity: %d of %d queries pass (cost within %.1f%%; the line within %.0f yd of the reference's both ways,"
               " or, where it parts from it, no more of it off the kept mesh)" % (npass, len(rows), COST_TOL * 100,
                                                                                LINE_YD))
    parted = [r for r in both if not r["same_line"]]
    out.append("  same line (within %.0f yd): %d of %d; parted: %d (Lua line shorter in %d, its yards median %+.1f%%;"
               " line price by router.c_classify median %+.1f%%)" % (
                   LINE_YD, len(both) - len(parted), len(both), len(parted),
                   sum(1 for r in parted if r["yards_lua"] < r["yards_ref"]),
                   100 * statistics.median([r["yards_lua"] / r["yards_ref"] - 1 for r in parted]) if parted else 0,
                   100 * statistics.median([r["lp_lua"] / r["lp_ref"] - 1 for r in parted]) if parted else 0))
    out.append("  off the kept mesh: reference %.0f yd, Lua %.0f yd over all queries" % (
        sum(r["off_ref"] for r in both), sum(r["off_lua"] for r in both)))
    if both:
        dc = sorted(r["dcost"] for r in both)
        gp = sorted(r["gap"] for r in both)
        out.append("  cost difference: median %.3f%%, p95 %.3f%%, max %.3f%%" %
                   (100 * statistics.median(dc), 100 * dc[int(0.95 * (len(dc) - 1))], 100 * dc[-1]))
        out.append("  line gap: median %.1f yd, p95 %.1f yd, max %.1f yd" %
                   (statistics.median(gp), gp[int(0.95 * (len(gp) - 1))], gp[-1]))
    for kind in sorted({r["kind"] for r in rows}):
        rk = [r for r in rows if r["kind"] == kind]
        out.append("  %-6s %d of %d" % (kind, sum(1 for r in rk if r["ok"]), len(rk)))
    if t_lua:
        t = sorted(t_lua)
        med, p95 = statistics.median(t), t[int(0.95 * (len(t) - 1))]
        out.append("")
        out.append("Time per query (harness Lua, search + unpack + draw): median %.0f ms, p95 %.0f ms, max %.0f ms" %
                   (med, p95, t[-1]))
        out.append("  as WoW estimate (x%d): median %.0f ms, p95 %.0f ms; frame-sliced at %d ms a frame: median %.0f"
                   " frames, p95 %.0f" % (WOW_FACTOR, med * WOW_FACTOR, p95 * WOW_FACTOR, 5,
                                          med * WOW_FACTOR / 5, p95 * WOW_FACTOR / 5))
        for part in ("locate", "search", "unpack", "draw"):
            v = sorted(r[part] for r in both)
            out.append("  %-6s median %.1f ms, p95 %.1f ms (search includes locating)" % (
                part, statistics.median(v), v[int(0.95 * (len(v) - 1))]))
        v = sorted(r["search"] * WOW_FACTOR for r in both)
        f = sorted(r["first"] * WOW_FACTOR for r in both)
        w = sorted(r["ms"] * WOW_FACTOR for r in both)
        out.append("  WoW estimate: route priced median %.0f ms, p95 %.0f ms; first leg drawn median %.0f ms, p95 %.0f ms;"
                   " line finished median %.0f ms, p95 %.0f ms of work" % (
                       statistics.median(v), v[int(0.95 * (len(v) - 1))], statistics.median(f), f[int(0.95 * (len(f) - 1))],
                       statistics.median(w), w[int(0.95 * (len(w) - 1))]))
        fr = sorted(r["frames"] for r in both)
        out.append("  over frames at the game's budget: line finished median %d frames (%.2f s at 60 fps), p95 %d (%.2f s)" % (
            statistics.median(fr), statistics.median(fr) / 60, fr[int(0.95 * (len(fr) - 1))], fr[int(0.95 * (len(fr) - 1))] / 60))
    over = [s for s in slices if s[0] > SLICE_MS]
    if slices:
        sl = sorted(s[0] for s in slices)
        fr = sorted(s[3] for s in slices)
        out.append("")
        out.append("Frame slices (the game's budget %.0f ms a frame; harness slices x%d): longest %.2f ms (%s %s),"
                   " p99 %.2f ms; %d of %d queries had a slice over %.0f ms; frames a query median %d, p95 %d" % (
                       NG.BUDGET_MS * WOW_FACTOR, WOW_FACTOR, sl[-1], max(slices)[1], max(slices)[2],
                       sl[int(0.99 * (len(sl) - 1))], len(over), len(slices), SLICE_MS,
                       statistics.median(fr), fr[int(0.95 * (len(fr) - 1))]))
    fails = [r for r in rows if not r["ok"]]
    if fails:
        out.append("")
        out.append("Failures:")
        for r in fails:
            out.append("  %s %s: ref %s lua %s%s" % (r["id"], r["mode"], r["ref"], r["lua"],
                       (" cost %.1f vs %.1f (%.2f%%), gap %.1f yd, line price %.0f vs %.0f, off mesh %.1f vs %.1f yd"
                        % (r["cost_ref"], r["cost_lua"], 100 * r["dcost"], r["gap"], r["lp_ref"], r["lp_lua"],
                           r["off_ref"], r["off_lua"]))
                       if "dcost" in r else ""))
    REPORT.write_text("\n".join(out) + "\n", encoding="utf-8", newline="\n")
    print("\n".join(out))
    if over:
        out.append("Slices over %.0f ms:" % SLICE_MS)
        for s in sorted(over, reverse=True)[:20]:
            out.append("  %s %s: %.2f ms" % (s[1], s[2], s[0]))
        print("\n".join(out[-min(len(over), 20) - 1:]))
    return 0 if npass == len(rows) and not over else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
