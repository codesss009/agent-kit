# agent-kit

A suite of local-first, productized AI agents built with a shared philosophy: **deterministic local I/O + bounded agentic reasoning + strict validation & safety hooks**.

Every agent in this repository is self-contained under [`agents/`](agents/), ships with its own `README.md`, `AGENTS.md`, `.agent/` configuration (skills, custom agent spec, safety hooks), and automated tests.

## Agent Catalog

| Agent | What It Does | Platform | Safety & Guardrails | Docs |
| :--- | :--- | :--- | :--- | :--- |
| **`music-agent`** | Classifies Apple Music favourites into canonical subgenres using web evidence, caches lookups in SQLite, and syncs `Grouping` tags & top-level playlists. | macOS + Music.app (Python 3.10+, zero pip deps) | Additive-only playlists, `--dry-run`, `backup_grouping.json`, `PreToolUse` `.delete` hook | [`agents/music-agent/`](agents/music-agent/README.md) |

## Utilities

| Utility | What It Does | Platform | How It Runs | Docs |
| :--- | :--- | :--- | :--- | :--- |
| **`token-bar`** | macOS menu bar widget showing daily per-model input/cache/output/thinking tokens, cache hit ratio, cost, and Antigravity 5h/weekly remaining limits across Antigravity (`agy`) & OpenCode. | macOS 14+ (Objective-C / Cocoa, zero external deps) | Pure compiled native accessory app (`LSUIElement`), read-only SQLite + `agy usage --json`, 0 LLM tokens | [`utilities/token-bar/`](utilities/token-bar/README.md) |

## Architecture Pattern

```text
Local Source ──► Deterministic Export ──► Agent (+Web / +Cache) ──► Strict Validate ──► Review Gate ──► Deterministic Apply
```

1. **Deterministic Export**: Pulls local state cleanly in batches (never one-by-one chat tool calls).
2. **Bounded Reasoning**: The agent classifies or transforms items using a fixed vocabulary/schema and caches results locally.
3. **Strict Validation & Review Gate**: Rejects schema drift or hallucinated labels before any writes occur.
4. **Safe Apply**: Supports `--dry-run`, automatic backups, audit logs, and `PreToolUse` hooks to block destructive operations.

## Quickstart

### Run an Agent with Antigravity (`agy`)

```bash
git clone https://github.com/<your-username>/agent-kit.git
cd agent-kit/agents/music-agent
agy
```

Then ask the agent:
> `run the pipeline`

### Run Tests Across All Agents

```bash
for dir in agents/*/; do
  if [ -d "${dir}tests" ]; then
    (cd "$dir" && python3 -m unittest discover -s tests -v)
  fi
done
```

## Adding a New Agent

1. Copy [`templates/agent-template/`](templates/agent-template/) to `agents/<new-agent>/`.
2. Implement your deterministic scripts, `AGENTS.md`, `.agent/agents/<new-agent>/agent.json`, and `tests/`.
3. Add a row to the **Agent Catalog** table above.
4. GitHub Actions CI (`.github/workflows/ci.yml`) will automatically discover and test `agents/<new-agent>/tests/`.

## License

[MIT](LICENSE)
