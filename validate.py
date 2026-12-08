"""Validate every catalog entry against its immutable committed payload, offline."""

import json
import re
import subprocess
import sys
from pathlib import Path


def validate(root):
    def git(*args):
        return subprocess.check_output(["git", "-C", str(root), *args], timeout=30)

    def unique(pairs):
        data = {}
        for key, value in pairs:
            if key in data:
                raise ValueError(f"duplicate JSON key: {key}")
            data[key] = value
        return data

    data = json.loads((root / ".github/plugin/marketplace.json").read_text(),
                      object_pairs_hook=unique)
    if data["name"] != "psmfd-copilot" or data["owner"]["name"] != "psmfd":
        raise ValueError("unexpected marketplace identity")
    if not data["plugins"]:
        raise ValueError("empty marketplace")
    names = set()
    for entry in data["plugins"]:
        name = entry["name"]
        if not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", name) or name in names:
            raise ValueError("invalid or duplicate plugin name")
        names.add(name)
        source = entry["source"]
        path = f"plugins/{name}"
        if (source.get("source") != "github"
                or source.get("repo") != "psmfd/copilot-marketplace"
                or source.get("path") != path
                or not re.fullmatch(r"[0-9a-f]{40}", source.get("sha", ""))):
            raise ValueError(f"invalid pinned source for {name}")
        sha = source["sha"]
        if (root / "plugins").is_symlink() or (root / path).is_symlink():
            raise ValueError("package directories must not be symlinks")
        subprocess.run(["git", "-C", str(root), "merge-base", "--is-ancestor", sha, "HEAD"],
                       check=True, timeout=30)
        pinned = json.loads(git("show", f"{sha}:{path}/plugin.json"), object_pairs_hook=unique)
        if pinned["name"] != name or pinned["version"] != entry["version"]:
            raise ValueError(f"pinned payload/version mismatch: {name}")
        # Each publication includes precisely the active payload at its pinned revision.
        files = git("ls-tree", "-r", "-z", sha, "--", path).split(b"\0")
        expected = set()
        for item in filter(None, files):
            metadata, filename = item.split(b"\t", 1)
            mode, kind, blob = metadata.split()
            if kind != b"blob" or mode not in (b"100644", b"100755"):
                raise ValueError("payload contains a symlink or unsupported Git object")
            relative = filename.decode("utf-8")
            expected.add(relative)
            local = root / relative
            if local.is_symlink() or not local.is_file():
                raise ValueError(f"missing or unsafe payload: {relative}")
            if local.read_bytes() != git("cat-file", "blob", blob.decode()):
                raise ValueError(f"payload differs from pin: {relative}")
            if bool(local.stat().st_mode & 0o111) != (mode == b"100755"):
                raise ValueError(f"payload mode differs from pin: {relative}")
        actual = {str(p.relative_to(root)) for p in (root / path).rglob("*")
                  if p.is_file() or p.is_symlink()}
        if expected != actual:
            raise ValueError(f"unexpected payload files: {name}")
    packages = {p.name for p in (root / "plugins").iterdir()}
    if packages != names:
        raise ValueError("catalog and package directories differ")
    print(f"PASS: {len(names)} independently pinned package(s)")


if __name__ == "__main__":
    try:
        validate(Path(__file__).resolve().parent)
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
