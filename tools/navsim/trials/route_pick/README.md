# Route pick trial, Kalimdor (2026-12-22)

Offline only. The search prices a walk over regions (60 yd) with one crossing point per pair of neighbours, which prices
open ground as a zigzag, so a longer corridor can win (Razorfen Downs ghost run). 83 walks (72 random, 11 to Razorfen
Downs), each route's drawn price over the best found by any version. "gate N": crossing points every N yd along a border
(0: one, as shipped). "roads": every zone at the strongest road preference. Offroading (Rough) prices not tried.

| version | free, mean over best (72 random) | roads, mean over best | roads, walks over 5% | entries scanned, mean | drawing portals, mean | graph + overlays |
|---|---|---|---|---|---|---|
| 60 yd, one point (shipped) | 2.1% | 7.9% | 58% | 11,296 | 14,722 | 72 MB |
| 60 yd, every 25 yd | 1.5% | 5.0% | 37% | 13,866 | 13,789 | 93 MB |
| 40 yd, one point | 1.9% | 4.6% | 30% | 14,561 | 9,830 | 83 MB |
| 40 yd, every 25 yd | 1.4% | 3.3% | 20% | 16,224 | 10,396 | 96 MB |

Drawing the best 3 candidates and keeping the cheapest, on the shipped data: free 1.5%, roads 5.9%, for a second
(backward) search and up to 3 drawings. The work columns are 40 random free walks. MB are routegraph.py's sizes(), both
factions, before packing; the packed addon and in-game memory weren't measured. End tables: 3.0M entries a
configuration at 60 yd, 4.8M at 40 yd (5.9M with every 25 yd).

trial.py <out.json> <gate spacing, 0 = one> <radius> <pairs> [shard shards]; trial_ov.py ... overlays: the work and sizes;
ana.py "<glob>" <pairs>: the comparison. Nothing is written to the navsim cache or navdata.
