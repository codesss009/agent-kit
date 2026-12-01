#!/usr/bin/env python3
"""Unified CLI entrypoint for music-agent."""

from __future__ import annotations

import json
import platform
import shutil
import sys
from pathlib import Path
from typing import Callable

from config import LABELS_FILE, load_labels


def run_doctor() -> int:
    """Verify Python version, macOS osascript availability, and labels.json."""
    py_ok = sys.version_info >= (3, 10)
    is_macos = platform.system() == "Darwin"
    osascript_path = shutil.which("osascript")
    labels_ok = False
    label_count = 0
    try:
        labels = load_labels(LABELS_FILE)
        labels_ok = isinstance(labels, list) and len(labels) > 0
        label_count = len(labels)
    except Exception:
        labels_ok = False

    report = {
        "name": "music-agent",
        "python": platform.python_version(),
        "python_ok": py_ok,
        "platform": platform.system(),
        "is_macos": is_macos,
        "osascript": osascript_path,
        "labels_file": str(LABELS_FILE),
        "labels_ok": labels_ok,
        "label_count": label_count,
        "ok": bool(py_ok and is_macos and osascript_path and labels_ok),
    }
    print(json.dumps(report, indent=2))
    return 0 if report["ok"] else 1


def _dispatch_module(prog: str, fn: Callable[[], int], forwarded_args: list[str]) -> int:
    """Run a target module's main() with sys.argv set to [prog, *forwarded_args]."""
    old_argv = sys.argv
    try:
        sys.argv = [prog, *forwarded_args]
        return int(fn())
    finally:
        sys.argv = old_argv


def _print_help() -> None:
    print(
        "music-agent — Local-first Apple Music subgenre classification agent\n\n"
        "Usage: music-agent <command> [args...]\n\n"
        "Commands:\n"
        "  doctor      Check environment, osascript, and labels.json\n"
        "  export      Export favourited tracks from Music.app (export.py)\n"
        "  status      Show Stage 2 classification progress (classify_cli.py)\n"
        "  next        Fetch next uncached track chunk (classify_cli.py)\n"
        "  save        Save & cache classified chunk (classify_cli.py)\n"
        "  add-label   Register a new canonical subgenre (classify_cli.py)\n"
        "  validate    Validate assignments.json (validate.py)\n"
        "  apply       Apply Grouping tags & playlists to Music.app (apply.py)\n"
    )


def main(argv: list[str] | None = None) -> int:
    """Dispatch music-agent CLI subcommands."""
    args = list(sys.argv[1:] if argv is None else argv)
    if not args or args[0] in ("-h", "--help", "help"):
        _print_help()
        return 0

    cmd, rest = args[0], args[1:]

    if cmd == "doctor":
        return run_doctor()
    if cmd == "export":
        import export

        return _dispatch_module("export.py", export.main, rest)
    if cmd in ("status", "next", "save", "add-label"):
        import classify_cli

        return _dispatch_module("classify_cli.py", classify_cli.main, [cmd, *rest])
    if cmd == "validate":
        import validate

        return _dispatch_module("validate.py", validate.main, rest)
    if cmd == "apply":
        import apply

        return _dispatch_module("apply.py", apply.main, rest)

    print(f"Unknown command: {cmd}\n", file=sys.stderr)
    _print_help()
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
