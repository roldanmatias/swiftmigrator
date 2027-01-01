import Testing
@testable import ScannerCore

@Suite struct QueueTests {
    private let files: [MigrationQueue.SourceFile] = [
        .init(path: "Tests/ATests.swift", source: "import XCTest\nfinal class T: XCTestCase { func testA() {} }"),
        .init(path: "Sources/Model.swift", source: "import SwiftUI\nfinal class M: ObservableObject {}"),
        .init(path: "Sources/Service.swift", source: "final class S { func f(completion: () -> Void) {} }"),
        .init(path: "Sources/Globals.swift", source: "var a = 0"),
        .init(path: "Sources/Clean.swift", source: "let b = 0"),
    ]

    @Test func followsPlaybookOrderAndDropsCleanFiles() {
        let queue = MigrationQueue.build(from: files)
        #expect(queue.queue.map(\.tier) == [.foundation, .service, .ui, .tests])
        #expect(queue.queue.map(\.position) == [1, 2, 3, 4])
        #expect(queue.summary.filesScanned == 5)
        #expect(queue.summary.filesQueued == 4)
    }

    @Test func easiestFirstWithinATier() {
        let queue = MigrationQueue.build(from: [
            .init(path: "Hard.swift", source: "var a = 0\nvar b = 0"),
            .init(path: "Easy.swift", source: "var c = 0"),
        ])
        #expect(queue.queue.map(\.path) == ["Easy.swift", "Hard.swift"])
    }

    @Test func scoreIsWeightsPlusSize() {
        let findings = [Finding(kind: .blockingWait, line: 1, detail: ""), Finding(kind: .globalMutableState, line: 2, detail: "")]
        #expect(MigrationQueue.score(findings, linesOfCode: 120) == 5 + 2 + 2)
    }

    @Test func inputOrderDoesNotChangeTheOutput() {
        #expect(MigrationQueue.build(from: files) == MigrationQueue.build(from: files.reversed()))
    }
}
