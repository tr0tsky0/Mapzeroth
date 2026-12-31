# Changelog: Mapzeroth for Retail

## Unreleased

### Added
- **/way without TomTom.** Type `/way 43.8 28.8` for a spot in the zone you're in, or `/way Durotar 43.8 28.8 Zunta` for another, and the route starts. A macro of several `/way` lines plans one trip through all of them. With TomTom or another addon using `/way`, it stays theirs.
- **Just the arrow.** The trip window has a minimize button that swaps it for the arrow on its own, near the middle of the screen, while you're on foot. Clicks go straight through the arrow. Point at it for a small button: click to bring the window back, drag to move the arrow. The window comes back by itself for steps with nothing to point at, such as a flight or a hearthstone to use.

### Changed
- **Teleport items are used for shorter savings.** A hearthstone, city cloak or other long cooldown now needs to save 2 minutes, not 3, before a route uses it, so a cloak to Stormwind is no longer passed over for a longer way there. If you've set Least time saved to use a long cooldown yourself, yours stays.
- **Your map waypoint goes with its route.** Stopping a route to the waypoint you set on the map now clears the waypoint too, as arriving already did. One you've since set somewhere else stays. With the map open, it goes when you close the map.

### Fixed
- **Route to the quest you follow stays off when it's off.** For two minutes after you handed in a quest you'd routed to, the next quest you followed was routed to as well, whatever that setting said, even one that had nothing to do with the last. Now the setting always decides: Off does nothing, Ask asks, and On still carries on through a chain.
- **The arrow keeps to your part of the route.** Where a route doubles back close to itself, as in Maraudon's caves, the arrow could follow the wrong stretch while the minimap line showed the right one. Both now start from the same spot, and a shortcut moves both.
- **Round trips stay on the way back.** When a round trip was worked out again on its way back, by you or by itself, it sent you to the destination a second time. Now it takes you home from where you are.
- **Trips after a corpse run.** A trip picked up again once you were alive could stop updating, or close the moment you arrived.
- **Waiting for a boat, zeppelin or tram.** Walking away from the dock and back no longer counts as having left.
- **Multi-stop routes stay out of your way.** Going back, or opening the editor, while one was being planned no longer brings it up over what you were doing.
- **Search without apostrophes.** "gromgol" finds Grom'gol, and "ungoro" finds Un'Goro.
- **Pasted coordinates with decimal commas**, such as 43,8 28,8, are read correctly.
- **Enter picks what you clicked.** Pressing Enter in the search box after clicking a result went to the first one in the list.
- **Planning settings apply to the route on show.** Changing the loading screen, cooldown or flight point settings works the route out again, as the other planning settings did.
- **Saving a route keeps every line.** A line that couldn't be read used to be deleted when you saved. Now it stays, marked with ?, and the editor says how many there are, so you can put them right.

## 2.8.0

### Added
- **Boots of the Bay and Potion of Deepholm.** Routes can use the Boots of the Bay to Booty Bay and a Potion of Deepholm to the Temple of Earth.

### Changed
- **A tidier settings page.** Each setting is one short row, and what it does shows when you hover it. The settings that start routes for you are together under Starting a route.

### Fixed
- **Stormwind's portal to Darkshore** is called Portal to Darnassus, the name on the portal itself.
- **Routes to a quest in another zone** name the portal the step goes to, not "Your quest", where the game's quest arrow points at that portal.
- **Portals to Undercity from Grom'gol and Vengeance Landing** land by Zidormi in present Tirisfal whatever side you're on, as they do in game. Only Orgrimmar's portal lands on your own side.

## 2.7.0

### Added
- **Winter Veil's sleigh.** While the Feast of Winter Veil is on, routes to the Greench daily in Hillsbrad Foothills can take Father Winter's Helper's sleigh from Ironforge or Orgrimmar (one way).
- **A guided tour.** A one-minute tour that lights up one part of Mapzeroth at a time: the window, the trip window, quests and the settings. New players are offered it, and it's on the settings' About page any time. After an update with something worth knowing, a short What's New box says so once.
- **Settings: cooldowns and the tram.** Set the least time a hearthstone, transporter or other long cooldown (10 minutes or more) must save before a route uses it (3 minutes by default), and leave the Deeprun Tram out of routes altogether.

