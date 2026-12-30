// SPDX-License-Identifier: GPL-2.0-only
import Foundation
import WebKit

/// Serves an EPUB's entries under `looker-book://<tab-token>/<archive-path>` off the main thread,
/// enforcing a strict Content-Security-Policy and honouring task cancellation on `stop`.
@MainActor
final class BookSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "looker-book"
    static let cspHeader = "default-src 'none'; img-src looker-book: data:; style-src looker-book: data: 'unsafe-inline'; font-src looker-book: data:; media-src looker-book: data:;"

    let tabToken: String
    var book: EpubBook?

    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    override init() {
        self.tabToken = UUID().uuidString.lowercased()
        super.init()
    }

    func url(forArchivePath path: String, fragment: String? = nil, loadID: UInt64? = nil) -> URL? {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = tabToken
        components.path = "/" + trimmed
        if let loadID {
            components.queryItems = [URLQueryItem(name: "load", value: String(loadID))]
        }
        components.fragment = fragment
        return components.url
    }

    func archivePath(from url: URL) -> String? {
        guard url.scheme?.lowercased() == Self.scheme,
              url.host?.lowercased() == tabToken
        else { return nil }
        let raw = url.path
        return raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
    }

    func cancelAll() {
        for task in activeTasks.values { task.cancel() }
        activeTasks.removeAll()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        guard let url = urlSchemeTask.request.url,
              let path = archivePath(from: url),
              let book
        else {
            finish(task: urlSchemeTask, url: urlSchemeTask.request.url, statusCode: 404, mimeType: "text/plain", body: Data())
            return
        }

        if book.isEncryptedFont(path: path) {
            finish(task: urlSchemeTask, url: url, statusCode: 404, mimeType: "application/octet-stream", body: Data())
            return
        }

        let isChapter = book.spineIndex(forPath: path) != nil
        let manifestMediaType = book.manifestItem(forPath: path)?.mediaType

        let work = Task { @MainActor [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { () -> Result<(Data, String), EpubError>? in
                guard !Task.isCancelled else { return nil }
                let raw: Data
                do {
                    raw = try book.archive.read(path: path)
                } catch let error as EpubError {
                    return .failure(error)
                } catch {
                    return .failure(.damagedFile)
                }
                guard !Task.isCancelled else { return nil }
                if isChapter || Self.isMarkupMediaType(manifestMediaType, path: path) {
                    let prepared = EpubHTML.prepareChapter(raw)
                    return .success((prepared.data, prepared.mimeType))
                }
                let mime = Self.resolveMimeType(manifestMediaType: manifestMediaType, path: path)
                return .success((raw, mime))
            }.value

            // Never touch urlSchemeTask if stop() already removed it.
            guard let self, !Task.isCancelled, self.activeTasks.removeValue(forKey: taskID) != nil else {
                return
            }

            switch loaded {
            case .success(let (body, mime)):
                self.finish(task: urlSchemeTask, url: url, statusCode: 200, mimeType: mime, body: body)
            case .failure(let error) where isChapter:
                urlSchemeTask.didFailWithError(error)
            case .failure, .none:
                self.finish(task: urlSchemeTask, url: url, statusCode: 404, mimeType: "text/plain", body: Data())
            }
        }
        activeTasks[taskID] = work
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        activeTasks.removeValue(forKey: taskID)?.cancel()
    }

    private func finish(
        task: any WKURLSchemeTask,
        url: URL?,
        statusCode: Int,
        mimeType: String,
        body: Data
    ) {
        let responseURL = url ?? URL(string: "\(Self.scheme)://\(tabToken)/")!
        let contentType = mimeType.hasPrefix("text/") || mimeType == "application/xhtml+xml"
            ? "\(mimeType); charset=utf-8"
            : mimeType
        let headers: [String: String] = [
            "Content-Type": contentType,
            "Content-Length": "\(body.count)",
            "Content-Security-Policy": Self.cspHeader,
            "Cache-Control": "no-store",
        ]
        if let response = HTTPURLResponse(
            url: responseURL,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) {
            task.didReceive(response)
            task.didReceive(body)
            task.didFinish()
        } else {
            task.didFailWithError(URLError(.cannotLoadFromNetwork))
        }
    }

    private nonisolated static func isMarkupMediaType(_ mediaType: String?, path: String) -> Bool {
        if let mt = mediaType?.lowercased(),
           mt == "application/xhtml+xml" || mt == "text/html"
        {
            return true
        }
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "xhtml" || ext == "html" || ext == "htm"
    }

    private nonisolated static func resolveMimeType(manifestMediaType: String?, path: String) -> String {
        if let mt = manifestMediaType?.trimmingCharacters(in: .whitespacesAndNewlines), !mt.isEmpty {
            return mt
        }
        switch (path as NSString).pathExtension.lowercased() {
        case "css": return "text/css"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "mp4": return "video/mp4"
        case "ncx": return "application/x-dtbncx+xml"
        default: return "application/octet-stream"
        }
    }
}
