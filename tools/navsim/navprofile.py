"""Where NavGround.lua's time goes: runs the parity corpus's queries (tests/navground.py's pick) under a sampling
hook and prints each function's share, self and inclusive, plus the phase times NavGround keeps in lastStats.

    python tools/navsim/navprofile.py [--n 100] [--instances 0,1,2991] [--mode auto] [--no-hook]

The query ends are cached in tools/navsim/cache/navprofile_ends.json (no navsim router needed after the first run).
"""
import argparse
import json
import os
import pathlib
import statistics
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests"))
sys.path.insert(0, str(ROOT / "tools" / "corpus"))
import navground as NGP  # noqa: E402

ENDS = ROOT / "tools" / "navsim" / "cache" / "navprofile_ends.json"

HOOK = r"""
local counts, incl, names = {}, {}, {}
local getinfo = debug.getinfo
local function sample()
    local seen = {}
    local level = 2
    while true do
        local info = getinfo(level, "S")
        if not info then break end
        local key = info.short_src .. ":" .. info.linedefined
        if level == 2 then counts[key] = (counts[key] or 0) + 1 end
        if not seen[key] then
            seen[key] = true
            incl[key] = (incl[key] or 0) + 1
        end
        level = level + 1
    end
end
PROFILE = {
    start = function(n) debug.sethook(sample, "", n or 1000) end,
    stop = function() debug.sethook() end,
    counts = counts, incl = incl,
}
"""


def ends_for(chosen):
    cache = json.loads(ENDS.read_text()) if ENDS.exists() else {}
    missing = [q for q in chosen if q["id"] not in cache]
    if missing:
        import corpus
        clua = corpus.runtime(os.path.join(str(ROOT), "tools", "corpus", "MapBounds.lua"))
        probe, node = clua.eval("Corpus.Probe"), clua.eval("Corpus.NodeWorld")

        def world(m, x, y):
            p = probe(m, corpus.lua_list(clua, [(x, y)]))[1]
            return [float(p[1]), float(p[2]), int(p[3])] if p else None
        for q in missing:
            a = world(q["fromMap"], q["fx"], q["fy"])
            if q["toNode"]:
                n = node(q["toNode"])
                b = [float(n[1]), float(n[2]), int(n[3])] if n else None
            else:
                b = world(q["toMap"], q["tx"], q["ty"])
            cache[q["id"]] = [a, b]
        ENDS.write_text(json.dumps(cache))
    return cache


def function_names(src):
    """linedefined -> name, from NavGround.lua's own text."""
    import re
    out = {}
    for i, line in enumerate(src.splitlines(), 1):
        m = re.match(r"\s*(?:local\s+)?function\s+([\w.:]+)", line) or re.match(r"\s*local\s+function\s+(\w+)", line)
        if not m:
            m = re.search(r"local\s+function\s+(\w+)|(\w+)\s*=\s*function", line)
            if m:
                out[i] = m.group(1) or m.group(2)
            elif "function(" in line:
                out[i] = "anon@%d" % i
            continue
        out[i] = m.group(1)
    return out


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--n", type=int, default=100)
    ap.add_argument("--instances", default="0,1,2991")
    ap.add_argument("--mode", default="auto")
    ap.add_argument("--no-hook", action="store_true")
    ap.add_argument("--top", type=int, default=40)
    ap.add_argument("--only", default="", help="comma-separated query ids")
    ap.add_argument("--set", action="append", default=[], help="Lua run before a pass (addon is the addon table);"
                    " several: one pass each, after a warm-up pass")
    ap.add_argument("--quiet", action="store_true", help="no line per query")
    ap.add_argument("--pre", action="append", default=[], help="Lua run before the (hooked) pass")
    ap.add_argument("--warm", action="store_true", help="a pass first to warm the region cache")
    args = ap.parse_args(argv)
    instances = [int(x) for x in args.instances.split(",")]
    import corpus
    qs = corpus.read_corpus()
    for q in qs:
        for k in ("fx", "fy", "tx", "ty"):
            q[k] = float(q[k])
        q["fromMap"], q["toMap"], q["level"] = int(q["fromMap"]), int(q["toMap"]), int(q["level"])
    chosen = NGP.pick(qs, args.n)
    if args.only:
        ids = set(args.only.split(","))
        chosen = [q for q in qs if q["id"] in ids]
    ends = ends_for(chosen)
    lua, addon, mb, _ = NGP.runtime(instances, "Alliance", keep_both=True)
    print("loaded, %.1f MB" % mb, flush=True)
    lua.execute(HOOK)
    P = lua.globals().PROFILE
    NG = addon.NavGround
    NG.sync = True
    clock = lua.eval("os.clock")
    if args.set:
        args.no_hook = True
        for setting in ["-- warm-up"] + args.set:
            lua.execute(setting)
            rows = run_pass(args, lua, NG, chosen, ends, instances, P, clock)
            if setting != "-- warm-up":
                print("== %s" % setting)
                table(rows)
        return 0
    for code in args.pre:
        lua.execute(code)
    if args.warm:
        hook, args.no_hook = args.no_hook, True
        run_pass(args, lua, NG, chosen, ends, instances, P, clock)
        args.no_hook = hook
    rows = run_pass(args, lua, NG, chosen, ends, instances, P, clock)
    table(rows)
    hook_report(args, P)
    return 0


