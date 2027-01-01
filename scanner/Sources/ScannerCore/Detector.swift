import SwiftOperators
import SwiftParser
import SwiftSyntax

/// What one source file contains. Purely syntactic: no type checking, no other files.
public struct FileAnalysis: Sendable {
    public var findings: [Finding] = []
    public var imports: Set<String> = []
    public var declaresClassOrActor = false
    public var usesMainActor = false
}

public enum Detector {
    public static func analyze(source: String, vendoredModules: Set<String> = []) -> FileAnalysis {
        let parsed = Parser.parse(source: source)
        // Folding turns flat `a = b` token sequences into operator nodes we can inspect.
        let tree = OperatorTable.standardOperators.foldAll(parsed) { _ in }
        let visitor = PatternVisitor(
            converter: SourceLocationConverter(fileName: "", tree: tree),
            vendoredModules: vendoredModules
        )
        visitor.walk(tree)
        visitor.analysis.findings.sort { ($0.line, $0.kind.rawValue) < ($1.line, $1.kind.rawValue) }
        return visitor.analysis
    }
}

private final class PatternVisitor: SyntaxVisitor {
    var analysis = FileAnalysis()
    private let converter: SourceLocationConverter
    private let vendoredModules: Set<String>

    init(converter: SourceLocationConverter, vendoredModules: Set<String>) {
        self.converter = converter
        self.vendoredModules = vendoredModules
        super.init(viewMode: .sourceAccurate)
    }

    private func report(_ kind: FindingKind, at node: some SyntaxProtocol, _ detail: String) {
        let line = converter.location(for: node.positionAfterSkippingLeadingTrivia).line
        analysis.findings.append(Finding(kind: kind, line: line, detail: detail))
    }

    private var importsCombine: Bool { analysis.imports.contains("Combine") }

