# navsim: checking our walking against a walk field built from the game files

Offline only, nothing here ships. A Recast-style walk field (1 yd columns of walkable layers from Forever's terrain,
WMO and M2 collision and liquid, read from the local CASC) is built for a window, then Mapzeroth's own walking
(RoadNet with Blocked.lua, roads and trails, Fastest mode) is checked against it.

The emulator projects' mmaps extractors (TrinityCore, AzerothCore, CMaNGOS) don't read Forever's files (product
`wowf`, newer WMO chunks such as MPY2), so this is our own numpy version of Recast's walkability step, grown from
the December navmesh prototype (`Mapzeroth\prototype\navmesh`, Dun Morogh and Ironforge).

```
python tools/navsim/build.py stv          # ~5 min, ~10 GB at peak -> cache/stv (gitignored)
python tools/navsim/build.py stv 45       # the same with a 45 degree limit -> cache/stv45
python tools/navsim/compare.py stv 22 600 # 22 workers, 600 sampled walks, ~5 min -> stv_report.txt
python tools/navsim/view.py stv <world x> <world y> [radius]   # a picture of one spot -> cache/stv/view_*.png
```

- `nav.py`: the field. Slope 50 degrees (climb 1.2 yd per column) by default; agent 2 yd tall, one column of
  erosion. Water over 2 yd deep gets a swim layer at its surface (a swum yard costs 1.5).
- `compare.py`: (1) every road and trail walked step by step on the field, (2) node walks and (3) random walks
  between ground spots open on our map, ours against the field's; spots where they disagree, in map coordinates.
- Run both 50 and 45: a spot that shows in both isn't just the slope limit.

## Detour engine (real Recast/Detour)

`detour.py` builds a tiled Recast/Detour navmesh from the same triangles (terrain with the sea bed under deep water
left out, model collision, deep water's surface as a swim area) through `recast/navbridge.dll`, and `compare.py`
runs on it with `NAVSIM_ENGINE=detour`. Stranglethorn builds in ~10 s (34 MB) and checks in ~20 s, against ~5 min
and ~10 GB for the numpy field. Needs VS 2022 with the C++ workload, and Recast (zlib licence) cloned to
`WoW Addons\tools\recastnavigation`:

```
cmake -S tools/navsim/recast -B tools/navsim/recast/build -G "Visual Studio 17 2022" -A x64
cmake --build tools/navsim/recast/build --config Release
python tools/navsim/detour.py stv                                        # -> cache/stv_dt/navmesh.bin
NAVSIM_ENGINE=detour NAVSIM_TAG=_dt python tools/navsim/compare.py stv 16 600   # -> stv_dt_report.txt
```

Agent: 2 yd tall, 0.5 yd radius, climb 1 yd, slope 50 degrees; 0.5 yd cells.

Known gaps in the field (so a finding is something to check in game, not a fact):
- Pitch and roll of placed models are ignored (about 6,500 tilted models in Stranglethorn).
- Riverbanks: shallow rivers often come out as pieces of their own (banks steeper than the limit, and no swim layer
  under 2 yd of water), where a player wades or swims out.
- No drops: a ledge you can jump down is treated like a wall both ways.
- Doors, lifts and boats aren't in the static collision.
- Instance areas (Zul'Gurub's grounds) are correctly cut off, so our trails there show up as failures.

## Ground graph (Stage 1 of the navmesh routing spec)

Each continent's navmesh as a polygon graph: one vertex per polygon, one edge per shared portal (tile borders
included), weighted by the yards centre to portal midpoint to centre, swum halves at 1.5 a yard. On top of it,
`annotations/` (see its README): drops, lifts, doors, cut-outs, node heights. Each polygon is tagged with its zone
(uiMapID, from `tools/grids.json` and `tools/corpus/MapBounds.lua`) and whether it lies within 6 yd of a road.

```
python tools/navsim/graph.py export     # each built navmesh -> cache/w<instance>_dt/graph.bin (nb_export), seconds
python tools/navsim/stage1.py           # exports again, then stage1_report.txt: snap, components, flight master
                                        # reach, one-way pockets, hand-drawn links on the mesh, size (~1.5 min)
```

- `graph.bin` (gitignored, 115 MB Eastern Kingdoms, 146 MB Kalimdor) is navbridge's own columnar dump: polygons'
  corners, areas and Detour links; `graph.Graph` reads it with numpy and works out portals, weights, an index for
  nearest-polygon queries, connected components (numpy, no scipy) and A*.
