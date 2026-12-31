"""The committed sample of ground data: Zephras Isle, the smallest continent, for test_navground in a checkout without
navdata/ (git-ignored, rebuilt by tools/navsim/pack.py). The harness unpacks it to a temporary folder when a test asks
for the island and navdata/ hasn't got it.

    python tests/navsample.py          # write it again from navdata/ (after a change to what pack.py writes)
"""
import atexit
import io
import pathlib
import shutil
import tarfile
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
SAMPLE = ROOT / "tests" / "navsample.tar.xz"
FOLDER = "Mapzeroth-Dev_NavZephrasIsle"
_unpacked = {}


def write():
    source = ROOT / "navdata" / FOLDER
    with tarfile.open(SAMPLE, "w:xz", preset=9) as tar:
        for path in sorted(source.iterdir()):
            data = path.read_bytes()
            info = tarfile.TarInfo(f"{FOLDER}/{path.name}")      # no dates or owners: the same data, the same file
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
    print(f"{SAMPLE.name}: {SAMPLE.stat().st_size:,} bytes")


def folder(name):
    """Where a data addon's folder is, with a closing slash: navdata/'s, else the sample's, else None."""
    real = ROOT / "navdata" / name
    if (real / "NavDone.lua").is_file():
        return real.as_posix() + "/"
    if name != FOLDER or not SAMPLE.is_file():
        return None
    if name not in _unpacked:
        temp = tempfile.mkdtemp(prefix="mapzeroth-navsample-")
        atexit.register(shutil.rmtree, temp, ignore_errors=True)
        with tarfile.open(SAMPLE) as tar:
            tar.extractall(temp, filter="data")
        _unpacked[name] = pathlib.Path(temp, name).as_posix() + "/"
    return _unpacked[name]


if __name__ == "__main__":
    write()
