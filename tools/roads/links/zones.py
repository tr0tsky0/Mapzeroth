"""Hand-drawn road links for zones whose terrain roads miss a way (a bridge or path that is a model, not painted).

Workflow for one zone (the background is the client's own minimap, so art/ and editors/ stay out of git):
    python tools/roads/links/make_editor.py <name>   # editors/editor_<name>.html: the minimap with today's roads
    (draw the missing links in the editor; Claude reads them from the page into <name>.json)
    python tools/roads/gen_roads.py                  # Roads.lua, with each <name>.json joined to its continent's roads

Lines are pixels on the editor's picture: the zone's minimap tiles from `tiles` (x0, y0, x1, y1, inclusive) at `px`
pixels a tile. gen_roads turns them into world yards and snaps each line's ends onto the nearest road (SNAP_YD).
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
EDITORS = os.path.join(HERE, "editors")
TILE = 533.3333333

# name -> zone
ZONES = {
    "zephras": {"title": "Zephras Isle", "wdt": 7198644, "instance": 2991, "ui_map": 2521,
                "tiles": (25, 22, 33, 29), "px": 192},
    "dun_morogh": {"title": "Dun Morogh", "wdt": 775971, "instance": 0, "ui_map": 1426,
                   "tiles": (31, 40, 36, 44), "px": 192},
    # The valley road east from Aerie Peak (Quel'Danil, Skulk Rock, Seradane) isn't painted as road on the terrain.
    "hinterlands": {"title": "The Hinterlands", "wdt": 775971, "instance": 0, "ui_map": 1425,
                    "tiles": (34, 29, 42, 34), "px": 192},
    # Roads painted with no road texture of its own (to Hammerfall, among others).
    "arathi": {"title": "Arathi Highlands", "wdt": 775971, "instance": 0, "ui_map": 1417,
               "tiles": (33, 32, 40, 36), "px": 192},
    # Roads painted in the same textures as the ground around them (no road texture to add; checked 2026-11-19).
    "epl": {"title": "Eastern Plaguelands", "wdt": 775971, "instance": 0, "ui_map": 1423,
            "tiles": (36, 25, 44, 30), "px": 192},
    "wpl": {"title": "Western Plaguelands", "wdt": 775971, "instance": 0, "ui_map": 1422,
            "tiles": (31, 25, 39, 31), "px": 160},
    "stonetalon": {"title": "Stonetalon Mountains", "wdt": 782779, "instance": 1, "ui_map": 1442,
                   "tiles": (25, 26, 35, 32), "px": 160},
    "needles": {"title": "Thousand Needles", "wdt": 782779, "instance": 1, "ui_map": 1441,
                "tiles": (32, 39, 41, 44), "px": 192},
    # The road south of Lake Everstill and east to Stonewatch is painted in the ground textures (checked 2026-11-20).
    "redridge": {"title": "Redridge Mountains", "wdt": 775971, "instance": 0, "ui_map": 1433,
                 "tiles": (35, 48, 39, 50), "px": 192},
    "silithus": {"title": "Silithus", "wdt": 782779, "instance": 1, "ui_map": 1451,
                 "tiles": (27, 43, 33, 47), "px": 192},
    # The path up to Thorium Point from the west (entrance near 25, 35, east then north) isn't painted as road, and
    # the blocked map cuts it (2026-12-09).
    "searing_gorge": {"title": "Searing Gorge", "wdt": 775971, "instance": 0, "ui_map": 1427,
                      "tiles": (33, 43, 34, 44), "px": 384},
    # Auberdine's piers (one WMO, "auberdine", out over deep water) aren't painted ground: traced from the minimap.
    "darkshore": {"title": "Darkshore", "wdt": 782779, "instance": 1, "ui_map": 1439,
                  "tiles": (26, 16, 38, 24), "px": 160},
}

SNAP_YD = 25            # a drawn line's end this near a road joins it there


def px_to_world(zone, x, y):
    """Editor pixel -> world (X north, Y west), as Roads.lua has them."""
    tx0, ty0 = zone["tiles"][:2]
    p = zone["px"]
    return 32 * TILE - (ty0 + y / p) * TILE, 32 * TILE - (tx0 + x / p) * TILE


def world_to_px(zone, wx, wy):
    tx0, ty0 = zone["tiles"][:2]
    p = zone["px"]
    return ((32 * TILE - wy) / TILE - tx0) * p, ((32 * TILE - wx) / TILE - ty0) * p


def lines_path(name):
    return os.path.join(HERE, name + ".json")


# Big water a walk swims rather than runs across (RoadNet.WATER, RoadNet.SWIM): each line in <name>_water.json is a
# shore drawn round, closed back to its start (make_editor.py <name> --water).
def water_path(name):
    return os.path.join(HERE, name + "_water.json")


# Roads to remove: each line in <name>_drop.json is a shape drawn round road the terrain gives wrongly (a riverbank
# painted like road), closed or not (it's closed back to its start); gen_roads drops every stretch of road inside one
# (make_editor.py <name> --drop).
def drop_path(name):
    return os.path.join(HERE, name + "_drop.json")
