"""Restore the exact offline model weights for a source checkout from its released ZIP."""
import argparse
import hashlib
from pathlib import Path
import shutil
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
RELEASE = "https://github.com/Dualqwq/Music-Practice-Partner/releases/download/v1.10.0/Music-Practice-Partner-Windows-x64.zip"


def digest(file):
    value = hashlib.sha256()
    with file.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(block)
    return value.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Use an already downloaded Windows release ZIP")
    args = parser.parse_args()
    target = ROOT / "assets" / "models"
    target.mkdir(parents=True, exist_ok=True)
    missing = {}
    for line in (ROOT / "tool/model-sha256.txt").read_text(encoding="ascii").splitlines():
        expected, name = line.split()
        if not (target / name).is_file() or digest(target / name) != expected:
            missing[name] = expected
    if not missing:
        print("All model hashes match.")
        return
    with tempfile.TemporaryDirectory(dir=target) as tmp:
        temp = Path(tmp)
        archive = args.archive
        if archive is None:
            archive = temp / "release.zip"
            with urllib.request.urlopen(RELEASE, timeout=90) as response, archive.open("wb") as out:
                shutil.copyfileobj(response, out)
        with zipfile.ZipFile(archive) as z:
            members = {name.replace("\\", "/"): name for name in z.namelist()}
            for name, expected in missing.items():
                member = members[f"data/flutter_assets/assets/models/{name}"]
                with z.open(member) as src, (temp / name).open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                if digest(temp / name) != expected:
                    raise ValueError(f"Wrong model digest: {name}")
            for name in missing:
                (temp / name).replace(target / name)
    print(f"Restored and verified {len(missing)} models.")


if __name__ == "__main__":
    main()
