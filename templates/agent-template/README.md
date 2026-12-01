# <agent-name>

Short description of what `<agent-name>` does.

## Architecture

```text
Input ──► export ──► agent (+cache) ──► validate ──► apply
```

## Prerequisites

- Python 3.10+

## Quickstart

1. Open this directory in `agy`:
   ```bash
   cd agents/<agent-name>
   agy
   ```
2. Ask the agent to run the workflow, or run the CLI directly.

## Safety & Guardrails

- Document dry-run support, backups, and any `PreToolUse` hooks here.

## Tests

```bash
python3 -m unittest discover -s tests -v
```
