// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Darwin
import Foundation
import ImageIO

struct IconCandidate: Equatable, Sendable {
    let rel: String
    let href: String
    let sizes: String?
}

/// Pure favicon selection and SSRF protection rules.
enum Favicon {
    static func chooseIconURL(candidates: [IconCandidate], pageURL: URL) -> URL? {
        guard Address.isWebURL(pageURL) else { return nil }

        var best: (url: URL, score: Int)?
        for candidate in candidates {
            let href = candidate.href.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.isEmpty,
                  let resolved = URL(string: href, relativeTo: pageURL)?.absoluteURL,
                  Address.isWebURL(resolved),
                  resolved.pathExtension.lowercased() != "svg"
            else { continue }

            let score = scoreCandidate(candidate, url: resolved)
            if best == nil || score > best!.score {
                best = (resolved, score)
            }
        }
        if let best { return best.url }

        var components = URLComponents()
        components.scheme = pageURL.scheme
        components.host = pageURL.host
        components.port = pageURL.port
        components.path = "/favicon.ico"
        return components.url
    }

    /// A public page may not direct Looker to fetch from localhost or private/link-local addresses,
    /// and an https page may not downgrade to http. A private page may fetch its own icon.
    static func isFetchAllowed(iconURL: URL, pageURL: URL) -> Bool {
        guard Address.isWebURL(iconURL), Address.isWebURL(pageURL),
              let iconHost = iconURL.host, !iconHost.isEmpty,
              let pageHost = pageURL.host, !pageHost.isEmpty
        else { return false }

        if pageURL.scheme?.lowercased() == "https", iconURL.scheme?.lowercased() != "https" {
            return false
        }
        if !isPrivateHost(iconHost) { return true }
        return isPrivateHost(pageHost) && normalizedHost(iconHost) == normalizedHost(pageHost)
    }

    static func isPrivateHost(_ rawHost: String) -> Bool {
        let host = normalizedHost(rawHost)
        guard !host.isEmpty else { return true }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
            return true
        }
        if let v6 = parseIPv6(host) {
            return isPrivateIPv6(v6)
        }
        // Refuse numeric/hex/octal/shorthand IPv4 forms unless it is a strict public dotted-quad IPv4.
        if let lastLabel = host.split(separator: ".").last, isNumericOrHexLabel(lastLabel) {
            guard let v4 = parseStrictDottedIPv4(host) else { return true }
            return isPrivateIPv4(v4)
        }
        return false
    }

    private static func normalizedHost(_ raw: String) -> String {
        var h = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.hasPrefix("[") && h.hasSuffix("]") {
            h = String(h.dropFirst().dropLast())
        }
        if let percent = h.firstIndex(of: "%") {
            h = String(h[..<percent])
        }
        while h.hasSuffix(".") { h.removeLast() }
        return h
    }

    private static func scoreCandidate(_ candidate: IconCandidate, url: URL) -> Int {
        var score = 0
        let rel = candidate.rel.lowercased()
        if rel.contains("apple-touch-icon") {
            score += 40
        } else if rel.contains("icon") {
            score += 50
        }
        if url.pathExtension.lowercased() == "svg" {
            // CoreGraphics cannot decode SVG directly, so prefer raster icons when offered.
            score -= 100
        }
        if let px = parseMaxDimension(candidate.sizes) {
            // Prefer crisp 32–64 px icons over tiny 16 px or giant 512 px ones.
            if (32...64).contains(px) { score += 30 }
            else if (65...192).contains(px) { score += 20 }
            else if px > 0 { score += 10 }
        }
        return score
    }

    private static func parseMaxDimension(_ sizes: String?) -> Int? {
        guard let sizes else { return nil }
        var best: Int?
        for token in sizes.lowercased().split(whereSeparator: \.isWhitespace) {
            let parts = token.split(separator: "x")
            if parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) {
                best = max(best ?? 0, max(w, h))
            }
        }
        return best
    }

    private static func isNumericOrHexLabel(_ label: Substring) -> Bool {
        guard !label.isEmpty else { return false }
        if label.allSatisfy({ $0.isASCII && $0.isNumber }) { return true }
        if label.hasPrefix("0x") {
            let hex = label.dropFirst(2)
            return !hex.isEmpty && hex.allSatisfy(\.isHexDigit)
        }
        return false
    }

    /// Strict canonical decimal dotted-quad IPv4 (no shorthand, no octal leading zeros, no hex).
    private static func parseStrictDottedIPv4(_ host: String) -> UInt32? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var result: UInt32 = 0
        for part in parts {
            guard !part.isEmpty, part.count <= 3,
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  !(part.count > 1 && part.first == "0"),
                  let octet = UInt32(part), octet <= 255
            else { return nil }
            result = (result << 8) | octet
        }
        return result
    }

    private static func isPrivateIPv4(_ ip: UInt32) -> Bool {
        let a = (ip >> 24) & 0xFF
        let b = (ip >> 16) & 0xFF
        if a == 0 || a == 10 || a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 100 && (64...127).contains(b) { return true }
        return false
    }

    private static func parseIPv6(_ host: String) -> [UInt8]? {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, host, &addr) == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }

    private static func isPrivateIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return true }
        // :: (unspecified) and ::1 (loopback)
        let first15Zero = bytes[0..<15].allSatisfy { $0 == 0 }
        if first15Zero && (bytes[15] == 0 || bytes[15] == 1) { return true }
        // fc00::/7 (ULA)
        if (bytes[0] & 0xFE) == 0xFC { return true }
        // fe80::/10 (link-local)
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }
        // ::ffff:a.b.c.d (IPv4-mapped IPv6)
        let isMapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
        if isMapped {
            let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            return isPrivateIPv4(v4)
        }
        return false
    }
}

