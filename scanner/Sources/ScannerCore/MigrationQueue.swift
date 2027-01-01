/// Playbook step M3: shared models and globals first, then services, then UI, then tests.
public enum Tier: String, Codable, Sendable, CaseIterable, Comparable {
    case foundation, service, ui, tests

    public static func < (lhs: Tier, rhs: Tier) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    static func classify(path: String, analysis: FileAnalysis) -> Tier {
        let kinds = Set(analysis.findings.map(\.kind))
        if path.split(separator: "/").contains("Tests") || !analysis.imports.isDisjoint(with: ["XCTest", "Testing"]) {
            return .tests
        }
        let uiKinds: Set<FindingKind> = [.observableObject, .publishedProperty, .observableWrapper, .mainQueueDispatch]
        if analysis.imports.contains("SwiftUI") || analysis.usesMainActor || !kinds.isDisjoint(with: uiKinds) {
            return .ui
        }
        if kinds.contains(.globalMutableState) || !analysis.declaresClassOrActor { return .foundation }
        return .service
    }
}

public struct QueueItem: Codable, Sendable, Equatable {
    public var position: Int
    public let path: String
    public let tier: Tier
    public let score: Int
    public let linesOfCode: Int
    public let rules: [String]
    public let findings: [Finding]
}

public struct MigrationQueue: Codable, Sendable, Equatable {
    public struct Summary: Codable, Sendable, Equatable {
        public let filesScanned: Int
        public let filesQueued: Int
        public let findings: Int
        public let findingsByRule: [String: Int]
    }

    public var schemaVersion = 1
    public let summary: Summary
    public let queue: [QueueItem]

    public struct SourceFile: Sendable {
        public let path: String
        public let source: String
        public init(path: String, source: String) {
            self.path = path
            self.source = source
        }
    }

    /// Sum of finding weights, plus 1 point per 50 lines of code.
    static func score(_ findings: [Finding], linesOfCode: Int) -> Int {
        findings.reduce(0) { $0 + $1.kind.weight } + linesOfCode / 50
    }

    public static func build(from files: [SourceFile], vendoredModules: Set<String> = []) -> MigrationQueue {
        var items: [QueueItem] = files.compactMap { file in
            let analysis = Detector.analyze(source: file.source, vendoredModules: vendoredModules)
            guard !analysis.findings.isEmpty else { return nil }
            let lines = file.source.split(separator: "\n").count {
                let text = $0.drop(while: \.isWhitespace)
                return !text.isEmpty && !text.hasPrefix("//")
            }
            return QueueItem(
                position: 0,
                path: file.path,
                tier: Tier.classify(path: file.path, analysis: analysis),
                score: score(analysis.findings, linesOfCode: lines),
                linesOfCode: lines,
                rules: Set(analysis.findings.map(\.rule)).sorted { Int($0.dropFirst())! < Int($1.dropFirst())! },
                findings: analysis.findings
            )
        }
        // Easiest first within a tier; the path breaks ties so the output is deterministic.
        items.sort { ($0.tier, $0.score, $0.path) < ($1.tier, $1.score, $1.path) }
        for index in items.indices { items[index].position = index + 1 }

        let all = items.flatMap(\.findings)
        return MigrationQueue(
            summary: Summary(
                filesScanned: files.count,
                filesQueued: items.count,
                findings: all.count,
                findingsByRule: all.reduce(into: [:]) { $0[$1.rule, default: 0] += 1 }
            ),
            queue: items
        )
    }
}
