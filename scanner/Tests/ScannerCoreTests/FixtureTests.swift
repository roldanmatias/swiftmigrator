import Foundation
import Testing
@testable import ScannerCore

struct Expectation: Sendable, CustomTestStringConvertible {
    let fixture: String
    let file: String
    let rules: [String]
    var testDescription: String { "\(fixture)/\(file)" }
}

/// Expected rules come from each fixture's `MIGRATION_TASKS.md`, limited to what syntax alone can show.
@Suite struct FixtureTests {
    static func scan(_ fixture: String, state: String = "before") throws -> MigrationQueue {
        let repository = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let vendored: Set<String> = ["LegacyNetworking", "LegacyCalendarAPI"]
        let files = try SourceLoader.load(root: repository.appending(path: "fixtures/\(state)/\(fixture)"), excluding: vendored)
        return MigrationQueue.build(from: files, vendoredModules: vendored)
    }

    @Test(arguments: [
        Expectation(fixture: "FeedKit", file: "Config.swift", rules: ["R1"]),
        Expectation(fixture: "FeedKit", file: "Models.swift", rules: ["R2"]),
        Expectation(fixture: "FeedKit", file: "FeedCache.swift", rules: ["R2", "R24"]),
        Expectation(fixture: "FeedKit", file: "FeedService.swift", rules: ["R10", "R14"]),
        Expectation(fixture: "FeedKit", file: "FeedViewModel.swift", rules: ["R6", "R14", "R26", "R28"]),
        Expectation(fixture: "FeedKit", file: "ReadingTracker.swift", rules: ["R9", "R11"]),
        Expectation(fixture: "FeedKit", file: "ImagePrefetcher.swift", rules: ["R12"]),
        Expectation(fixture: "FeedKit", file: "FeedKitTests.swift", rules: ["R15"]),
        Expectation(fixture: "BookingSync", file: "SyncConfig.swift", rules: ["R1"]),
        Expectation(fixture: "BookingSync", file: "Models.swift", rules: ["R2"]),
        Expectation(fixture: "BookingSync", file: "ReservationStore.swift", rules: ["R2", "R24"]),
        Expectation(fixture: "BookingSync", file: "AvailabilityCache.swift", rules: ["R10", "R21"]),
        Expectation(fixture: "BookingSync", file: "BookingCoordinator.swift", rules: ["R21"]),
        Expectation(fixture: "BookingSync", file: "AvailabilityFeed.swift", rules: ["R10", "R22"]),
        Expectation(fixture: "BookingSync", file: "ConflictResolver.swift", rules: ["R14", "R19"]),
        Expectation(fixture: "BookingSync", file: "SyncEngine.swift", rules: ["R5", "R23"]),
        Expectation(fixture: "BookingSync", file: "BookingViewModel.swift", rules: ["R6", "R9", "R14", "R28"]),
        Expectation(fixture: "BookingSync", file: "BookingSyncTests.swift", rules: ["R15"]),
        Expectation(fixture: "SearchKit", file: "Models.swift", rules: ["R2"]),
        Expectation(fixture: "SearchKit", file: "ListingSearching.swift", rules: ["R26"]),
        Expectation(fixture: "SearchKit", file: "ListingSearchViewModel.swift", rules: ["R26", "R27", "R28", "R29"]),
        Expectation(fixture: "SearchKit", file: "SearchKitTests.swift", rules: ["R15"]),
    ])
    func findsPlantedIssues(_ expected: Expectation) throws {
        let item = try #require(try Self.scan(expected.fixture).queue.first { $0.path.hasSuffix("/" + expected.file) })
        let missing = Set(expected.rules).subtracting(item.rules)
        #expect(missing.isEmpty, "found only \(item.rules)")
    }

    @Test(arguments: ["FeedKit", "BookingSync", "SearchKit"])
    // Not zero: migrated code keeps deprecated callbacks and documented opt-outs, and a
    // fixed reentrancy (dedup, hold) still reads, awaits and writes.
    func migratedCodeScoresLower(_ fixture: String) throws {
        let before = try Self.scan(fixture).queue.reduce(0) { $0 + $1.score }
        let after = try Self.scan(fixture, state: "after").queue.reduce(0) { $0 + $1.score }
        #expect(after < before, "before \(before), after \(after)")
    }
}
