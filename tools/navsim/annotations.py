"""What the navmesh can't see, put on the ground graph (graph.py): drops, lifts, doors, cut-outs, node floors.

Drops come straight from Data/Forever/Drops.lua (gen_drops.py's output); the rest is hand-kept JSON in
annotations/ (its README.md documents each file). Each end is resolved to a polygon here; an end that finds none is
listed, not guessed.
"""
import json
import math
import os
import re
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
REPO = os.path.dirname(TOOLS)
sys.path.insert(0, os.path.join(TOOLS, "roads"))
DIR = os.path.join(HERE, "annotations")
BIG = 1000              # polygons: a piece this big is ground of its own (a mesa, an island), not a roof or a table
RUN = 7.0               # yd a second: a lift's or door's seconds become yards of edge weight at running pace
END_R = 5.0             # yd: an end's polygon within this (2D) of its spot
END_DZ = 4.0            # yd: ... and this near its height, when it has one
DROP_R = 8.0            # yd: a drop's top and foot are cell centres (4.17 yd cells) on a lip or a slope's foot,
DROP_DZ = 8.0           # where the mesh, eroded half a yard from every edge, often isn't: wider for them


def load(name):
    with open(os.path.join(DIR, name + ".json"), encoding="utf-8") as f:
        return json.load(f)


# ------------------------------------------------------------------------------------------------ drops

DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"


def numbers(s):
    digit = {ch: i for i, ch in enumerate(DIGITS)}
    out, v, mul = [], 0, 1
    for ch in s:
        d = digit[ch]
        if d >= 32:
            v += (d - 32) * mul
            mul *= 32
        else:
            out.append(v + d * mul)
            v, mul = 0, 1
    return out


def read_drops():
    """instance -> [(fall yd, (top row, col), (foot row, col))] in Blocked.lua's absolute cells, from Drops.lua."""
    text = open(os.path.join(REPO, "Data", "Forever", "Drops.lua"), encoding="utf-8").read()
    out = {}
    for m in re.finditer(r"\[(\d+)\] = \{[^\n]*\n(.*?)\n    \}", text, re.S):
        drops = []
        for s in re.findall(r'"([^"]*)"', m.group(2)):
            v = numbers(s)
            fall, nup, r, c = v[:4]
            pts = [(r, c)]
            for k in range(4, len(v) - 1, 2):
                dr, dc = v[k], v[k + 1]
                dr = dr // 2 if dr % 2 == 0 else -(dr + 1) // 2
                dc = dc // 2 if dc % 2 == 0 else -(dc + 1) // 2
                r, c = r + dr, c + dc
                pts.append((r, c))
            drops.append((fall, pts[nup - 1], pts[nup]))
        out[int(m.group(1))] = drops
    return out


def cell_centre(rc):
    import quads
    return quads.ORIGIN - (rc[0] + 0.5) * quads.SP, quads.ORIGIN - (rc[1] + 0.5) * quads.SP


# ------------------------------------------------------------------------------------------------ resolving ends

class Resolver:
    """Ends (a node, or x/y with an optional z) -> polygons of one continent's graph."""

    def __init__(self, g, nodes, ground, cut):
        self.g, self.nodes, self.ground, self.cut = g, nodes, ground, cut
        self.floors = load("floors")["nodes"]
        self.main = None          # bool per polygon: on the main ground (set_main)
        self.big = None           # bool per polygon: on a piece of BIG polygons or more

    def set_main(self, main, big=None):
        self.main, self.big = main, big

    def spot(self, end):
        """(x, y, z or None) of an end: {"node": id} or {"x", "y"}, either with an optional "z"."""
        if "node" in end:
            n = self.nodes.get(end["node"])
            if n is None:
                return None
            return n["x"], n["y"], end.get("z")
        return end["x"], end["y"], end.get("z")

    def poly(self, x, y, z=None, r=END_R, dz=END_DZ, prefer_main=True):
        """The polygon for a spot within r (2D). With z: the floor nearest it (within dz), distance and height
        difference summed. Without (nodes have no height): the nearest polygon of the main ground if there is one
        within r (a terrain height is no guide in cities: Stormwind's floor stands 30 yd over the terrain under it,
        Ironforge's 270 yd under the mountain), else of a piece of BIG polygons or more (Thunder Bluff's mesa, an
        island), else the floor nearest the terrain's height. (polygon, 2D distance, its height) or None."""
        cand = [c for c in self.g.snap(x, y, z, r, dz if z is not None else None) if not self.cut[c[2]]]
        if not cand:
            return None
        if z is None:
            gz = self.ground(x, y)
            if gz == gz:
                cand = [(d, abs(self.g.dist2d(p, x, y)[1] - gz), p) for d, _, p in cand]
            on_main = [c for c in cand if self.main is not None and self.main[c[2]]] if prefer_main else []
            on_big = [c for c in cand if self.big is not None and self.big[c[2]]] if prefer_main else []
            if on_main:
                cand = sorted(on_main, key=lambda c: (round(c[0], 1), c[1]))
            elif on_big:                # a mesa or an island of its own, over a roof or a table
                cand = sorted(on_big, key=lambda c: c[0] + c[1])
            else:
                cand.sort(key=lambda c: c[0] + c[1])
        else:
            cand.sort(key=lambda c: c[0] + c[1])
        d, _, p = cand[0]
        return p, d, self.g.dist2d(p, x, y)[1]

    def node_poly(self, node, r=END_R):
        z = self.floors.get(node["id"])
        return self.poly(node["x"], node["y"], z, r)


