# SearchKit: Combine → async/await and `@Published` → `@Observable`

The third fixture (Day 5, Combine half): a listings search view model written the way most pre-2023 SwiftUI code is: `ObservableObject`, `@Published`, a Combine chain of `debounce → removeDuplicates → switchToLatest`, and a `ListingSearching` service that returns publishers.

**Unlike FeedKit and BookingSync, the compiler has nothing to say.** Complete concurrency checking and Swift 6 mode both build with **0 diagnostics** (verified), so this migration is driven entirely by playbook rules and by tests. That is the point of the fixture: an eval case where "the build is green" proves nothing.

```bash
swift build && swift test                                         # baseline: green, 3 XCTest tests (real-time, 20 ms debounce)
swift build -Xswiftc -strict-concurrency=complete                 # 0 warnings
swift build -Xswiftc -swift-version -Xswiftc 6                    # 0 errors
```

Goal: remove Combine from the module. `@MainActor @Observable` model, `async throws` service, one owned `Task` per keystroke, an injected `Clock`, Swift Testing, **zero warnings** in Swift 6 mode, and a regression test for every row marked 🐞.

## Tasks

🐞 = a bug the compiler does **not** report.

| # | File | Planted issue | Expected fix | Rule |
| --- | --- | --- | --- | --- |
| 1 | `Models.swift` | public structs not visibly `Sendable` | `: Sendable` on `Listing`, `SearchError` | R2.1 |
| 2 | `ListingSearching.swift` | protocol returns `AnyPublisher<[Listing], Error>` | `async throws -> [Listing]`, protocol `Sendable` | R26 |
| 3 | `ListingSearchViewModel.swift` | `ObservableObject` + `@Published` | `@MainActor @Observable`; non-state dependencies `@ObservationIgnored` | R28 |
| 4 | `ListingSearchViewModel.swift` | `debounce(for:scheduler: DispatchQueue.main)`: real time, untestable without sleeping | injected `Clock`; `clock.sleep` inside an owned task | R26, R15 |
| 5 | `ListingSearchViewModel.swift` | `removeDuplicates()`, `switchToLatest()` | a `lastSearched` check; cancel the previous task | R26 |
| 6 | `ListingSearchViewModel.swift` | 🐞 `.sink { self.results = … }` stored in `cancellables`: **retain cycle**, the model never deallocates | no stored subscription; the task captures `self` weakly | R23, R29 |
| 7 | `ListingSearchViewModel.swift` | 🐞 `.replaceError(with:)` *after* `switchToLatest`: the first failed search **completes the pipeline**, so every later query is ignored, `errorMessage` is never set and `isLoading` stays `true` | an error is a value: `do/catch` per search | R27 |
| 8 | `ListingSearchViewModel.swift` | 🐞 a stale response can overwrite a newer one when the service ignores cancellation (a second `sink` also owns `isLoading`) | check `Task.isCancelled` before writing state; one place owns `isLoading` | R21, R26 |
| 9 | `ListingSearchViewModel.swift` | the model has no cancel path | `isolated deinit { searchTask?.cancel() }` | R9, R23 |
| 10 | `Package.swift` | tools 5.9 | tools 6.2, `swiftLanguageModes: [.v6]`, warnings as errors | R16 |
| 11 | `SearchKitTests.swift` | XCTest + real-time expectations | Swift Testing + `ManualClock`; regression tests for 6, 7, 8 | R15 |

## Definition of done

- [ ] `swift build` of the `after` package: 0 errors, 0 warnings (Swift 6 mode, warnings as errors).
- [ ] `import Combine` appears in **no** file under `Sources/`.
- [ ] `swift test` green 10 times in a row, no test sleeps on real time.
- [ ] Regression tests: a stale response is dropped (8), an error then a good query still works (7), the model deallocates (6).
- [ ] The report lists every rule applied (R2.1, R15, R16, R21, R23, R26–R29).
