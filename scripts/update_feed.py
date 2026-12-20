"""Build the static Shurongo update manifest. Package URLs and keys belong to the app."""
import argparse
import json
from pathlib import Path
import re

TAG = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-beta\.([1-9][0-9]*))?")


def version(tag):
    match = TAG.fullmatch(tag)
    if not match or len(tag) > 64:
        raise ValueError("Invalid Shurongo release tag")
    parts = tuple(int(n or 0) for n in match.groups())
    if max(parts) > 2**63-1:
        raise ValueError("Version component too large")
    return parts


def build(tag, notes, archive=None, previous=None):
    current = version(tag)
    if tag[1:] not in notes:
        raise ValueError("Release notes do not match the package")
    # Keep only the human-facing highlights, never installation instructions.
    highlights = re.split(r"(?m)^## What[’']s new\s*$", notes, maxsplit=1)
    text = re.split(r"(?m)^## ", highlights[-1], maxsplit=1)[0].strip()
    entry = {"tag": tag, "notes": text}
    if archive is not None:
        if archive.name != f"Shurongo-{tag[1:]}-macOS-universal.zip":
            raise ValueError("Unexpected archive name")
        entry["bytes"] = archive.stat().st_size
    channels = {}
    if previous is not None and previous.exists():
        old = json.loads(previous.read_text())
        if old["schema"] != 1 or not 1 <= len(old["releases"]) <= 2:
            raise ValueError("Invalid previous feed")
        for record in old["releases"]:
            prior = version(record["tag"])
            channel = bool(prior[-1])
            if channel in channels or (channel == bool(current[-1]) and prior > current):
                raise ValueError("Duplicate channel or release regression")
            channels[channel] = record
    channels[bool(current[-1])] = entry
    releases = []
    for channel in sorted(channels):
        record = channels[channel]
        if len(record["notes"].encode()) > 32000:
            raise ValueError("Release highlights exceed 32 KB")
        clean = {"tag": record["tag"], "notes": record["notes"]}
        if "bytes" in record:
            size = record["bytes"]
            if type(size) is not int or not 0 < size <= 512 * 1024 * 1024:
                raise ValueError("Unsupported archive size")
            clean["bytes"] = size
        releases.append(clean)
    data = json.dumps({"schema": 1, "releases": releases}, ensure_ascii=False, indent=2) + "\n"
    if len(data.encode()) > 128 * 1024:
        raise ValueError("Update feed exceeds 128 KB")
    return data


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("tag")
    parser.add_argument("output", type=Path)
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--previous", type=Path)
    args = parser.parse_args()
    args.output.write_text(build(args.tag, Path("BETA.md").read_text(), args.archive, args.previous))
