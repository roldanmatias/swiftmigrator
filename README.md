# swiftmigrator

An AI agent pipeline that migrates Swift codebases to **Swift 6** and modern Swift APIs, file by file. Each file is migrated, compiled, tested and linted, and failed attempts are retried using the compiler and test errors.

Large-scale migrations follow rules that are mostly mechanical but full of edge cases:
- completion handlers → `async`/`await`
- `ObservableObject` → `@Observable`
- Combine pipelines → `async`/`await`
- XCTest → Swift Testing
- strict concurrency (`Sendable`, actors, isolation)

swiftmigrator combines **deterministic tooling** (SwiftSyntax, SwiftPM, the compiler) with an **LLM agent** guided by an explicit, testable playbook.

## Status

| Component | Status |
|---|---|
| Migration playbook (rules the agent follows) | ✅ v2.1 (R1–R29: approachable concurrency, reentrancy, streams, task lifecycle, Combine) |
| Reference fixture FeedKit, migrated by hand (before → after) | ✅ Done |
| Reference fixture BookingSync (actors, async streams, reentrancy), migrated by hand | ✅ Done |
| Reference fixture SearchKit (Combine → async/await, `@Observable`), migrated by hand | ✅ Done |
| Concurrency notes | ✅ Done |
| [`scanner`](scanner/README.md): SwiftSyntax CLI that builds a prioritized queue of files to migrate | ✅ Done |
| `pipeline`: agent loop (migrate → compile → test → lint → retry) with logging | 🚧 Planned |
| Evals, optimizations, orchestration | 🚧 Planned |

## Repository layout

```
swiftmigrator/
├── scanner/                     # SwiftSyntax CLI: scans sources, writes the migration queue (queue.json)
├── playbook/
│   └── MIGRATION_PLAYBOOK.md    # Numbered rules (R1–R29) used as agent prompt context
├── fixtures/
│   ├── before/FeedKit/          # Swift 5 package with planted migration issues
│   │   └── MIGRATION_TASKS.md   # The 20 issues, their expected fixes, and links to the notes
│   ├── after/FeedKit/           # The same package migrated by hand to Swift 6
│   ├── before/BookingSync/      # Harder Swift 5 package: actors, streams, reentrancy, leaked tasks
│   │   └── MIGRATION_TASKS.md   # The 24 issues (6 the compiler can't see) and the rules that fix them
│   ├── after/BookingSync/       # Migrated by hand: Swift 6, per-target approachable concurrency
│   ├── before/SearchKit/        # Swift 5 Combine view model with bugs that produce no diagnostics
│   │   └── MIGRATION_TASKS.md   # The 11 issues (3 are silent bugs) and the rules that fix them
│   └── after/SearchKit/         # Migrated by hand: no Combine, Swift 6, manual-clock tests
└── notes/
    ├── swift6-concurrency.md    # Cheat sheet of the official Swift 6 migration guide
    └── swift_versions.md        # Key features of each Swift release
```

## The playbook

[`playbook/MIGRATION_PLAYBOOK.md`](playbook/MIGRATION_PLAYBOOK.md) is written to be loaded as prompt context for the agent. It contains:

- **Prime directives:** preserve behavior, express what is true now, the compiler is the oracle, prefer safe fixes over unsafe opt-outs.
- **Process:** module-level steps and the per-file build/test/retry loop.
- **Diagnostic → rule lookup table:** maps compiler error text to the rule that fixes it.
- **29 rules**, each with before/after code and edge cases. v1 (R1–R16) covers global state, `Sendable`, isolation, protocol mismatches, `deinit`, unmigrated dependencies, actor reentrancy, task-group limits, public API compatibility, continuations, tests and package settings. v2 (R17–R25) adds per-target isolation defaults, `NonisolatedNonsendingByDefault` via `swift package migrate`, `@concurrent`, isolated conformances, deduplication and holds against reentrancy, streams for push APIs, task ownership and cancellation, the synchronization ladder (never block the cooperative pool) and async cleanup. v2.1 (R26–R29) covers Combine pipelines, errors that terminate a chain, `ObservableObject` → `@Observable` and bridging during a partial migration.
- **Guardrails:** forbidden actions, when each unsafe opt-out is allowed, and when to escalate to a human.
- **A JSON report format** for each file, so the pipeline can log which rules the agent applied.

## The FeedKit fixture

