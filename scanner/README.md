# scanner

A SwiftSyntax command-line tool that reads Swift sources and writes a JSON queue of files to migrate. It is the deterministic first stage of swiftmigrator: no model, no compiler, same input → same output.

```bash
swift run scanner ../fixtures/before \
  --vendored LegacyNetworking --vendored LegacyCalendarAPI \
  --output queue.json
swift test
```

Needs a Swift 6.4 toolchain (SwiftSyntax 604) with Swift Testing. [`queue.json`](queue.json) is the output of the command above.

| Option | Effect |
| --- | --- |
| `--output <file>` | write to a file instead of standard output |
| `--vendored <module>` | a module you don't migrate: its folder is skipped and files importing it get R10 |
| `--exclude <folder>` | skip folders with this name |

Hidden folders and `Package.swift` are always skipped.

## What it detects

Each finding carries a [playbook](../playbook/MIGRATION_PLAYBOOK.md) rule, a line number and a weight.

- **Migrations:** XCTest, `ObservableObject` / `@Published`, completion handlers, Combine.
- **Concurrency hazards:** global mutable state, missing `Sendable` on public types, manual locks and queues, blocking waits, GCD dispatch, leaked tasks, unbounded task groups, `deinit` work, existing opt-outs.
- **Silent bugs (heuristics):** actor reentrancy, read-modify-write split across `await`s, a `sink` that retains `self`, `.replaceError` after `switchToLatest`.

## Score and order

- **Score** = sum of finding weights + 1 per 50 lines of code (blank and comment lines excluded). Weights: 1 mechanical edit, 2–3 needs a design choice, 5 silent behavior bug.
- **Order** follows playbook step M3: `foundation` (globals and shared types) → `service` → `ui` → `tests`. Within a tier, lowest score first.
- Files with no findings are not queued.

## Limits

The scanner sees syntax, one file at a time. It has no types and no call graph.

- **Findings are candidates, not diagnoses.** A correctly fixed reentrancy (in-flight dedup, hold) still reads, awaits and writes, so it is still reported as R21.
- **It misses what needs types or several files:** a class that is non-`Sendable` only because of how another file uses it, non-`public` types, `static let` of a main-actor type (R8), per-target isolation settings (R17, R18).
- **Names are used as hints:** completion handlers must be called `completion…` or `callback`, and `queue.sync` is found by the word "queue".
- **Order is by tier, not by dependency graph.**
