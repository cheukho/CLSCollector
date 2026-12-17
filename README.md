# CLSCollector

English · [简体中文](README.zh-CN.md)

CLSCollector is a macOS command-line tool that reads news flashes from the Cailian Press (财联社) desktop app using the macOS Accessibility API. It deduplicates entries and saves them locally in SQLite and daily Markdown files.

Written in Swift, it listens for accessibility events and scans the app every two seconds by default as a fallback. Use SQLite to query or export records and Markdown to read or archive them.

## Quick start

- macOS 12 or later
- Xcode or Command Line Tools with Swift 5.9 or later
- The Cailian Press macOS desktop app

Open Cailian Press and go to the **电报** (News Flashes) page. From the project root, build the collector and run a one-time scan.

```bash
swift build -c release
.build/release/cls-collector --once --verbose
```

On the first run, grant your terminal app or `cls-collector` access under **System Settings → Privacy & Security → Accessibility**, then rerun the scan. To collect continuously, run the following command. Press Control-C to stop.

```bash
./start.command
```

You can also double-click `start.command` in Finder. The script builds the executable if it is missing.

## Default output

```text
data/
├── cls_messages.sqlite3
└── markdown/
    ├── 2026-07-23.md
    └── 2026-07-24.md
```

Markdown files are grouped by the local publication date when available, or by the local capture date otherwise. SQLite and Markdown use the same content hash for deduplication. Git ignores the default `data/` directory.

Each Markdown entry includes the source, inferred publication time, time displayed in the app, capture time, client bundle ID, extraction method, content hash, message body, and collapsible raw accessibility text. A hidden `cls-message` marker records the hash. On startup, the collector fills in missing Markdown entries from SQLite.

## Common options

| Option | Purpose |
| --- | --- |
| `--once` | Scan once and exit |
| `--db PATH` | Set the SQLite file path |
| `--md-dir PATH` | Set the Markdown output directory |
| `--no-markdown` | Save to SQLite only |
| `--include-regex REGEX` | Keep scanned messages whose body matches the regular expression |
| `--poll-interval SECONDS` | Set the fallback scan interval, from 0.5 seconds, with a default of 2 seconds |
| `--verbose` | Show diagnostic logs |
| `--help` | List all options |

For example, collect messages that mention announcements (公告) or buybacks (回购).

```bash
.build/release/cls-collector --include-regex '公告|回购'
```

The filter applies to scan results. Markdown backfill uses the records already stored in SQLite.

## Query and export records

Show the 20 most recently inserted records.

```bash
sqlite3 ./data/cls_messages.sqlite3 \
  "SELECT displayed_time, content FROM telegram_messages ORDER BY id DESC LIMIT 20;"
```

Export all records as CSV.

```bash
sqlite3 -header -csv ./data/cls_messages.sqlite3 \
  "SELECT * FROM telegram_messages ORDER BY id;" > cls_messages.csv
```

| Field | Meaning |
| --- | --- |
| `published_at` | Publication time inferred from the app |
| `displayed_time` | Original timestamp shown in the app |
| `captured_at` | Time the collector captured the record |
| `content` | Extracted message body |
| `content_hash` | SHA-256 hash used for deduplication |
| `extraction_method` | Structured row extraction or fallback text extraction |
| `raw_text` | Original text read from accessibility nodes |

When the app shows only a clock time, the collector assumes the current local date. A time more than five minutes in the future is treated as belonging to the previous day.

## Troubleshooting and scope

If the collector saves no messages, confirm that the news feed is loaded and that Accessibility access is enabled. Then inspect the accessibility tree.

```bash
.build/release/cls-collector --dump-tree
```

The collector can read the content exposed by the client. App updates, page changes, and partially loaded lists can affect coverage. Inspect the diagnostic output before sharing it because it may contain text from the app window.

Collection requires a macOS graphical session with the desktop client running. You can transfer the exported files to a Linux server or Docker container for storage.

Use the collector for content you are authorized to save and use under Cailian Press's terms and content usage rules.

## Tests

```bash
swift test
```

## License

The project code is licensed under the [MIT License](LICENSE). The Cailian Press app and its news content are subject to their respective rights and terms.
