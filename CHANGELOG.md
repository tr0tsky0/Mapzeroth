# Changelog

## 1.10.0 (Forever) and 2.7.0 (Retail)

### Added
- **Forever: walks on the real ground.** Walking routes are now found on the game's own walkable ground for Eastern Kingdoms, Kalimdor and Zephras Isle, so they go round cliffs, walls, ridges and buildings, over bridges and through tunnels, and the line on the map and minimap follows the way you'll actually walk. The ground data comes as three extra addons (Mapzeroth ground data: Eastern Kingdoms, Kalimdor and Zephras Isle) that load on their own for the continent you're on, after the loading screen. Leave them enabled.
- **Forever: drops off ledges.** A walk can drop off a ledge where that's quicker. How far is set by your level in each zone: only harmless drops while you're below the middle of its level range, up to about 35 yards in its upper half, and up to about 55 yards at its top. A new Drops off ledges setting picks one for everywhere instead.
- **Forever: engineering transporters.** Routes use the EZ-Thro, SAF-T and Field Transporters to Gadgetzan, Everlook and Mount Hyjal while they have a charge left, and the Dimensional Transporter to Mount Hyjal with Engineering.
- **Retail: Winter Veil's sleigh.** While the Feast of Winter Veil is on, routes to the Greench daily in Hillsbrad Foothills can take Father Winter's Helper's sleigh from Ironforge or Orgrimmar (one way).
- **A guided tour.** A one-minute tour that lights up one part of Mapzeroth at a time: the window, the trip window, quests and the settings. New players are offered it, and it's on the settings' About page any time. After an update with something worth knowing, a short What's New box says so once.
- **Settings: cooldowns and the tram.** Set the least time a hearthstone, transporter or other long cooldown (10 minutes or more) must save before a route uses it (3 minutes by default), and leave the Deeprun Tram out of routes altogether.

### Changed
- **Forever: Safest keeps to roads only near them.** Away from roads (Mount Hyjal, say) it walks the straight way, and it never goes more than half as far again as Fastest to stay on a road. Both avoid the other faction's towns and capitals; neutral towns are fine.
- **Forever: corpse runs** are drawn the fastest way.
- **Taking a flight the route doesn't have** plans again as you take off, with that flight as the first step, and nothing re-plans while you're in the air.
- **Forever: three zone crossings** moved to where the walkable way really crosses the zone line.
- **Forever: less memory.** The old road data is no longer shipped.

### Fixed
- **Picker: book and rank quests** found by search say "Fishing Quest" or "Cooking Book" instead of an internal name.
- **Guided tour with Daylight UI's quest tracker** says to right-click a quest there for Route with Mapzeroth.
## 1.9.0 (Forever) and 2.6.0 (Retail)

### Added
- **Forever: walks go round walls and mountains.** Mapzeroth now knows where the ground can't be walked, worked out from the game's own terrain and models for Eastern Kingdoms and Kalimdor, and walking routes go round cliffs, ridges, canyon edges and city walls instead of straight over them. Piers, bridges, tunnels and the rope bridges between Thousand Needles' mesas are crossed where they really are.
- **Forever: Fastest or Safest walking.** A new pair on the route, in place of the Walking routes slider. Safest keeps to the roads; Fastest cuts across open ground where that's quicker. Your choice is kept for the next route.
- **New map waypoints: Off, Ask or On.** The waypoint setting can now start the route straight away without asking. If you had it switched off it stays off, and if it was on it asks, as before.
- **Routes with several stops can keep your order.** Tick In Order in the paste box, on the list of stops to pick from, or on the route itself, and the stops are visited in the order you listed them, for a trail that goes to a cave's mouth before what's inside it. Untick it for the quickest order, as before. A saved route remembers its own choice; pasted waypoints and TomTom's use the last one you made.
- **Skip a step.** A new arrow button beside Recalculate in the trip window moves on to the next step without reaching the exact spot, for when the general area was all you needed. It's hidden in flight and at sea, where the step ends by itself.
- **For addon authors: stops in your order.** `MapzerothAPI.RouteTo` takes `{ inOrder = true }` to visit several points in the order given instead of the quickest order. `MapzerothAPI.version` is now 3; older versions ignore the option.
- **Forever: more banks.** Powderfuse Port's bank in Riverglades, and the trade hub banks: the Uninspected Shipment in Redridge for the Alliance, and the one west of the Crossroads for the Horde.
- **Forever: Artisan Enchanting.** An Expert enchanter at 225 is now sent to Annora, the Master Enchanter inside Uldaman. The route ends at the dungeon's entrance, and the tooltip says she's inside.

### Changed
- **Riding counts.** Once you've learned riding, walks you'll make on your mount read "Ride to" with a mount icon and are timed at mounted speed. Being seen on your mount is enough for Mapzeroth to know your riding rank.
- **Forever: faster re-planning** when a quest updates, now that walks have to find their way round blocked ground.
- **Forever: ley line sharing is gone, in step with Skyborne Leyline & Convergence Marker 1.7.3.** Mapzeroth no longer sends your sightings or joins that addon's channel, and the sharing question and settings page are removed. Nearest Ley Line and Nearest Elemental Convergence still use that addon's locations when it's installed.
- **A walk that runs along a zone border is one walk.** From Rebel Camp the way south no longer reads as "walk to the Stranglethorn Vale / Duskwood border".

