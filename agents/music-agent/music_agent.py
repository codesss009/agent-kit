#!/usr/bin/env python3
"""Unified CLI entrypoint for music-agent."""

from __future__ import annotations

import argparse
import json
import platform
import shutil
import sys
from collections import Counter
from datetime import datetime
from pathlib import Path
from typing import Any, Callable

from config import (
    APPLY_LOG_FILE,
    ASSIGNMENTS_FILE,
    CACHE_DB_FILE,
    DEFAULT_PLAYLIST_FOLDER,
    LABELS_FILE,
    TRACKS_FILE,
    UNSURE_LABEL,
    VALID_CONFIDENCES,
    atomic_write_json,
    load_labels,
)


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


def _get_last_apply_window(log_path: Path) -> str:
    """Return a human-readable 'since' timestamp from the last apply_log.json."""
    if not log_path.exists():
        return "initial run (no previous apply_log.json)"
    try:
        with log_path.open("r", encoding="utf-8") as fh:
            data = json.load(fh)
        raw_ts = data.get("timestamp", "")
        if not raw_ts:
            return "unknown (missing timestamp in apply_log.json)"
        dt = datetime.fromisoformat(raw_ts).astimezone()
        return dt.strftime("%Y-%m-%d %H:%M %Z").strip()
    except Exception:
        return "unknown (unreadable apply_log.json)"


def _resolve_cached_tracks(
    tracks: list[dict[str, Any]],
    assignments_path: Path,
    labels_path: Path,
    cache_path: Path,
) -> tuple[int, list[dict[str, Any]], list[dict[str, Any]]]:
    """Auto-assign cache hits into assignments.json and return (auto_resolved, assigned_for_tracks, uncached)."""
    from cache import SubgenreCache
    from classify_cli import _build_assignment_from_track, _load_json_list

    assignments = _load_json_list(assignments_path)
    labels = set(load_labels(labels_path))
    by_id: dict[str, dict[str, Any]] = {item["track_id"]: item for item in assignments}

    uncached: list[dict[str, Any]] = []
    auto_resolved = 0

    with SubgenreCache(cache_path) as cache:
        for track in tracks:
            tid = track["track_id"]
            if tid in by_id:
                continue
            hit = cache.lookup(track.get("artist", ""), track.get("album", ""))
            if hit is not None and hit.subgenre in labels:
                item = _build_assignment_from_track(track, hit.subgenre, hit.confidence, hit.sources)
                assignments.append(item)
                by_id[tid] = item
                auto_resolved += 1
            else:
                uncached.append(track)

    if auto_resolved > 0:
        atomic_write_json(assignments_path, assignments)

    assigned_for_tracks = [by_id[t["track_id"]] for t in tracks if t["track_id"] in by_id]
    return auto_resolved, assigned_for_tracks, uncached


def format_preview_summary(
    since_window: str,
    new_tracks: list[dict[str, Any]],
    assigned_new: list[dict[str, Any]],
    auto_resolved: int = 0,
) -> str:
    """Render a standardised preview summary for newly exported favourited tracks."""
    conf_counts = Counter(item["confidence"] for item in assigned_new)
    unsure_count = sum(1 for item in assigned_new if item.get("subgenre") == UNSURE_LABEL)
    date_by_id = {t["track_id"]: t.get("date_added", "") for t in new_tracks}

    lines = [
        "### Favourite Pipeline Preview",
        f"- **Since**: `{since_window}`",
        f"- **New unclassified favourited tracks**: `{len(new_tracks)}` (cache hits: `{auto_resolved}`)",
        (
            "- **Confidence**: "
            + ", ".join(f"`{conf}={conf_counts.get(conf, 0)}`" for conf in VALID_CONFIDENCES)
            + f", `unsure={unsure_count}`"
        ),
        "",
        "| # | Artist | Track | Subgenre | Confidence | Library Added |",
        "| ---: | :--- | :--- | :--- | :--- | :--- |",
    ]

    for idx, item in enumerate(assigned_new, start=1):
        added_raw = date_by_id.get(item["track_id"], "")
        added_str = added_raw[:10] if added_raw else "—"
        artist = str(item.get("artist", "")).replace("|", "/")
        name = str(item.get("name", "")).replace("|", "/")
        subgenre = str(item.get("subgenre", "")).replace("|", "/")
        conf = str(item.get("confidence", ""))
        lines.append(f"| {idx} | {artist} | {name} | {subgenre} | `{conf}` | {added_str} |")

    return "\n".join(lines)


