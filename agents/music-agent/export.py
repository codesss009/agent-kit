#!/usr/bin/env python3
"""Stage 1: Export target tracks from Music.app in batches using osascript (JXA)."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path
from typing import Any

from config import (
    EXPORT_BATCH_SIZE,
    FAVOURITE_PLAYLIST_NAMES,
    TRACKS_FILE,
    atomic_write_json,
)

JXA_COUNT_AND_PLAYLISTS_SCRIPT = r"""
function run(argv) {
  const playlistNames = JSON.parse(argv[0]);
  const music = Application("Music");
  const lib = music.playlists.byName("Library");
  const total = lib.tracks.length;

  const playlistTrackIds = {};
  const matchedPlaylists = [];

  for (const pname of playlistNames) {
    try {
      const matches = music.playlists.whose({ name: pname })();
      if (matches && matches.length > 0) {
        matchedPlaylists.push(pname);
        const ids = matches[0].tracks.persistentID();
        for (const id of ids) {
          playlistTrackIds[id] = true;
        }
      }
    } catch (e) {
      // Ignore missing or unreadable playlists.
    }
  }

  return JSON.stringify({
    total: total,
    matchedPlaylists: matchedPlaylists,
    playlistTrackIds: Object.keys(playlistTrackIds)
  });
}
"""

JXA_BATCH_SCRIPT = r"""
function safeCall(fn, fallback) {
  try {
    const res = fn();
    return res === undefined || res === null ? fallback : res;
  } catch (e) {
    return fallback;
  }
}

function run(argv) {
  const startIdx = parseInt(argv[0], 10); // 0-based inclusive
  const endIdx = parseInt(argv[1], 10);   // 0-based exclusive
  const music = Application("Music");
  const lib = music.playlists.byName("Library");
  const total = lib.tracks.length;
  const upper = Math.min(endIdx, total);
  const out = [];

  for (let i = startIdx; i < upper; i++) {
    const t = lib.tracks[i];
    const trackId = safeCall(() => t.persistentID(), "");
    if (!trackId) continue;

    let fav = safeCall(() => Boolean(t.favorited()), null);
    if (fav === null) {
      fav = safeCall(() => Boolean(t.loved()), false);
    }

    out.push({
      track_id: String(trackId),
      name: String(safeCall(() => t.name(), "")),
      artist: String(safeCall(() => t.artist(), "")),
      album: String(safeCall(() => t.album(), "")),
      genre: String(safeCall(() => t.genre(), "")),
      grouping: String(safeCall(() => t.grouping(), "")),
      favorited: Boolean(fav)
    });
  }

  return JSON.stringify(out);
}
"""


def run_jxa(script: str, args: list[str], timeout: int = 120) -> Any:
    """Execute a JXA script via osascript and parse its JSON stdout."""
    proc = subprocess.run(
        ["osascript", "-l", "JavaScript", "-e", script, *args],
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"osascript failed ({proc.returncode}): {proc.stderr.strip()}")
    stdout = proc.stdout.strip()
    if not stdout:
        return None
    return json.loads(stdout)


def export_tracks(
    output_path: Path = TRACKS_FILE,
    batch_size: int = EXPORT_BATCH_SIZE,
    limit: int | None = None,
    unclassified_only: bool = False,
) -> list[dict[str, Any]]:
    """Export favourited and liked/favourite-playlist tracks from Music.app."""
    meta = run_jxa(JXA_COUNT_AND_PLAYLISTS_SCRIPT, [json.dumps(list(FAVOURITE_PLAYLIST_NAMES))])
    total = int(meta["total"])
    playlist_ids = set(meta["playlistTrackIds"])
    matched_playlists = meta["matchedPlaylists"]

    print(
        f"Library tracks: {total} | Matched favourite playlists: {matched_playlists or 'none'} "
        f"({len(playlist_ids)} playlist tracks)",
        file=sys.stderr,
    )

    seen_ids: set[str] = set()
    exported: list[dict[str, Any]] = []

    for start in range(0, total, batch_size):
        end = min(start + batch_size, total)
        batch: list[dict[str, Any]] = run_jxa(JXA_BATCH_SCRIPT, [str(start), str(end)])
        for track in batch:
            tid = track["track_id"]
            if tid in seen_ids:
                continue

            is_target = track["favorited"] or (tid in playlist_ids)
            if not is_target:
                continue

            if unclassified_only and track.get("grouping", "").strip():
                continue

            # Mark favorited=True if it came from a Favourite/Liked Songs playlist.
            if tid in playlist_ids:
                track["favorited"] = True

            seen_ids.add(tid)
            exported.append(track)

            if limit is not None and len(exported) >= limit:
                atomic_write_json(output_path, exported)
                return exported

    atomic_write_json(output_path, exported)
    return exported


def main() -> int:
    parser = argparse.ArgumentParser(description="Export target Music.app tracks to tracks.json.")
    parser.add_argument("--output", type=Path, default=TRACKS_FILE, help="Output JSON path.")
    parser.add_argument("--batch-size", type=int, default=EXPORT_BATCH_SIZE, help="Tracks per osascript batch.")
    parser.add_argument("--limit", type=int, default=None, help="Stop after exporting N matching tracks.")
    parser.add_argument(
        "--unclassified-only",
        action="store_true",
        help="Only export tracks whose Grouping field is currently empty.",
    )
    args = parser.parse_args()

    tracks = export_tracks(
        output_path=args.output,
        batch_size=args.batch_size,
        limit=args.limit,
        unclassified_only=args.unclassified_only,
    )
    print(f"Exported {len(tracks)} tracks to {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