### Fixed
- **Forever: quests east of Splintertree Post.** An Alliance player routing to a quest in eastern Ashenvale got no route, because the only ways tried led through the Horde camp.
- **Forever: Thousand Needles to Tanaris.** The crossing between the two zones is now where the road really crosses.
- **Forever: Dalaran from the south.** A second Hillsbrad/Alterac crossing, below Dalaran, so a route up to the city comes in from the south.
- **Forever: Stormwind's streets.** A walk past a place is drawn straight past it, instead of up its alley and back.
- **Forever: Nat Pagle and Thorium Point.** Nat Pagle's islet is a swim from the Dustwallow shore or from Theramore Isle, and Thorium Point's eastern flight point has a walk down to it from the path.
- **Forever: Riverglades' western highlands.** The road from the Redridge and Burning Steppes crossings down to the Swamp of Sorrows is walled off from the Riverglades valley by a ridge. Routes from there into the valley (to The Lost Scout, say) now go round by Twilight's Shroud instead of straight over the mountains.
- **Forever: Redridge's east strip and Rut'theran Village.** Standing on the road down Redridge's east side, routes no longer walk straight over the mountains to Lakeshire, and from Rut'theran's shore they go up by the portal to Darnassus instead of up the tree. Redridge's skinning trainer and Rut'theran's fishing trainer are now reached the way they really are.
- **Forever: Coldridge Valley, Dalaran and Nijel's Point.** Routes out of Coldridge Valley go through the Coldridge Pass tunnel, routes in and out of Dalaran use its south gate, and routes to Nijel's Point go up its ramp, instead of walking straight over mountains and walls.
- **Forever: Feathermoon Stronghold.** Without the Feathermoon flight point there was no route to the island at all. Routes from mainland Feralas now take the ferry from the Forgotten Coast pier, timed in game.
- **"No route found" when there isn't one.** Routing to a quest, a map waypoint or a quick-search pick with the Mapzeroth window docked to a closed map showed nothing when no route was found. It now says so on screen, and so does a trip that stops because it can't find a way on from where you are.
- **City battlemasters, stable masters and trainers.** Several that stand inside a capital (Stormwind's stable master and battlemasters, Ironforge's, and some in Thunder Bluff and Darnassus) were placed on the zone map outside the city walls. They're now inside the city, so routes to them go through the gates.

## 1.8.0 (Forever) and 2.5.0 (Retail)

### Added
- **Quick search on a key.** Bind a key under Key Bindings > AddOns > Mapzeroth, or type `/mz find`. A small box comes up: type part of a place's name (`reagent iron` finds the Ironforge Reagent Vendor), pick one with the arrow keys, Tab or the mouse, and press Enter or Route. The trip starts straight away. Escape or the key again closes it. Places in your own zone come first among equal matches.

### Changed
- **Searches leave out the other faction's NPCs.** An inn, trainer or vendor that only serves the other faction no longer comes up when you search, in the quick search or the Mapzeroth window. The window's lists still show them.

