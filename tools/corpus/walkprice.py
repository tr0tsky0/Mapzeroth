"""Walk pricing check: whole trips planned with the ground router on (all travel, flights known), and each walk step's
priced yards against the line the map draws for it (one ground search, start to end).

    python tools/corpus/walkprice.py [--tag NAME] [--limit N]    # -> results/walkprice_<tag>.tsv and a summary

A run of walks merged into one step (Pathfinder:CollapseSteps) is priced as the sum of its legs, hub to hub through
zone-border points; its line is one search, so it costs less. Measured per query: the plan's step methods (to spot walk
vs fly flips between two tags), the plan's seconds, per multi-leg walk the priced yards, the line's cost (the same price
model) and yards, the planning ms (the first plan, which runs the ground router's price searches, and the second, on their answers) and
the drawing ms (this headless Lua; WoW's is slower).

Queries: the corpus' cross and repro rows, and long pairs (2-12 km, same continent) made from corpus points, fixed by
seed. Needs navdata/ (tools/navsim/pack.py).
"""
import argparse
import csv
import math
import os
import random
import statistics
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)

import corpus                 # noqa: E402

RESULTS = os.path.join(HERE, "results")

LUA = r"""
local root = ...
local NG, MapRoute = addon.NavGround, addon.MapRoute
for _, d in ipairs({ { "Kalimdor", 1 }, { "EasternKingdoms", 0 } }) do
    local folder = root .. "/navdata/Mapzeroth-Dev_Nav" .. d[1] .. "/"
    local toc = assert(io.open(folder .. "Mapzeroth-Dev_Nav" .. d[1] .. ".toc", "r"))
    for line in toc:lines() do
        line = line:gsub("\r$", "")
        if line ~= "" and not line:match("^#") then assert(loadfile(folder .. line))("Mapzeroth-Dev_Nav" .. d[1], {}) end
    end
    toc:close()
end
NG:Reset()
NG:ResetJobs()
NG.noLoad, NG.sync = true, true
addon.Options:Set("groundRouter", true)

function WalkPrice(q)
    NG.faction = q.faction
    NG:Continent(0)
    NG:Continent(1)
    local ctx = makeCtx({ faction = q.faction, level = q.level })
    local start = { id = "YOU_WP", mapID = q.fromMap, x = q.fx, y = q.fy }
    local extras = { { id = "WAYPOINT_WP", mapID = q.toMap, x = q.tx, y = q.ty } }
    local p
    local t0 = os.clock()
    local firstMs
    for k = 1, 2 do
        if k == 2 then
            firstMs = (os.clock() - t0) * 1000
            t0 = os.clock()
        end
        local session = addon.Journey:Build(ctx, start, extras)
        p = session and addon.Journey:Plan(session, "WAYPOINT_WP")
    end
    local r = { planMs = (os.clock() - t0) * 1000, searchMs = firstMs }
    if not p then r.status = "noroute" return r end
    r.status = "ok"
    local methods, seconds, priced, lineCost, lineYards, multi, legs, drawMs, shown = {}, 0, 0, 0, 0, 0, 0, 0, 0
    for _, st in ipairs(p.steps) do
        methods[#methods + 1] = st.method
        seconds = seconds + (st.seconds or 0)
        if st.method == "walk" and st.pricedYards and st.path and #st.path > 2 then
            local t = os.clock()
            local g = NG:StepLine(st, ctx, MapRoute.GroundDrawn)
            drawMs = drawMs + (os.clock() - t) * 1000
            if g and g.done and g.cost then
                multi = multi + 1
                legs = legs + #st.path - 1
                priced = priced + st.pricedYards
                lineCost = lineCost + g.cost
                lineYards = lineYards + g.seconds * NG.RUN
                if WalkPriceVerbose then
                    local ids = {}
                    for _, leg in ipairs(st.legs or {}) do ids[#ids + 1] = ("%s>%s %.0f"):format(tostring(leg.from), tostring(leg.to), leg.yards or -1) end
                    print("   ", st.pricedYards, g.cost, table.concat(ids, " | "))
                end
            end
        end
        shown = shown + (st.seconds or 0)
    end
    r.methods = table.concat(methods, ",")
    r.seconds, r.shown = seconds, shown
    r.multi, r.legs, r.priced, r.lineCost, r.lineYards, r.drawMs = multi, legs, priced, lineCost, lineYards, drawMs
    return r
end
"""


