---
name: run-favourite-pipeline
description: Run the incremental Apple Music favourite-track subgenre pipeline (unclassified/new favourites only), show the since-date and preview with confidence, and ask for approval before applying.
---

# Run Favourite Pipeline

Use this skill whenever the user invokes `/run-favourite-pipeline` or asks to run the favourite pipeline.

## Steps

1. **Incremental export, cache lookup, and preview**:
   ```bash
   python3 music_agent.py run-pipeline --preview-only
   ```
   *(If `osascript` fails inside the sandbox with a Music.app / Automation error, re-run with `BypassSandbox: true`.)*

2. **Classify uncached tracks only (if exit code is `1`)**:
   - `run-pipeline` prints the exact uncached tracks as JSON (`track_id`, `artist`, `name`, `album`, `genre`). Do **not** run `status` or `next` redundantly.
   - Follow `classify-music` (`.agent/skills/classify-music/SKILL.md`) to research those artists/releases, save `.tmp_chunk_assignments.json` via `python3 classify_cli.py save --input .tmp_chunk_assignments.json`, remove the temp file, and re-run:
     ```bash
     python3 music_agent.py run-pipeline --preview-only --skip-export
     ```

3. **Present preview verbatim & ask for approval**:
   - Show the `### Favourite Pipeline Preview` block from stdout verbatim.
   - If `0` new tracks, stop. Otherwise ask the user for approval before applying.

4. **Apply on approval**:
   ```bash
   python3 music_agent.py run-pipeline --yes --skip-export
   ```
   *(Use `BypassSandbox: true` if `osascript` requires it.)*
