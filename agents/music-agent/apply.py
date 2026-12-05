#!/usr/bin/env python3
"""Stage 3: Apply validated subgenre assignments to Music.app Grouping tags & per-subgenre playlists."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from config import (
    APPLY_BATCH_SIZE,
    APPLY_LOG_FILE,
    ASSIGNMENTS_FILE,
    BACKUP_GROUPING_FILE,
    DEFAULT_PLAYLIST_FOLDER,
    FAVOURITE_PLAYLIST_NAMES,
    LABELS_FILE,
    TRACKS_FILE,
    UNSURE_LABEL,
    atomic_write_json,
    get_subgenre_description,
)
from validate import validate_assignments

JXA_BACKUP_SCRIPT = r"""
function safeCall(fn, fallback) {
  try {
    const res = fn();
    return res === undefined || res === null ? fallback : res;
  } catch (e) {
    return fallback;
  }
}

function findTrack(music, tid, favPlaylists) {
  const matches = safeCall(() => music.tracks.whose({ persistentID: tid })(), []);
  if (matches && matches.length > 0) return matches[0];
  for (const pname of favPlaylists) {
    try {
      const pls = music.playlists.whose({ name: pname })();
      if (!pls || pls.length === 0) continue;
      const pMatches = safeCall(() => pls[0].tracks.whose({ persistentID: tid })(), []);
      if (pMatches && pMatches.length > 0) return pMatches[0];
    } catch (e) {}
  }
  return null;
}

function run(argv) {
  const trackIds = JSON.parse(argv[0]);
  const favPlaylists = JSON.parse(argv[1] || "[]");
  const music = Application("Music");
  const out = [];

  for (const tid of trackIds) {
    const t = findTrack(music, tid, favPlaylists);
    if (!t) {
      out.push({ track_id: tid, found: false, grouping: "" });
      continue;
    }
    out.push({
      track_id: tid,
      found: true,
      grouping: String(safeCall(() => t.grouping(), ""))
    });
  }

  return JSON.stringify(out);
}
"""

JXA_APPLY_GROUPING_SCRIPT = r"""
function safeCall(fn, fallback) {
  try {
    const res = fn();
    return res === undefined || res === null ? fallback : res;
  } catch (e) {
    return fallback;
  }
}

function findTrack(music, tid, favPlaylists) {
  const matches = safeCall(() => music.tracks.whose({ persistentID: tid })(), []);
  if (matches && matches.length > 0) return matches[0];
  for (const pname of favPlaylists) {
    try {
      const pls = music.playlists.whose({ name: pname })();
      if (!pls || pls.length === 0) continue;
      const pMatches = safeCall(() => pls[0].tracks.whose({ persistentID: tid })(), []);
      if (pMatches && pMatches.length > 0) return pMatches[0];
    } catch (e) {}
  }
  return null;
}

function run(argv) {
  const subgenre = argv[0];
  const trackIds = JSON.parse(argv[1]);
  const favPlaylists = JSON.parse(argv[2] || "[]");
  const music = Application("Music");
  const results = [];

  for (const tid of trackIds) {
    try {
      const t = findTrack(music, tid, favPlaylists);
      if (!t) {
        results.push({ track_id: tid, status: "failed", error: "Track not found in Music.app" });
        continue;
      }
      const current = String(safeCall(() => t.grouping(), ""));
      if (current === subgenre) {
        results.push({ track_id: tid, status: "skipped", reason: "already_set" });
        continue;
      }
      t.grouping = subgenre;
      results.push({ track_id: tid, status: "success", previous_grouping: current });
    } catch (e) {
      results.push({ track_id: tid, status: "failed", error: String(e) });
    }
  }

  return JSON.stringify(results);
}
"""

JXA_SYNC_PLAYLIST_SCRIPT = r"""
function safeCall(fn, fallback) {
  try {
    const res = fn();
    return res === undefined || res === null ? fallback : res;
  } catch (e) {
    return fallback;
  }
}

