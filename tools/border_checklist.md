# Zone crossing checklist

Coordinates are x, y as the map cursor shows them (0-100), in each zone's own map.
Each row is one guessed crossing point, seen from both sides.

| Zone A | A x, y | Zone B | B x, y |
|---|---|---|---|
| Durotar | 34.9, 43.4 | The Barrens | 62.3, 18.7 |
| Mulgore | 65.23, 63.63 | The Barrens | 41.03, 58.55 | on the road where it crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 67.2, 62.1 / 41.8, 58.9, the Mulgore side on Barrens ground
| Mulgore | 41.3, 12.8 | Stonetalon Mountains | 67.9, 97.5 |
| Mulgore | 31.1, 23.2 | Desolace | 81.5, 37.9 |
| The Barrens | 34.11, 27.47 | Stonetalon Mountains | 83.53, 97.05 | on the road where it crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 36.2, 27.8 / 87.6, 96.1, the Stonetalon side on Barrens ground
| The Barrens | 48.2, 10.3 | Ashenvale | 68.0, 88.5 | sides 357 yd apart in the game's map data, walked (not zero travel; 2026-11-19)
| The Barrens | 43.95, 92.44 | Thousand Needles | 31.76, 22.72 | on the road where it crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 42.0, 94.5 / 31.9, 22.3, the Barrens side on Needles ground
| The Barrens | 50.2, 78.4 | Dustwallow Marsh | 28.5, 47.2 | captured in game (2026-11-29)
| Ashenvale | 42.4, 72.5 | Stonetalon Mountains | 77.9, 41.5 | via Talondeep Path tunnel (not zero travel)
| Ashenvale | 28.0, 12.8 | Darkshore | 43.6, 95.1 | east road; was paired with the west crossing's Darkshore end (2026-11-18)
| Ashenvale | 20.6, 18.4 | Darkshore | 37.1, 100.0 | west, by the Zoram Strand
| Ashenvale | 55.73, 28.76 | Felwood | 54.87, 93.02 | on the road where it crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 55.9, 26.8 / 57.0, 98.5, each on the other zone's ground
| Ashenvale | 94.14, 55.89 | Azshara | 9.00, 83.05 | where the walkable way crosses the zone line on the navmesh (its zone tags are the client's area ids; tools/navsim, 2026-12-14); was 94.5, 47.4 / 10.4, 74.5, 62 yd apart with a cliff between, 2.1 km of walking
| Felwood | 65.4, 6.9 | Winterspring | 30.5, 35.4 | via Timbermaw Hold tunnel (not zero travel)
| Felwood | 65.4, 6.9 | Moonglade | 35.4, 73.6 | via Timbermaw Hold tunnel (not zero travel)
| Winterspring | 30.5, 35.4 | Moonglade | 35.4, 73.6 | via Timbermaw Hold tunnel (not zero travel)
| Winterspring | 50.61, 83.45 | Mount Hyjal | 85.65, 74.03 | where the walkable way crosses the zone line on the navmesh (its zone tags are the client's area ids; tools/navsim, 2026-12-14); was 51.0, 91.3 / 87.9, 37.0, the Hyjal side on a ledge 6.8 km of walking from the Winterspring side
| Stonetalon Mountains | 29.55, 78.31 | Desolace | 54.06, 2.85 | on the road where it crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 29.0, 80.9 / 53.4, 5.7, the Stonetalon side on Desolace ground
| Desolace | 42.8, 97.9 | Feralas | 46.1, 4.0 |
| Desolace | 68.0, 88.1 | Shen'dralas | 33.9, 7.6 | sides 241 yd apart in the game's map data, walked (not zero travel; 2026-11-19)
| Desolace | 58.6, 90.1 | Shen'dralas | 22.4, 24.1 |
| Thousand Needles | 75.0, 95.8 | Tanaris | 50.7, 22.5 |
| Thousand Needles | 8.33, 15.88 | Feralas | 89.81, 44.59 | where the way from the Needles road to Thalanaar crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 6.6, 13.5 / 96.7, 48.3, each on the other zone's ground, so routes to Thalanaar went to the border and back into Needles
| Tanaris | 26.8, 53.1 | Un'Goro Crater | 67.5, 81.5 | sides 356 yd apart in the game's map data, walked (not zero travel; 2026-11-19)
| Un'Goro Crater | 34.7, 16.9 | Silithus | 81.3, 16.5 | sides 458 yd apart in the game's map data, walked (not zero travel; 2026-11-19)
| Elwynn Forest | 20.29, 80.44 | Westfall | 62.34, 17.34 | captured on both sides [areaA=60]
*** | Elwynn Forest | 67.5, 94.8 | Duskwood | 60.8, 23.2 | Technically you can just swim across the southern river into Duskwood, but there's no "road" crossing
| Elwynn Forest | 93.8, 72.1 | Redridge Mountains | 2.8, 72.8 |
| Duskwood | 8.7, 63.5 | Westfall | 67.2, 62.4 |
| Duskwood | 93.4, 10.8 | Redridge Mountains | 7.7, 88.3 | sides 170 yd apart in the game's map data, walked (not zero travel; 2026-11-19)
| Duskwood | 44.5, 87.9 | Stranglethorn Vale | 40.6, 3.4 |
| Duskwood | 89.8, 40.0 | Deadwind Pass | 31.9, 34.8 |
| Deadwind Pass | 59.1, 41.6 | Swamp of Sorrows | 2.9, 60.7 |
| Swamp of Sorrows | 33.03, 68.37 | Blasted Lands | 51.90, 4.46 | on the road where it crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 33.3, 74.1 / 52.7, 8.5, the Swamp side on Blasted Lands ground
| Redridge Mountains | 41.34, 6.46 | Burning Steppes | 78.92, 83.61 | captured on both sides
| Burning Steppes | 29.4, 38.5 | Searing Gorge | 34.9, 87.0 | via Blackrock Mountain (not zero travel) [areaA=254]
| Searing Gorge | 77.6, 60.1 | Badlands | 8.7, 68.0 | sides 242 yd apart in the game's map data, walked (not zero travel; 2026-11-19)
| Badlands | 46.7, 3.6 | Loch Modan | 47.2, 85.4 |
| Badlands | 55.50, 92.21 | Riverglades | 32.47, 29.67 | where the walkable way crosses the zone line on the navmesh (its zone tags are the client's area ids; tools/navsim, 2026-12-14); was 62.5, 84.1 / 31.7, 25.0, the Badlands side off the walkable ground and the Riverglades side on Badlands ground
| Riverglades | 16.01, 68.62 | Redridge Mountains | 45.36, 7.92 | captured on both sides; Riverglades' western highlands, cut off from the valley
| Riverglades | 13.8, 64.8 | Burning Steppes | 94.5, 70.3 | sides 500 yd apart in the game's map data, walked (not zero travel; 2026-11-19); Riverglades' western highlands
| Riverglades | 36.9, 91.9 | Swamp of Sorrows | 65.3, 10.6 | sides 347 yd apart in the game's map data, walked (not zero travel; 2026-11-19); Riverglades' western highlands
| Redridge Mountains | 66.54, 18.10 | Riverglades | 25.43, 73.19 | captured on both sides; Redridge's east strip, cut off from the rest of Redridge, and Riverglades' western highlands
| Redridge Mountains | 95.96, 70.68 | Swamp of Sorrows | 67.22, 0.00 | Redridge's east strip; the Swamp side was captured on the continent map (56.15, 72.74), which is 67.2, -1.2 on the Swamp map, just past its north edge
| Loch Modan | 19.66, 62.86 | Dun Morogh | 86.22, 51.29 | South Gate; captured at the gate on both sides [areaB=806]
| Loch Modan | 25.57, 10.39 | Wetlands | 53.9, 70.3 | via the Dun Algaz Tunnel, entrance to entrance; the zone changes at its north end, Loch Modan 25.29, 0.12 (not zero travel); walked 172 s over 599 yd straight-line at 7 yd/s (2026-11-22) [factor=2.02]
| Loch Modan | 16.8, 84.0 | Searing Gorge | 78.4, 16.7 | Via Stonewrought Pass, needs a key; requires quest 3201 ("At Last!" rewards the Key to Searing Gorge, item 5396); not zero travel
*** | Dun Morogh | 58.4, 17.2 | Wetlands | 16.5, 83.3 | Does Not Exist
| Wetlands | 51.12, 8.04 | Arathi Highlands | 45.47, 92.91 | Thandol Span; captured on both sides [areaB=880]
| Arathi Highlands | 19.90, 29.23 | Hillsbrad Foothills | 82.60, 57.63 | captured on both sides [areaA=334]
| Hillsbrad Foothills | 86.8, 28.7 | The Hinterlands | 5.7, 60.5 | sides 151 yd apart in the game's map data, walked (not zero travel; 2026-11-19)
| Hillsbrad Foothills | 13.56, 46.13 | Silverpine Forest | 67.08, 80.38 | on the road where it crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 4.5, 42.0 / 67.6, 80.7, the Hillsbrad side on Silverpine ground
| Hillsbrad Foothills | 55.2, 14.1 | Alterac Mountains | 53.2, 76.6 | user, in game, 2026-11-19 (was 53.7, 8.1 / 53.6, 93.3, 473 yd apart)
| Hillsbrad Foothills | 30.9, 29.29 | Alterac Mountains | 25.2, 89.2 | below Dalaran: the way up to it from Hillsbrad (user, 2026-12-08: a route to Dalaran came up at 25.2, 92.4 on Alterac's map, not round by the Ruins of Alterac); the Hillsbrad side is that spot, the Alterac side 60 yd north, past the zone line in the client's terrain (chunk area ids) (not zero travel)
| Hinterlands | 23.6, 26.2 | Western Plaguelands | 67.6, 87.4 | 
| Alterac Mountains | 80.4, 37.2 | Western Plaguelands | 43.6, 90.6 | user, in game, 2026-11-19 (was 80.2, 30.9 / 43.2, 93.8, 246 yd apart)
| Silverpine Forest | 67.8, 4.9 | Tirisfal Glades | 53.9, 76.4 |
| Tirisfal Glades | 84.83, 70.27 | Western Plaguelands | 28.29, 57.42 | on the road where it crosses the zone line in the client's terrain (chunk area ids, 2026-11-30); was 85.1, 69.8 / 20.4, 57.2, the Plaguelands side on Tirisfal ground
| Western Plaguelands | 70.9, 50.5 | Eastern Plaguelands | 8.8, 61.4 | the bridge (user, in game, 2026-11-19; was 75.5, 49.9 / 9.4, 72.5, 365 yd apart)