/// Blocks redirects to private/local hosts when fetching icons for public pages.
private final class FaviconRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    let pageURL: URL

    init(pageURL: URL) {
        self.pageURL = pageURL
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let nextURL = request.url, Favicon.isFetchAllowed(iconURL: nextURL, pageURL: pageURL) else {
            return nil
        }
        return request
    }
}

private struct DecodedImage: @unchecked Sendable {
    let image: NSImage
}

/// Small in-memory, cookie-less favicon cache. Writes nothing to disk.
@MainActor
final class FaviconCache {
    static let shared = FaviconCache()

    private nonisolated static let maxBytes = 512 * 1024
    private static let maxEntries = 100

    private var images: [URL: NSImage] = [:]
    private var order: [URL] = []
    private var inFlight: [URL: Task<NSImage?, Never>] = [:]

    func cached(for iconURL: URL) -> NSImage? {
        images[iconURL]
    }

    func fetch(iconURL: URL, for pageURL: URL) async -> NSImage? {
        guard Favicon.isFetchAllowed(iconURL: iconURL, pageURL: pageURL) else { return nil }
        if let existing = images[iconURL] { return existing }
        if let task = inFlight[iconURL] { return await task.value }

        let task = Task<NSImage?, Never> {
            let decoded = await Self.downloadAndDecode(iconURL: iconURL, pageURL: pageURL)
            return decoded?.image
        }
        inFlight[iconURL] = task
        let result = await task.value
        inFlight[iconURL] = nil

        if let result {
            store(result, for: iconURL)
        }
        return result
    }

    private func store(_ image: NSImage, for url: URL) {
        images[url] = image
        order.removeAll { $0 == url }
        order.append(url)
        if order.count > Self.maxEntries {
            let oldest = order.removeFirst()
            images.removeValue(forKey: oldest)
        }
    }

    private nonisolated static func downloadAndDecode(iconURL: URL, pageURL: URL) async -> DecodedImage? {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 8

        let guardDelegate = FaviconRedirectGuard(pageURL: pageURL)
        let session = URLSession(configuration: config, delegate: guardDelegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: iconURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false

        guard let (bytes, response) = try? await session.bytes(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let finalURL = http.url,
              Favicon.isFetchAllowed(iconURL: finalURL, pageURL: pageURL),
              http.expectedContentLength <= Int64(maxBytes)
        else { return nil }

        var data = Data()
        if http.expectedContentLength > 0 {
            data.reserveCapacity(Int(http.expectedContentLength))
        }
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBytes { return nil }
            }
        } catch {
            return nil
        }
        guard !data.isEmpty else { return nil }

        return await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 64,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            let size = NSSize(width: cg.width, height: cg.height)
            return DecodedImage(image: NSImage(cgImage: cg, size: size))
        }.value
    }
}
