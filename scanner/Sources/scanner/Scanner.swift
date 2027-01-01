import Foundation
import ScannerCore

@main
struct ScannerCommand {
    static let usage = """
    usage: scanner <path> [--output <file>] [--vendored <module>]... [--exclude <folder>]...

      --output    write the JSON queue to a file (default: standard output)
      --vendored  a module you don't migrate: its folder is skipped, its importers get R10
      --exclude   a folder name to skip
    """

    static func main() {
        var arguments = Array(CommandLine.arguments.dropFirst())
        var path: String?
        var output: String?
        var vendored: Set<String> = []
        var excluded: Set<String> = []

        while !arguments.isEmpty {
            let argument = arguments.removeFirst()
            switch argument {
            case "--help", "-h":
                print(usage)
                return
            case "--output", "--vendored", "--exclude":
                guard !arguments.isEmpty else { fail("\(argument) needs a value") }
                let value = arguments.removeFirst()
                if argument == "--output" { output = value }
                else if argument == "--vendored" { vendored.insert(value) }
                else { excluded.insert(value) }
            default:
                guard path == nil, !argument.hasPrefix("-") else { fail("unexpected argument \(argument)") }
                path = argument
            }
        }
        guard let path else { fail("missing <path>") }

        do {
            let files = try SourceLoader.load(root: URL(filePath: path), excluding: excluded.union(vendored))
            let queue = MigrationQueue.build(from: files, vendoredModules: vendored)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var data = try encoder.encode(queue)
            data.append(UInt8(ascii: "\n"))
            if let output {
                try data.write(to: URL(filePath: output), options: .atomic)
            } else {
                FileHandle.standardOutput.write(data)
            }
        } catch {
            fail("\(error)")
        }
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("scanner: \(message)\n\(usage)\n".utf8))
        exit(2)
    }
}
