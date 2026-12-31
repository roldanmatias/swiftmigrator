import Combine

/// The search backend. Legacy style: every call returns a publisher.
public protocol ListingSearching {
    func search(_ query: String) -> AnyPublisher<[Listing], Error>
}
