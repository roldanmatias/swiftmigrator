import Foundation
import Observation

/// Drives the search screen: debounces typing, drops stale responses, publishes state for SwiftUI.
///
/// Migration notes (playbook R26–R29):
/// - `ObservableObject` + `@Published` → `@MainActor @Observable`; views read the properties directly.
/// - The Combine chain becomes one owned `Task` per keystroke: cancel the previous one, sleep for the
///   debounce, search. Cancelling the previous task *is* `switchToLatest`.
/// - `removeDuplicates` is the `lastSearched` check; `replaceError` is gone (an error is a value here).
@MainActor
@Observable
public final class ListingSearchViewModel {
    public var query = "" {
        didSet { if query != oldValue { queryDidChange() } }
    }
    public private(set) var results: [Listing] = []
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

    @ObservationIgnored private let service: any ListingSearching
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var lastSearched: String?

    public init(
        service: any ListingSearching,
        clock: any Clock<Duration> = ContinuousClock(),
        debounce: Duration = .milliseconds(300)
    ) {
        self.service = service
        self.clock = clock
        self.debounce = debounce
    }

    /// R23: the task is owned, and cancelled when the model goes away.
    isolated deinit { searchTask?.cancel() }

    private func queryDidChange() {
        searchTask?.cancel()                                   // switchToLatest
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        isLoading = !text.isEmpty
        searchTask = Task { [weak self, clock, debounce] in    // weak: the task must not keep the model alive
            do { try await clock.sleep(for: debounce) } catch { return }   // superseded during the debounce
            await self?.search(text)
        }
    }

    private func search(_ text: String) async {
        guard text != lastSearched else {                      // removeDuplicates
            isLoading = false
            return
        }
        lastSearched = text
        guard !text.isEmpty else {                             // blank box: clear, no service call
            results = []
            errorMessage = nil
            isLoading = false
            return
        }
        do {
            let found = try await service.search(text)
            guard !Task.isCancelled else { return }            // a newer query owns the state now
            results = found
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            errorMessage = "\(error)"
        }
        isLoading = false
    }
}
