"""tools/package.py -- builds the release zip of the rebuild, as the addon "Mapzeroth", for both games at once.

    python tools/package.py --forever 2.0.0 --nav          (Forever's zip)
    python tools/package.py --modern 2.7.0                 (Retail's zip)
    python tools/package.py --forever 1.0.0 --modern 2.0.6 (both games in one zip, as before 2026-12-16)

Since Forever 2.0.0 / Retail 2.7.0 (2026-12-16) each game ships its own zip: Forever's ground data is ~75 MB that
Retail never loads (and its .tocs, Interface 16001, would show in Retail's AddOns list as out of date). Shaun's call.

The zip holds one folder, Mapzeroth/, with two .toc files, one per game, each listing only its own game's files:

- Mapzeroth_Forever.toc: `## Interface: 16001`, Forever's data (the WoW: Forever client loads `_Forever` and
  ignores `_Mainline`, checked at launch 2026-11-04);
- Mapzeroth_Mainline.toc: `## Interface: 120107`, Modern's data (Retail).

Each is made from that game's development .toc (Mapzeroth-Dev_Forever.toc, Mapzeroth-Dev_Mainline.toc): its
`## Interface` and file list, with `## Title: Mapzeroth`, that game's notes and version, and the development comments
dropped. The zip's files are the union of the two lists plus Media/*.tga; nothing else gets in (no tests, tools, docs).

`## SavedVariables` is kept as the dev .toc has it: MapzerothRebuildDB, decided 2026-09-24 for every release (the old
addon's MapzerothDB holds little worth carrying over, so players start fresh). It holds settings, found flight points
and hearth binds: renaming it would wipe them.

Checks before writing: every listed file exists, each .toc lists its own game's data, and neither lists the other
game's (the data files carry no guard of their own: the .toc is the only thing keeping a game's data out of the other
client). The zip goes to dist/ (ignored by git) as Mapzeroth-forever-<forever>.zip, Mapzeroth-retail-<modern>.zip, or
Mapzeroth-<modern>-forever-<forever>.zip for both.

Ground routing data (Forever only, Stage 3 of the navmesh routing spec): with --nav, the zip also holds one
LoadOnDemand addon per continent, Mapzeroth_Nav<Continent>/ (NAV_ADDONS), and one more for each Offroading level
(Mapzeroth_Nav<Continent>Rough0, Rough1 and Rough2, tools/navsim/pack.py and roughpack.py), made from the generated
navdata/Mapzeroth-Dev_Nav<Continent>/ (python tools/navsim/pack.py): its data files as they are, its .toc renamed
with `## Title: Mapzeroth ground data: <Continent>` and `## Dependencies: Mapzeroth`. NavGround.lua finds them by
its own folder's name plus `_Nav<Continent>`, so the dev and release copies each load their own. They aren't in git
(navdata/ is ignored), so rebuild them from the commit being packaged; ## Version is the data's own hash.

Versions and tags: each game is tagged on its own, `forever-<version>` and `modern-<version>`, on the commit that was
packaged; a release tags only the games whose version went up. Before the 2026-11-04 dual package the tags were bare
versions, so LEGACY_TAGS names each game's last one. A game's version must go up whenever any file its .toc lists
(or Media/) differs from its last tag, shared engine files included; the packager refuses otherwise, and prints the
tags to make. Uncommitted changes to shipped files are refused too, so the tag matches what was packaged. --rebuild
packages a game again at the version already tagged, when none of its shipped files changed since that tag (a zip
lost, or split out of a combined one); it makes no new tag.
"""
import argparse
import pathlib
import re
import subprocess
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
NAME = "Mapzeroth"
RULESETS = {
    "forever": {
        "folder": "Forever",
        "suffix": "Forever",
        "notes": "Plans the quickest way anywhere in WoW Forever: flights, boats, portals, hearthstones and your own spells.",
    },
    "modern": {
        "folder": "Modern",
        "suffix": "Mainline",
        "notes": "Plans the quickest way anywhere in Azeroth: portals, flying, hearthstones, toys and your own spells.",
    },
}
ASSETS = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT / "Media").glob("*.tga"))            # shipped as they are: pictures the Lua names, which the .toc does not list
UNLISTED = ["Bindings.xml"]                                                                         # read by the client from the folder by itself: the .toc does not list it
LEGACY_TAGS = {"forever": "0.8.2", "modern": "2.0.5"}                                               # each game's last release before per-game tags
# The road router's data (RoadNet.lua): unread once the ground router answers for Forever's walks (NavGround:Covers),
# so a Forever release, which ships the ground router (--nav), leaves it out: about 3.4 MB of Lua memory (2026-12-15).
# The dev .toc keeps it for the road-router tests and tools/dump_geometry.py.
ROAD_DATA = {"Data\\Forever\\Blocked.lua", "Data\\Forever\\Drops.lua", "Data\\Forever\\Roads.lua",
             "Data\\Forever\\CityPaths.lua"}
