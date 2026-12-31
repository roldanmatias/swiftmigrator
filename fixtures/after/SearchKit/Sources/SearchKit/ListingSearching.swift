/// The search backend. Now `async throws` (R26): cancellation is the task's, not a subscription's.
public protocol ListingSearching: Sendable {
    func search(_ query: String) async throws -> [Listing]
}
