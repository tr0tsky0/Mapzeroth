# Stage 3: the ground router in game

What to check on Forever with the in-game ground router (`NavGround.lua`) turned on. It is a development option, off
by default; with it off nothing changes.

## Setting up

- The three data addons are junctioned into `_forever_\Interface\AddOns`: `Mapzeroth-Dev_NavEasternKingdoms`,
  `Mapzeroth-Dev_NavKalimdor`, `Mapzeroth-Dev_NavZephrasIsle` (to `Mapzeroth-Rebuild\navdata\`, rebuilt by
  `python tools/navsim/pack.py`). They are LoadOnDemand: leave them enabled in the addon list and they load when a
  route on their continent first needs them. Keep the release `Mapzeroth` disabled.
- Turn it on with `/mzr ground on` (MapzerothDataTools), then plan a route. `/mzr ground off` turns it off.
- Road preference: `/mzr ground auto` (default: each zone's from your level), `/mzr ground safest` (roads everywhere),
  `/mzr ground fastest` (straight everywhere). The route picker's Fastest overrides it.
- `/mzr ground` prints memory (all addons' Lua memory, each data addon's, Mapzeroth-Dev's), which continents are
  loaded, and the last query's search / unpack / draw times and work counts. Paste its output back.

## What happens differently

- Walks from where you stand to the towns and transport points nearby (within 2000 yd), the hub-to-hub walks on any
  loaded continent, and the walk to the destination are priced by the ground router. Destinations (trainers,
  banks...) are still only ends of a route.
- A walk step's line is drawn from the navmesh over a few frames. Until it's there, the last line drawn to the same
  end from within 300 yd shows (as you walk on and the route is planned again); with none, the old road line. The
  step's time is retimed from the drawn line when it arrives.
- Nothing is searched while the planner waits: walk prices, hub walks and loading a continent run a few ms a frame,
  and the route is planned again (at most every 5 s) when they're in. Until then the old walk estimates are used.
- The arrow follows that line, and if you are more than 40 yd off it for 3 s it plans again from where you are (not
  more than once every 15 s).

## Road preference (decided 2026-12-13)

- The band's off-road multiplier (1.0 / 1.67 / 2.33 / 3.0 by level band) applies only within about 100 yd of a road.
  Farther out every band prices plain distance: the preference steers you onto a road you are near, never across a
  zone to reach one. `navgraph.py` classes ground more than 100 yd from any road as road (`NAVSIM_ROAD_REACH`).
- Detour cap: a banded walk never costs more than 1.5x the free (fastest) walk between the same two points. Hub
  tables are capped when packed; at run time a target whose banded cost passes 1.5x its straight distance is
  searched again free and the free walk taken if the banded one is over 1.5x it (`NavGround.DETOUR_CAP`,
  `router.py`'s `DETOUR_CAP`). Chosen over a per-query free search because most walks never reach the cap.
- Hostile penalties (x10) are unchanged and not capped.
- Between two rides a plan has one walk step, searched once; borders, trainers and other places it passes are
  waypoints of the plan only.

## Routes to try

For each: plan it, look at the line on the map and minimap, walk the start of it, then `/mzr ground`.

1. **Thousand Needles**, from the Great Lift down to Freewind Post and on to the Shimmering Flats. Look for: the line
   uses the Great Lift and the Freewind lifts rather than a long way round; no line across the cliffs.
2. **Thunder Bluff lifts**: from the Mulgore plain (Bloodhoof Village) up to the Thunder Bluff flight master, and
   back down. Look for: one of the two lifts, the line going up it as a jump; time includes the ride.
3. **The Great Lift** (Barrens side to Thousand Needles floor), both ways.
4. **Undercity**: from the Tirisfal ruins entrance to the bank and to the Orb of Translocation (Silvermoon portal).
   Look for: the line inside the city on the right floor; no line through the walls of the canals.
5. **Light's Hope Chapel** from Tyr's Hand and from the Plaguewood: the line keeps to the valley roads, not over the
   ridges.
6. **Menethil Harbor to Thelsamar** (Wetlands to Loch Modan, through Dun Algaz). Look for: the tunnel, no line over
   the mountains.
7. **Riverglades** (whichever route you used before for it). Look for: the line sensible across the river and its
   banks.
8. **Hostile town avoidance**: as Alliance, walk from Ashenvale's Splintertree Post area east to Raynewood Retreat
   (or as Horde through Astranaar's surroundings). Look for: the line going round the other faction's town, not
   through it. Enemy ground is a whole capital (Stormwind, Orgrimmar, Thunder Bluff, Darnassus by their area;
   Ironforge and Undercity below ground, Undercity's ruins free to both), a town out to its farthest building, and
   120 yd round other flight masters; neutral towns (Booty Bay, Gadgetzan, Everlook, Cenarion Hold) are nobody's.
   Try a walk past Orgrimmar's gates as Alliance, and one past Stormwind's as Horde. Also **Camp Mojache** as Alliance: fly to Thalanaar and walk south-west into Feralas (around map
   72, 54): the line keeps well clear of the town the whole way, including after walking a bit and the route
   re-planning.
9. **Low-level stick-to-roads**: a level 5-8 character in Elwynn (or Durotar) walking to a spot off the road in the
   next zone (Westfall / the Barrens), on Auto. Look for: the line on the road until near the end. Then
   `/mzr ground fastest` and plan again: the line cuts across.
10. **Zephras Isle**, Valanaar to Shen'dar Village. Look for: the line round the water, not swimming the bay (or
    swimming only where it is shorter).
11. **Drop**: a route that steps off a ledge (the Stormwind canals to the harbour, or the Thunder Bluff bluff edges
    with Safest off). Look for: the drop marker on the map and the arrow pointing at the edge.
12. **Off the line**: on any walk, leave the line by 50+ yd for a few seconds. Look for: one re-plan from where you
    are, the new line drawn from you.
13. **Ironforge to central Hyjal** (level 40 Alliance, waypoint near 60, 50). Look for: after the last flight, one
    walk step from Everlook / Talonbranch in through Darkwhisper Gorge, one line, no out and back across
    Felwood / Winterspring.
14. **A flight**: take any taxi with a route set, then `/mzr ground trace`. Look for: no re-plan in the air (the
    trace lists each re-plan's source and why the guard held one back).

## Reading memory and timing

- `/mzr ground` after a fresh `/reload` and one route on each continent gives the memory with all three loaded.
  The data addons hold the packed strings (about 85 MB for one faction, tests/navground.py). Mapzeroth-Dev itself
  should stay under about 40 MB: decoded regions are capped at about 10 MB a continent and dropped when no job is
  left, and no RoadNet graphs are built on a continent the ground data covers. `/mzr ground` prints the regions
  decoded with their estimated MB, the RoadNet graphs built and the planner's edge caches.
- Per phase (search, unpack, draw) it prints the CPU ms summed over slices, the frames it took and the largest
  slice. Everything is sliced (about 4 ms of work a frame), so planning shouldn't hitch: note any hitch and the route.
- The last 5 drawn lines are kept in `MapzerothRebuildDB.groundLines` (in `Mapzeroth-Dev.lua` after a `/reload`).
