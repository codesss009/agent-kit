#!/usr/bin/env python3
"""PreToolUse hook: block osascript commands that perform .delete operations."""

from __future__ import annotations

import json
import re
import sys

OSASCRIPT_PATTERN = re.compile(r"\bosascript\b")
DELETE_OP_PATTERN = re.compile(r"\.delete\b")


def check_command(command_line: str) -> dict[str, str] | None:
    """Return a deny decision dict if command_line runs osascript with .delete, else None."""
    if not command_line:
        return None
    if OSASCRIPT_PATTERN.search(command_line) and DELETE_OP_PATTERN.search(command_line):
        return {
            "decision": "deny",
            "reason": (
                "Blocked by music-agent safety hook: osascript commands must not "
                "perform .delete operations (additive-only playlist policy)."
            ),
        }
    return None


def main() -> int:
    raw = sys.stdin.read().strip()
    if not raw:
        return 0
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError:
        return 0

    tool_call = payload.get("toolCall") or {}
    args = tool_call.get("args") or {}
    command_line = str(args.get("CommandLine") or "")

    decision = check_command(command_line)
    if decision is not None:
        print(json.dumps(decision))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
