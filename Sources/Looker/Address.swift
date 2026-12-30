// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import UniformTypeIdentifiers

enum SearchEngine: String, CaseIterable, Sendable {
    case duckDuckGo
    case google

    var displayName: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .google: "Google"
        }
    }

    func searchURL(encodedQuery: String) -> URL? {
        switch self {
        case .duckDuckGo: URL(string: "https://duckduckgo.com/?q=\(encodedQuery)")
        case .google: URL(string: "https://www.google.com/search?q=\(encodedQuery)")
        }
    }
}

enum AddressTarget: Equatable, Sendable {
    case web(URL)
    case file(URL)
}

enum WebNavigationDecision: Equatable, Sendable {
    case allow
    case openInNewTab(URL)
    case openExternally(URL)
    case cancel
}

enum SupportedFile {
    static let contentTypes: [UTType] = [.pdf, .image, .epub]

    static func isSupported(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .image) || type.conforms(to: .epub)
    }

    static func isPDF(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: .pdf) == true
    }

    static func isEPUB(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: .epub) == true
    }

    static func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func existsAsSupportedFile(_ url: URL) -> Bool {
        guard isSupported(url) else { return false }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return false }
        // Let unpacked .epub folders open into BookTab so they show a clear folder error.
        return !isDir.boolValue || isEPUB(url)
    }
}

/// Turns what he typed in the address field into a local file, an http(s) URL, or a search.
enum Address {
    /// RFC 3986 unreserved characters: leaves nothing ambiguous (like +, &, =) unencoded in q=.
    private static let queryAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func resolveTarget(
        _ input: String,
        engine: SearchEngine = .duckDuckGo,
        fileExists: (URL) -> Bool = SupportedFile.existsAsSupportedFile
    ) -> AddressTarget? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let candidate = localFileCandidate(from: trimmed), fileExists(candidate) {
            return .file(candidate.standardizedFileURL)
        }
        guard let url = resolve(trimmed, engine: engine) else { return nil }
        return .web(url)
    }

    static func resolve(_ input: String, engine: SearchEngine = .duckDuckGo) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(where: \.isWhitespace) { return searchURL(for: trimmed, engine: engine) }

        if let range = trimmed.range(of: "://") {
            let scheme = trimmed[..<range.lowerBound].lowercased()
            if (scheme == "http" || scheme == "https"),
               let url = URL(string: trimmed),
               let host = url.host, !host.isEmpty {
                return url
            }
            return searchURL(for: trimmed, engine: engine)
        }

        // Reject non-http(s) schemes like javascript:, file:, data: (not host:port).
        let authority = String(trimmed.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        if hasNonPortColon(authority) { return searchURL(for: trimmed, engine: engine) }

        let host = stripPort(from: authority)
        if isLocalHost(host) || isIPv4(host) || isBracketedIPv6(host) {
            return URL(string: "http://\(trimmed)") ?? searchURL(for: trimmed, engine: engine)
        }
        if isDomain(host) {
            return URL(string: "https://\(trimmed)") ?? searchURL(for: trimmed, engine: engine)
        }
        return searchURL(for: trimmed, engine: engine)
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    static func searchURL(for query: String, engine: SearchEngine = .duckDuckGo) -> URL? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: queryAllowed) else {
            return nil
        }
        return engine.searchURL(encodedQuery: encoded)
    }

    /// Pure navigation policy for web views: a web page must never open a local file:.
    static func webNavigationDecision(
        url: URL,
        isMainFrame: Bool,
        isLinkActivated: Bool,
        isCommandClick: Bool,
        shouldDownload: Bool
    ) -> WebNavigationDecision {
        if shouldDownload {
            return isWebURL(url) ? .openExternally(url) : .cancel
        }
        if isLinkActivated, isCommandClick, isWebURL(url) {
            return .openInNewTab(url)
        }
        if isWebURL(url) || url.absoluteString.lowercased() == "about:blank" {
            return .allow
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "file" { return .cancel }
        if !isMainFrame, ["about", "blob", "data", "javascript"].contains(scheme) {
            return .allow
        }
        if isLinkActivated, !["javascript", "file", "data"].contains(scheme) {
            return .openExternally(url)
        }
        return .cancel
    }

    private static func localFileCandidate(from trimmed: String) -> URL? {
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed)
        }
        if trimmed.hasPrefix("~/") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded)
        }
        if trimmed.lowercased().hasPrefix("file://"), let url = URL(string: trimmed), url.isFileURL {
            return url
        }
        return nil
    }

    private static func hasNonPortColon(_ authority: String) -> Bool {
        if authority.hasPrefix("[") { return false }
        guard let colon = authority.firstIndex(of: ":") else { return false }
        let after = authority[authority.index(after: colon)...]
        return after.isEmpty || after.count > 5 || !after.allSatisfy(\.isASCII) || !after.allSatisfy(\.isNumber)
    }

    private static func stripPort(from authority: String) -> String {
        if authority.hasPrefix("["), let close = authority.firstIndex(of: "]") {
            return String(authority[...close])
        }
        guard let colon = authority.firstIndex(of: ":") else { return authority }
        return String(authority[..<colon])
    }

    private static func isLocalHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "localhost" || lower.hasSuffix(".localhost")
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.allSatisfy(\.isASCII), let value = Int(part) else { return false }
            return (0...255).contains(value)
        }
    }

    private static func isBracketedIPv6(_ host: String) -> Bool {
        host.hasPrefix("[") && host.hasSuffix("]") && host.contains(":")
    }

    private static func isDomain(_ host: String) -> Bool {
        guard host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."), !host.contains("..") else {
            return false
        }
        let labels = host.split(separator: ".")
        guard labels.count >= 2, let tld = labels.last else { return false }
        return tld.count >= 2 && tld.allSatisfy { $0.isASCII && $0.isLetter }
    }
}
