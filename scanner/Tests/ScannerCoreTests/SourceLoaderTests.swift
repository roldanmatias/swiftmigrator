import Foundation
import Testing
@testable import ScannerCore

@Suite struct SourceLoaderTests {
    /// Regression: skipping a hidden *file* (`.DS_Store`) also skipped its sibling folders.
    @Test func hiddenFilesDoNotHideTheirSiblings() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = [".DS_Store", ".build/Skip.swift", "Package.swift", "Vendor/Skip.swift", "A/.hidden", "A/One.swift", "A/B/Two.swift"]
        for path in paths {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let loaded = try SourceLoader.load(root: root, excluding: ["Vendor"]).map(\.path)
        #expect(loaded == ["A/B/Two.swift", "A/One.swift"])
    }

    @Test func missingPathThrows() {
        #expect(throws: SourceLoader.NotFound.self) {
            try SourceLoader.load(root: URL(filePath: "/no/such/folder"))
        }
    }
}