### Changed
- **Taking a flight the route doesn't have** plans again as you take off, with that flight as the first step, and nothing re-plans while you're in the air.

### Fixed
- **Picker: book and rank quests** found by search say "Fishing Quest" or "Cooking Book" instead of an internal name.
- **Guided tour with Daylight UI's quest tracker** says to right-click a quest there for Route with Mapzeroth.
- **Portals to Undercity** from Orgrimmar, Grom'gol and Vengeance Landing land on your own side of Tirisfal, past or present, instead of always the present.

## 2.6.0

### Added
- **New map waypoints: Off, Ask or On.** The waypoint setting can now start the route straight away without asking. If you had it switched off it stays off, and if it was on it asks, as before.
- **Routes with several stops can keep your order.** Tick In Order in the paste box, on the list of stops to pick from, or on the route itself, and the stops are visited in the order you listed them, for a trail that goes to a cave's mouth before what's inside it. Untick it for the quickest order, as before. A saved route remembers its own choice; pasted waypoints and TomTom's use the last one you made.
- **Skip a step.** A new arrow button beside Recalculate in the trip window moves on to the next step without reaching the exact spot, for when the general area was all you needed. It's hidden in flight and at sea, where the step ends by itself.
- **For addon authors: stops in your order.** `MapzerothAPI.RouteTo` takes `{ inOrder = true }` to visit several points in the order given instead of the quickest order. `MapzerothAPI.version` is now 3; older versions ignore the option.

### Changed
- **Riding counts.** Once you've learned riding, walks you'll make on your mount read "Ride to" with a mount icon and are timed at mounted speed. Being seen on your mount is enough for Mapzeroth to know your riding rank.
- **A walk that runs along a zone border is one walk.** From Rebel Camp the way south no longer reads as "walk to the Stranglethorn Vale / Duskwood border".

### Fixed
- **"No route found" when there isn't one.** Routing to a quest, a map waypoint or a quick-search pick with the Mapzeroth window docked to a closed map showed nothing when no route was found. It now says so on screen, and so does a trip that stops because it can't find a way on from where you are.
- **City battlemasters, stable masters and trainers.** Several that stand inside a capital (Stormwind's stable master and battlemasters, Ironforge's, and some in Thunder Bluff and Darnassus) were placed on the zone map outside the city walls. They're now inside the city, so routes to them go through the gates.

## 2.5.0

### Added
- **Quick search on a key.** Bind a key under Key Bindings > AddOns > Mapzeroth, or type `/mz find`. A small box comes up: type part of a place's name (`reagent iron` finds the Ironforge Reagent Vendor), pick one with the arrow keys, Tab or the mouse, and press Enter or Route. The trip starts straight away. Escape or the key again closes it. Places in your own zone come first among equal matches.

### Changed
- **Searches leave out the other faction's NPCs.** An inn, trainer or vendor that only serves the other faction no longer comes up when you search, in the quick search or the Mapzeroth window. The window's lists still show them.

