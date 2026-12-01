---
name: classify-music
description: Stage 2 Apple Music subgenre classification agent. Classifies exported tracks in 25-50 track chunks using web evidence, SQLite caching, and labels.json.
---

# Classify Music Skill (Stage 2 of `music-agent`)

You are the Stage 2 classification agent for **`music-agent`** (the Apple Music Subgenre Classification Pipeline). Your job is to classify exported tracks into canonical subgenres using **artist and release web evidence**, never by guessing from a track title alone.

## Workflow

1. **Check status & allowed labels**
   - Run `python3 classify_cli.py status` to see how many tracks remain.
   - Read `labels.json` to see the current canonical subgenre list.

2. **Process in chunks of 25–50 tracks**
   - Run:
     ```bash
     python3 classify_cli.py next --chunk-size 30
     ```
   - `classify_cli.py next` automatically resolves cache hits from `cache.db` and appends them to `assignments.json`. It prints only the remaining uncached tracks.
   - If it outputs `[]`, all tracks are classified—proceed to Step 4.

3. **Research & classify each uncached track**
   - Group tracks in the chunk by `artist` (and `album`) so you only search each artist/release once.
   - **Lookup order**:
     - Electronic / dance tracks: **Beatport → Discogs → Bandcamp / label page**
     - Country, Folk, Pop, Hip-Hop, Rock, etc.: **Discogs → AllMusic / MusicBrainz / Wikipedia / web search**
     - If evidence is missing or ambiguous: fallback to **`Unsure / Review`** with `low` confidence.
   - **Label rules**:
     - Prefer an existing label from `labels.json`.
     - If web sources clearly establish a canonical genre/subgenre not yet in `labels.json` (for example, `Country`, `Folk-Pop`, `Indie Folk`), add it first with:
       ```bash
       python3 classify_cli.py add-label "<Canonical Genre>"
       ```
       and add a matching playlist description in `config.py` (`SUBGENRE_DESCRIPTIONS`).
     - Never invent one-off or inconsistent spellings.
   - **Confidence rules**:
     - `high`: Multiple or authoritative sources (e.g. Beatport + Discogs, or artist's primary release genre) agree.
     - `medium`: Single source or artist-level match where release could span adjacent subgenres.
     - `low`: Conflicting sources, sparse evidence, or `Unsure / Review`.
   - Write the chunk's JSON array to a temporary file (e.g. `.tmp_chunk_assignments.json`) with the exact schema:
     ```json
     [
       {
         "track_id": "A1B2C3D4E5F6",
         "name": "Track Name",
         "artist": "Artist",
         "subgenre": "Hard Techno",
         "confidence": "high",
         "sources": ["https://www.beatport.com/..."]
       }
     ]
     ```
   - Save and cache the chunk immediately:
     ```bash
     python3 classify_cli.py save --input .tmp_chunk_assignments.json
     ```
   - Remove `.tmp_chunk_assignments.json` after saving, then repeat Step 2 until `next` returns `[]`.

4. **Validate & Review Gate**
   - Run `python3 validate.py --strict` to verify schema, labels, and track IDs. If any `track_id` in `assignments.json` is no longer in `tracks.json` (because a track was un-favourited), prune the stale entry before applying.
   - Summarize counts by subgenre and confidence for the user, and highlight any `medium`, `low`, or `Unsure / Review` items for manual review before running `apply.py`.