    // MARK: Imports and attributes

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        let module = node.path.first?.name.text ?? ""
        analysis.imports.insert(module)
        if module == "Combine" { report(.combineImport, at: node, "import Combine") }
        if vendoredModules.contains(module) { report(.vendoredImport, at: node, "import \(module)") }
        return .visitChildren
    }

    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
        switch node.attributeName.trimmedDescription {
        case "Published": report(.publishedProperty, at: node, "@Published")
        case "StateObject", "ObservedObject", "EnvironmentObject":
            report(.observableWrapper, at: node, node.trimmedDescription)
        case "preconcurrency": report(.preconcurrency, at: node, "@preconcurrency")
        case "unchecked":
            // `@unchecked Sendable` is an attributed type: attribute → attribute list → type.
            if node.parent?.parent?.trimmedDescription.hasSuffix("Sendable") == true {
                report(.uncheckedSendable, at: node, "@unchecked Sendable")
            }
        case "MainActor": analysis.usesMainActor = true
        default: break
        }
        return .visitChildren
    }

    override func visit(_ node: DeclModifierSyntax) -> SyntaxVisitorContinueKind {
        if node.name.text == "nonisolated", node.detail?.detail.text == "unsafe" {
            report(.nonisolatedUnsafe, at: node, "nonisolated(unsafe)")
        }
        return .visitChildren
    }

    // MARK: Types

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        analysis.declaresClassOrActor = true
        let inherited = inheritedNames(node.inheritanceClause)
        if inherited.contains("ObservableObject") {
            report(.observableObject, at: node, "class \(node.name.text): ObservableObject")
        }
        if inherited.contains("XCTestCase") {
            report(.xctestSuite, at: node, "class \(node.name.text): XCTestCase")
        }
        for name in inherited where name.hasSuffix("Delegate") {
            report(.delegateConformance, at: node, "class \(node.name.text): \(name)")
        }
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        analysis.declaresClassOrActor = true
        findReentrancy(in: node)
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        checkSendable(node.name, node.modifiers, node.inheritanceClause, at: node)
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        // Caseless enums are namespaces: there are no values to send.
        let hasCases = node.memberBlock.members.contains { $0.decl.is(EnumCaseDeclSyntax.self) }
        if hasCases { checkSendable(node.name, node.modifiers, node.inheritanceClause, at: node) }
        return .visitChildren
    }

    private func checkSendable(
        _ name: TokenSyntax, _ modifiers: DeclModifierListSyntax,
        _ inheritance: InheritanceClauseSyntax?, at node: some SyntaxProtocol
    ) {
        if isPublic(modifiers), !inheritedNames(inheritance).contains("Sendable") {
            report(.nonSendablePublicType, at: node, "public \(name.text) is not marked Sendable")
        }
    }

    // MARK: Stored properties

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        let isGlobal = node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true
        let isStatic = node.modifiers.contains { $0.name.text == "static" }
        let isMember = node.parent?.is(MemberBlockItemSyntax.self) == true

        for binding in node.bindings where isStored(binding) {
            let name = binding.pattern.trimmedDescription
            let type = binding.typeAnnotation?.type.trimmedDescription ?? ""
            let value = binding.initializer?.value.trimmedDescription ?? ""

            if node.bindingSpecifier.text == "var", isGlobal || isStatic, !hasGlobalActor(node.attributes) {
                report(.globalMutableState, at: node, "\(isStatic ? "static" : "global") var \(name)")
            }
            if isStatic, name == "shared" {
                report(.sharedSingleton, at: node, "static shared instance")
            }
            guard isMember, !isStatic else { continue }
            if ["NSLock", "NSRecursiveLock", "DispatchQueue"].contains(where: { type == $0 || value.hasPrefix("\($0)(") }) {
                report(.lockOrQueueState, at: node, "\(name) guards state by hand")
            }
            if type.contains("->") {
                if type.hasPrefix("[") {
                    report(.multicastHandlers, at: node, "\(name) is a list of closures")
                } else if node.bindingSpecifier.text == "var" {
                    report(.storedCallback, at: node, "stored callback \(name)")
                }
            }
        }
        return .visitChildren
    }

    // MARK: Functions

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        for parameter in node.signature.parameterClause.parameters {
            let label = (parameter.secondName ?? parameter.firstName).text
            let type = parameter.type.trimmedDescription
            let isCompletion = label.hasPrefix("completion") || label == "callback"
            if isCompletion, type.contains("->"), type.contains("Void") {
                let visibility = isPublic(node.modifiers) ? "public " : ""
                report(.completionHandler, at: node, "\(visibility)func \(node.name.text) takes a completion handler")
            }
        }
        if node.name.text.hasPrefix("test"), isInXCTestCase(node) {
            report(.xctestCase, at: node, "func \(node.name.text)")
        }
        findSplitReadModifyWrite(in: node)
        return .visitChildren
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        let isIsolated = node.modifiers.contains { $0.name.text == "isolated" }
        // Cancelling a task from `deinit` is the recommended cleanup, so it doesn't count.
        let doesWork = node.body?.descendants(FunctionCallExprSyntax.self).contains {
            $0.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text != "cancel"
        } ?? false
        if !isIsolated, doesWork {
            report(.isolatedDeinitWork, at: node, "deinit calls methods")
        }
        return .visitChildren
    }

    // MARK: Calls

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let reference = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            switch reference.baseName.text {
            case "Task": checkTask(node)
            case "DispatchSemaphore": report(.blockingWait, at: node, "DispatchSemaphore")
            case "expectation" where analysis.imports.contains("XCTest"):
                report(.xctestExpectation, at: node, "XCTest expectation")
            default: break
            }
        }
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
            checkMemberCall(node, name: member.declName.baseName.text, base: member.base?.trimmedDescription ?? "")
        }
        return .visitChildren
    }

    private func checkMemberCall(_ node: FunctionCallExprSyntax, name: String, base: String) {
        let lowerBase = base.lowercased()
        switch name {
        case "async", "asyncAfter":
            if base == "DispatchQueue.main" {
                report(.mainQueueDispatch, at: node.calledExpression, "DispatchQueue.main.\(name)")
            } else if base.hasPrefix("DispatchQueue.global") {
                report(.globalQueueDispatch, at: node.calledExpression, "DispatchQueue.global().\(name)")
            }
        case "sync" where lowerBase.contains("queue"):
            report(.blockingWait, at: node.calledExpression, "\(base).sync")
        case "wait" where lowerBase.contains("semaphore") || lowerBase.contains("group"):
            report(.blockingWait, at: node.calledExpression, "\(base).wait")
        case "sleep" where base == "Thread":
            report(.blockingWait, at: node.calledExpression, "Thread.sleep")
        case "detached" where base == "Task":
            report(.unstructuredTask, at: node, "Task.detached")
            checkTask(node)
        case "assumeIsolated":
            report(.assumeIsolated, at: node, "\(base).assumeIsolated")
        case "addTask" where isInUnboundedLoop(node):
            report(.unboundedTaskGroup, at: node, "one child task per element")
        case "debounce", "throttle", "switchToLatest", "flatMap", "combineLatest", "removeDuplicates":
            if importsCombine { report(.combineOperator, at: node.calledExpression.lastToken(viewMode: .sourceAccurate)!, ".\(name)") }
        case "replaceError", "catch":
            if importsCombine, base.contains(".switchToLatest()") || base.contains(".flatMap") {
                report(.combineErrorAfterFlatten, at: node.calledExpression.lastToken(viewMode: .sourceAccurate)!,
                       ".\(name) after flattening: the first error ends the pipeline")
            }
        case "sink" where importsCombine:
            if let closure = node.trailingClosure, closure.statements.trimmedDescription.contains("self."),
               closure.signature?.capture?.trimmedDescription.contains("weak self") != true {
                report(.combineStrongSink, at: node.calledExpression.lastToken(viewMode: .sourceAccurate)!,
                       "sink captures self strongly")
            }
        default: break
        }
    }

    private func checkTask(_ node: FunctionCallExprSyntax) {
        if let closure = node.trailingClosure, closure.contains(WhileStmtSyntax.self),
           closure.signature?.capture?.trimmedDescription.contains("weak self") != true {
            report(.endlessTask, at: node, "loop inside a Task that doesn't capture self weakly")
        }
    }

    override func visit(_ node: ClosureCaptureSyntax) -> SyntaxVisitorContinueKind {
        let text = node.trimmedDescription
        if text.hasPrefix("unowned"), text.hasSuffix("self") { report(.unownedSelf, at: node, "[unowned self]") }
        return .visitChildren
    }

    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
        if ["AnyPublisher", "PassthroughSubject", "CurrentValueSubject", "Future"].contains(node.name.text), importsCombine {
            report(.combinePublisherType, at: node, node.name.text)
        }
        return .visitChildren
    }

    // MARK: Bugs the compiler cannot see (heuristics)

    /// An actor method that uses a stored `var`, suspends, then mutates it (R21).
    private func findReentrancy(in actor: ActorDeclSyntax) {
        let variables = actor.memberBlock.members
            .compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .filter { $0.bindingSpecifier.text == "var" }
            .flatMap { $0.bindings.filter(isStored).map(\.pattern.trimmedDescription) }

        for function in actor.memberBlock.members.compactMap({ $0.decl.as(FunctionDeclSyntax.self) }) {
            guard let body = function.body else { continue }
            let suspensions = body.descendants(AwaitExprSyntax.self)
            guard !suspensions.isEmpty else { continue }
            let references = body.descendants(DeclReferenceExprSyntax.self)
            let expressions = body.descendants(ExprSyntax.self)
            // `first`: one finding per method, even if several properties are affected.
            let split = variables.first { variable in
                // Any suspension with a use before it and a write after it.
                return suspensions.contains { suspension in
                    references.contains { $0.baseName.text == variable && $0.position < suspension.position }
                        && expressions.contains { $0.position >= suspension.endPosition && mutates($0, variable) }
                }
            }
            if let split {
                report(.actorReentrancy, at: function, "\(function.name.text) reads \(split), awaits, then writes it")
            }
        }
    }

    private func mutates(_ expression: ExprSyntax, _ variable: String) -> Bool {
        if let infix = expression.as(InfixOperatorExprSyntax.self) {
            let isAssignment = infix.operator.is(AssignmentExprSyntax.self)
                || ["+=", "-="].contains(infix.operator.trimmedDescription)
            return isAssignment && rootName(infix.leftOperand) == variable
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base {
            let mutating = ["append", "insert", "remove", "removeValue", "formUnion", "subtract"]
            return mutating.contains(member.declName.baseName.text) && rootName(base) == variable
        }
        return false
    }

    /// `cache[id]` and `self.cache[id]` both have the root name `cache`.
    private func rootName(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) { return reference.baseName.text }
        if let subscripted = expression.as(SubscriptCallExprSyntax.self) { return rootName(subscripted.calledExpression) }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            if member.base?.trimmedDescription == "self" { return member.declName.baseName.text }
            return member.base.flatMap(rootName)
        }
        return nil
    }

    /// `let x = await a.value` followed by `await a.setValue(…)` (R11).
    private func findSplitReadModifyWrite(in function: FunctionDeclSyntax) {
        guard let body = function.body else { return }
        var readBases: Set<String> = []
        for suspension in body.descendants(AwaitExprSyntax.self) {
            if let read = suspension.expression.as(MemberAccessExprSyntax.self), let base = read.base {
                readBases.insert(base.trimmedDescription)
            } else if let call = suspension.expression.as(FunctionCallExprSyntax.self),
                      let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                      member.declName.baseName.text.hasPrefix("set"), readBases.contains(base.trimmedDescription) {
                report(.splitReadModifyWrite, at: suspension, "read and write of \(base.trimmedDescription) split across awaits")
            }
        }
    }

    // MARK: Helpers

    private func inheritedNames(_ clause: InheritanceClauseSyntax?) -> [String] {
        clause?.inheritedTypes.map { $0.type.trimmedDescription.split(separator: " ").last.map(String.init) ?? "" } ?? []
    }

    private func isPublic(_ modifiers: DeclModifierListSyntax) -> Bool {
        modifiers.contains { $0.name.text == "public" || $0.name.text == "open" }
    }

    private func isStored(_ binding: PatternBindingSyntax) -> Bool {
        guard let accessors = binding.accessorBlock?.accessors else { return true }
        // Observers (`didSet`) keep the property stored; anything else is computed.
        guard case .accessors(let list) = accessors else { return false }
        return list.allSatisfy { ["willSet", "didSet"].contains($0.accessorSpecifier.text) }
    }

    private func hasGlobalActor(_ attributes: AttributeListSyntax) -> Bool {
        attributes.contains { $0.trimmedDescription.hasSuffix("Actor") }
    }

    private func isInXCTestCase(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let parent = current {
            if let type = parent.as(ClassDeclSyntax.self) {
                return inheritedNames(type.inheritanceClause).contains("XCTestCase")
            }
            current = parent.parent
        }
        return false
    }

    /// True inside `for x in collection`, false inside `for _ in 0..<limit` (the bounded pattern).
    private func isInUnboundedLoop(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let parent = current {
            if let loop = parent.as(ForStmtSyntax.self) {
                return loop.awaitKeyword == nil && !loop.sequence.trimmedDescription.contains("..")
            }
            current = parent.parent
        }
        return false
    }
}

extension SyntaxProtocol {
    /// All nodes of one type below this node, in source order.
    func descendants<Node: SyntaxProtocol>(_ type: Node.Type) -> [Node] {
        children(viewMode: .sourceAccurate).flatMap { child in
            (child.as(Node.self).map { [$0] } ?? []) + child.descendants(type)
        }
    }

    func contains<Node: SyntaxProtocol>(_ type: Node.Type) -> Bool {
        !descendants(type).isEmpty
    }
}