def run_pass(args, lua, NG, chosen, ends, instances, P, clock):
    rows = []
    for q in chosen:
        a, b = ends[q["id"]]
        if not a or not b or a[2] != b[2] or a[2] not in instances:
            continue
        opts = lua.table_from({"level": q["level"], "mode": args.mode, "faction": q["faction"]})
        if not args.no_hook:
            P.start(1000)
        t0 = time.perf_counter()
        got = NG.Route(NG, a[2], lua.table_from([a[0], a[1]]), lua.table_from([b[0], b[1]]), opts)
        dt = (time.perf_counter() - t0) * 1000
        if not args.no_hook:
            P.stop()
        st = dict(NG.lastStats.items()) if NG.lastStats else {}
        st = {k: float(v) for k, v in st.items() if isinstance(v, (int, float))}
        st["total"] = dt
        st["id"] = q["id"]
        st["status"] = got["status"]
        rows.append(st)
        if not args.quiet:
            print("%-34s %-8s %7.0f ms  %s" % (q["id"], got["status"][:8], dt, " ".join(
                "%s=%.0f" % (k, v) for k, v in sorted(st.items()) if k.endswith("Ms"))), flush=True)
    return rows


def table(rows):
    keys = sorted({k for r in rows for k in r if isinstance(r.get(k), float)})
    print()
    print("%-18s %9s %9s %9s" % ("phase/stat", "median", "p95", "sum"))
    for k in keys:
        v = sorted(r.get(k, 0.0) for r in rows if r["status"] == "ok")
        if v:
            print("%-18s %9.1f %9.1f %9.0f" % (k, statistics.median(v), v[int(0.95 * (len(v) - 1))], sum(v)))


def hook_report(args, P):
    if not args.no_hook:
        names = function_names((ROOT / "NavGround.lua").read_text(encoding="utf-8"))
        counts = dict(P.counts.items())
        incl = dict(P.incl.items())
        total = sum(counts.values()) or 1

        def label(key):
            src, line = key.rsplit(":", 1)
            line = int(line)
            if "NavGround" in src:
                return "%s (%d)" % (names.get(line, "?"), line)
            return key
        print()
        print("%-40s %7s %7s" % ("function", "self%", "incl%"))
        for key, n in sorted(counts.items(), key=lambda kv: -kv[1])[:args.top]:
            print("%-40s %6.1f%% %6.1f%%" % (label(key), 100 * n / total, 100 * incl.get(key, 0) / total))
        print()
        print("inclusive, top:")
        for key, n in sorted(incl.items(), key=lambda kv: -kv[1])[:args.top]:
            print("%-40s %6.1f%%" % (label(key), 100 * n / total))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