NAV_ADDONS = {"EasternKingdoms": "Eastern Kingdoms", "Kalimdor": "Kalimdor", "ZephrasIsle": "Zephras Isle"}   # --nav: folder suffix -> title
ROUGH_LEVELS = {"Rough0": "any climbing", "Rough1": "less climbing", "Rough2": "least climbing"}      # the Offroading setting's Any, Some and Little, an addon each per continent
NAV_SOURCE = ROOT / "navdata"


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, text=True)


def last_tag(ruleset):
    """(tag, version) of this game's latest release."""
    tags = git("tag", "-l", f"{ruleset}-*", "--sort=-v:refname").stdout.split()
    if tags:
        return tags[0], tags[0][len(ruleset) + 1:]
    return LEGACY_TAGS[ruleset], LEGACY_TAGS[ruleset]


def check_version(ruleset, version, paths, problems):
    """Refuses a changed game whose version didn't go up; returns the tag to make, or None if the game is unchanged."""
    tag, last = last_tag(ruleset)
    changed = git("diff", "--name-only", tag, "HEAD", "--", *paths).stdout.split()
    if version == last:
        if changed:
            problems.append(f"{ruleset}: {len(changed)} shipped file(s) changed since {tag} but --{ruleset} is still {version}"
                            f" (e.g. {', '.join(changed[:3])})")
        return None
    if git("rev-parse", "-q", "--verify", f"refs/tags/{ruleset}-{version}").returncode == 0:
        problems.append(f"{ruleset}: tag {ruleset}-{version} already exists")
    if not changed:
        print(f"note: {ruleset} {version} has no shipped changes since {tag}")
    return f"{ruleset}-{version}"


def dev_toc(ruleset):
    return ROOT / f"Mapzeroth-Dev_{RULESETS[ruleset]['suffix']}.toc"


def read_dev_toc(ruleset):
    header, files = {}, []
    for line in dev_toc(ruleset).read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("## "):
            key, _, value = line[3:].partition(":")
            header[key.strip()] = value.strip()
        elif line and not line.startswith("#"):
            files.append(line)
    return header, files


def build_toc(ruleset, version, header, files, problems):
    """One game's .toc lines and the files it lists; problems found are appended to `problems`."""
    rules = RULESETS[ruleset]
    own = f"Data\\{rules['folder']}\\"
    others = [f"Data\\{r['folder']}\\" for k, r in RULESETS.items() if k != ruleset]
    shipped = files
    toc_name = dev_toc(ruleset).name

    for f in shipped:
        if not (ROOT / f.replace("\\", "/")).is_file():
            problems.append(f"{toc_name} lists a missing file: {f}")
        elif any(f.startswith(o) for o in others):
            problems.append(f"{toc_name} lists the other game's data: {f}")
    if not any(f.startswith(own) for f in shipped):
        problems.append(f"{toc_name} lists no {own} files")
    if not header.get("Interface"):
        problems.append(f"{toc_name} has no ## Interface")

    toc = [
        f"## Interface: {header.get('Interface', '')}",
        f"## Title: {NAME}",
        f"## Notes: {rules['notes']}",
        f"## Author: {header.get('Author', '')}",
        f"## Version: {version}",
        f"## IconTexture: Interface\\AddOns\\{NAME}\\Media\\Logo",                   # the release folder's name, not the dev .toc's
    ]
    for key in ("Category", "SavedVariables", "SavedVariablesPerCharacter", "OptionalDeps", "Dependencies"):
        if key in header:
            toc.append(f"## {key}: {header[key]}")
    toc.append("")
    toc += shipped
    return toc, shipped


