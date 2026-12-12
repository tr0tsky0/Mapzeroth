# Route corpus

Stage 0 of the navmesh routing spec: a fixed set of 1,100 or so walking queries, and a scorer that measures how the
engine routes them. Today's numbers are the baseline (`results/baseline_*`); a new ground router has to beat them on
the same corpus.

```
python tools/corpus/export_bounds.py           # MapBounds.lua, from the game files (D:\World of Warcraft, wowf)
python tools/corpus/corpus.py make             # Corpus.tsv: deterministic (seed 20261212); rerun only to change it
python tools/corpus/corpus.py score            # results/baseline_{safest,fastest}.tsv + baseline_summary.txt, ~4 min
python tools/corpus/corpus.py score --tag new --only repro,zone
```

- `ZoneLevels.lua`: zone level ranges (DaylightUI's table; Forever's C_Map.GetMapLevels returns zeros). Sets each
  query's character level now; the level-aware ground costs will use it later.
- `corpus.lua`: the Lua side (places maps from MapBounds.lua, plans, measures).
- What each column means is in corpus.py's docstring.

The blocked-ground numbers are measured against Data/Forever/Blocked.lua, so they inherit its gaps (tunnels and
bridges drawn as blocked). The navmesh comparison (route length against the navmesh's own shortest path) comes with
the continent meshes in Stage 1.
