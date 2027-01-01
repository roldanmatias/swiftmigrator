import Foundation

public enum SourceLoader {
    public struct NotFound: Error, CustomStringConvertible {
        public let path: String
        public var description: String { "no such file or directory: \(path)" }
    }

    /// Every `.swift` file below `root`, with paths relative to it.
    /// Skips hidden folders (`.build`, `.git`), package manifests and excluded folder names.
    public static func load(root: URL, excluding: Set<String> = []) throws -> [MigrationQueue.SourceFile] {
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else {
            throw NotFound(path: root.path)
        }
        if !isDirectory.boolValue {
            return [.init(path: root.lastPathComponent, source: try String(contentsOf: root, encoding: .utf8))]
        }
        guard let enumerator = FileManager.default.enumerator(atPath: root.path) else {
            throw NotFound(path: root.path)
        }
        var files: [MigrationQueue.SourceFile] = []
        while let path = enumerator.nextObject() as? String {
            let components = path.split(separator: "/").map(String.init)
            let name = components.last ?? ""
            if name.hasPrefix(".") || excluding.contains(name) {
                // Only for folders: on a file, `skipDescendants` abandons the rest of its parent.
                if enumerator.fileAttributes?[.type] as? FileAttributeType == .typeDirectory {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard name.hasSuffix(".swift"), !name.hasPrefix("Package") else { continue }
            let source = try String(contentsOf: root.appending(path: path), encoding: .utf8)
            files.append(.init(path: path, source: source))
        }
        return files.sorted { $0.path < $1.path }
    }
}
