import Combine
import Foundation

/// Drives the search screen: debounces typing, drops stale responses, publishes state for SwiftUI.
public final class ListingSearchViewModel: ObservableObject {
    @Published public var query = ""
    @Published public private(set) var results: [Listing] = []
    @Published public private(set) var isLoading = false
    @Published public private(set) var errorMessage: String?

    private let service: ListingSearching
    private var cancellables = Set<AnyCancellable>()

    public init(service: ListingSearching, debounceMilliseconds: Int = 300) {
        self.service = service

        $query
            .dropFirst()
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .debounce(for: .milliseconds(debounceMilliseconds), scheduler: DispatchQueue.main)
            .removeDuplicates()
            .setFailureType(to: Error.self)
            .map { [service] (text: String) -> AnyPublisher<(String, [Listing]), Error> in
                if text.isEmpty {
                    return Just((text, [])).setFailureType(to: Error.self).eraseToAnyPublisher()
                }
                return service.search(text).map { (text, $0) }.eraseToAnyPublisher()
            }
            .switchToLatest()
            .replaceError(with: ("", []))
            .receive(on: DispatchQueue.main)
            .sink { (text, listings) in
                self.results = listings
                self.errorMessage = nil
                self.isLoading = false
            }
            .store(in: &cancellables)

        $query
            .dropFirst()
            .map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sink { [weak self] searching in self?.isLoading = searching }
            .store(in: &cancellables)
    }
}
