import Testing
@testable import ScannerCore

struct DetectorCase: Sendable, CustomTestStringConvertible {
    let name: String
    let source: String
    let kind: FindingKind
    var testDescription: String { name }
}

private func kinds(_ source: String) -> Set<FindingKind> {
    Set(Detector.analyze(source: source).findings.map(\.kind))
}

@Suite struct DetectorTests {
    @Test(arguments: [
        DetectorCase(name: "global var", source: "var total = 0", kind: .globalMutableState),
        DetectorCase(name: "static var", source: "enum E { static var limit = 3 }", kind: .globalMutableState),
        DetectorCase(name: "completion", source: "func load(completion: @escaping (Int) -> Void) {}", kind: .completionHandler),
        DetectorCase(name: "ObservableObject", source: "final class M: ObservableObject {}", kind: .observableObject),
        DetectorCase(name: "main queue", source: "func f() { DispatchQueue.main.async { } }", kind: .mainQueueDispatch),
        DetectorCase(name: "queue.sync", source: "func f() { queue.sync { } }", kind: .blockingWait),
        DetectorCase(name: "endless task", source: "func f() { Task { while true { } } }", kind: .endlessTask),
        DetectorCase(name: "unowned self", source: "func f() { run { [unowned self] in go() } }", kind: .unownedSelf),
        DetectorCase(name: "unchecked", source: "final class C: @unchecked Sendable {}", kind: .uncheckedSendable),
        DetectorCase(name: "nonisolated(unsafe)", source: "nonisolated(unsafe) var x = 0", kind: .nonisolatedUnsafe),
        DetectorCase(name: "task per element", source: "func f() { for u in urls { group.addTask { u } } }", kind: .unboundedTaskGroup),
    ])
    func detects(_ testCase: DetectorCase) {
        #expect(kinds(testCase.source).contains(testCase.kind))
    }

    @Test(arguments: [
        "let total = 0",
        "var doubled: Int { 2 }",
        "@MainActor var total = 0",
        "func f() { var local = 0; local += 1 }",
        "public struct S: Sendable {}",
        "public enum Namespace {}",
        "func f() { for _ in 0..<4 { group.addTask { 1 } } }",
        "actor A { var n = 0; func bump() async { await log(); n += 1 } }",
        "// DispatchQueue.main.async in a comment",
        "func f() { Task { [weak self] in while true { await self?.poll() } } }",
        "final class C { deinit { task?.cancel() } }",
    ])
    func ignoresSafeCode(_ source: String) {
        #expect(kinds(source).isEmpty)
    }

    @Test func reentrancyAcrossTheSecondAwaitIsReportedOnce() {
        let source = """
        actor Booker {
            var nights: Set<Int> = []
            func book(_ n: Int) async {
                await load()
                guard !nights.contains(n) else { return }
                await pay()
                nights.insert(n)
            }
        }
        """
        #expect(Detector.analyze(source: source).findings.map(\.kind) == [.actorReentrancy])
    }

    @Test func errorHandlingAfterSwitchToLatestIsFlagged() {
        let source = """
        import Combine
        let p = query.map { search($0) }.switchToLatest().replaceError(with: [])
        """
        #expect(kinds(source).contains(.combineErrorAfterFlatten))
    }

    @Test func weakSinkIsNotFlagged() {
        let source = """
        import Combine
        func bind() { p.sink { [weak self] in self?.value = $0 }.store(in: &bag) }
        """
        #expect(!kinds(source).contains(.combineStrongSink))
    }

    @Test func reportsLineAndRule() {
        let finding = Detector.analyze(source: "import Foundation\n\nvar total = 0").findings.first
        #expect(finding == Finding(kind: .globalMutableState, line: 3, detail: "global var total"))
        #expect(finding?.rule == "R1")
    }

    @Test func vendoredImportsNeedTheFlag() {
        #expect(kinds("import Legacy").isEmpty)
        #expect(Detector.analyze(source: "import Legacy", vendoredModules: ["Legacy"]).findings.first?.rule == "R10")
    }
}