def run_pipeline(
    tracks_path: Path = TRACKS_FILE,
    assignments_path: Path = ASSIGNMENTS_FILE,
    labels_path: Path = LABELS_FILE,
    cache_path: Path = CACHE_DB_FILE,
    log_path: Path = APPLY_LOG_FILE,
    preview_only: bool = False,
    auto_approve: bool = False,
    skip_export: bool = False,
    sync_playlists: bool = True,
    folder_name: str | None = DEFAULT_PLAYLIST_FOLDER,
) -> int:
    """Run incremental export -> cache resolution -> preview/approval -> apply."""
    import apply
    import export
    from classify_cli import _load_json_list
    from validate import validate_assignments

    since_window = _get_last_apply_window(log_path)
    if skip_export:
        new_tracks = _load_json_list(tracks_path)
    else:
        new_tracks = export.export_tracks(output_path=tracks_path, unclassified_only=True)

    if not new_tracks:
        print("### Favourite Pipeline Preview")
        print(f"- **Since**: `{since_window}`")
        print("- **New unclassified favourited tracks**: `0`")
        print("\nNothing new to classify or apply.")
        return 0

    auto_resolved, assigned_new, uncached = _resolve_cached_tracks(
        new_tracks,
        assignments_path=assignments_path,
        labels_path=labels_path,
        cache_path=cache_path,
    )

    if uncached:
        compact = [
            {
                "track_id": t["track_id"],
                "artist": t.get("artist", ""),
                "name": t.get("name", ""),
                "album": t.get("album", ""),
                "genre": t.get("genre", ""),
            }
            for t in uncached
        ]
        print("### Favourite Pipeline Preview")
        print(f"- **Since**: `{since_window}`")
        print(f"- **New unclassified favourited tracks**: `{len(new_tracks)}` (cache hits: `{auto_resolved}`)")
        print(f"\nUncached tracks requiring web-evidence classification ({len(uncached)}):")
        print(json.dumps(compact, indent=2, ensure_ascii=False))
        print(
            "\nClassify these tracks via `classify-music`, save with "
            "`python3 classify_cli.py save --input .tmp_chunk_assignments.json`, "
            "and re-run `python3 music_agent.py run-pipeline --preview-only --skip-export`."
        )
        return 1

    report = validate_assignments(
        assignments_path=assignments_path,
        tracks_path=tracks_path,
        labels_path=labels_path,
        check_tracks=False,
    )
    if not report.ok:
        print("Validation errors:", file=sys.stderr)
        for err in report.errors[:10]:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(
        format_preview_summary(
            since_window=since_window,
            new_tracks=new_tracks,
            assigned_new=assigned_new,
            auto_resolved=auto_resolved,
        )
    )

    if auto_approve:
        approved = True
    elif preview_only or not sys.stdin.isatty():
        print(
            f"\nApproval needed to apply {len(assigned_new)} track(s) to Music.app. "
            "Re-run with `--yes --skip-export` to apply."
        )
        return 0
    else:
        answer = input(f"\nApply these {len(assigned_new)} track(s) to Music.app? [y/N]: ").strip().lower()
        approved = answer in ("y", "yes")

    if not approved:
        print("Aborted. No changes written to Music.app.")
        return 0

    new_ids = {t["track_id"] for t in new_tracks}
    apply.apply_assignments(
        assignments_path=assignments_path,
        tracks_path=tracks_path,
        labels_path=labels_path,
        log_path=log_path,
        sync_playlists=sync_playlists,
        folder_name=folder_name,
        skip_track_check=True,
        track_ids=new_ids,
    )
    return 0


def _cmd_run_pipeline(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        prog="music-agent run-pipeline",
        description="Incrementally export unclassified favourites, resolve cache, preview, and apply on approval.",
    )
    parser.add_argument("--preview-only", action="store_true", help="Show preview without prompting or applying.")
    parser.add_argument("--yes", "-y", action="store_true", help="Apply without interactive confirmation prompt.")
    parser.add_argument("--skip-export", action="store_true", help="Reuse existing tracks.json instead of querying Music.app.")
    parser.add_argument("--no-playlists", action="store_true", help="Only update Grouping tag; skip playlists.")
    parser.add_argument("--folder-name", type=str, default=DEFAULT_PLAYLIST_FOLDER)
    parser.add_argument("--no-folder", action="store_true")
    args = parser.parse_args(argv)

    return run_pipeline(
        preview_only=args.preview_only,
        auto_approve=args.yes,
        skip_export=args.skip_export,
        sync_playlists=not args.no_playlists,
        folder_name=None if args.no_folder else args.folder_name,
    )


def _print_help() -> None:
    print(
        "music-agent — Local-first Apple Music subgenre classification agent\n\n"
        "Usage: music-agent <command> [args...]\n\n"
        "Commands:\n"
        "  doctor        Check environment, osascript, and labels.json\n"
        "  run-pipeline  Incremental export, cache lookup, preview, and apply on approval\n"
        "  export        Export favourited tracks from Music.app (export.py)\n"
        "  status        Show Stage 2 classification progress (classify_cli.py)\n"
        "  next          Fetch next uncached track chunk (classify_cli.py)\n"
        "  save          Save & cache classified chunk (classify_cli.py)\n"
        "  add-label     Register a new canonical subgenre (classify_cli.py)\n"
        "  validate      Validate assignments.json (validate.py)\n"
        "  apply         Apply Grouping tags & playlists to Music.app (apply.py)\n"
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
    if cmd in ("run-pipeline", "pipeline"):
        return _cmd_run_pipeline(rest)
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
