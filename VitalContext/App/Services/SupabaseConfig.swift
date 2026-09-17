import Foundation

// Credentials are injected through Secrets.xcconfig into Info.plist and read from the
// bundle, never committed to source. A "//" in a URL is a comment in xcconfig, so the host
// is stored without a scheme and the scheme is added here. (brief section 2.3)
struct SupabaseConfig: Sendable, Equatable {
    let url: URL
    let anonKey: String

    enum LoadError: LocalizedError, Equatable {
        case missingHost
        case missingAnonKey
        case invalidHost(String)

        var errorDescription: String? {
            switch self {
            case .missingHost:
                return "Supabase is not configured: SUPABASE_URL_HOST is missing. Copy Secrets.xcconfig.example to Secrets.xcconfig and set it, then assign the xcconfig in the target's build configurations."
            case .missingAnonKey:
                return "Supabase is not configured: SUPABASE_ANON_KEY is missing. Set it in Secrets.xcconfig."
            case .invalidHost(let host):
                return "Supabase is not configured: SUPABASE_URL_HOST '\(host)' is not a valid host."
            }
        }
    }

    static func load(from bundle: Bundle = .main) -> Result<SupabaseConfig, LoadError> {
        let host = value(for: "SUPABASE_URL_HOST", in: bundle)
        let anonKey = value(for: "SUPABASE_ANON_KEY", in: bundle)

        guard let host, !host.isEmpty else { return .failure(.missingHost) }
        guard let anonKey, !anonKey.isEmpty else { return .failure(.missingAnonKey) }
        guard let url = URL(string: "https://\(host)"), url.host != nil else {
            return .failure(.invalidHost(host))
        }
        return .success(SupabaseConfig(url: url, anonKey: anonKey))
    }

    // Treats empty and unsubstituted "$(...)" placeholders (xcconfig not yet assigned) as
    // absent, so a missing configuration surfaces a clear message rather than a bogus value.
    private static func value(for key: String, in bundle: Bundle) -> String? {
        guard let raw = bundle.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("$(") { return nil }
        return trimmed
    }
}
