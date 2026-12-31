import os
import Testing
@testable import SearchKit

// MARK: - Doubles

struct Boom: Error {}

/// Scripted search backend: answers immediately, fails, or holds the call until released.
actor StubService: ListingSearching {
    enum Script { case hits, failure, held }
    private var scripts: [String: Script] = [:]
    private var held: [String: CheckedContinuation<[Listing], any Error>] = [:]
    private(set) var calls: [String] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func script(_ query: String, _ script: Script) { scripts[query] = script }

    func search(_ query: String) async throws -> [Listing] {
        calls.append(query)
        waiters.filter { $0.count <= calls.count }.forEach { $0.continuation.resume() }
        waiters.removeAll { $0.count <= calls.count }
        switch scripts[query] ?? .hits {
        case .hits: return [Listing(id: 1, title: "Stay for \(query)")]
        case .failure: throw Boom()
        case .held: return try await withCheckedThrowingContinuation { held[query] = $0 }
        }
    }

    func release(_ query: String) { held.removeValue(forKey: query)?.resume(returning: [Listing(id: 99, title: "STALE")]) }

    func waitForCalls(_ count: Int) async {
        if calls.count >= count { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }
}

/// Wraps the manual clock so a test can wait until the model's debounce timer exists.
final class CountingClock: Clock, Sendable {
    typealias Instant = ManualClock.Instant
    let base = ManualClock()
    private let state = OSAllocatedUnfairLock(initialState: (sleeps: 0, waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)]()))
    var now: Instant { base.now }
    var minimumResolution: Duration { base.minimumResolution }
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let ready: [CheckedContinuation<Void, Never>] = state.withLock { state in
            state.sleeps += 1
            let n = state.sleeps
            let ready = state.waiters.filter { $0.count <= n }.map(\.continuation)
            state.waiters.removeAll { $0.count <= n }
            return ready
        }
        ready.forEach { $0.resume() }
        try await base.sleep(until: deadline, tolerance: tolerance)
    }
    func waitForSleeps(_ count: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let done = state.withLock { state in
                if state.sleeps >= count { return true }
                state.waiters.append((count, continuation))
                return false
            }
            if done { continuation.resume() }
        }
    }
}

// MARK: - Tests

@MainActor
@Suite("ListingSearchViewModel")
struct SearchKitTests {
    let service = StubService()
    let clock = CountingClock()
    let model: ListingSearchViewModel

    init() { model = ListingSearchViewModel(service: service, clock: clock) }

    /// Types, waits for the debounce timer to exist, then lets 300 ms pass.
    var typed = 0
    mutating func type(_ text: String) async {
        model.query = text
        typed += 1
        await clock.waitForSleeps(typed)
    }
    func settle() async {
        await clock.base.waitForSleepers(1)
        clock.base.advance(by: .milliseconds(300))
    }

    @Test("rapid typing searches once, for the last text")
    mutating func coalesces() async {
        for text in ["p", "pa", "par"] { await type(text) }
        await settle()
        await service.waitForCalls(1)
        while model.results.isEmpty { await Task.yield() }
        #expect(await service.calls == ["par"])
        #expect(model.results == [Listing(id: 1, title: "Stay for par")])
        #expect(model.isLoading == false)
    }

    @Test("a blank query clears results without a service call")
    mutating func blankClears() async {
        await type("paris"); await settle()
        while model.results.isEmpty { await Task.yield() }
        await type("   "); await settle()
        while !model.results.isEmpty { await Task.yield() }
        #expect(await service.calls == ["paris"])
    }

    @Test("🐞 R21/R26: a stale response never overwrites a newer one")
    mutating func staleDropped() async {
        await service.script("a", .held)
        await type("a"); await settle()
        await service.waitForCalls(1)
        await type("ab"); await settle()
        while model.results.isEmpty { await Task.yield() }
        await service.release("a")                    // the superseded search "finishes" late
        for _ in 0..<20 { await Task.yield() }        // give a stale write every chance to land
        #expect(model.results == [Listing(id: 1, title: "Stay for ab")])
    }

    @Test("🐞 R27: an error is shown, and the next search still works")
    mutating func errorThenRecovery() async {
        await service.script("boom", .failure)
        await type("boom"); await settle()
        while model.errorMessage == nil { await Task.yield() }
        #expect(model.isLoading == false)
        await type("ok"); await settle()
        while model.results.isEmpty { await Task.yield() }
        #expect(model.errorMessage == nil)
        #expect(model.results == [Listing(id: 1, title: "Stay for ok")])
    }
}

@MainActor
@Suite("Lifetime")
struct LifetimeTests {
    @Test("🐞 R23: dropping the model frees it (no sink-captures-self cycle)")
    func modelDeallocates() async {
        let service = StubService()
        var model: ListingSearchViewModel? = ListingSearchViewModel(service: service, clock: CountingClock())
        weak let weakModel = model
        model?.query = "paris"
        model = nil
        #expect(weakModel == nil)
    }
}