function getOrCreateFolder(music, folderName) {
  const existing = music.playlists.whose({ name: folderName })();
  if (existing && existing.length > 0) {
    for (const pl of existing) {
      if (safeCall(() => pl.class(), null) === "folderPlaylist") {
        return pl;
      }
    }
  }
  return music.FolderPlaylist({ name: folderName }).make();
}

function getOrCreatePlaylist(music, playlistName, playlistDescription, folderName) {
  let folder = null;
  let folderId = null;
  if (folderName) {
    folder = getOrCreateFolder(music, folderName);
    folderId = safeCall(() => folder.persistentID(), null);
  }

  const candidates = music.userPlaylists.whose({ name: playlistName })();
  if (candidates && candidates.length > 0) {
    for (const pl of candidates) {
      if (!folderId) {
        safeCall(() => { pl.description = playlistDescription; }, null);
        return { playlist: pl, created: false };
      }
      const parentId = safeCall(() => pl.parent().persistentID(), null);
      if (parentId === folderId) {
        safeCall(() => { pl.description = playlistDescription; }, null);
        return { playlist: pl, created: false };
      }
    }
  }

  const created = folder
    ? music.UserPlaylist({ name: playlistName }).make({ at: folder })
    : music.UserPlaylist({ name: playlistName }).make();
  safeCall(() => { created.description = playlistDescription; }, null);
  return { playlist: created, created: true };
}

function findTrack(music, tid, favPlaylists) {
  const matches = safeCall(() => music.tracks.whose({ persistentID: tid })(), []);
  if (matches && matches.length > 0) return matches[0];
  for (const pname of favPlaylists) {
    try {
      const pls = music.playlists.whose({ name: pname })();
      if (!pls || pls.length === 0) continue;
      const pMatches = safeCall(() => pls[0].tracks.whose({ persistentID: tid })(), []);
      if (pMatches && pMatches.length > 0) return pMatches[0];
    } catch (e) {}
  }
  return null;
}