FeedKit is a small news-feed library (about 200 lines) that serves as the reference migration. It backs the core rules (v1).

- `fixtures/before/FeedKit` is written in Swift 5 and contains common pre-concurrency patterns:
  - mutable globals
  - lock-protected singletons
  - callback APIs
  - `DispatchQueue.main.async` UI state
  - an actor `deinit` calling an isolated method
  - a read-modify-write across `await`s
  - an unbounded task group
  - an unmigrated dependency (`LegacyNetworking`)
- `fixtures/after/FeedKit` is the same package in the Swift 6 language mode, using `@Observable` and Swift Testing.

| | Before | After |
|---|---|---|
| Language mode | Swift 5 | Swift 6 (`LegacyNetworking` stays on 5) |
| Warnings with complete concurrency checking | 18 | **0** |
| Tests | 5 XCTest | 9 Swift Testing tests (11 cases), including regression tests for concurrency bugs the compiler can't detect |

Try it:

```bash
cd fixtures/before/FeedKit
swift build -Xswiftc -strict-concurrency=complete   # see the warnings
swift test

cd ../../after/FeedKit
swift build && swift test --parallel                # Swift 6 mode, no warnings
```

## The BookingSync fixture

BookingSync (about 400 lines) is the harder reference migration: an Airbnb-style availability and booking sync library. It is built around the bugs the compiler **can't** see.

- **Reentrancy:** concurrent cache misses fetch N times; two guests book the same nights while the first is suspended in payment.
- **Task lifecycle:** a detached `while true` polling loop that leaks its owner and can't be stopped.
- **Streams:** an unsynchronized multicast delegate, replaced with one `AsyncStream` per subscriber.
- **Pool starvation:** the "obvious" `@unchecked Sendable` migration of a `queue.sync` store **deadlocks** under concurrent async callers. The regression test found it; `sample` showed every cooperative thread blocked in `_dispatch_sync_f_slow`.
- **Approachable concurrency per target:** the library stays nonisolated with `NonisolatedNonsendingByDefault`; the demo app target uses default `MainActor` isolation.

| | Before | After |
|---|---|---|
| Language mode | Swift 5 | Swift 6 (`LegacyCalendarAPI` stays on 5) |
| Warnings with complete concurrency checking (fresh build) | 36 | **0** (Swift 6.3.2 and 6.4.2, warnings as errors) |
| Tests | 6 XCTest | 18 Swift Testing functions (46 cases), 10 green runs in a row, none sleeping on real time |

```bash
cd fixtures/before/BookingSync && swift build -Xswiftc -strict-concurrency=complete
cd ../../after/BookingSync && swift build && swift test && swift run BookingSyncDemo
```

## The SearchKit fixture

SearchKit is a small listings-search view model built on `ObservableObject`, `@Published` and a Combine chain (`debounce → removeDuplicates → switchToLatest`). Complete concurrency checking and the Swift 6 language mode report **nothing**, so the migration is driven only by playbook rules and tests. It is the case where a green build proves nothing.

- **Error ends the pipeline:** after the first failed search, every later query is ignored and the loading flag stays on.
- **Retain cycle:** a stored `sink` captures the view model, so it never deallocates.
- **Stale response:** an older search can overwrite a newer one.

| | Before | After |
|---|---|---|
| Language mode | Swift 5 | Swift 6 (warnings as errors) |
| Diagnostics with complete checking or Swift 6 mode | 0 | **0** |
| Tests | 3 XCTest tests (real-time debounce) | 5 Swift Testing tests on a manual clock, 10 green runs in a row |

```bash
cd fixtures/before/SearchKit && swift build && swift test
cd ../../after/SearchKit && swift build && swift test
```

## Requirements

- Swift 6.0+ toolchain (Xcode 16+) for FeedKit; Swift 6.2+ (Xcode 26+) for the BookingSync and SearchKit `after` fixtures
- Xcode for the `before` tests: they use XCTest, which the Command Line Tools don't include
- Swift 6.4 toolchain for `scanner` (SwiftSyntax 604)
- macOS 14+ for the FeedKit and BookingSync `after` fixtures and both SearchKit packages (Observation framework)

## References

- [Swift 6 Migration Guide](https://docs.swift.org/latest/documentation/migrationguide), the official documentation from swift.org
- [Swift Testing](https://developer.apple.com/documentation/testing)
- [Observation](https://developer.apple.com/documentation/observation)
