# TokenBar

A lightweight, native macOS menu bar widget (`NSStatusBar` + `NSPopover`) for monitoring daily token usage, cache hit ratio, and remaining quota limits across **Antigravity (`agy`)** and **OpenCode**.

## Features

- **Menu Bar Pill**: Configurable display (`5h % + Tokens`, `Tokens Only`, or `5h % Only`).
- **Antigravity**:
  - **Remaining Limits**: 5-Hour and Weekly quota progress bars with `% left` and reset countdowns (from `agy usage --json`).
  - **Today's Usage by Model**: Uncached Input tokens, Cache Read tokens, Cache Hit Ratio (`Cache / (In + Cache)`), Output tokens, Thinking tokens, and total for the current local day.
- **OpenCode**:
  - **Today's Usage by Model**: Uncached Input tokens, Cache Read tokens, Cache Hit Ratio, Output tokens, Reasoning tokens, Cost (`$`), and total for the current local day.
- **Zero-Agent / Pure Native Code**: Compiled Objective-C/Cocoa Mach-O binary (`~160 KB` app bundle, `~34 MB` RAM, `0%` idle CPU). Runs no LLM or agent calls and consumes zero tokens. No separate background daemon or `launchd` service is installed—clicking **Quit** exits completely.

## How It Works

- **Antigravity Quotas**: Spawns `agy usage --json` every `300s` (5 minutes) and on manual refresh.
- **Antigravity Daily Tokens**: Scans `~/.gemini/antigravity-cli/conversations/*.db` (and `~/.gemini/antigravity/conversations/*.db` if present) modified since local midnight, opening read-only (`?immutable=1` when `-wal` is absent) and decoding `steps.metadata` timestamps and `gen_metadata.data` protobuf fields.
- **OpenCode Daily Tokens**: Queries `~/.local/share/opencode/opencode.db` (`session_message` where `type = 'assistant' AND time_created >= startOfTodayMs`) every `300s` (5 minutes) and whenever you open the popover.

## Project Structure

```text
token-bar/
├── src/
│   ├── Models.h / Models.m                 # Data models, formatting, cacheHitRatio
│   ├── ProtobufWire.h / ProtobufWire.m     # Zero-dependency protobuf wire-format reader
│   ├── Collectors.h / Collectors.m         # Antigravity & OpenCode read-only collectors
│   ├── PopoverViewController.h / .m        # AppKit popover UI
│   └── main.m                              # NSApplication, NSStatusBar, timers
├── tests/
│   └── TokenBarTests.m                     # Unit tests
├── scripts/
│   └── build_app.sh                        # Builds dist/TokenBar.app
├── .gitignore
└── README.md
```

## Build, Test & Run

### Build `TokenBar.app`
```bash
./scripts/build_app.sh
```

### Launch
```bash
open dist/TokenBar.app
```

To install in `~/Applications`:
```bash
cp -R dist/TokenBar.app ~/Applications/
open ~/Applications/TokenBar.app
```

### Run Unit Tests
```bash
clang -O2 -Wall -Wextra -Wno-unused-parameter -fobjc-arc -mmacosx-version-min=14.0 \
  -framework Foundation -lsqlite3 \
  src/Models.m src/ProtobufWire.m src/Collectors.m tests/TokenBarTests.m \
  -o /tmp/TokenBarTests && /tmp/TokenBarTests && rm /tmp/TokenBarTests
```

## Requirements

- macOS 14.0+
- Xcode Command Line Tools (`clang`, `sqlite3`, `Cocoa`)
- `agy` CLI installed (`~/.local/bin/agy`, `/opt/homebrew/bin/agy`, or `/usr/local/bin/agy`) for Antigravity quota limits
