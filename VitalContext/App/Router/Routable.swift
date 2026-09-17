import Foundation
import Combine

protocol Routable: Hashable, Equatable {}

@MainActor
final class Router<Route: Routable>: ObservableObject {
    @Published var path: [Route] = []
    @Published var sheet: Route?

    func push(_ route: Route) {
        path.append(route)
    }

    func pop() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    func popToRoot() {
        path.removeAll()
    }

    func present(_ route: Route) {
        sheet = route
    }

    func dismissSheet() {
        sheet = nil
    }

    func reset() {
        path.removeAll()
        sheet = nil
    }
}