### Fixed
- **Quests whose spot is over the zone line.** A quest the game files under one zone but places in the next (A King's Tribute, an Alterac Mountains quest out in Hillsbrad Fields) is now routed to in the zone it is really in, instead of by way of the zone border and back.
- **Walks from northern Hillsbrad.** Standing in Hillsbrad near the Alterac border no longer counts as being in Alterac Mountains, so routes to Southshore and the rest of Hillsbrad no longer go up to the border and back.

## 2.4.1

### Changed
- **Nearest Flight Master is the nearest one on foot or mount.** It no longer picks one past a hearthstone or teleport. If none can be reached without one, it still finds the quickest.
- **Updated for 12.1.7.**

### Fixed
- **Quest routes follow a quest chain.** Hand in a quest and pick up the next one, and the route carries on to it, even when the game takes a moment to show where the new quest is.
- **Quests and waypoints inside a city.** A quest in Ironforge (or another walled city) whose spot the game gives on the zone's map no longer sends you out of the gates and back in to reach it.

## 2.4.0

### Added
- **Distances in yards or metres.** A new setting under Look. It changes the distance in the trip window and, on Retail, the distance under the game's waypoint marker. It starts on metres unless your game is in English outside Europe.
- **Quest routes carry on.** A route to a quest goes on to the quest's next spot by itself when the quest moves on, for example from the area where you gather to the hand-in. Tracking another quest, starting another trip or pressing Stop on the way ends it.

### Changed
- **Daylight UI: the trip window fades with the rest of the UI**, for example while on a flight path, if you've set Daylight to do that. Daylight's flight timer also covers the trip's time left in flight.

### Fixed
- **Translated clients showed the distance in yards but labelled it metres.** It now says yards, or shows real metres if you pick them.

## 2.3.0

### Added
- **A Mapzeroth button on the world map.** It sits in the map's top-left corner, below any other addon's buttons already there. Left-click shows or hides the Mapzeroth window, right-click opens the settings, and it can be hidden in the settings.
- **For addon authors: travel times and arrival.** `MapzerothAPI.TimeTo(points)` gives the travel time in seconds from where you stand to each point, using Mapzeroth's route planner. `MapzerothAPI.RouteTo` takes an `onArrive` function, which is called once when the trip gets there.

### Changed
- **The step you're following stands out on every theme.** On the world map and minimap it's drawn in the theme's accent colour, as Daylight already did, and when the step changes the trip window and its row light up for a moment.

- **Back on your way after a corpse run.** If you were following a route when you died, coming back to life picks it up again, planned from where you are.

- **Fewer repeat questions.** A map waypoint on or next to where you're already going, or on a quest you were just asked about, isn't asked about again, and the same goes the other way round.

### Fixed
- **The corpse run's steps say "Your corpse"** instead of a code name.

## 2.2.1

### Fixed
- **Route markers on OpenMap's map.** Zooming in could flash the route's markers (your destination, portals, your hearthstone) huge over the map for a moment. They now keep their size as you zoom.

## 2.2.0

### Added
- **Route to the quest you follow.** The new setting **Route to the quest you follow** (under Following a route) can ask whether to route you to a quest when you pick it to follow in the quest tracker, or start the route straight away. Off by default.
- **Route back to your corpse.** Turn on **Route back to your corpse** and releasing your spirit starts the walk from the graveyard back to your body. Off by default, and not inside dungeons.

### Fixed
- **Routes show on OpenMap's world map.** With OpenMap installed, the route was hidden under its map. It now draws on top, and carries on across the zones around the one you're looking at.
- **The trip window in combat.** When a trip ends or is stopped mid-fight, the window now says it closes when combat ends, instead of turning invisible while still catching clicks.
- **Settings in combat.** Opening Mapzeroth's settings during a fight now tells you it can't be done in combat.

### Changed
- **Routes planned as a ghost walk.** While you're a ghost, routes leave out flight paths, ships, portals, your hearthstone and mounts.

## 2.1.1

### Added
- **Hide the quest route buttons.** The new setting **Route buttons on quests** (under Following a route) turns off the arrow on each quest in the quest tracker and, on Forever, **Route with Mapzeroth** in Daylight UI's quest menu. Your Quest stays in the list.

### Fixed
- **The panel docks against the map again.** Another window that only happened to be near the map's right edge could push the docked panel off to the side of the screen. Now only other addons' panels that are docked to the map move it along.

## 2.1.0

### Added
- **For addon authors: route to points from your addon.** `MapzerothAPI.RouteTo(points, name, options)` opens Mapzeroth with a route through one or more spots (`{ mapID = 1453, x = 0.45, y = 0.62, name = "Copper Vein" }`, x and y from 0 to 1), visiting several in the quickest order. The player presses Start to begin, or pass `{ start = true }` to start right away. It returns true, or false and the reason. Check `if MapzerothAPI then` first; no dependency needed.

## 2.0.9

### Added
- **Nearest places, grouped.** The list's "Your Nearest Trainers" section is now **Nearest**, in three parts: **Trainers** (class, pet or demon, riding from level 40, weapon, professions), **Vendors** (innkeeper) and **Other** (auction house, bank, stable master for Hunters, flight master). Each routes to the nearest one you can use: your faction's or a neutral one. Hide any of them on the settings page's Picker page, like the other picks. Retail has the innkeeper, stable master and flight master.
- **Route to your quest.** The quest you're following (the one the game's arrow points to) is a pick at the top of the list, after Your Waypoint: Mapzeroth plans the way to it from wherever you are. It can be hidden on the settings page like the other picks.
- **Route to a new waypoint in one click.** When you place a waypoint on the world map, or click a map pin link in chat, Mapzeroth asks whether to route you there; **Route** plans it and starts you off. **Don't Ask Again** turns it off, and the new setting **Offer a route to new map waypoints** turns it back on.
- **Your waypoint clears itself on arrival.** Following a route to the waypoint you set on the map now removes it when you get there (unless you've set a different one meanwhile).
- **Route to any quest from the quest tracker.** Each quest in the game's quest tracker has a small arrow button at the end of its name (beside Spoken's play button, if you use Spoken). Click it and Mapzeroth routes you to that quest's objective, or to its hand-in once it's done, and starts you off. It doesn't change which quest you're following. The arrow brightens when you point at the quest's name.