### Fixed
- **Forever: profession trainers at the top of your rank.** Once your skill reaches your rank's cap (75, 150 or 225), the profession's trainer pick goes to a trainer who can teach the next rank. A Journeyman enchanter at 150 is sent to Kitta Firewind at the Tower of Azora instead of to Stormwind's enchanters, who can't take them further.
- **Quests whose spot is over the zone line.** A quest the game files under one zone but places in the next (A King's Tribute, an Alterac Mountains quest out in Hillsbrad Fields) is now routed to in the zone it is really in, instead of by way of the zone border and back.
- **Walks from northern Hillsbrad.** Standing in Hillsbrad near the Alterac border no longer counts as being in Alterac Mountains, so routes to Southshore and the rest of Hillsbrad no longer go up to the border and back.

## 1.7.1 (Forever) and 2.4.1 (Retail)

### Changed
- **Nearest Flight Master is the nearest one on foot or mount.** It no longer picks one past a hearthstone or teleport. If none can be reached without one, it still finds the quickest.
- **Retail: updated for 12.1.7.**

### Fixed
- **Quest routes follow a quest chain.** Hand in a quest and pick up the next one, and the route carries on to it, even when the game takes a moment to show where the new quest is.
- **Forever: walking routes cross bridges.** Walks along a road that crosses a bridge now stay on the road over it instead of cutting across.
- **Forever: walks between zones.** Walking from Thousand Needles to Thalanaar no longer goes to the zone border and back before heading to the flight master. Nine zone crossings now sit where the road really crosses the zone line, so routes no longer double back at the border: Thousand Needles/Feralas, Barrens/Thousand Needles, Barrens/Stonetalon, Mulgore/Barrens, Stonetalon/Desolace, Ashenvale/Felwood, Tirisfal/Western Plaguelands, Hillsbrad/Silverpine and Swamp of Sorrows/Blasted Lands.
- **Quests and waypoints inside a city.** A quest in Ironforge (or another walled city) whose spot the game gives on the zone's map no longer sends you out of the gates and back in to reach it.

## 1.7.0 (Forever) and 2.4.0 (Retail)

### Added
- **Distances in yards or metres.** A new setting under Look. It changes the distance in the trip window and, on Retail, the distance under the game's waypoint marker. It starts on metres unless your game is in English outside Europe.
- **Quest routes carry on.** A route to a quest goes on to the quest's next spot by itself when the quest moves on, for example from the area where you gather to the hand-in. Tracking another quest, starting another trip or pressing Stop on the way ends it.
- **Forever: the five new dungeons.** Alcaz Prison, Blackmaw Hold, The Shaper's Terrace, Krol'dok Stronghold and The Drowned City are in the picker, with their level ranges.
- **Forever: profession books and quests in Nearest.** When no trainer can teach your next Cooking, First Aid or Fishing rank, Nearest takes you to whoever can: the Expert book vendor or the Artisan quest giver, named after the NPC.

### Changed
- **Daylight UI: the trip window fades with the rest of the UI**, for example while on a flight path, if you've set Daylight to do that. Daylight's flight timer also covers the trip's time left in flight.
- **Forever: smoother routing along roads.** Re-planning walks no longer causes a brief freeze, and the routes are the same as before.
- **Forever: ley line sharing joins the overflow channels.** A sharing channel holds about 200 players. Like Skyborne Leyline & Convergence Marker, Mapzeroth now moves on to the next of four channels when one is full.
- **Forever: your ley line sightings survive a sharing pause.** A sighting made while the sharing channel isn't working is kept (the newest 5) and sent once the channel is back.

### Fixed
- **Translated clients showed the distance in yards but labelled it metres.** It now says yards, or shows real metres if you pick them.
- **Forever: Dun Algaz between Loch Modan and the Wetlands** now ends at the tunnel mouth and takes the real walking time, about 3 minutes instead of 30 seconds.
- **Forever: some profession trainers counted as wrong for everyone**, for example Brannock at Feathermoon showing as every Journeyman fisher's nearest. Trainers with no listed ranks now get the usual ones.

## 1.6.0 (Forever) and 2.3.0 (Retail)

### Added
- **A Mapzeroth button on the world map.** It sits in the map's top-left corner, below any other addon's buttons already there. Left-click shows or hides the Mapzeroth window, right-click opens the settings, and it can be hidden in the settings.
- **For addon authors: travel times and arrival.** `MapzerothAPI.TimeTo(points)` gives the travel time in seconds from where you stand to each point, using Mapzeroth's route planner. `MapzerothAPI.RouteTo` takes an `onArrive` function, which is called once when the trip gets there.

### Changed
- **The step you're following stands out on every theme.** On the world map and minimap it's drawn in the theme's accent colour, as Daylight already did, and when the step changes the trip window and its row light up for a moment.

- **Back on your way after a corpse run.** If you were following a route when you died, coming back to life picks it up again, planned from where you are.

- **Fewer repeat questions.** A map waypoint on or next to where you're already going, or on a quest you were just asked about, isn't asked about again, and the same goes the other way round.

### Fixed
- **The corpse run's steps say "Your corpse"** instead of a code name.
- **Forever: Booty Bay's and Ratchet's harbors** are where the boat between them docks. Both were placed well away from the water.
- **Forever: Duskwood to Stranglethorn Vale.** Routes through the pass no longer run south into Stranglethorn and back.

## 1.5.1 (Forever) and 2.2.1 (Retail)

### Changed
- **Forever: ley line sharing no longer uses phases.** WoW: Forever's 1.60.1 hotfix hides the layer from addons, so "Nearest Ley Line" and "Nearest Elemental Convergence" now go to the nearest known one, not one seen in your phase, and the "seen in your phase" notes are gone. Shared sightings still reach Skyborne Leyline & Convergence Marker users, who learn new locations from them.

### Fixed
- **Forever: walks in Redridge go round Lake Everstill.** Some walks from Lakeshire to the road south of the lake were drawn straight across the water. They now follow the road round it.
- **Route markers on OpenMap's map.** Zooming in could flash the route's markers (your destination, portals, your hearthstone) huge over the map for a moment. They now keep their size as you zoom.

## 1.5.0 (Forever) and 2.2.0 (Retail)

### Added
- **Route to the quest you follow.** The new setting **Route to the quest you follow** (under Following a route) can ask whether to route you to a quest when you pick it to follow in the quest tracker, or start the route straight away. Off by default.
- **Route back to your corpse.** Turn on **Route back to your corpse** and releasing your spirit starts the walk from the graveyard back to your body. Off by default, and not inside dungeons.

### Fixed
- **Forever: your hearthstone and flight paths are remembered again.** A game update stopped telling addons which realm you're on, so Mapzeroth lost track of each character's hearthstone and the flight paths it had seen. They're saved under your full name now, and what was saved before comes back.
- **Routes show on OpenMap's world map.** With OpenMap installed, the route was hidden under its map. It now draws on top, and carries on across the zones around the one you're looking at.
- **The trip window in combat.** When a trip ends or is stopped mid-fight, the window now says it closes when combat ends, instead of turning invisible while still catching clicks.
- **Settings in combat.** Opening Mapzeroth's settings during a fight now tells you it can't be done in combat.
- **Forever: the Daylight theme stays picked.** A login without Daylight UI (turned off, or not loaded after an update until the game was restarted) switched Mapzeroth to Modern Dark for good. Your theme is now only changed by picking one on the settings page. If you had Mapzeroth before installing Daylight UI and never picked a theme, you now get the Daylight theme.

### Changed
- **Routes planned as a ghost walk.** While you're a ghost, routes leave out flight paths, ships, portals, your hearthstone and mounts.

## 1.4.1 (Forever) and 2.1.1 (Retail)

### Added
- **Hide the quest route buttons.** The new setting **Route buttons on quests** (under Following a route) turns off the arrow on each quest in the quest tracker and, on Forever, **Route with Mapzeroth** in Daylight UI's quest menu. Your Quest stays in the list.

### Fixed
- **Forever: each character keeps its own hearthstone and flight paths.** Characters with the same first name on a realm shared one hearthstone and one list of found flight paths, so routes could hearth to another character's inn or fly from points this one hasn't found. Mapzeroth also now checks the saved hearthstone against the game's, so a bind it missed no longer sends you to the old inn. Flight paths saved before this go to the first of those characters to log in; the others pick theirs up again at the next flight master.
- **The panel docks against the map again.** Another window that only happened to be near the map's right edge could push the docked panel off to the side of the screen. Now only other addons' panels that are docked to the map move it along.

## 1.4.0 (Forever) and 2.1.0 (Retail)

### Added
- **For addon authors: route to points from your addon.** `MapzerothAPI.RouteTo(points, name, options)` opens Mapzeroth with a route through one or more spots (`{ mapID = 1453, x = 0.45, y = 0.62, name = "Copper Vein" }`, x and y from 0 to 1), visiting several in the quickest order. The player presses Start to begin, or pass `{ start = true }` to start right away. It returns true, or false and the reason. Check `if MapzerothAPI then` first; no dependency needed.

### Changed
- **Forever: Daylight UI's quest tracker routes from the quest's right-click menu.** The arrow under each quest's icon is gone; right-click a quest in Daylight UI's tracker or quest journal and choose **Route with Mapzeroth** instead. It's listed only for quests with a spot to route to. Update Daylight UI to 1.9.4.1 or later.

### Fixed
- **Forever: walks go round mountains, not over them.** Mapzeroth now knows which ground is too steep to climb, from the game's own terrain, and walks keep to roads and valleys around it. Gol'Bolar Quarry to Ironforge goes up the Ironforge ramp, and walks across the Hinterlands, Wetlands and Ashenvale follow their valleys.
- **Forever: more roads.** Added Dun Morogh's trails (the Ironforge ramp and the quarry road), Desolace's roads and Swamp of Sorrows' road. Also added roads the terrain doesn't show: in the Hinterlands, Aerie Peak through the valley to Seradane; in Arathi Highlands, the roads to Hammerfall and more; and roads through Stonetalon Mountains, Thousand Needles, Silithus and the Eastern Plaguelands. Riverbeds in the Eastern Plaguelands no longer count as roads. Walks now also cross short gaps between pieces of road instead of leaving the road for good.
- **Forever: zone crossings.** Ashenvale and Darkshore have two crossings, on the east road and by the Zoram Strand, and these had been mixed up into one. The Western to Eastern Plaguelands crossing is now at the bridge, and the Alterac Mountains crossings to Hillsbrad Foothills and to Western Plaguelands where their roads cross. Where two zones' maps put a crossing in slightly different places, the walk now goes across the gap instead of jumping it, and the time includes it.
- **Forever: tidier walks.** A walk no longer bends through a place it only passes, such as Tarren Mill's herbalism trainer or a flight master on the way to your waypoint, and no longer loops through other zones to reach a spot behind a ridge.

## 1.3.0 (Forever) and 2.0.9 (Retail)

### Added
- **Nearest places, grouped.** The list's "Your Nearest Trainers" section is now **Nearest**, in three parts: **Trainers** (class, pet or demon, riding from level 40, weapon, professions), **Vendors** (innkeeper) and **Other** (auction house, bank, stable master for Hunters, flight master). Each routes to the nearest one you can use: your faction's or a neutral one. Hide any of them on the settings page's Picker page, like the other picks. Retail has the innkeeper, stable master and flight master.
- **Forever: reagent and poison vendors in Nearest.** Under Vendors, Mages, Priests, Paladins, Druids, Shamans and Warlocks get the nearest **Reagent Vendor** of their faction, and Rogues the nearest **Poison Vendor**. Hide either on the Picker page.
- **Route to your quest.** The quest you're following (the one the game's arrow points to) is a pick at the top of the list, after Your Waypoint: Mapzeroth plans the way to it from wherever you are. It can be hidden on the settings page like the other picks.
- **Route to a new waypoint in one click.** When you place a waypoint on the world map, or click a map pin link in chat, Mapzeroth asks whether to route you there; **Route** plans it and starts you off. **Don't Ask Again** turns it off, and the new setting **Offer a route to new map waypoints** turns it back on.
- **Your waypoint clears itself on arrival.** Following a route to the waypoint you set on the map now removes it when you get there (unless you've set a different one meanwhile).
- **Route to any quest from the quest tracker.** Each quest in the game's quest tracker has a small arrow button at the end of its name (beside Spoken's play button, if you use Spoken). Click it and Mapzeroth routes you to that quest's objective, or to its hand-in once it's done, and starts you off. It doesn't change which quest you're following. The arrow brightens when you point at the quest's name.
- **Forever: the same arrow in Daylight UI's quest tracker**, under each quest's icon, brightening when you point anywhere on the quest.
- **Forever: the Mapzeroth data text shows in Daylight UI's test mode.** While you lay out your data text slots, it shows a sample (2/5) so you can see where it goes. Update Daylight UI to 1.9.1 or later.

