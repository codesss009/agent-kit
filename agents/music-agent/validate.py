#!/usr/bin/env python3
"""Validate assignments.json against tracks.json, labels.json, and review-gate rules."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from config import (
    ASSIGNMENTS_FILE,
    LABELS_FILE,
    TRACKS_FILE,
    UNSURE_LABEL,
    VALID_CONFIDENCES,
    load_labels,
)

REQUIRED_FIELDS = ("track_id", "name", "artist", "subgenre", "confidence", "sources")


@dataclass
class ValidationReport:
    errors: list[str]
    total: int
    by_subgenre: dict[str, int]
    by_confidence: dict[str, int]
    low_items: list[dict[str, Any]]
    unsure_items: list[dict[str, Any]]

    @property
    def ok(self) -> bool:
        return len(self.errors) == 0


def validate_assignments(
    assignments_path: Path = ASSIGNMENTS_FILE,
    tracks_path: Path = TRACKS_FILE,
    labels_path: Path = LABELS_FILE,
    check_tracks: bool = True,
) -> ValidationReport:
    """Validate assignments schema, allowed labels, track_ids, and duplicates."""
    errors: list[str] = []

    if not assignments_path.exists():
        return ValidationReport(
            errors=[f"Assignments file not found: {assignments_path}"],
            total=0,
            by_subgenre={},
            by_confidence={},
            low_items=[],
            unsure_items=[],
        )

    with assignments_path.open("r", encoding="utf-8") as fh:
        assignments = json.load(fh)
    if not isinstance(assignments, list):
        return ValidationReport(
            errors=[f"Expected a JSON array in {assignments_path}"],
            total=0,
            by_subgenre={},
            by_confidence={},
            low_items=[],
            unsure_items=[],
        )

    allowed_labels = set(load_labels(labels_path))

    known_track_ids: set[str] = set()
    if check_tracks:
        if not tracks_path.exists():
            errors.append(f"Tracks file not found: {tracks_path}")
        else:
            with tracks_path.open("r", encoding="utf-8") as fh:
                tracks = json.load(fh)
            known_track_ids = {t["track_id"] for t in tracks if isinstance(t, dict) and "track_id" in t}

    seen_ids: set[str] = set()
    subgenre_counts: Counter[str] = Counter()
    confidence_counts: Counter[str] = Counter()
    low_items: list[dict[str, Any]] = []
    unsure_items: list[dict[str, Any]] = []

    for idx, item in enumerate(assignments):
        if not isinstance(item, dict):
            errors.append(f"Item #{idx}: expected JSON object, got {type(item).__name__}")
            continue

        for field in REQUIRED_FIELDS:
            if field not in item:
                errors.append(f"Item #{idx}: missing required field '{field}'")

        tid = item.get("track_id")
        if not isinstance(tid, str) or not tid.strip():
            errors.append(f"Item #{idx}: track_id must be a non-empty string")
        else:
            if tid in seen_ids:
                errors.append(f"Item #{idx}: duplicate track_id '{tid}'")
            seen_ids.add(tid)
            if check_tracks and known_track_ids and tid not in known_track_ids:
                errors.append(f"Item #{idx}: track_id '{tid}' does not exist in {tracks_path}")

        subgenre = item.get("subgenre")
        if subgenre not in allowed_labels:
            errors.append(f"Item #{idx} ({tid}): subgenre '{subgenre}' is not in {labels_path}")
        else:
            subgenre_counts[subgenre] += 1
            if subgenre == UNSURE_LABEL:
                unsure_items.append(item)

        confidence = item.get("confidence")
        if confidence not in VALID_CONFIDENCES:
            errors.append(
                f"Item #{idx} ({tid}): confidence '{confidence}' must be one of {VALID_CONFIDENCES}"
            )
        else:
            confidence_counts[confidence] += 1
            if confidence == "low":
                low_items.append(item)

        sources = item.get("sources")
        if not isinstance(sources, list) or not all(isinstance(s, str) and s.strip() for s in sources):
            errors.append(f"Item #{idx} ({tid}): sources must be a list of non-empty strings")

    return ValidationReport(
        errors=errors,
        total=len(assignments),
        by_subgenre=dict(subgenre_counts.most_common()),
        by_confidence=dict(confidence_counts),
        low_items=low_items,
        unsure_items=unsure_items,
    )


def print_report(report: ValidationReport) -> None:
    """Print a human-readable validation and review-gate summary."""
    print(f"Total assignments: {report.total}")
    print("By confidence:")
    for conf in VALID_CONFIDENCES:
        print(f"  {conf:8s}: {report.by_confidence.get(conf, 0)}")
    print("By subgenre:")
    for label, count in report.by_subgenre.items():
        print(f"  {label:24s}: {count}")

    if report.errors:
        print(f"\nValidation errors ({len(report.errors)}):", file=sys.stderr)
        for err in report.errors[:25]:
            print(f"  - {err}", file=sys.stderr)
        if len(report.errors) > 25:
            print(f"  ... and {len(report.errors) - 25} more.", file=sys.stderr)


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate assignments.json before applying to Music.app.")
    parser.add_argument("--assignments", type=Path, default=ASSIGNMENTS_FILE)
    parser.add_argument("--tracks", type=Path, default=TRACKS_FILE)
    parser.add_argument("--labels", type=Path, default=LABELS_FILE)
    parser.add_argument("--skip-track-check", action="store_true", help="Do not verify track_ids against tracks.json.")
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Fail if any 'low' confidence items remain unreviewed.",
    )
    args = parser.parse_args()

    report = validate_assignments(
        assignments_path=args.assignments,
        tracks_path=args.tracks,
        labels_path=args.labels,
        check_tracks=not args.skip_track_check,
    )
    print_report(report)

    if not report.ok:
        return 1
    if args.strict and report.low_items:
        print(
            f"\nReview gate failed (--strict): {len(report.low_items)} 'low' confidence items remain.",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
