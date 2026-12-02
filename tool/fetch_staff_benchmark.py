"""Fetch ten fixed public *images* and create a separate MusicXML answer key.

Run from the project root. The Flutter recognizer is given only each original
PNG. The answer files and the sampling manifest stay outside the app bundle.
"""

from fractions import Fraction
from hashlib import sha1, sha256
from pathlib import Path, PurePosixPath
import json
import math
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

REPO = "lorddev/fiddle-tunes"
COMMIT = "2c2f188cb84198667dd7e8c37cf3229532ee4c77"
SEED = "xianzhun-omr-20261127/"
OUTPUT = Path(".work/public-staff")
SEMITONES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "XianZhun-benchmark"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read()


def download(path, blob, dest):
    def checksum(data):
        return sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()

    if dest.is_file() and checksum(dest.read_bytes()) == blob:
        return
    url = (
        f"https://raw.githubusercontent.com/{REPO}/{COMMIT}/{urllib.parse.quote(path)}"
    )
    data = fetch(url)
    if checksum(data) != blob:
        raise ValueError(f"Unexpected upstream content for {path}")
    dest.write_bytes(data)


def written_pitch(note):
    pitch = note.find("pitch")
    if pitch is None:
        return None
    alter = int(pitch.findtext("alter", "0"))
    name = pitch.findtext("step")
    octave = int(pitch.findtext("octave"))
    accidental = "#" * max(0, alter) + "b" * max(0, -alter)
    midi = (octave + 1) * 12 + SEMITONES[name] + alter
    return midi, name + accidental + str(octave)


def xml_page(path):
    """Written bars in their published order; repeats do not add paper bars."""
    parts = ET.parse(path).findall("part")
    if len(parts) != 1:
        raise ValueError("Expected one fiddle part in this archive")
    divisions = None
    measures = []
    grace_count = 0
    for measure in parts[0].findall("measure"):
        if measures and measure.find("print[@new-page='yes']") is not None:
            break
        beat = Fraction(0)
        onset = beat
        attacks = {}
        grace_group = []
        grace_at = {}
        for item in measure:
            if item.tag == "attributes":
                value = item.findtext("divisions")
                if value:
                    divisions = int(value)
                continue
            if item.tag not in ("backup", "forward", "note"):
                continue
            named_pitch = written_pitch(item)
            if item.tag == "note" and item.find("grace") is not None:
                if named_pitch is None:
                    raise ValueError("Unexpected unpitched grace")
                grace_count += 1
                grace_group.append(named_pitch[1])
                continue
            duration = Fraction(int(item.findtext("duration")), divisions)
            if item.tag == "backup":
                beat -= duration
                continue
            if item.tag == "forward":
                beat += duration
                continue
            if item.find("chord") is None:
                onset = beat
                beat += duration
            attack = attacks.setdefault(onset, ([], duration))
            if grace_group:
                grace_at[onset] = "{" + " ".join(grace_group) + "}"
                grace_group.clear()
            if attack[1] != duration:
                raise ValueError(
                    "Unequal durations at a shared onset need an independent voice"
                )
            if named_pitch:
                attack[0].append(named_pitch)
            elif item.find("rest") is None:
                raise ValueError("Unexpected unpitched note")
        if grace_group:
            raise ValueError("Trailing grace group needs an explicit host")
        measures.append(
            [
                f"{math.floor(onset * 960 + Fraction(1, 2))}/"
                f"{grace_at.get(onset, '')}{'+'.join(name for _, name in sorted(pitches))}/"
                f"{math.floor(duration * 960 + Fraction(1, 2))}"
                for onset, (pitches, duration) in sorted(attacks.items())
            ]
        )
    return measures, grace_count


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    tree_path = OUTPUT / "tree.json"
    if not tree_path.is_file():
        tree_path.write_bytes(
            fetch(f"https://api.github.com/repos/{REPO}/git/trees/{COMMIT}?recursive=1")
        )
    tree = json.loads(tree_path.read_text(encoding="utf-8-sig"))
    if tree["sha"] != COMMIT or tree.get("truncated"):
        raise ValueError("Incomplete or unexpected catalog")
    blobs = {
        item["path"]: item["sha"] for item in tree["tree"] if item["type"] == "blob"
    }
    candidates = [p for p in blobs if p.endswith(".musicxml")]
    chosen = sorted(candidates, key=lambda p: sha256((SEED + p).encode()).digest())[:10]
    manifest = []
    for index, xml in enumerate(chosen, 1):
        path = PurePosixPath(xml)
        pair = str(path.with_name(path.stem + "-1.png"))
        if pair not in blobs:
            pngs = sorted(
                p
                for p in blobs
                if PurePosixPath(p).parent == path.parent and p.endswith(".png")
            )
            pair = pngs[0]
        key = f"public{index:02}"
        download(pair, blobs[pair], OUTPUT / (key + ".png"))
        xml_path = OUTPUT / (key + ".musicxml")
        download(xml, blobs[xml], xml_path)
        measures, grace = xml_page(xml_path)
        (OUTPUT / (key + ".json")).write_text(json.dumps(measures), encoding="utf-8")
        manifest.append(
            dict(
                id=key,
                name=path.stem,
                image=pair,
                reference=xml,
                imageBlob=blobs[pair],
                referenceBlob=blobs[xml],
                bars=len(measures),
                events=sum(map(len, measures)),
                graces=grace,
            )
        )
        print(key, path.stem, len(measures), sum(map(len, measures)), flush=True)
    (OUTPUT / "manifest.json").write_text(
        json.dumps(
            dict(
                repository=REPO,
                commit=COMMIT,
                seed=SEED,
                candidates=len(candidates),
                samples=manifest,
            ),
            indent=2,
        ),
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
