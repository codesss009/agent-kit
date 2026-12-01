"""Shared configuration, paths, and label helpers for the music classification pipeline."""

from __future__ import annotations

import json
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent

TRACKS_FILE = BASE_DIR / "tracks.json"
ASSIGNMENTS_FILE = BASE_DIR / "assignments.json"
LABELS_FILE = BASE_DIR / "labels.json"
CACHE_DB_FILE = BASE_DIR / "cache.db"
BACKUP_GROUPING_FILE = BASE_DIR / "backup_grouping.json"
APPLY_LOG_FILE = BASE_DIR / "apply_log.json"

EXPORT_BATCH_SIZE = 200
CLASSIFY_CHUNK_SIZE = 30
APPLY_BATCH_SIZE = 50

DEFAULT_PLAYLIST_FOLDER = ""
UNSURE_LABEL = "Unsure / Review"
VALID_CONFIDENCES = ("high", "medium", "low")

SUBGENRE_DESCRIPTIONS: dict[str, str] = {
    "Hard Techno": "High-BPM, driving, distorted techno (140+ BPM) built for peak warehouse energy.",
    "Industrial Techno": "Raw, metallic, abrasive techno blending harsh percussion, noise, and dark atmospheres.",
    "Peak Time Techno": "Big-room, main-stage techno with punchy grooves, dramatic builds, and high-impact drops.",
    "Melodic Techno": "Atmospheric, emotive techno driven by arpeggiated synths, long progressions, and deep basslines.",
    "Deep House": "Warm, soulful, groove-focused house (118–124 BPM) with lush chords and sub-bass.",
    "Tech House": "Club-oriented fusion of crisp techno percussion and funky, rolling house basslines.",
    "Progressive House": "Hypnotic, layered house built on evolving melodies and seamless, extended transitions.",
    "Psy-Trance": "Psychedelic trance featuring fast rolling basslines, squelchy acid leads, and trippy sound design.",
    "Trance": "Uplifting and euphoric electronic music with soaring synth melodies and emotional breakdowns.",
    "Drum & Bass": "Fast breakbeat-driven electronic music (165–175 BPM) anchored by heavy sub-bass.",
    "Ambient / Downtempo": "Chill, beatless or slow-tempo electronic music focused on texture, mood, and space.",
    "EDM": "Mainstream festival and radio-ready electronic dance music with anthemic hooks and drops.",
    "Country": "Traditional and contemporary country storytelling anchored by acoustic guitar, pedal steel, and twang.",
    "Country Pop": "Modern crossover country blending Nashville storytelling with polished pop hooks and production.",
    "Folk-Pop": "Acoustic-driven folk songwriting paired with catchy, anthemic pop melodies.",
    "Indie Folk": "Intimate, alternative folk rooted in acoustic instrumentation and introspective lyricism.",
    "Indie Rock": "Guitar-led independent and alternative rock outside mainstream commercial formulas.",
    "Pop": "Hook-driven contemporary pop music built around crisp production and memorable choruses.",
    "Hip-Hop / Rap": "Rhythmic vocal delivery and beat-driven production spanning rap, trap, and boom-bap.",
    "R&B / Soul": "Smooth, groove-oriented rhythm & blues and soul centered on expressive vocals.",
    "Afrobeats": "West African-rooted pop and dance music driven by syncopated percussion and infectious grooves.",
    "Bass House": "High-energy house music combining 4/4 club grooves with heavy, distorted basslines.",
    "Minimal / Deep Tech": "Stripped-back, hypnotic house and tech grooves built on subtle percussion and deep sub-bass.",
    "UK Garage": "Syncopated 2-step and skippy UK club rhythms with shuffled hi-hats and soulful or bass-heavy chops.",
    "Raw / Hypnotic Techno": "Relentless, stripped-back, atmospheric techno focused on tension, texture, and hypnotic loops.",
    "Soundtrack": "Cinematic film scores and motion picture soundtrack compositions.",
    "Blues Rock": "Guitar-driven rock rooted in blues progressions, gritty riffs, and soulful vocals.",
    "Unsure / Review": "Tracks flagged for manual subgenre review due to limited or conflicting evidence.",
}


def get_subgenre_description(subgenre: str) -> str:
    """Return a clean playlist description for a subgenre label."""
    return SUBGENRE_DESCRIPTIONS.get(
        subgenre,
        f"{subgenre} tracks classified by artist and release evidence.",
    )

# Playlists checked alongside Music.app's `favorited` property (UK & US spellings).
FAVOURITE_PLAYLIST_NAMES = (
    "Favourite Songs",
    "Favourites",
    "Favorite Songs",
    "Liked Songs",
)


def load_labels(labels_path: Path = LABELS_FILE) -> list[str]:
    """Load the allowed subgenre labels from JSON, preserving order."""
    with labels_path.open("r", encoding="utf-8") as fh:
        labels = json.load(fh)
    if not isinstance(labels, list) or not all(isinstance(item, str) and item.strip() for item in labels):
        raise ValueError(f"Invalid labels file at {labels_path}: expected a non-empty list of strings.")
    return labels


def save_labels(labels: list[str], labels_path: Path = LABELS_FILE) -> None:
    """Persist the allowed subgenre labels list atomically."""
    atomic_write_json(labels_path, labels)


def atomic_write_json(path: Path, data: object) -> None:
    """Write JSON to a temporary file and atomically replace the target path."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_suffix(path.suffix + ".tmp")
    with tmp_path.open("w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    tmp_path.replace(path)
