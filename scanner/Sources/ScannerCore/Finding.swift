/// Every pattern the scanner knows. The raw value is what appears in `queue.json`.
public enum FindingKind: String, Codable, Sendable, CaseIterable {
    // The four migrations
    case xctestSuite, xctestCase, xctestExpectation
    case observableObject, publishedProperty, observableWrapper
    case completionHandler
    case combineImport, combinePublisherType, combineOperator, combineErrorAfterFlatten, combineStrongSink
    // Concurrency hazards
    case globalMutableState, nonSendablePublicType, sharedSingleton, lockOrQueueState
    case mainQueueDispatch, globalQueueDispatch, blockingWait, unstructuredTask, endlessTask, unownedSelf
    case unboundedTaskGroup, isolatedDeinitWork, multicastHandlers, delegateConformance, storedCallback
    case actorReentrancy, splitReadModifyWrite
    case vendoredImport
    // Existing opt-outs (playbook §5)
    case uncheckedSendable, nonisolatedUnsafe, preconcurrency, assumeIsolated

    /// The playbook rule that fixes this pattern.
    public var rule: String {
        switch self {
        case .globalMutableState, .nonisolatedUnsafe: "R1"
        case .nonSendablePublicType, .sharedSingleton, .uncheckedSendable: "R2"
        case .storedCallback: "R5"
        case .mainQueueDispatch, .assumeIsolated: "R6"
        case .isolatedDeinitWork: "R9"
        case .vendoredImport, .preconcurrency: "R10"
        case .splitReadModifyWrite: "R11"
        case .unboundedTaskGroup: "R12"
        case .completionHandler: "R14"
        case .xctestSuite, .xctestCase, .xctestExpectation: "R15"
        case .globalQueueDispatch: "R19"
        case .actorReentrancy: "R21"
        case .multicastHandlers, .delegateConformance: "R22"
        case .unstructuredTask, .endlessTask, .unownedSelf: "R23"
        case .lockOrQueueState, .blockingWait: "R24"
        case .combineImport, .combinePublisherType, .combineOperator: "R26"
        case .combineErrorAfterFlatten: "R27"
        case .observableObject, .publishedProperty, .observableWrapper: "R28"
        case .combineStrongSink: "R29"
        }
    }

    /// How much this pattern adds to a file's score.
    /// 1 = mechanical edit, 3 = needs a design choice, 5 = a silent behavior bug that needs a regression test.
    public var weight: Int {
        switch self {
        case .nonSendablePublicType, .publishedProperty, .observableWrapper, .combineImport,
             .xctestCase, .vendoredImport, .preconcurrency:
            1
        case .globalMutableState, .sharedSingleton, .mainQueueDispatch, .combinePublisherType,
             .xctestSuite, .xctestExpectation, .storedCallback, .delegateConformance,
             .uncheckedSendable, .nonisolatedUnsafe, .assumeIsolated:
            2
        case .observableObject, .completionHandler, .combineOperator, .lockOrQueueState,
             .globalQueueDispatch, .unstructuredTask, .unboundedTaskGroup, .isolatedDeinitWork,
             .multicastHandlers, .unownedSelf:
            3
        case .blockingWait, .endlessTask, .actorReentrancy, .splitReadModifyWrite,
             .combineErrorAfterFlatten, .combineStrongSink:
            5
        }
    }
}

public struct Finding: Codable, Sendable, Equatable {
    public let kind: FindingKind
    public let rule: String
    public let line: Int
    public let detail: String

    public init(kind: FindingKind, line: Int, detail: String) {
        self.kind = kind
        self.rule = kind.rule
        self.line = line
        self.detail = detail
    }
}
