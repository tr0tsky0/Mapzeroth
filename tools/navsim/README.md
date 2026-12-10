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

Known gaps in the field (so a finding is something to check in game, not a fact):
- Pitch and roll of placed models are ignored (about 6,500 tilted models in Stranglethorn).
- Riverbanks: shallow rivers often come out as pieces of their own (banks steeper than the limit, and no swim layer
  under 2 yd of water), where a player wades or swims out.
- No drops: a ledge you can jump down is treated like a wall both ways.
- Doors, lifts and boats aren't in the static collision.
- Instance areas (Zul'Gurub's grounds) are correctly cut off, so our trails there show up as failures.