def extra_edges(g, res, instance, log):
    """Directed (from, to, yards, kind, name) edges for drops, lifts and doors on this continent, and the ends that
    found no polygon."""
    out, missed = [], []
    drops = read_drops().get(instance, [])
    for fall, top, foot in drops:
        (tx, ty), (fx, fy) = cell_centre(top), cell_centre(foot)
        gt, gf = res.ground(tx, ty), res.ground(fx, fy)
        a = res.poly(tx, ty, gt if gt == gt else None, r=DROP_R, dz=DROP_DZ)
        b = res.poly(fx, fy, gf if gf == gf else None, r=DROP_R, dz=DROP_DZ)
        name = "drop %d yd at %.0f, %.0f" % (fall, tx, ty)
        if a is None or b is None:
            missed.append((name, "top" if a is None else "foot", tx, ty))
            continue
        out.append((a[0], b[0], math.hypot(fx - tx, fy - ty) + 1.0, "drop", name))
    for kind, items in (("lift", load("lifts")["lifts"]), ("door", load("doors")["doors"])):
        for it in items:
            if it.get("instance") != instance:
                continue
            ends = []
            for e in (it["a"], it["b"]):
                s = res.spot(e)
                p = None if s is None else res.poly(s[0], s[1], s[2])
                ends.append(p)
                if p is None:
                    missed.append((it["name"], "a" if e is it["a"] else "b", s[0] if s else 0, s[1] if s else 0))
            if None in ends:
                continue
            w = it.get("seconds", 0) * RUN
            out.append((ends[0][0], ends[1][0], w, kind, it["name"]))
            if not it.get("oneway"):
                out.append((ends[1][0], ends[0][0], w, kind, it["name"]))
    # Edges.lua's walk-in transitions (Rut'theran <-> Darnassus): a zone trigger walked through, no ride.
    text = open(os.path.join(REPO, "Data", "Forever", "Edges.lua"), encoding="utf-8").read()
    for m in re.finditer(r'\{ from = "([^"]+)", to = "([^"]+)", method = "transition", cost = ([\d.]+)([^}]*)\}', text):
        a, b = res.nodes.get(m.group(1)), res.nodes.get(m.group(2))
        if a is None or b is None:
            continue
        pa, pb = res.node_poly(a), res.node_poly(b)
        name = "transition %s -> %s" % (m.group(1), m.group(2))
        if pa is None or pb is None:
            missed.append((name, "from" if pa is None else "to", a["x"], a["y"]))
            continue
        w = float(m.group(3)) * RUN
        out.append((pa[0], pb[0], w, "transition", name))
        if "oneway = true" not in m.group(4):
            out.append((pb[0], pa[0], w, "transition", name))
    log("  annotations: %d drops (%d of them placed), %d lift/door/transition edges, %d ends with no polygon" % (
        len(drops), sum(1 for e in out if e[3] == "drop"), sum(1 for e in out if e[3] != "drop"), len(missed)))
    return out, missed


def cut_mask(g, instance, area, nodes):
    """bool per polygon: inside a cut-out (cutouts.json), bar the polygons kept round named nodes."""
    cut = np.zeros(g.P, bool)
    rows = []
    for c in load("cutouts")["cutouts"]:
        if c["instance"] != instance:
            continue
        m = np.isin(area, c.get("areas", []))
        for k in c.get("keep", []):
            n = nodes.get(k["node"])
            if n:
                m &= np.hypot(g.centre[:, 0] - n["x"], g.centre[:, 1] - n["y"]) > k["radius"]
        cut |= m
        rows.append((c["name"], int(m.sum())))
    return cut, rows