def nav_addons(problems):
    """[(release folder, toc text, [(source path, name in folder)])] for --nav, from navdata/."""
    out = []
    addons = {}
    for suffix, title in NAV_ADDONS.items():
        addons[suffix] = title
        for level, words in ROUGH_LEVELS.items():
            addons[suffix + level] = f"{title} ({words})"
            base = NAV_SOURCE / f"Mapzeroth-Dev_Nav{suffix}" / "Nav1.lua"
            rough = NAV_SOURCE / f"Mapzeroth-Dev_Nav{suffix}{level}" / "Nav1.lua"
            if base.is_file() and rough.is_file():      # made for this ground data, or NavGround.lua won't use it
                made = re.search(r'N\.base = "(\w+)"', rough.read_text(encoding="latin-1"))
                have = re.search(r'N\.hash = "(\w+)"', base.read_text(encoding="latin-1"))
                if not (made and have and made.group(1) == have.group(1)):
                    problems.append(f"{title} {level} was made for other ground data: run tools/navsim/roughpack.py")
    for suffix, title in addons.items():
        src = NAV_SOURCE / f"Mapzeroth-Dev_Nav{suffix}"
        toc = src / f"Mapzeroth-Dev_Nav{suffix}.toc"
        if not toc.is_file():
            problems.append(f"no ground data for {title}: run tools/navsim/pack.py, then roughpack.py ({toc} missing)")
            continue
        header, files = {}, []
        for line in toc.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line.startswith("## "):
                key, _, value = line[3:].partition(":")
                header[key.strip()] = value.strip()
            elif line and not line.startswith("#"):
                files.append(line)
        missing = [f for f in files if not (src / f).is_file()]
        problems += [f"{toc.name} lists a missing file: {f}" for f in missing]
        lines = [
            f"## Interface: {header.get('Interface', '')}",
            f"## Title: {NAME} ground data: {title}",
            f"## Notes: {header.get('Notes', '')}",
            f"## Author: {header.get('Author', '')}",
            f"## Version: {header.get('Version', '')}",
            "## LoadOnDemand: 1",
            f"## Dependencies: {NAME}",
            "",
        ] + files
        out.append((f"{NAME}_Nav{suffix}", "\r\n".join(lines) + "\r\n", [(src / f, f) for f in files]))
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--forever", metavar="VERSION", help="Mapzeroth_Forever.toc's ## Version; left out, a Retail-only package")
    parser.add_argument("--modern", metavar="VERSION", help="Mapzeroth_Mainline.toc's ## Version; left out, a Forever-only package (no Mainline toc)")
    parser.add_argument("--rebuild", action="store_true", help="package a game at its already-tagged version (unchanged since the tag); no new tag")
    parser.add_argument("--out", default=str(ROOT / "dist"), help="where the zip goes (default: dist/)")
    parser.add_argument("--nav", action="store_true", help="also ship the ground routing data addons (Forever)")
    args = parser.parse_args()
    if not (args.forever or args.modern):
        parser.error("give --forever, --modern or both")
    if args.nav and not args.forever:
        parser.error("--nav is Forever's ground data: it needs --forever")
    versions = {"forever": args.forever, "modern": args.modern}

    problems, tocs, union, new_tags = [], {}, [], []
    for ruleset in RULESETS:
        if versions[ruleset] is None:
            continue
        header, files = read_dev_toc(ruleset)
        if ruleset == "forever":
            if not args.nav:
                problems.append("a Forever release ships the ground router: add --nav")
            files = [f for f in files if f not in ROAD_DATA]
        toc, shipped = build_toc(ruleset, versions[ruleset], header, files, problems)
        tocs[ruleset] = toc
        union += [f for f in shipped if f not in union]
        paths = [f.replace("\\", "/") for f in shipped] + ["Media"] + UNLISTED
        tag = check_version(ruleset, versions[ruleset], paths, problems)
        if tag:
            new_tags.append(tag)
    problems += [f"asset missing: {a}" for a in ASSETS + UNLISTED if not (ROOT / a).is_file()]
    dirty = git("status", "--porcelain", "--", *[f.replace("\\", "/") for f in union], "Media", *UNLISTED).stdout.splitlines()
    problems += [f"uncommitted: {line[3:]}" for line in dirty]
    if not new_tags and not args.rebuild:
        problems.append("no version went up: nothing to release (--rebuild to package a tagged version again)")
    navs = nav_addons(problems) if args.nav else []
    if problems:
        sys.exit("not packaged:\n  " + "\n  ".join(problems))

    out_dir = pathlib.Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    if args.forever and args.modern:
        zip_name = f"{NAME}-{args.modern}-forever-{args.forever}.zip"
    elif args.forever:
        zip_name = f"{NAME}-forever-{args.forever}.zip"
    else:
        zip_name = f"{NAME}-retail-{args.modern}.zip"
    zip_path = out_dir / zip_name
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
        for ruleset, toc in tocs.items():
            z.writestr(f"{NAME}/{NAME}_{RULESETS[ruleset]['suffix']}.toc", "\r\n".join(toc) + "\r\n")
        for f in union:
            z.write(ROOT / f.replace("\\", "/"), f"{NAME}/{f.replace(chr(92), '/')}")
        for a in ASSETS + UNLISTED:
            z.write(ROOT / a, f"{NAME}/{a}")
        for folder, toc_text, files in navs:
            z.writestr(f"{folder}/{folder}.toc", toc_text)
            for path, name in files:
                z.write(path, f"{folder}/{name}")

    size = zip_path.stat().st_size
    print(f"wrote {zip_path} ({len(union) + len(tocs) + len(ASSETS) + len(UNLISTED)} files, {size / 1024:.0f} KB)")
    for ruleset, rules in RULESETS.items():
        if ruleset not in tocs:
            continue
        print(f"  {NAME}_{rules['suffix']}.toc: {NAME} {versions[ruleset]}, {tocs[ruleset][0][3:]}")
    head = git("rev-parse", "--short", "HEAD").stdout.strip()
    if new_tags:
        print(f"tag {head} with: " + ", ".join(new_tags))
    else:
        print(f"no new tags: {head} repackages the tagged version(s)")


if __name__ == "__main__":
    main()