- `nodes.py`: every Forever node's spot, from the headless addon (`tests/harness.py`) and MapBounds.lua.

## Routing graph (Stage 2 of the navmesh routing spec)

The reduced ground (reachable and leavable, cut-outs out, annotations on) merged into regions of one zone (60 yd;
Kalimdor 40 yd: `RADII` in routegraph.py, its files tagged `_r40`),
one vertex per neighbouring region pair, in-region walks string-pulled with per-class yards (swim, road, hostile
to each faction); then level-aware overlays per cell (~2,000 polygons) and per zone, for four bands per faction.

```
python tools/navsim/navgraph.py base [instance]   # cache/w<instance>_dt/base.npz: kept ground, tags, annotation edges
python tools/navsim/navgraph.py trial 0           # region and corner graphs against Detour findPath (500 pairs)
python tools/navsim/routegraph.py build 2991 0 1  # cache/w<instance>_dt/route.pkl, cache/route_sizes.json
python tools/navsim/router.py 0 <x> <y> <x2> <y2> Alliance 30    # one route, world coordinates
python tools/corpus/corpus.py score --engine navgraph            # the corpus on the router
python tools/navsim/stage2.py                     # stage2_report.txt, cache/stage2_pics/
python tools/navsim/lift_scan.py                  # placed models named like lifts -> cache/lift_candidates.json
```

Stage 2b: the router draws each route through the fine polygons of the regions it crosses (Detour's cost model,
funnel, priced raycast shortcuts), snaps ends up to 40 yd and marks ends on unreachable ground; the overlays can be
pruned of dominated entries, and zone hops unpack through the cell overlay. The corpus gains `offGround` (yards off
the navmesh's main ground) and `endMark` for both engines.

```
python tools/navsim/quality.py 0 500 2            # drawn lines against Detour findPath
python tools/navsim/stage2b.py sizes              # fine polygons packed per region / zone -> cache/stage2b.json
python tools/navsim/stage2b.py quality            # quality on both continents -> cache/stage2b.json
python tools/navsim/stage2b.py speed              # search and unpacking variants, WoW Lua estimate
python tools/corpus/corpus.py score; python tools/corpus/corpus.py score --engine navgraph
python tools/navsim/stage2b.py report             # the STAGE 2B section of stage2_report.txt
```

Stage 2c: graph.py drops Detour's one-sided links; the router searches the overlays pruned at 2% and starts and
ends on its end cells' boundaries (`endtab`: what a 1-byte table of each vertex's price to its cell's boundary would
give, simulated by a search inside the cell). Landmarks (`alt`), smaller cells and a district level
(`NAVSIM_CELL_POLYS`, `NAVSIM_DISTRICT_CELLS`, built beside the default under `NAVSIM_ROUTE_TAG`) were measured and
left off.

```
NAVSIM_CELL_POLYS=500 NAVSIM_ROUTE_TAG=_c500 python tools/navsim/routegraph.py build 2991 0 1   # a trial graph
python tools/navsim/stage2c.py speed "pruning 2%" "end tables (1 B) + pruning 2%"            # -> cache/stage2c.json
NAVSIM_SPEED_N=5000 python tools/navsim/stage2c.py speed final --draw    # every corpus query, with drawing
python tools/navsim/stage2c.py quality; python tools/navsim/stage2c.py sizes
python tools/navsim/stage2c.py report             # the STAGE 2C section of stage2_report.txt
```

## Offroading levels (trial)

The Offroading setting's Some and Little, as LoadOnDemand addons beside `pack.py`'s: the same regions and edges, with
steep climbing priced up (edge prices, overlays and hub tables of their own). Only going up counts: a yard over ground
that climbs over 25 degrees across 12.5 yd, off roads and out of water, by the cosine between the walk and the way
uphill (`rough.py` holds the angle and each level's prices). It needs a navbridge.dll with `nb_set_up` (2026-12-21). Any reads `pack.py`'s own prices: the
continent's addon holds only the quickest way's (Some and Little time walks against it), and its Rough0 addon all of them. The overlays and the fine polygons are kept compressed (`COMPRESSED` in `pack.py`). Rerun after every `pack.py` run: NavGround.lua takes only levels made for
the ground data it has.

```
python tools/navsim/roughpack.py [instance ...]    # navdata/Mapzeroth-Dev_Nav<Name>Rough1 and Rough2, ~5-7 min each
```

`tools/package.py` doesn't ship these addons yet.
