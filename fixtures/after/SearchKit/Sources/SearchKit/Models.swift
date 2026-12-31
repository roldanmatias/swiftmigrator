public struct Listing: Equatable, Identifiable, Sendable {      // R2.1
    public let id: Int
    public let title: String
    public init(id: Int, title: String) {
        self.id = id
        self.title = title
    }
}

public struct SearchError: Error, Equatable, Sendable {         // R2.1
    public let message: String
    public init(message: String) { self.message = message }
}