def queries(rows, nav, rng, extra, kinds=("cross", "repro")):
    out = [q for q in rows if q["kind"] in kinds]
    pts = []
    for q in rows:
        for m, x, y in ((q["fromMap"], q["fx"], q["fy"]), (q["toMap"], q["tx"], q["ty"])):
            w = nav.world(int(m), float(x), float(y))
            if w:
                pts.append((q, int(m), float(x), float(y), w))
    made, tries = 0, 0
    while made < extra and tries < 20000:
        tries += 1
        a, b = rng.choice(pts), rng.choice(pts)
        if a[4][2] != b[4][2] or a[1] == b[1]:
            continue
        d = math.hypot(a[4][0] - b[4][0], a[4][1] - b[4][1])
        if not 2000 <= d <= 12000:
            continue
        q = a[0]
        out.append(dict(id="long_%03d" % made, kind="long", faction=q["faction"], level=q["level"], fromMap=a[1],
                        fx=a[2], fy=a[3], toMap=b[1], tx=b[2], ty=b[3], toNode=""))
        made += 1
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tag", default="now")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--long", type=int, default=80)
    ap.add_argument("--kinds", default="cross,repro", help="corpus kinds to take (zone,dest for the planning time of short trips)")
    args = ap.parse_args()
    rows = corpus.read_corpus()
    lua = corpus.runtime(os.path.join(HERE, "MapBounds.lua"))
    nav = corpus.NavgraphScorer(lua)
    qs = queries(rows, nav, random.Random(20261214), args.long, tuple(args.kinds.split(",")))
    if args.limit:
        qs = qs[:args.limit]
    lua.execute(LUA, REPO.replace("\\", "/"))
    fn = lua.eval("WalkPrice")
    cols = ["status", "methods", "seconds", "multi", "legs", "priced", "lineCost", "lineYards", "searchMs", "planMs",
            "drawMs"]
    res = []
    t0 = time.time()
    for i, q in enumerate(qs):
        qd = dict(faction=q["faction"], level=int(q["level"]), fromMap=int(q["fromMap"]), fx=float(q["fx"]),
                  fy=float(q["fy"]), toMap=int(q["toMap"]), tx=float(q["tx"]), ty=float(q["ty"]))
        try:
            r = dict(fn(lua.table_from(qd)).items())
        except Exception as e:          # noqa: BLE001
            r = dict(status="error: " + str(e).replace("\n", " ")[:200])
        res.append((q, r))
        if (i + 1) % 25 == 0:
            print("  %d/%d (%.0fs)" % (i + 1, len(qs), time.time() - t0), flush=True)
    os.makedirs(RESULTS, exist_ok=True)
    path = os.path.join(RESULTS, "walkprice_%s.tsv" % args.tag)
    with open(path, "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f, delimiter="\t", lineterminator="\n")
        w.writerow(["id", "kind"] + cols)
        for q, r in res:
            w.writerow([q["id"], q["kind"]] + [corpus.fmt(r.get(k)) for k in cols])
    ok = [r for _, r in res if r.get("status") == "ok"]
    m = [r for r in ok if r.get("multi")]
    ratios = [r["priced"] / r["lineCost"] for r in m if r["lineCost"]]
    lines = ["walkprice '%s': %d queries, %d planned, %d with a multi-leg walk" % (args.tag, len(res), len(ok), len(m))]
    if ratios:
        lines.append("priced / line cost, per query: median %.3f, p90 %.3f, max %.3f; total %.3f" % (
            statistics.median(ratios), corpus.pct(ratios, 0.9), max(ratios),
            sum(r["priced"] for r in m) / sum(r["lineCost"] for r in m)))
    if ok:
        pm = [r["planMs"] for r in ok]
        lines.append("plan ms: median %.1f, p90 %.1f, total %.0f" % (statistics.median(pm), corpus.pct(pm, 0.9), sum(pm)))
        sm = [r["searchMs"] for r in ok]
        lines.append("first plan ms (its ground searches): median %.1f, p90 %.1f, total %.0f" % (
            statistics.median(sm), corpus.pct(sm, 0.9), sum(sm)))
        dm = [r["drawMs"] for r in m] or [0]
        lines.append("draw ms (multi-leg lines): median %.1f, total %.0f" % (statistics.median(dm), sum(dm)))
    print("\n".join(lines))
    with open(os.path.join(RESULTS, "walkprice_%s_summary.txt" % args.tag), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("->", os.path.relpath(path, REPO))


if __name__ == "__main__":
    main()
