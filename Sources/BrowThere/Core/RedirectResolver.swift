import Foundation

/// Newsletter click-tracking links hide their destination behind an opaque token, and the
/// server adds utm_* when it redirects. Asking for the redirect without following it gives
/// BrowThere the real link to clean and route. The browser would make this same request anyway.
enum RedirectResolver {
    /// host suffix + path prefix of links that only redirect.
    private static let trackers: [(host: String, path: String)] = [
        ("substack.com", "/redirect/"),
    ]

    static func needsResolving(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.scheme?.lowercased() == "https" else { return false }
        return trackers.contains { (host == $0.host || host.hasSuffix("." + $0.host)) && url.path.hasPrefix($0.path) }
    }

    /// The redirect's destination, or nil when it can't be read in time.
    static func resolve(_ url: URL, timeout: TimeInterval = 3) async -> URL? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(from: url, delegate: NoRedirects()),
              let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location"),
              let dest = URL(string: location, relativeTo: url)?.absoluteURL,
              let scheme = dest.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        return dest
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