### Fixed
- Mapzeroth's window no longer sits on top of other addons' panels and side tabs docked beside the map (such as Spoken: Places' Place Story). It now docks to the right of whatever is shown against the map's edge, and moves back when that closes.
- The route behind you could come back on the map and minimap partway along a step, all of it at once. The part you've walked now stays gone, also when you step off the line for a moment.

## 2.0.8

### Added
- **Hide the navigator, keep the route.** On a route, the Mapzeroth window has a **Hide navigator** button. The trip goes on without the step-by-step window, on the map, the minimap and (Forever) the Daylight data text; **Show navigator** brings it back, and **Stop** beside it ends the route. **New setting: Show the navigator when a route starts** (on by default): turn it off to start every route with the window hidden.
- **Pick which stops to visit.** Choosing your TomTom waypoints or a saved route now lists its stops first, all ticked. Untick any you don't want this time (or use All/None), then Route. Your waypoints and the saved route aren't changed.
- **New setting: Drop stops removed from TomTom** (off by default). While you follow a route through your TomTom waypoints, deleting one in TomTom takes it off the route and plans the rest again. Left off, the route keeps it, so you can clear waypoints from your map once you're on your way.
  - When a step has you use your Hearthstone or cast a teleport, its button on your Daylight action bars lights up.
  - A **Mapzeroth** data text (pick it in any Daylight data text slot) shows which step you're on (such as 2/5) and the time left. Hover it for the steps still to come; left-click it to show or hide the window.
  - With the Daylight theme on, light circles the main buttons, and the trip window and the step's row light up briefly when you move on to the next step. Turning off motion in Daylight UI turns these lights off too.
  - With the Daylight theme on, the step you're on is drawn in your Daylight accent colour on the map and minimap (brightened if needed, so it stays easy to see).
- **The step you're on comes alive on the map and minimap.** Its dots or dashes now flow toward where it ends, and a ring slowly pulses there. With Daylight UI's motion turned off, both stay still.
- **The route clears behind you.** On the map and minimap, the step you're on now starts where you are: the dots you've already walked past go, and the ones ahead stay put.

### Changed
- **Tidier settings.** The settings page is now in sections: Planning routes, Following a route, and Appearance.

### Fixed
- Stopping a route in combat no longer causes an error. The trip window fades out at once and closes when combat ends. A route started in combat opens its window once combat ends, and moving the window or changing its scale in combat waits for combat to end too.
- The route could be missing from the world map when you opened it after moving on a step, until you zoomed or changed maps.

## 2.0.7

### Changed
- **Starting a route closes the Mapzeroth window when it's up on its own** (popped out, or opened with the map closed); the navigator follows the trip from there. Open the window again and it shows the route in progress, not the search page. Docked beside the open map, the window still goes when the map does.

## 2.0.6

One download for both games: Mapzeroth now ships a single package for WoW: Forever and Retail, and each game loads only its own data.

### Added
- **Nearest Stable Master** for hunters, under Personally Relevant.
- **Daylight theme:** if you use DaylightUI, Mapzeroth can take on its look (window frames, accent colour and font), and starts in it if you've never picked a theme.

### Fixed
- Harandar: routes from the rootways and The Den's flight master go out through The Den's cave mouths instead of flying through the rock. The Den's inn is inside the cave too.
- A teleport item you swapped on for a route is swapped back off even when the game refuses the first try just after the loading screen (the Blessed Medallion of Karabor could stay on).

## 2.0.5

### Added
- Delve-O-Bot 7001 to the Labyrinth of Kindo'jan, once its upgrade is applied.
- Monks: the class hall's portal to the Peak of Serenity, and the Peak's portals to Stormwind and Orgrimmar (in the Peak's past, with Zidormi).

### Fixed
- An error when a waypoint was set before the world map had been opened since logging in, for example by WaypointUI or TomTom placing waypoints at login.
- Zen Pilgrimage lands on the Peak of Serenity in Kun-Lai Summit until you've done The Dawning Light, and in the class hall after.
- The Cataclysm portals in Stormwind and Orgrimmar are only used from level 30.

## 2.0.4

### Fixed
- Holiday Routes could stay missing for a whole session when the game's calendar was slow to load, or had been moved to another month.
- Portal steps use the portal's own name from the game ("Use Portal to Twilight Highlands", not "Take the portal to Highbank"), in your language: the portal rooms in Stormwind, Orgrimmar, Boralus and Dazar'alor, both Earthshrines, and the portals back from where they go.
- The portals back from Twilight Highlands are only used once you've opened them (Any Portal in a Storm, Muddied Waters); the way in is open to everyone.
- Hyjal's portal to Orgrimmar lands in the portal room, not at the Earthshrine.
- Orgrimmar's portal to Silvermoon City is pointed to where it stands, not at the Jade Forest portal.
- The arrow points to the right portal in both Earthshrines and the Boralus and Dazar'alor portal rooms, and to Tol Barad's portals home, instead of the middle of the room or the camp. Dazar'alor's portal room is reached through the Great Seal's door.
- At a portal you click, the navigator says "Click the portal", not "Walk into the portal".

## 2.0.3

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

## 2.0.2

### Fixed
- Multi-stop routes (and round trips) could use two dungeon teleports, but they share one cooldown: now a trip uses one at most.
- The Abundant Beacon takes you to Loaknit Den in Zul'Aman; routes thought it landed in Harandar.

## 2.0.1

### Added
- **Tricks and Treats of Midnight:** a Hallow's End route through Midnight's 15 candy buckets, with Slayer's Rise for your faction.
- **Holiday Routes skip the candy buckets you've already done this year,** so you can stop partway and pick the route up later.
- Hallow's End routes are drawn in orange on the map, with pumpkin pails for stops.
- **An About page** on the settings page, with the Discord link.

### Changed
- Hallow's End routes only visit the buckets the Tricks and Treats achievements need: Dragonmaw Port, Theramore Isle and Stonetalon Peak are gone.

### Fixed
- Stormwind's Mage Tower: routes out of the portal room now go down the stairwell and out of the tower's door, and the navigator waits until you're at the door.

## 2.0.0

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
