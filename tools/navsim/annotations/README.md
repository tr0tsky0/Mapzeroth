# Ground graph annotations

What the navmesh can't see, put on the ground graph (`graph.py`) by `annotations.py`. Hand-kept JSON, one file per
kind. Coordinates are world yards as `C_Map.GetWorldPosFromMapPos` gives them (x north, y west, z up). An end is
either `{"node": "<node id>"}` (placed where the node is) or `{"x": ..., "y": ...}`, each with an optional `"z"`: with
a height, the end takes the polygon within 5 yd whose floor is nearest it (within 4 yd); without, it takes the nearest
polygon of the main ground (see `floors.json`). `stage1.py` lists any end that finds no polygon.

Not here, read straight from the shipped data:
- **Drops**: `Data/Forever/Drops.lua` (`tools/roads/gen_drops.py`). Each drop's top and foot cells go to the polygon
  within 8 yd and 8 yd of the terrain's height there, as a one-way edge down.
- **Transitions**: `Data/Forever/Edges.lua`'s `method = "transition"` edges (Rut'theran <-> Darnassus), both ways.

## lifts.json

```json
{"lifts": [{"name": "...", "instance": 0, "a": {end}, "b": {end}, "seconds": 13, "source": "..."}],
 "unplaced": [{"name": "...", "instance": 1, "why": "..."}]}
```

A lift is a timed edge both ways between its ends: `seconds` (the average wait and ride, 2T + D) at running pace
(`annotations.RUN`, 7 yd/s) becomes its weight in yards. `"unchecked": true` marks a lift whose spots or time are
estimates not yet checked in game. `lift_scan.py` lists every placed model named like a lift (Stage 2's report has the
list, each marked annotated or not). `unplaced` keeps lifts known to exist that aren't placed yet,
so the report can say so.

## doors.json

```json
{"doors": [{"name": "...", "instance": 0, "a": {end}, "b": {end}, "seconds": 0, "oneway": false, "source": "..."}]}
```

A door or gate the mesh closes (a door model's collision, a portcullis) or a gap it can't see: an edge between the two
sides, `seconds` to get through (0 for an open doorway), both ways unless `oneway`. Empty for now. First candidates
from Stage 1: Undercity's gate into the ruins (`ENTRANCE_UNDERCITY_OUTER` to `_INNER`, 3 yd apart on different
pieces) and Nijel's Point's ramp (`PASS_NIJELS_POINT_INSIDE` to `PASS_NIJELS_POINT`).

## cutouts.json

```json
{"cutouts": [{"name": "...", "instance": 0, "areas": [19], "keep": [{"node": "...", "radius": 40}], "why": "..."}]}
```

Polygons taken out of the graph: those whose terrain quad (under the polygon's centre) has one of the `areas`
(AreaTable ids, from the map tiles' chunks), bar those within `radius` yd of a `keep` node (an instance's entrance
stays a destination). For instance grounds that lie on the continent's own map: Mapzeroth never routes inside a
dungeon or raid.

## floors.json

```json
{"nodes": {"<node id>": <z>}}
```

Nodes have no height. Without one here, a node takes the nearest polygon of its continent's main ground within 5 yd,
else of a piece of 1,000 polygons or more (a mesa, an island), else the floor nearest the terrain's height there. A
height here wins: for nodes on a level the main ground doesn't reach from right there, such as Undercity's lift tops
in the ruins over the city.
