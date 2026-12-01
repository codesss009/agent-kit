#!/usr/bin/env python3
"""Stage 2 CLI: Manage chunked classification, SQLite cache hits, and label additions."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any

from cache import SubgenreCache
from config import (
    ASSIGNMENTS_FILE,
    CACHE_DB_FILE,
    CLASSIFY_CHUNK_SIZE,
    LABELS_FILE,
    TRACKS_FILE,
    UNSURE_LABEL,
    VALID_CONFIDENCES,
    atomic_write_json,
    load_labels,
    save_labels,
)


def _load_json_list(path: Path) -> list[dict[str, Any]]:
    if not path.exists():
        return []
    with path.open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, list):
        raise ValueError(f"Expected JSON array in {path}")
    return data


def _build_assignment_from_track(
    track: dict[str, Any],
    subgenre: str,
    confidence: str,
    sources: list[str],
) -> dict[str, Any]:
    return {
        "track_id": track["track_id"],
        "name": track["name"],
        "artist": track["artist"],
        "subgenre": subgenre,
        "confidence": confidence,
        "sources": sources,
    }


def cmd_status(
    tracks_path: Path,
    assignments_path: Path,
    labels_path: Path,
    cache_path: Path,
) -> dict[str, int]:
    tracks = _load_json_list(tracks_path)
    assignments = _load_json_list(assignments_path)
    labels = set(load_labels(labels_path))
    assigned_ids = {item["track_id"] for item in assignments}

    pending = [t for t in tracks if t["track_id"] not in assigned_ids]
    cache_hits = 0
    with SubgenreCache(cache_path) as cache:
        for track in pending:
            hit = cache.lookup(track.get("artist", ""), track.get("album", ""))
            if hit is not None and hit.subgenre in labels:
                cache_hits += 1

    summary = {
        "total_tracks": len(tracks),
        "already_assigned": len(assigned_ids & {t["track_id"] for t in tracks}),
        "cache_hits_pending": cache_hits,
        "remaining_uncached": len(pending) - cache_hits,
    }
    print(json.dumps(summary, indent=2))
    return summary


def cmd_next(
    tracks_path: Path,
    assignments_path: Path,
    labels_path: Path,
    cache_path: Path,
    chunk_size: int,
    auto_cache: bool = True,
) -> list[dict[str, Any]]:
    tracks = _load_json_list(tracks_path)
    assignments = _load_json_list(assignments_path)
    labels = set(load_labels(labels_path))
    assigned_ids = {item["track_id"] for item in assignments}

    uncached: list[dict[str, Any]] = []
    auto_resolved = 0

    with SubgenreCache(cache_path) as cache:
        for track in tracks:
            if track["track_id"] in assigned_ids:
                continue

            if auto_cache:
                hit = cache.lookup(track.get("artist", ""), track.get("album", ""))
                if hit is not None and hit.subgenre in labels:
                    assignments.append(
                        _build_assignment_from_track(track, hit.subgenre, hit.confidence, hit.sources)
                    )
                    assigned_ids.add(track["track_id"])
                    auto_resolved += 1
                    continue

            uncached.append(track)

    if auto_resolved > 0:
        atomic_write_json(assignments_path, assignments)
        print(f"Auto-assigned {auto_resolved} tracks from cache.", file=sys.stderr)

    chunk = uncached[:chunk_size]
    print(json.dumps(chunk, indent=2, ensure_ascii=False))
    return chunk


def cmd_save(
    input_path: Path,
    tracks_path: Path,
    assignments_path: Path,
    labels_path: Path,
    cache_path: Path,
) -> int:
    tracks = _load_json_list(tracks_path)
    tracks_by_id = {t["track_id"]: t for t in tracks}
    allowed_labels = set(load_labels(labels_path))

    incoming = _load_json_list(input_path)
    if not incoming:
        print("No assignments to save.", file=sys.stderr)
        return 0

    existing = _load_json_list(assignments_path)
    by_id: dict[str, dict[str, Any]] = {item["track_id"]: item for item in existing}

    with SubgenreCache(cache_path) as cache:
        for idx, item in enumerate(incoming):
            tid = item.get("track_id")
            if not tid or tid not in tracks_by_id:
                raise ValueError(f"Item #{idx}: unknown track_id {tid!r} (not in {tracks_path})")

            subgenre = item.get("subgenre")
            if subgenre not in allowed_labels:
                raise ValueError(
                    f"Item #{idx} ({tid}): invalid subgenre {subgenre!r}. "
                    f"Add it first via `classify_cli.py add-label` or check {labels_path}."
                )

            confidence = item.get("confidence")
            if confidence not in VALID_CONFIDENCES:
                raise ValueError(
                    f"Item #{idx} ({tid}): invalid confidence {confidence!r}; expected one of {VALID_CONFIDENCES}."
                )

            sources = item.get("sources")
            if not isinstance(sources, list) or not all(isinstance(s, str) for s in sources):
                raise ValueError(f"Item #{idx} ({tid}): sources must be a list of strings.")

            track = tracks_by_id[tid]
            clean_item = {
                "track_id": tid,
                "name": item.get("name") or track["name"],
                "artist": item.get("artist") or track["artist"],
                "subgenre": subgenre,
                "confidence": confidence,
                "sources": sources,
            }
            by_id[tid] = clean_item

            cache.put(
                artist=track.get("artist", ""),
                album=track.get("album", ""),
                subgenre=subgenre,
                confidence=confidence,
                sources=sources,
            )

    # Preserve tracks.json order where possible, followed by any extra items.
    ordered: list[dict[str, Any]] = []
    seen: set[str] = set()
    for t in tracks:
        tid = t["track_id"]
        if tid in by_id:
            ordered.append(by_id[tid])
            seen.add(tid)
    for tid, item in by_id.items():
        if tid not in seen:
            ordered.append(item)

    atomic_write_json(assignments_path, ordered)
    print(f"Saved {len(incoming)} assignments (total: {len(ordered)}) to {assignments_path}")
    return len(incoming)


def cmd_add_label(label: str, labels_path: Path) -> list[str]:
    clean = label.strip()
    if not clean:
        raise ValueError("Label cannot be empty.")

    labels = load_labels(labels_path)
    existing_lower = {item.lower(): item for item in labels}
    if clean.lower() in existing_lower:
        print(f"Label already exists as {existing_lower[clean.lower()]!r}.")
        return labels

    if UNSURE_LABEL in labels:
        idx = labels.index(UNSURE_LABEL)
        labels.insert(idx, clean)
    else:
        labels.append(clean)

    save_labels(labels, labels_path)
    print(f"Added label {clean!r} to {labels_path}")
    return labels


def main() -> int:
    parser = argparse.ArgumentParser(description="Stage 2 classification chunk & cache manager.")
    parser.add_argument("--tracks", type=Path, default=TRACKS_FILE)
    parser.add_argument("--assignments", type=Path, default=ASSIGNMENTS_FILE)
    parser.add_argument("--labels", type=Path, default=LABELS_FILE)
    parser.add_argument("--cache", type=Path, default=CACHE_DB_FILE)

    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("status", help="Show classification & cache progress.")

    next_p = sub.add_parser("next", help="Auto-resolve cache hits and print next uncached chunk.")
    next_p.add_argument("--chunk-size", type=int, default=CLASSIFY_CHUNK_SIZE)
    next_p.add_argument("--no-auto-cache", action="store_true", help="Do not auto-assign cache hits.")

    save_p = sub.add_parser("save", help="Validate, cache, and append chunk assignments.")
    save_p.add_argument("--input", type=Path, required=True, help="JSON file containing chunk assignments.")

    add_p = sub.add_parser("add-label", help="Add a new canonical subgenre label to labels.json.")
    add_p.add_argument("label", type=str, help="Canonical subgenre name to add.")

    args = parser.parse_args()

    if args.command == "status":
        cmd_status(args.tracks, args.assignments, args.labels, args.cache)
    elif args.command == "next":
        cmd_next(
            args.tracks,
            args.assignments,
            args.labels,
            args.cache,
            chunk_size=args.chunk_size,
            auto_cache=not args.no_auto_cache,
        )
    elif args.command == "save":
        cmd_save(args.input, args.tracks, args.assignments, args.labels, args.cache)
    elif args.command == "add-label":
        cmd_add_label(args.label, args.labels)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
