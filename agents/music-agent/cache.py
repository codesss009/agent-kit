"""SQLite cache for artist/release subgenre lookups."""

from __future__ import annotations

import json
import re
import sqlite3
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

from config import CACHE_DB_FILE, UNSURE_LABEL

_FEAT_RE = re.compile(r"\s+(?:feat\.?|ft\.?|featuring)\s+.*$", re.IGNORECASE)
_BRACKET_NOISE_RE = re.compile(r"\s*[\(\[](?:deluxe|remaster(?:ed)?|explicit|single|ep)[\)\]]", re.IGNORECASE)
_SPACE_RE = re.compile(r"\s+")


def normalize_artist(artist: str) -> str:
    """Normalize an artist name for cache keying."""
    text = (artist or "").strip().lower()
    text = _FEAT_RE.sub("", text)
    text = _SPACE_RE.sub(" ", text).strip()
    return text


def normalize_album(album: str) -> str:
    """Normalize an album/release title for cache keying."""
    text = (album or "").strip().lower()
    text = _BRACKET_NOISE_RE.sub("", text)
    text = _SPACE_RE.sub(" ", text).strip()
    return text


def make_cache_key(artist_norm: str, album_norm: str = "") -> str:
    """Build deterministic cache key from normalized artist and album."""
    return f"{artist_norm}||{album_norm}"


@dataclass
class CacheEntry:
    subgenre: str
    confidence: str
    sources: list[str]
    updated_at: str


class SubgenreCache:
    """Persistent SQLite cache keyed by normalized (artist, album) with artist fallback."""

    def __init__(self, db_path: Path = CACHE_DB_FILE) -> None:
        self.db_path = db_path
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._conn = sqlite3.connect(str(self.db_path))
        self._conn.row_factory = sqlite3.Row
        self._init_schema()

    def _init_schema(self) -> None:
        self._conn.execute(
            """
            CREATE TABLE IF NOT EXISTS artist_cache (
                cache_key TEXT PRIMARY KEY,
                artist_norm TEXT NOT NULL,
                album_norm TEXT NOT NULL,
                subgenre TEXT NOT NULL,
                confidence TEXT NOT NULL,
                sources_json TEXT NOT NULL,
                updated_at TEXT NOT NULL
            )
            """
        )
        self._conn.execute(
            "CREATE INDEX IF NOT EXISTS idx_artist_norm ON artist_cache (artist_norm)"
        )
        self._conn.commit()

    def close(self) -> None:
        self._conn.close()

    def __enter__(self) -> SubgenreCache:
        return self

    def __exit__(self, *_: object) -> None:
        self.close()

    def lookup(self, artist: str, album: str = "") -> CacheEntry | None:
        """Look up by (artist, album) first, then fall back to artist-only."""
        artist_norm = normalize_artist(artist)
        if not artist_norm:
            return None
        album_norm = normalize_album(album)

        keys_to_try = []
        if album_norm:
            keys_to_try.append(make_cache_key(artist_norm, album_norm))
        keys_to_try.append(make_cache_key(artist_norm, ""))

        for key in keys_to_try:
            row = self._conn.execute(
                "SELECT subgenre, confidence, sources_json, updated_at FROM artist_cache WHERE cache_key = ?",
                (key,),
            ).fetchone()
            if row is not None:
                return CacheEntry(
                    subgenre=row["subgenre"],
                    confidence=row["confidence"],
                    sources=json.loads(row["sources_json"]),
                    updated_at=row["updated_at"],
                )
        return None

    def put(
        self,
        artist: str,
        album: str,
        subgenre: str,
        confidence: str,
        sources: list[str],
    ) -> None:
        """Store release-level entry and, when reliable, artist-level fallback."""
        artist_norm = normalize_artist(artist)
        if not artist_norm:
            return
        album_norm = normalize_album(album)
        now = datetime.now(timezone.utc).isoformat()
        sources_json = json.dumps(sources, ensure_ascii=False)

        if album_norm:
            self._upsert(make_cache_key(artist_norm, album_norm), artist_norm, album_norm, subgenre, confidence, sources_json, now)

        # Populate artist-level fallback when classification is reasonably confident and not Unsure.
        if subgenre != UNSURE_LABEL and confidence in ("high", "medium"):
            self._upsert(make_cache_key(artist_norm, ""), artist_norm, "", subgenre, confidence, sources_json, now)

        self._conn.commit()

    def _upsert(
        self,
        cache_key: str,
        artist_norm: str,
        album_norm: str,
        subgenre: str,
        confidence: str,
        sources_json: str,
        updated_at: str,
    ) -> None:
        self._conn.execute(
            """
            INSERT INTO artist_cache (cache_key, artist_norm, album_norm, subgenre, confidence, sources_json, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(cache_key) DO UPDATE SET
                subgenre = excluded.subgenre,
                confidence = excluded.confidence,
                sources_json = excluded.sources_json,
                updated_at = excluded.updated_at
            """,
            (cache_key, artist_norm, album_norm, subgenre, confidence, sources_json, updated_at),
        )
