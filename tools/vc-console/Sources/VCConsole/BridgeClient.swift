// One HTTP client for everything the console asks of the Windows-side bridge: model calls and
// Supabase dataset reads. Both cross the same container boundary, so they share one transport.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct BridgeClient: Sendable {
    let endpoint: URL

    /// Completion-handler dataTask wrapped in a continuation: the async URLSession API is
    /// patchy across swift-corelibs-foundation versions, this form is not.
    func post(_ path: String, body: [String: Any], timeout: TimeInterval = 180) async -> [String: Any]? {
        guard let url = URL(string: path, relativeTo: endpoint),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        request.timeoutInterval = timeout

        return await withCheckedContinuation { continuation in
            URLSession.shared.dataTask(with: request) { data, _, _ in
                guard let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: json)
            }.resume()
        }
    }
}
