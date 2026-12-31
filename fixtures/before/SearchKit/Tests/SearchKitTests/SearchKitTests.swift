import Combine
import XCTest
@testable import SearchKit

final class StubService: ListingSearching {
    var calls: [String] = []
    func search(_ query: String) -> AnyPublisher<[Listing], Error> {
        calls.append(query)
        return Just([Listing(id: 1, title: "Stay for \(query)")])
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher()
    }
}

final class SearchKitTests: XCTestCase {
    func testRapidTypingSearchesOnce() {
        let service = StubService()
        let model = ListingSearchViewModel(service: service, debounceMilliseconds: 20)
        let done = expectation(description: "results")
        let bag = model.$results.dropFirst().sink { _ in done.fulfill() }

        model.query = "p"
        model.query = "pa"
        model.query = "par"
        wait(for: [done], timeout: 2)

        XCTAssertEqual(service.calls, ["par"])
        XCTAssertEqual(model.results, [Listing(id: 1, title: "Stay for par")])
        bag.cancel()
    }

    func testBlankQueryClearsResults() {
        let service = StubService()
        let model = ListingSearchViewModel(service: service, debounceMilliseconds: 20)
        var states: [[Listing]] = []
        let done = expectation(description: "two emissions")
        done.expectedFulfillmentCount = 2
        let bag = model.$results.dropFirst().sink { states.append($0); done.fulfill() }

        model.query = "paris"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { model.query = "  " }
        wait(for: [done], timeout: 2)

        XCTAssertEqual(states.last, [])
        XCTAssertEqual(service.calls, ["paris"])
        bag.cancel()
    }

    func testLoadingFlagTurnsOffAfterResults() {
        let model = ListingSearchViewModel(service: StubService(), debounceMilliseconds: 20)
        let done = expectation(description: "results")
        let bag = model.$results.dropFirst().sink { _ in done.fulfill() }
        model.query = "rome"
        wait(for: [done], timeout: 2)
        XCTAssertFalse(model.isLoading)
        bag.cancel()
    }
}
