#!/usr/bin/env python3
"""Stage 1: Export target tracks from Music.app via vectorized JXA (osascript)."""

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

JXA_FAST_EXPORT_SCRIPT = r"""
function safeCall(fn, fallback) {
  try {
    const res = fn();
    return res === undefined || res === null ? fallback : res;
  } catch (e) {
    return fallback;
  }
}

function readTrackMeta(t, trackId, grouping, favorited) {
  return {
    track_id: String(trackId),
    name: String(safeCall(() => t.name(), "")),
    artist: String(safeCall(() => t.artist(), "")),
    album: String(safeCall(() => t.album(), "")),
    genre: String(safeCall(() => t.genre(), "")),
    grouping: String(grouping || ""),
    favorited: Boolean(favorited),
    date_added: String(safeCall(() => { const d = t.dateAdded(); return d ? d.toISOString() : ""; }, ""))
  };
}

function run(argv) {
  const playlistNames = JSON.parse(argv[0]);
  const unclassifiedOnly = argv[1] === "1";
  const limit = argv[2] ? parseInt(argv[2], 10) : null;

  const music = Application("Music");
  const lib = music.playlists.byName("Library");
  const total = lib.tracks.length;

  const playlistTrackIds = new Set();
  const matchedPlaylists = [];
  const playlistObjs = [];

  for (const pname of playlistNames) {
    try {
      const matches = music.playlists.whose({ name: pname })();
      if (matches && matches.length > 0) {
        const pl = matches[0];
        matchedPlaylists.push(pname);
        playlistObjs.push(pl);
        if (pl.tracks.length > 0) {
          const ids = pl.tracks.persistentID();
          for (const id of ids) {
            if (id) playlistTrackIds.add(String(id));
          }
        }
      }
    } catch (e) {
      // Ignore missing or unreadable playlists.
    }
  }

  const seenIds = new Set();
  const libSeenIds = new Set();
  const exported = [];

  if (total > 0) {
    const ids = lib.tracks.persistentID();
    const grps = lib.tracks.grouping();
    let favs = safeCall(() => lib.tracks.favorited(), null);
    if (!favs) {
      favs = safeCall(() => lib.tracks.loved(), []);
    }

    for (let i = 0; i < ids.length; i++) {
      const tid = ids[i] ? String(ids[i]) : "";
      if (!tid) continue;
      libSeenIds.add(tid);
      if (seenIds.has(tid)) continue;

      const inPlaylist = playlistTrackIds.has(tid);
      const isFav = Boolean(favs[i]) || inPlaylist;
      if (!isFav) continue;

      const grp = grps[i] ? String(grps[i]) : "";
      if (unclassifiedOnly && grp.trim() !== "") continue;

      seenIds.add(tid);
      exported.push(readTrackMeta(lib.tracks[i], tid, grp, true));
      if (limit !== null && exported.length >= limit) {
        return JSON.stringify({
          total,
          matchedPlaylists,
          playlistTrackCount: playlistTrackIds.size,
          tracks: exported
        });
      }
    }
  }

  // Fallback for tracks favourited in playlists without being added to Library.
  for (const pl of playlistObjs) {
    if (limit !== null && exported.length >= limit) break;
    let pLen = 0;
    try { pLen = pl.tracks.length; } catch (e) { continue; }
    if (pLen === 0) continue;

    const pIds = pl.tracks.persistentID();
    const pGrps = pl.tracks.grouping();
    for (let i = 0; i < pIds.length; i++) {
      const tid = pIds[i] ? String(pIds[i]) : "";
      if (!tid || libSeenIds.has(tid) || seenIds.has(tid)) continue;

      const grp = pGrps[i] ? String(pGrps[i]) : "";
      if (unclassifiedOnly && grp.trim() !== "") continue;

      seenIds.add(tid);
      exported.push(readTrackMeta(pl.tracks[i], tid, grp, true));
      if (limit !== null && exported.length >= limit) break;
    }
  }

  return JSON.stringify({
    total,
    matchedPlaylists,
    playlistTrackCount: playlistTrackIds.size,
    tracks: exported
  });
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
    return json.loads(stdout) if stdout else None


def export_tracks(
    output_path: Path = TRACKS_FILE,
    batch_size: int = EXPORT_BATCH_SIZE,  # kept for CLI/API backwards compatibility
    limit: int | None = None,
    unclassified_only: bool = False,
) -> list[dict[str, Any]]:
    """Export favourited and liked/favourite-playlist tracks from Music.app."""
    del batch_size
    payload = run_jxa(
        JXA_FAST_EXPORT_SCRIPT,
        [
            json.dumps(list(FAVOURITE_PLAYLIST_NAMES)),
            "1" if unclassified_only else "0",
            str(limit) if limit is not None else "",
        ],
    )
    total = int(payload["total"])
    matched_playlists = payload["matchedPlaylists"]
    playlist_count = int(payload["playlistTrackCount"])
    exported: list[dict[str, Any]] = payload["tracks"]

    print(
        f"Library tracks: {total} | Matched favourite playlists: {matched_playlists or 'none'} "
        f"({playlist_count} playlist tracks)",
        file=sys.stderr,
    )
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