function run(argv) {
  const playlistName = argv[0];
  const playlistDescription = argv[1];
  const folderName = argv[2];
  const trackIds = JSON.parse(argv[3]);
  const favPlaylists = JSON.parse(argv[4] || "[]");
  const music = Application("Music");

  const { playlist, created } = getOrCreatePlaylist(
    music,
    playlistName,
    playlistDescription,
    folderName
  );
  const existingIds = new Set(safeCall(() => playlist.tracks.persistentID(), []));
  const results = [];

  for (const tid of trackIds) {
    if (existingIds.has(tid)) {
      results.push({ track_id: tid, status: "skipped", reason: "already_in_playlist" });
      continue;
    }
    try {
      const t = findTrack(music, tid, favPlaylists);
      if (!t) {
        results.push({ track_id: tid, status: "failed", error: "Track not found in Music.app" });
        continue;
      }
      music.duplicate(t, { to: playlist });
      existingIds.add(tid);
      results.push({ track_id: tid, status: "success" });
    } catch (e) {
      results.push({ track_id: tid, status: "failed", error: String(e) });
    }
  }

  return JSON.stringify({
    playlist: playlistName,
    folder: folderName || null,
    created: created,
    results: results
  });
}
"""


def run_jxa(script: str, args: list[str], timeout: int = 180) -> Any:
    """Execute a JXA script via osascript and parse its JSON output."""
    proc = subprocess.run(
        ["osascript", "-l", "JavaScript", "-e", script, *args],
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"osascript failed ({proc.returncode}): {proc.stderr.strip()}")
    stdout = proc.stdout.strip()
    return json.loads(stdout) if stdout else None


def chunked(items: list[Any], size: int) -> list[list[Any]]:
    """Split a list into fixed-size chunks."""
    return [items[i : i + size] for i in range(0, len(items), size)]


def build_dry_run_summary(
    assignments: list[dict[str, Any]],
    sync_playlists: bool = True,
    include_unsure_playlist: bool = False,
    playlist_prefix: str = "",
    folder_name: str | None = DEFAULT_PLAYLIST_FOLDER,
) -> dict[str, Any]:
    """Compute a dry-run preview without touching Music.app."""
    by_subgenre: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for item in assignments:
        by_subgenre[item["subgenre"]].append(item)

    playlists_planned: dict[str, dict[str, Any]] = {}
    if sync_playlists:
        for subgenre, items in sorted(by_subgenre.items()):
            if subgenre == UNSURE_LABEL and not include_unsure_playlist:
                continue
            pname = f"{playlist_prefix}{subgenre}"
            playlists_planned[pname] = {
                "count": len(items),
                "folder": folder_name or None,
                "description": get_subgenre_description(subgenre),
            }

    sample = [
        {
            "track_id": item["track_id"],
            "name": item["name"],
            "artist": item["artist"],
            "new_grouping": item["subgenre"],
            "playlist": (
                None
                if (not sync_playlists or (item["subgenre"] == UNSURE_LABEL and not include_unsure_playlist))
                else f"{playlist_prefix}{item['subgenre']}"
            ),
        }
        for item in assignments[:10]
    ]

    return {
        "total_assignments": len(assignments),
        "counts_by_subgenre": {k: len(v) for k, v in sorted(by_subgenre.items())},
        "playlist_folder": (folder_name or None) if sync_playlists else None,
        "playlists_planned": playlists_planned,
        "sample_changes": sample,
    }


def backup_current_groupings(
    track_ids: list[str],
    backup_path: Path = BACKUP_GROUPING_FILE,
    batch_size: int = APPLY_BATCH_SIZE,
) -> list[dict[str, Any]]:
    """Export current Grouping values for target tracks before applying edits."""
    backup_entries: list[dict[str, Any]] = []
    fav_json = json.dumps(list(FAVOURITE_PLAYLIST_NAMES))
    for batch in chunked(track_ids, batch_size):
        res = run_jxa(JXA_BACKUP_SCRIPT, [json.dumps(batch), fav_json])
        backup_entries.extend(res)
    atomic_write_json(backup_path, backup_entries)
    return backup_entries


def apply_assignments(
    assignments_path: Path = ASSIGNMENTS_FILE,
    tracks_path: Path = TRACKS_FILE,
    labels_path: Path = LABELS_FILE,
    backup_path: Path = BACKUP_GROUPING_FILE,
    log_path: Path = APPLY_LOG_FILE,
    batch_size: int = APPLY_BATCH_SIZE,
    dry_run: bool = False,
    sync_playlists: bool = True,
    include_unsure_playlist: bool = False,
    playlist_prefix: str = "",
    folder_name: str | None = DEFAULT_PLAYLIST_FOLDER,
    skip_track_check: bool = False,
    track_ids: set[str] | None = None,
) -> dict[str, Any]:
    """Validate and apply subgenre assignments to Music.app."""
    report = validate_assignments(
        assignments_path=assignments_path,
        tracks_path=tracks_path,
        labels_path=labels_path,
        check_tracks=not skip_track_check,
    )
    if not report.ok:
        raise ValueError(f"Validation failed with {len(report.errors)} errors: {report.errors[:3]}")

    with assignments_path.open("r", encoding="utf-8") as fh:
        assignments: list[dict[str, Any]] = json.load(fh)

    if track_ids is not None:
        assignments = [item for item in assignments if item["track_id"] in track_ids]

    if dry_run:
        summary = build_dry_run_summary(
            assignments,
            sync_playlists=sync_playlists,
            include_unsure_playlist=include_unsure_playlist,
            playlist_prefix=playlist_prefix,
            folder_name=folder_name,
        )
        print("=== DRY RUN (no changes written to Music.app) ===")
        print(json.dumps(summary, indent=2, ensure_ascii=False))
        return summary

    all_ids = [item["track_id"] for item in assignments]
    print(f"Backing up current Grouping values for {len(all_ids)} tracks to {backup_path}...")
    backup_current_groupings(all_ids, backup_path=backup_path, batch_size=batch_size)

    by_subgenre: dict[str, list[str]] = defaultdict(list)
    for item in assignments:
        by_subgenre[item["subgenre"]].append(item["track_id"])

    grouping_results: list[dict[str, Any]] = []
    playlist_results: list[dict[str, Any]] = []

    fav_json = json.dumps(list(FAVOURITE_PLAYLIST_NAMES))
    for subgenre, track_ids in sorted(by_subgenre.items()):
        print(f"Applying Grouping='{subgenre}' to {len(track_ids)} tracks...")
        for batch in chunked(track_ids, batch_size):
            res = run_jxa(JXA_APPLY_GROUPING_SCRIPT, [subgenre, json.dumps(batch), fav_json])
            for entry in res:
                entry["subgenre"] = subgenre
                grouping_results.append(entry)

        if sync_playlists and not (subgenre == UNSURE_LABEL and not include_unsure_playlist):
            pname = f"{playlist_prefix}{subgenre}"
            pdesc = get_subgenre_description(subgenre)
            folder_arg = folder_name or ""
            target_label = f"{folder_arg}/{pname}" if folder_arg else pname
            print(f"Syncing playlist '{target_label}' ({len(track_ids)} tracks)...")
            for batch in chunked(track_ids, batch_size):
                res = run_jxa(
                    JXA_SYNC_PLAYLIST_SCRIPT,
                    [pname, pdesc, folder_arg, json.dumps(batch), fav_json],
                )
                for entry in res["results"]:
                    entry["playlist"] = pname
                    entry["folder"] = folder_arg or None
                    playlist_results.append(entry)

    def _tally(entries: list[dict[str, Any]]) -> dict[str, int]:
        counts = {"success": 0, "skipped": 0, "failed": 0}
        for e in entries:
            st = e.get("status", "failed")
            counts[st] = counts.get(st, 0) + 1
        return counts

    log_payload = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "total_assignments": len(assignments),
        "grouping_summary": _tally(grouping_results),
        "playlist_summary": _tally(playlist_results) if sync_playlists else None,
        "grouping_results": grouping_results,
        "playlist_results": playlist_results,
    }
    atomic_write_json(log_path, log_payload)
    print(
        f"Done. Grouping: {log_payload['grouping_summary']} | "
        f"Playlists: {log_payload['playlist_summary']} | Log: {log_path}"
    )
    return log_payload


def main() -> int:
    parser = argparse.ArgumentParser(description="Apply validated subgenre assignments to Music.app.")
    parser.add_argument("--assignments", type=Path, default=ASSIGNMENTS_FILE)
    parser.add_argument("--tracks", type=Path, default=TRACKS_FILE)
    parser.add_argument("--labels", type=Path, default=LABELS_FILE)
    parser.add_argument("--backup", type=Path, default=BACKUP_GROUPING_FILE)
    parser.add_argument("--log", type=Path, default=APPLY_LOG_FILE)
    parser.add_argument("--batch-size", type=int, default=APPLY_BATCH_SIZE)
    parser.add_argument("--dry-run", action="store_true", help="Preview changes without modifying Music.app.")
    parser.add_argument("--no-playlists", action="store_true", help="Only update Grouping tag; skip playlists.")
    parser.add_argument(
        "--include-unsure-playlist",
        action="store_true",
        help="Also create/sync a playlist for 'Unsure / Review'.",
    )
    parser.add_argument("--playlist-prefix", type=str, default="", help="Optional prefix for subgenre playlists.")
    parser.add_argument(
        "--folder-name",
        type=str,
        default=DEFAULT_PLAYLIST_FOLDER,
        help="Music.app Playlist Folder to hold subgenre playlists.",
    )
    parser.add_argument(
        "--no-folder",
        action="store_true",
        help="Create subgenre playlists at the top level instead of inside a Playlist Folder.",
    )
    parser.add_argument("--skip-track-check", action="store_true")
    args = parser.parse_args()

    try:
        apply_assignments(
            assignments_path=args.assignments,
            tracks_path=args.tracks,
            labels_path=args.labels,
            backup_path=args.backup,
            log_path=args.log,
            batch_size=args.batch_size,
            dry_run=args.dry_run,
            sync_playlists=not args.no_playlists,
            include_unsure_playlist=args.include_unsure_playlist,
            playlist_prefix=args.playlist_prefix,
            folder_name=None if args.no_folder else args.folder_name,
            skip_track_check=args.skip_track_check,
        )
    except ValueError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
