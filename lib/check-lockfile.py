#!/usr/bin/env python3
"""Fail if a lockfile is not pure JSON.

Motivation: commit b036a9c landed an unresolved conflict block inside
flake.lock. Because every flake operation parses that file, the whole fleet
stopped evaluating at once with a JSON parse error, which reads like a
locksmithing bug rather than a merge accident. Nothing caught it: the Nix-level
assertion suite reads the *parsed* lock, so the conflict block had already been
discarded by the time those checks ran.

This runs on the raw file, before nix ever tries to load it.

Usage: check-lockfile.py FILE [FILE...]
"""

import json
import sys

CONFLICT_MARKERS = ("<<<<<<<", "=======", ">>>>>>>", "|||||||")


def check(path):
    """Return a list of human-readable problems, empty when the file is fine."""
    try:
        with open(path, encoding="utf-8") as handle:
            raw = handle.read()
    except OSError as exc:
        return ["cannot read file: {}".format(exc)]

    lines = raw.split("\n")
    markers = [line for line in lines if line.startswith(CONFLICT_MARKERS)]

    problems = []
    if markers:
        problems.append(
            "unresolved git conflict marker(s):\n"
            + "\n".join("    {}".format(line) for line in markers)
        )

    # Parse the marker-free remainder so that a file whose *only* defect is the
    # markers reports just that, instead of both problems at once.
    stripped = "\n".join(line for line in lines if not line.startswith(CONFLICT_MARKERS))
    try:
        json.loads(stripped)
    except ValueError as exc:
        problems.append("not valid JSON: {}".format(exc))

    return problems


def main(argv):
    if len(argv) < 2:
        print("usage: check-lockfile.py FILE [FILE...]", file=sys.stderr)
        return 2

    failed = False
    for path in argv[1:]:
        problems = check(path)
        if problems:
            failed = True
            print("{}: unsafe lockfile".format(path), file=sys.stderr)
            for problem in problems:
                print("  {}".format(problem), file=sys.stderr)
            print(
                "\nThe lockfile is read by every flake operation, so committing this\n"
                "breaks evaluation on every host at once, not just one. Resolve the\n"
                "conflict (or regenerate with `nix flake lock`) and commit the result.",
                file=sys.stderr,
            )

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
