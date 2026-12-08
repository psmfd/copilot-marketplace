"""Check a subagent verdict and aggregate parent-observed review results."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys


LANES = ("code-review-expert", "security-review-expert", "linter")
REVIEW = re.compile(r"\*\*Verdict:\*\* (PASS|PASS_WITH_WARNINGS|NEEDS_CHANGES|UNABLE_TO_REVIEW)")
RESEARCH = re.compile(r"AGENT-VERDICT: (COMPLETE|PARTIAL|BLOCKED)")
FENCE = re.compile(r" {0,3}(`{3,}|~{3,})(.*)")
RAW_HTML = re.compile(r" {0,3}<(?:[!?]|/?[A-Za-z][A-Za-z0-9-]*(?:[ \t/>]|$))")
ORDER = ("PASS", "PASS_WITH_WARNINGS", "UNABLE_TO_REVIEW", "NEEDS_CHANGES")
PLUGIN = "agent-framework-copilot:"


def verdict(response):
    """Return (kind, value), or None for an invalid or ambiguous response."""
    lines = response.replace("\r\n", "\n").split("\n")
    while lines and not lines[-1].strip(" \t"):
        lines.pop()
    candidates = []
    prose = set()
    fence = None
    for index, line in enumerate(lines):
        marker = FENCE.fullmatch(line)
        if fence:
            if marker and marker[1].startswith(fence) and not marker[2].strip(" \t"):
                fence = None
            continue
        if marker and (marker[1][0] == "~" or "`" not in marker[2]):
            fence = marker[1]
            continue
        if RAW_HTML.match(line.lstrip(" \t")):
            return None
        prose.add(index)
        if line.lstrip().startswith(("**Verdict:**", "AGENT-VERDICT:")):
            candidates.append(index)

    if len(candidates) != 1:
        return None
    index = candidates[0]
    line = lines[index]
    if match := REVIEW.fullmatch(line):
        value = match[1]
        following_lines = 1 if value == "UNABLE_TO_REVIEW" else 0
        if index + following_lines != len(lines) - 1:
            return None
        if following_lines and (
            index + 1 not in prose
            or not lines[index + 1].strip()
            or lines[index + 1].startswith(("    ", "\t"))
        ):
            return None
        return "review", value
    if index == len(lines) - 1 and (match := RESEARCH.fullmatch(line)):
        return "research", match[1]
    return None


def fingerprint(paths):
    """Hash ordered review artifacts and their relative names."""
    digest = hashlib.sha256()

    def field(data):
        digest.update(len(data).to_bytes(8, "big"))
        digest.update(data)

    def visit(path, name):
        mode = path.lstat().st_mode
        field(os.fsencode(name))
        field(str(mode & 0o170777).encode("ascii"))
        if stat.S_ISDIR(mode):
            for child in sorted(path.iterdir(), key=lambda entry: os.fsencode(entry.name)):
                visit(child, f"{name}/{child.name}")
        elif stat.S_ISREG(mode):
            content = hashlib.sha256()
            with path.open("rb") as stream:
                for chunk in iter(lambda: stream.read(65536), b""):
                    content.update(chunk)
            field(content.digest())
        else:
            raise ValueError("unsupported review artifact type")

    for index, path in enumerate(paths):
        visit(path, str(index))
    return digest.hexdigest()


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON member")
        result[key] = value
    return result


def aggregate(dispatch, results, revision, prefix):
    """Check correlation using metadata captured by the parent, outside the reply."""
    if not isinstance(dispatch, dict) or set(dispatch) - set(LANES):
        raise ValueError("invalid dispatch lanes")
    if not isinstance(results, list) or any(not isinstance(item, dict) for item in results):
        raise ValueError("invalid result list")
    if any(not isinstance(item.get("lane"), str) or item["lane"] not in LANES for item in results):
        raise ValueError("unexpected result lane")

    invocations = [item for item in dispatch.values() if isinstance(item, str)]
    lanes = {}
    for lane in LANES:
        invocation = dispatch.get(lane)
        matches = [result for result in results if result["lane"] == lane]
        if not invocation or invocations.count(invocation) != 1 or len(matches) != 1:
            lanes[lane] = ["UNABLE_TO_REVIEW", "missing or ambiguous invocation evidence"]
            continue

        result = matches[0]
        if (
            result.get("invocation") != invocation
            or result.get("agent") != prefix + lane
            or result.get("revision") != revision
        ):
            lanes[lane] = ["UNABLE_TO_REVIEW", "invocation, agent, or revision mismatch"]
            continue
        response = result.get("response")
        if result.get("status") != "completed" or not isinstance(response, str) or not response.strip():
            lanes[lane] = ["UNABLE_TO_REVIEW", "no completed response"]
            continue

        parsed = verdict(response)
        if parsed == ("research", "BLOCKED"):
            lanes[lane] = ["UNABLE_TO_REVIEW", "reviewer reported blocked"]
        elif parsed is None or parsed[0] != "review":
            lanes[lane] = ["NEEDS_CHANGES", "invalid review verdict"]
        else:
            lanes[lane] = [parsed[1], "valid review verdict"]

    return {"verdict": max((value[0] for value in lanes.values()), key=ORDER.index), "lanes": lanes}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="mode", required=True)
    commands.add_parser("check", help="check either verdict grammar on stdin")
    capture = commands.add_parser("fingerprint", help="fingerprint the review artifacts")
    capture.add_argument("artifacts", nargs="+", type=Path)
    gate = commands.add_parser("aggregate", help="check parent review evidence from stdin")
    gate.add_argument("--plugin", action="store_true")
    gate.add_argument("revision")
    gate.add_argument("artifacts", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        if args.mode == "check":
            return 0 if verdict(sys.stdin.read()) else 1
        revision = fingerprint(args.artifacts)
        if args.mode == "fingerprint":
            print(revision)
            return 0
        if args.revision != revision:
            raise ValueError("review artifacts changed since dispatch")
        evidence = json.load(sys.stdin, object_pairs_hook=unique_object)
        if not isinstance(evidence, dict) or set(evidence) != {"dispatch", "results"}:
            raise ValueError("invalid review evidence")
        prefix = PLUGIN if args.plugin else ""
        print(json.dumps(aggregate(evidence["dispatch"], evidence["results"], revision, prefix)))
        return 0
    except (OSError, ValueError, RecursionError):
        print("Review verdict check unavailable or invalid review evidence.", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
