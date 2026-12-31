// Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// External callers may request a review of one local app. They cannot
/// change search folders, reset preferences or request deletion.
enum ReviewLink {
    static func make(_ app: URL) -> URL? {
        guard let file = localBundle(app) else { return nil }
        var parts = URLComponents()
        parts.scheme = "pear-review"
        parts.host = "inspect"
        parts.queryItems = [URLQueryItem(name: "path", value: file.path)]
        return parts.url
    }

    static func parse(_ url: URL) -> URL? {
        if url.isFileURL { return localBundle(url) }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "pear-review", parts.host?.lowercased() == "inspect",
              parts.path.isEmpty, parts.user == nil, parts.password == nil,
              parts.port == nil, parts.fragment == nil, let items = parts.queryItems,
              items.count == 1, items[0].name == "path",
              let path = items[0].value, valid(path) else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static func valid(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.contains("//"), !path.contains("\0"),
              path.utf8.count < 4096, path.lowercased().hasSuffix(".app") else { return false }
        let parts = path.split(separator: "/")
        return !parts.contains("..") && !parts.contains(".") && (parts.last?.utf8.count ?? 0) > 4
    }

    private static func localBundle(_ url: URL) -> URL? {
        guard url.isFileURL, url.host?.isEmpty != false || url.host?.lowercased() == "localhost",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              valid(url.path) else { return nil }
        return URL(fileURLWithPath: url.path, isDirectory: true)
    }
}
