"""Writes tools/poi_source/vendors.tsv (plain vendors, for Nearest Vendor) and trade_suppliers.tsv (Nearest Trade
Supplies) from wowhead_vendors.tsv: Wowhead's Forever vendors, each with its title and its spot on the world-map tool's
canvas (saved 2026-12-31 from the world-map data file and the vendor lists, so neither needs loading again). Then run
gen_pois.py and dump_geometry.py.

    python tools/gen_vendors.py

Left out: vendors with no title (quest givers and the like among them), holiday and fair stalls, travelling ones, and
the officers' quartermasters (only for players of a PvP rank). A plain vendor within NEAR yards of somewhere that buys
too (a repairer, reagent vendor, innkeeper or trade supplier of the same side) adds nothing: only the first is kept.
"""
import collections
import math
import pathlib
import re

import convert_worldmap as wm

SRC = pathlib.Path(__file__).resolve().parent / "poi_source"
NEAR = 25
YARDS = 533.33333 / 512              # a canvas pixel
SIDES = {"0": "", "1": "Alliance", "2": "Horde"}
SKIP = re.compile(r"Darkmoon|Smokywood|Hallow's End|Holiday|Extravaganza|Travel|Free ?[Ww]heeling|Morale Officer|"
                  r"(Armor|Weapons|Accessories|Mount) Quartermaster")
TRADE = re.compile(r"(Tailoring|Leatherworking|Alchemy|Herbalism|Engineering|Blacksmithing|Smithing|Mining|Enchanting|"
                   r"Cooking|Fishing|Trade|Fisherman|Tackle).*(Suppl|Goods|Recipes|Bait)|^Tradesman|^Tradeswoman|"
                   r"Superior Tradesman|^Bait and Tackle|Fish Merchant & Supplies|Reagents and Herbs")


def npc_ids(name):
    return {line.split("\t")[0] for line in (SRC / name).read_text(encoding="utf-8").splitlines() if line.strip()}


def main():
    rows = [line.split("\t") for line in (SRC / "wowhead_vendors.tsv").read_text(encoding="utf-8").splitlines()
            if line and not line.startswith("#")]
    known = npc_ids("repairers.tsv") | npc_ids("reagent_vendors.tsv") | npc_ids("innkeepers.tsv")
    buys, plain, trade = [], [], []
    count = collections.Counter()
    for npc, x, y, side, title in rows:
        spot = (float(x), float(y), side)
        is_trade = bool(TRADE.search(title)) and not SKIP.search(title)
        if is_trade:
            trade.append((npc, spot, title))
        if npc in known or is_trade:
            buys.append(spot)
        elif not title:
            count["no title"] += 1
        elif SKIP.search(title):
            count["seasonal, travelling or for PvP ranks"] += 1
        else:
            plain.append((npc, spot, title))
    kept = []
    for npc, spot, title in plain:
        if any(o[2] in ("0", spot[2]) and math.dist(o[:2], spot[:2]) * YARDS <= NEAR for o in buys):
            count["beside another that buys"] += 1
            continue
        buys.append(spot)
        kept.append((npc, spot, title))

    for name, found in (("vendors.tsv", kept), ("trade_suppliers.tsv", trade)):
        out = []
        for npc, (x, y, side), title in found:
            r = wm.convert(x, y)
            if r[1] is None:
                count["off the maps"] += 1
                continue
            out.append(f"{npc}\tnpc {npc}\t{title}\t{r[1]}\t{r[6]}\t{r[4]:.1f},{r[5]:.1f}\t\t{SIDES[side]}")
        (SRC / name).write_text("\n".join(out) + "\n", encoding="utf-8", newline="\n")
        print(f"{name}: {len(out)}")
    for why, n in count.items():
        print(f"  left out, {why}: {n}")


if __name__ == "__main__":
    main()