### Fixed
- **Forever: walks on Zephras Isle follow its roads.** The island's roads now join over its two bridges (the river south of Shen'dar Village and the lake on the north-south road), so walks between its villages and the airship docks go along the road instead of straight across. A few paths the terrain doesn't show were added by hand, and walks no longer run straight across the island's big lake: they go round by road unless that's far longer, and any swimming is timed slower.
- Mapzeroth's window no longer sits on top of other addons' panels and side tabs docked beside the map (such as Spoken: Places' Place Story). It now docks to the right of whatever is shown against the map's edge, and moves back when that closes.
- The route behind you could come back on the map and minimap partway along a step, all of it at once. The part you've walked now stays gone, also when you step off the line for a moment.
- **Forever: mage teleports need a Rune of Teleportation.** Routes no longer offer a city teleport when you have no rune in your bags, and only spend one when it saves enough time (no more teleporting to Stormwind while you're in Stormwind): 2 minutes by default, set by the new setting **Least time saved to spend a reagent** (1 second to 5 minutes), beside Longest cooldown to use. With the Reagent Economy legacy perk no rune is needed.

### Changed
- **Forever: ley line sharing matches Skyborne Ley Line & Convergence Marker 1.4.0.** The "Detect nodes on the minimap" setting is gone: since a recent game update, addons can no longer read the minimap's node dots, so only your racial finds nodes now. Two sightings within 70 yards count as the same node (was 60), since the racial reaches about 30 yards either side of one.

## 1.2.0 (Forever) and 2.0.8 (Retail)

### Added
- **Hide the navigator, keep the route.** On a route, the Mapzeroth window has a **Hide navigator** button. The trip goes on without the step-by-step window, on the map, the minimap and (Forever) the Daylight data text; **Show navigator** brings it back, and **Stop** beside it ends the route. **New setting: Show the navigator when a route starts** (on by default): turn it off to start every route with the window hidden.
- **Pick which stops to visit.** Choosing your TomTom waypoints or a saved route now lists its stops first, all ticked. Untick any you don't want this time (or use All/None), then Route. Your waypoints and the saved route aren't changed.
- **New setting: Drop stops removed from TomTom** (off by default). While you follow a route through your TomTom waypoints, deleting one in TomTom takes it off the route and plans the rest again. Left off, the route keeps it, so you can clear waypoints from your map once you're on your way.
- **Forever: the navigator's arrow follows the road.** On a walk drawn along roads or city streets, the arrow points a little way ahead along the road instead of straight at the end, and the yards shown are those left along it. Cut across country and it points straight at the end again.
- **Forever: more Daylight UI.** If you use Daylight UI:
  - When a step has you use your Hearthstone or cast a teleport, its button on your Daylight action bars lights up.
  - A **Mapzeroth** data text (pick it in any Daylight data text slot) shows which step you're on (such as 2/5) and the time left. Hover it for the steps still to come; left-click it to show or hide the window.
  - With the Daylight theme on, light circles the main buttons, and the trip window and the step's row light up briefly when you move on to the next step. Turning off motion in Daylight UI turns these lights off too.
  - With the Daylight theme on, the step you're on is drawn in your Daylight accent colour on the map and minimap (brightened if needed, so it stays easy to see).
- **The step you're on comes alive on the map and minimap.** Its dots or dashes now flow toward where it ends, and a ring slowly pulses there. With Daylight UI's motion turned off, both stay still.
- **The route clears behind you.** On the map and minimap, the step you're on now starts where you are: the dots you've already walked past go, and the ones ahead stay put.

### Changed
- **Forever: Nearest Ley Line and Nearest Elemental Convergence now use Skyborne Ley Line & Convergence Marker (SLLCM).** With SLLCM installed, they pick from its much larger list of known locations, and still go to one seen in your phase in the last 90 minutes when there is one. Without SLLCM, choosing either pick shows a link to it instead. Mapzeroth's own fixed list of ley lines and convergences is gone, and SLLCM now keeps the locations players have found.
- **Tidier settings.** The settings page is now in sections: Planning routes, Following a route, and Appearance. Forever: ley line sharing has its own page, under Mapzeroth's settings beside Picker and About.

### Fixed
- Stopping a route in combat no longer causes an error. The trip window fades out at once and closes when combat ends. A route started in combat opens its window once combat ends, and moving the window or changing its scale in combat waits for combat to end too.
- The route could be missing from the world map when you opened it after moving on a step, until you zoomed or changed maps.

## 1.1.0 (Forever) and 2.0.7 (Retail)

### Added
- **Forever: walks follow the roads.** On the map and minimap, a walking step is drawn along the road instead of a straight line across the zone, wherever the road isn't a long way round. Walking times use the real road distance too, so routes that walk are timed more accurately. Roads come from the game's own terrain for Eastern Kingdoms, Kalimdor and Zephras Isle, and inside the six capitals walks follow their streets, bridges and tunnels. A new **Walking routes** setting picks how closely walks keep to the roads, from across country to roads wherever they go.

### Fixed
- **Forever: leyline sharing copes with the server refusing the sharing channel.** When WoW: Forever's servers turn away addon messages on the channel, Mapzeroth now stops sending for a while and checks again on its own, and revives a greyed-out channel instead of staying stuck on it until a relog.
- Forever: a player's pet or companion no longer makes leyline sharing think you've changed phase.
- Forever: answers about the leylines seen in your phase share the work with Skyborne Leyline & Convergence Marker's users the way it now does, so fewer duplicate answers go out.
- Forever: an error in the minimap leyline check with some UI addons (DaylightUI) is gone.

### Changed
- **Starting a route closes the Mapzeroth window when it's up on its own** (popped out, or opened with the map closed); the navigator follows the trip from there. Open the window again and it shows the route in progress, not the search page. Docked beside the open map, the window still goes when the map does.

## 1.0.1 (Forever)

### Fixed
- **The Skyborne Portal is one way for now.** The portal in Stormwind's Wizard's Sanctum back to Dalaran has been removed in game, so routes no longer send you to it. Dalaran to Stormwind still works.

## 1.0.0 (Forever)

One download for both games: Mapzeroth now ships a single package for WoW: Forever and Retail, and each game loads only its own data.

### Added
- **Daylight theme:** if you use DaylightUI, Mapzeroth can take on its look (window frames, accent colour and font), and starts in it if you've never picked a theme.

### Fixed
- Farholde Keep's flights to Lakeshire, Thelsamar and Morgan's Vigil, with their real flight times.
- The Powderfuse to Steamwheedle Port boat leaves from the right docks, with its real crossing time. The flight master that routes thought was at Powderfuse isn't there, so routes no longer use it.
- Redridge Mountains: routes cross into Burning Steppes, the Riverglades and the Swamp of Sorrows at the real crossings.
- A teleport item you swapped on for a route is swapped back off even when the game refuses the first try just after the loading screen.
- A wearable teleport item gets its "Equip" step on the first route after logging in or reloading, too.
- A route's last step names where you asked to go, not a spot a few steps short of it.
- An error when a waypoint was set before the world map had been opened since logging in, for example by TomTom at login.
- Ley line sharing asks the channel less often: no repeat questions after a reload, or for a phase someone else just asked about.

## 2.0.6 (Retail)

One download for both games: Mapzeroth now ships a single package for WoW: Forever and Retail, and each game loads only its own data.

### Added
- **Nearest Stable Master** for hunters, under Personally Relevant.
- **Daylight theme:** if you use DaylightUI, Mapzeroth can take on its look (window frames, accent colour and font), and starts in it if you've never picked a theme.

### Fixed
- Harandar: routes from the rootways and The Den's flight master go out through The Den's cave mouths instead of flying through the rock. The Den's inn is inside the cave too.
- A teleport item you swapped on for a route is swapped back off even when the game refuses the first try just after the loading screen (the Blessed Medallion of Karabor could stay on).

## 2.0.5 (Retail)

### Added
- Delve-O-Bot 7001 to the Labyrinth of Kindo'jan, once its upgrade is applied.
- Monks: the class hall's portal to the Peak of Serenity, and the Peak's portals to Stormwind and Orgrimmar (in the Peak's past, with Zidormi).

### Fixed
- An error when a waypoint was set before the world map had been opened since logging in, for example by WaypointUI or TomTom placing waypoints at login.
- Zen Pilgrimage lands on the Peak of Serenity in Kun-Lai Summit until you've done The Dawning Light, and in the class hall after.
- The Cataclysm portals in Stormwind and Orgrimmar are only used from level 30.

## 2.0.4 (Retail)

### Fixed
- Holiday Routes could stay missing for a whole session when the game's calendar was slow to load, or had been moved to another month.
- Portal steps use the portal's own name from the game ("Use Portal to Twilight Highlands", not "Take the portal to Highbank"), in your language: the portal rooms in Stormwind, Orgrimmar, Boralus and Dazar'alor, both Earthshrines, and the portals back from where they go.
- The portals back from Twilight Highlands are only used once you've opened them (Any Portal in a Storm, Muddied Waters); the way in is open to everyone.
- Hyjal's portal to Orgrimmar lands in the portal room, not at the Earthshrine.
- Orgrimmar's portal to Silvermoon City is pointed to where it stands, not at the Jade Forest portal.
- The arrow points to the right portal in both Earthshrines and the Boralus and Dazar'alor portal rooms, and to Tol Barad's portals home, instead of the middle of the room or the camp. Dazar'alor's portal room is reached through the Great Seal's door.
- At a portal you click, the navigator says "Click the portal", not "Walk into the portal".

## 2.0.3 (Retail)

### Added
- Deepholm's Temple of Earth candy bucket on the Eastern Kingdoms Hallow's End route.
- Boralus's portal to Founder's Point (Alliance).
- Dazar'alor's portal to Razorwind Shores (Horde).
- Undercity's sewer, a quicker way in from Tirisfal than the gate and elevators.
- Past Tirisfal's portals to Orgrimmar, Grom'gol and Vengeance Landing (the zeppelins there are gone).

### Fixed
- Routes know which time you've set with Zidormi in Tirisfal Glades, the Vale of Eternal Blossoms and Uldum, from anywhere in the world.
- Uldum and Silithus share one Zidormi setting, as in the game: switching one switches both.
- Arathi Highlands' three times (before the war, the Fourth War, the present) are known, with Zidormi to switch between them.
- Hallow's End routes take you to the past side of Zidormi's zones (Hammerfall, Dreadmaul Hold, Uldum, Cenarion Hold and others), where the buckets are.
- Every way into Tirisfal (Teleport: Undercity, and the portals from Orgrimmar, Grom'gol, Vengeance Landing and old Silvermoon) lands by Zidormi in present Tirisfal, as in the game, and routes then use Zidormi to reach Undercity in the past.
- Routes into and out of Undercity go through its gate and an elevator, or the sewer, instead of flying straight in.
- Routes into and out of Ironforge go through its gate, instead of flying through the mountain.
- Flying routes no longer cross a city's walls.
- Deepholm's portal to Orgrimmar lands in the portal room, not at the Earthshrine.
- Teleport: Stonard was thought to land in Azshara, so routes after it had no arrow or map lines.
- Zephyr's port from Shattrath to the Caverns of Time is only used at Revered with the Keepers of Time.
- Steps on the way to a portal name the portal ("Walk to Stormwind City Portal"), not the city you're already in.
- A portal step names where you come out ("Take the portal to Val'sharah"), not "Use Bel'ameth" or the portal standing there.
- A route's last step names where you asked to go ("Go to Undercity Inn"), not a spot a few steps short of it ("Go to Undercity").
- A cloak or other wearable teleport item gets its "Equip" step on the first route after logging in or reloading, too.
- Taking the wrong portal from a portal room no longer marks the route's portal step as done.

## 2.0.2 (Retail)

### Fixed
- Multi-stop routes (and round trips) could use two dungeon teleports, but they share one cooldown: now a trip uses one at most.
- The Abundant Beacon takes you to Loaknit Den in Zul'Aman; routes thought it landed in Harandar.

## 2.0.1 (Retail)

### Added
- **Tricks and Treats of Midnight:** a Hallow's End route through Midnight's 15 candy buckets, with Slayer's Rise for your faction.
- **Holiday Routes skip the candy buckets you've already done this year,** so you can stop partway and pick the route up later.
- Hallow's End routes are drawn in orange on the map, with pumpkin pails for stops.
- **An About page** on the settings page, with the Discord link.

### Changed
- Hallow's End routes only visit the buckets the Tricks and Treats achievements need: Dragonmaw Port, Theramore Isle and Stonetalon Peak are gone.

### Fixed
- Stormwind's Mage Tower: routes out of the portal room now go down the stairwell and out of the tower's door, and the navigator waits until you're at the door.

## 0.8.2

### Added
- **More ley lines and convergences:** 4 more ley lines and 21 more convergences, 81 ley lines and 76 convergences in all.
- **The flight map marks where you're flying to:** a pulsing ring round the flight point your route takes.
- **An About page** on the settings page, with the Discord link.
- Ley line sharing takes in Skyborne Compass's "not there any more" reports, so routes skip a node someone found gone. Sightings now last 90 minutes.

### Fixed
- Minimap detection of ley lines stopped working when the game renamed the minimap's "Ley Line" dot to "Leyline". It finds both now.
- The minimap button no longer shows its ring when another addon gathers it off the minimap.
- "You're already here" only shows for a few seconds of walking or flying, not for a quick trip by teleport.

## 2.0.0 (Retail)

Mapzeroth has been rebuilt from the ground up, on the same engine as Mapzeroth for WoW: Forever. If you've tried it in the Forever Beta, it'll be very familiar.

All settings are back to their defaults, so make any changes you need after you load in. Favourites from 1.x don't carry over. Mapzeroth reads where your hearthstone is bound from the game. If your routes don't use your hearthstone when you think it should, bind it again at your inn and it'll know exactly where it leads.

### Added
- **Multi-stop routes.** Paste `/way` lines, or use your existing TomTom waypoints, and it plans the quickest order through every stop. The navigator takes you through them one stop at a time. The routing algorithm has been greatly improved since its initial release.
- **Holiday Routes.** Ready-made routes that show up while a holiday is on. Hallow's End's candy buckets are first, split by continent and faction. More updates to this before this year's event (hopefully)
- **Saved routes.** Save a route under a name, then edit its stops or delete it later. The pet battle tamer routes come ready-saved as samples which I was using for testing, you can delete them if they're not useful.
- **The route on your map and minimap:** dotted lines on foot, dashed for flights, and a ring with an arrow where a teleport leaves and lands.
- **A new navigator** with an arrow pointing to your next step, a Cast / Use button showing the spell or item's icon, and a Recalculate button. Shortcuts (should) count: cut across a field and it moves on to the next step.
- **Zidormi phases.** Routes (should) know which time phase you're in for Darkshore, Blasted Lands, Tirisfal, Uldum, Dustwallow, Silithus and the Vale of Eternal Blossoms, and use Zidormi when the other one is quicker.
- **Teleport gear.** Cloaks, tabards, rings and other wearable teleports have their own steps to equip and use, including buttons to do so on the navigator.
- **Hearthstone to your inn**, and Vulpera's Return to Camp to wherever you last made camp.
- **Themes:** Classic, Modern Dark and Cartographer. Potentially more to follow based on feedback.
- **Shift-click a place in the picker to share it in chat** with the game's own map pin.
- **Addon compartment.** With the minimap button hidden, Mapzeroth is listed in the minimap's addon menu.
- Starter translations for German, Spanish, French, Italian, Korean, Portuguese, Russian and Chinese.

### Changed
- **The picker** leads with the current expansion, the capital cities and this season's dungeons. Everything else sits under "Older content", by expansion.
- Flight masters are only used where you can't fly yourself, such as between Oribos and other zones in Shadowlands.

## 0.8.1

### Added
- **Detect nodes on the minimap** (Skyborne, while sharing sightings). Mapzeroth finds ley line and elemental convergence dots on your minimap without you pointing at them, and shares them like a sighting from your racial. It works with a rotating or square minimap, and never runs in combat, in instances, or while your mouse is on the minimap. On by default; turn it off on the settings page. If you use Skyborne Ley Line & Convergence Marker, it does this instead.
- **More ley lines and convergences:** 12 more of each, 76 ley lines and 56 convergences in all.

### Changed
- "How it works" now sits under the sharing setting's title, since it covers both sharing settings.

### Fixed
- Ley line sharing could take chat channel /1 when it joined before the game's channels, pushing General and Trade to /2 and /3. General, Trade and your own chat channels now keep their numbers.

## 0.8.0

### Added
- **Shortcuts count.** The navigator moves on to the next step as soon as you're closer to where it goes next than the current step's end is. That includes cutting across a field instead of following the road, or jumping off a boat before it docks. A walk to a zone border also counts as done once you're in the next zone, however you crossed (swimming a river instead of taking the bridge, say).
- **Recalculate button** on the navigator. Plans the rest of the trip again from where you are, keeping the remaining stops of a multi-stop route and the way back of a round trip.
- **Shift-click a place in the picker to share it in chat.** It puts the place's name, zone and coordinates in your chat box, along with the game's own map pin, so anyone who clicks it gets the spot as their waypoint. Shift-clicking a "Nearest..." pick shares the nearest one.
- **"How it works"** on the ley line sharing question and on its setting. Point at it to see exactly what is sent, an example message, what it's used for, and how to turn it off.

### Changed
- If you hide the window while it's docked to the map, it now stays hidden after a reload or login.
- Ley line sharing asks the channel less often and answers more politely, matching Skyborne Ley Line & Convergence Marker.
- Starter translations for the new text in all supported languages.

## 0.7.0

### Added
- **Multi-stop routes.** Paste `/way` lines, or use your TomTom waypoints, and Mapzeroth plans the quickest order through every stop. The navigator takes you through them one stop at a time.
- **Saved routes.** Save a pasted or TomTom route under a name, then edit its stops or delete it later. Saved routes appear in a "Saved Routes" section of the picker on every character.
- **Share ley line and convergence sightings** (Skyborne, off unless you choose it). When your racial confirms a ley line or elemental convergence, Mapzeroth can share where it is and which phase you're in with players using Skyborne Ley Line & Convergence Marker, and receive theirs. "Nearest Ley Line" / "Nearest Elemental Convergence" then goes to one seen in your phase in the last hour ("Seen in your phase 12 min ago"), including spots shared by other players that Mapzeroth doesn't list yet. You're asked once; the setting is on the settings page. If you use Skyborne Ley Line & Convergence Marker, it does the sharing and Mapzeroth uses its sightings.
- **Dungeons and Raids sections** in the picker: the ones at or below your level by the game's own group finder range, highest first.
- **Your route on the map before you start.** A route shows on the world map as soon as you pick it, not only once you press Start.
- **New theme: Cartographer**, a dark parchment look.
- **Time bar.** A bar under a route's total shows how the time splits between walking, flights, boats and teleports.
- **Picker settings page.** A checkbox for each pick at the top of the list (Waypoint, Nearest Ley Line, your trainers...), to hide the ones you don't use.
- **Undercity's two levels.** The gate leads into the ruins above; routes take one of the three elevators down into the city.
- **More ley lines and convergences:** 28 more ley lines and 14 more convergences, 64 and 44 in all.
- **Addon compartment.** With the minimap button hidden, Mapzeroth is listed in the minimap's addon menu instead.
- Tooltips on the Nearest Ley Line / Elemental Convergence picks and on routes.
- **Discord button** on the settings page, for questions and support for tr0tsky's addons. It gives you the invite link to copy.

### Changed
- **The route on the map is redrawn:** smooth dotted lines on foot and dashed for flights, colours that stand out on the map, small dots where steps begin, and a ring with an arrow where a teleport leaves and lands. Lines and markers scale with the map's zoom. Opening the map with a long route no longer stutters.
- The minimap shows the same lines and markers as the world map.
- **Navigator:** a new arrow that turns smoothly as you move, and the Cast / Use button shows the spell's or item's icon.
- **The picker opens instantly:** picks are one line each, and the travel time is worked out when you choose one. One Way / Round Trip is now a choice on the route itself (remembered), instead of separate "(one way)" and "(round trip)" entries.
- Modern Dark numbers the stops of a multi-stop route and colours each step's time by how you travel.
- New characters: flight points are no longer assumed found until a flight master shows which ones you have. The "Assume flight points are found" setting brings back the old behaviour.
- Mulgore now borders Stonetalon Mountains and Desolace, and the Tirisfal Glades / Silverpine Forest crossing has moved.
- The entrances to Dalaran and the Excavation Site are in new positions.
- Starter translations for the new text in all supported languages.

### Fixed
- An error in combat when a route used a teleport (the game hides cooldowns from addons in combat).
- "Your Waypoint" sometimes didn't appear: a waypoint set with a continent map showing, or set while a route or a search was on screen, now shows in the picker.
- Flight steps show the flight master's boot icon; it was blank.
- The route on the minimap follows square minimaps.
- Navigator: a boat or zeppelin you're already on counts down the ride, not the average wait plus ride.
- Flight prices: fares learned before you got Frequent Flier are forgotten, so prices are right afterwards.

## 0.6.1

### Added
- **The shorter cooldown goes first.** When two routes are equally quick and differ only in the teleport they use, Mapzeroth picks the one with the shorter cooldown, so a shaman uses Astral Recall before the Hearthstone. Items that are used up come last.
- **"Longest cooldown to use" setting** (1 to 8 hours, or 8+ for no limit, the default): abilities and items with a longer cooldown are left out of routes.
- **Hearthstone to a place Mapzeroth has no inn for.** If you bind somewhere Mapzeroth doesn't know an inn, routes still use your hearthstone and take you to the spot where you bound.

### Fixed
- Darnassus: the gates between Rut'theran Village and the city are in their measured places, and the step reads "Use" the gate rather than "Go to" it.
- Dalaran's two inns are one entry in the picker, going to whichever is nearer.

### Changed
- Smaller download: the travel data ships in a compact form (the zip is about a third smaller).
- Starter translations for the new text in all supported languages.

## 0.6.0

### Added
- **Round trips for "Nearest ..." picks.** When the quickest way there and back is somewhere other than the nearest place, the picker lists both: "(one way)" and "(round trip)", with the round trip's total time. The route shows the way there, then the way back to where you started, and the navigator follows both. A hearthstone (or Astral Recall) is used by one leg only; teleports without a cooldown can be used both ways.
- **A pointer to Skyborne Ley Line & Convergence Marker** under the route to a ley line or convergence, for the addon that shows where they have been found. Choosing it offers the address to copy (the game can't open links). It doesn't show if you already have the addon, and you can dismiss it for good from that popup.
- **More known ley lines and convergences:** 10 more ley lines (Elwynn Forest, Redridge Mountains, Westfall and Darkshore) and one more convergence (Mulgore), 36 and 30 in all.
- **Profession trainers by tier.** Journeyman, Expert, Artisan and Master trainers each cover a range of skill, and show while your skill is inside it (so at 76 tailoring you are sent to the Expert tailor, not the Artisan). The trainer tooltip names the tier and its range.

### Fixed
- Stormwind's Expert tailor (Sellandus) has a place of his own, not merged with the other tailors. Profession trainers of different tiers are no longer merged into one averaged spot.
- The Stormwind walk scale is now 1.5, the average of two measured routes (it was 1.7); Orgrimmar and Thunder Bluff follow.
- A hearthstone bound before the addon was installed is found when the client's text for the place is longer than ours ("Stormwind City" for "Stormwind").
- A round trip's fares are counted for both ways, and no longer run off the edge of the window.

### Changed
- Starter translations for the new text in all supported languages.

## 0.5.1

### Added
- **Minimap button.** Left-click shows or hides the Mapzeroth window, right-click opens the settings, and you can drag it round the minimap: it remembers where you left it. There is a new setting, "Hide minimap button" (off by default).
- **Show/hide from anywhere.** `/mz` (or the minimap button) shows or hides the window. Docked beside the map, it shows or hides the panel; with the map closed, the window opens on its own and docks beside the map when you open it. Popped out, the window is independent of the map. Mapzeroth never opens or closes the map itself, which avoids the map errors some players hit when opening it in combat.
- **Horde Skyborne: Nearest Elemental Convergence**, beside the Alliance's Nearest Ley Line. It shows only to Horde characters who know Skysight. Includes 29 known convergence points (Durotar, Mulgore, The Barrens, Stonetalon Mountains, Arathi Highlands, Wetlands, Thousand Needles and Zephras Isle).
- **Trainer tooltips** in the picker: your profession rank, the weapons you can still learn, and the class abilities a trainer can teach you now with their cost and the next level that brings more. Trainers respect your faction.
- **Route step icons.** Steps can show a picture of how you travel, or the coloured bars (new setting, "Route step markers").
- **Mage city teleports and the shaman's Astral Recall**, with their Forever spell ids confirmed in game.
- **More entrances.** Orgrimmar's second gate (the one toward the Barrens) and Thunder Bluff's four lift gates.

### Fixed
- Profession trainers: a character with any rank of a profession now counts as having it (the trainer pick vanished for Journeymen). Herbalism, mining and skinning trainers teach every rank to anyone.
- Zone crossings: the Durotar/The Barrens crossing had its Durotar side in the wrong place; the Hillsbrad Foothills/The Hinterlands crossing was listed under Arathi Highlands.
- The Ratchet <-> Booty Bay boat now uses its measured time (250 s on average) instead of a placeholder.
- A popped-out window no longer opens or closes with the map.

### Changed
- Smaller download: explanatory comments moved out of the shipped data files.
- Starter translations for the new text in all supported languages.
