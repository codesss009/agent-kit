# music-agent

A local-first Apple Music subgenre classification agent for macOS.

`music-agent` exports your favourited Apple Music tracks, classifies them into canonical subgenres using artist/release web evidence with SQLite caching, and bulk-applies `Grouping` tags and top-level subgenre playlists back to Music.app.

## Architecture

```text
Music.app ──► export.py ──► tracks.json ──► agent (+web, +cache.db) ──► assignments.json ──► validate.py ──► apply.py ──► Music.app
```

- **Stage 1 (`export.py`)**: Deterministic JXA/`osascript` export of favourited tracks (`favorited == true` or in `Favourite Songs` / `Favourites` / `Favorite Songs` / `Liked Songs`) into `tracks.json`.
- **Stage 2 (`classify-music` skill + `classify_cli.py` + `cache.py`)**: Classifies uncached tracks in 25–50 track chunks using web evidence, caches artist/release lookups in `cache.db`, and appends to `assignments.json`.
- **Stage 3 (`validate.py` + `apply.py`)**: Validates schema and allowed labels, backs up existing `Grouping` values to `backup_grouping.json`, updates `Grouping` tags, and additively syncs top-level subgenre playlists with descriptions.

## Prerequisites

- **macOS** with **Apple Music (`Music.app`)**
- **Python 3.10+** (zero third-party `pip` dependencies—uses Python stdlib + SQLite + `osascript`)
- An agentic CLI such as **Antigravity (`agy`)** to run Stage 2 web classification automatically

## Quickstart

### With Antigravity (`agy`)

1. Open this agent directory in `agy`:
   ```bash
   cd agents/music-agent
   agy
   ```
2. Ask the agent:
   > `run the pipeline`
3. `agy` automatically loads [AGENTS.md](AGENTS.md), registers **Music Agent** under `/agents`, exposes `/classify-music`, and enforces the `.agent/hooks.json` `osascript` safety guard.

### Manual CLI Usage

You can run any stage directly or through the unified `music_agent.py` entrypoint:

```bash
# Check environment & Music.app readiness
python3 music_agent.py doctor

# Stage 1: Export favourited tracks
python3 music_agent.py export

# Stage 2: Inspect classification queue
python3 music_agent.py status
python3 music_agent.py next --chunk-size 30

# Stage 3: Validate & preview changes (no writes)
python3 music_agent.py validate --strict
python3 music_agent.py apply --dry-run

# Apply Grouping tags & playlists to Music.app
python3 music_agent.py apply
```

*(Optional)* Install as an editable package to use the `music-agent` command globally:

```bash
pip install -e .
music-agent doctor
```

## Sample Data Contracts

See [`examples/`](examples/) for sanitized sample inputs and outputs:
- [`examples/tracks.sample.json`](examples/tracks.sample.json) — Stage 1 export format
- [`examples/assignments.sample.json`](examples/assignments.sample.json) — Stage 2 classified output format

## Customization

- **Allowed Subgenres**: Edit `labels.json` or run `python3 music_agent.py add-label "<Subgenre>"`.
- **Playlist Descriptions & Favourites Playlists**: Edit `SUBGENRE_DESCRIPTIONS` and `FAVOURITE_PLAYLIST_NAMES` in `config.py`.
- **Optional Folder Grouping**: Playlists are created at the top level by default (`DEFAULT_PLAYLIST_FOLDER = ""`). Pass `--folder-name "Subgenres"` to `apply` if you prefer a parent folder.

## Safety Guarantees

- **Additive-only playlists**: `apply.py` only adds missing tracks to playlists and never deletes tracks or playlists.
- **PreToolUse `osascript` hook**: `.agent/hooks.json` runs `.agent/hooks/guard_osascript.py` before every `run_command` to block any `osascript` command containing `.delete`.
- **Dry-run & Backup**: `apply.py --dry-run` previews changes without writing, and real runs save existing `Grouping` tags to `backup_grouping.json` plus a full audit log to `apply_log.json`.

## Tests

```bash
python3 -m unittest discover -s tests -v
```
