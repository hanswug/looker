// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Foundation
import WebKit

@MainActor
final class BookWebView: WKWebView {
    var onDropFiles: (([URL]) -> Void)?
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        DropFiles.supportedURLs(from: sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        DropFiles.supportedURLs(from: sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        DropFiles.supportedURLs(from: sender).isEmpty ? super.prepareForDragOperation(sender) : true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = DropFiles.supportedURLs(from: sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onDropFiles?(urls)
        return true
    }
}

/// Breaks the retain cycle between WKUserContentController and BookTab.
@MainActor
final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: BookTab?
    init(target: BookTab) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handleScriptMessage(message)
    }
}

/// Reader stylesheet and document-start injection script (prevents dark-mode white flashes).
enum BookReaderAssets {
    static let messageHandlerName = "lookerBook"

    static let readerCSS = """
    :where(img) {
      height: auto;
    }
    html {
      box-sizing: border-box;
    }
    body {
      box-sizing: border-box;
      max-width: 40em !important;
      margin-left: auto !important;
      margin-right: auto !important;
      padding: 1.5em clamp(16px, 5vw, 48px) 3em !important;
      overflow-wrap: break-word;
    }
    img, video {
      max-width: 100% !important;
      max-height: 95vh !important;
      object-fit: contain;
    }
    svg {
      max-width: 100% !important;
      max-height: 95vh !important;
    }
    .looker-table-wrap {
      overflow-x: auto;
      max-width: 100%;
      -webkit-overflow-scrolling: touch;
    }
    .looker-nav {
      font-family: -apple-system, BlinkMacSystemFont, sans-serif;
      font-size: 0.875em;
      color: #6e6e73;
      user-select: none;
      -webkit-user-select: none;
    }
    .looker-nav-top {
      margin: 0 0 1.5em 0;
      padding-bottom: 0.6em;
      border-bottom: 1px solid rgba(128, 128, 128, 0.2);
    }
    .looker-nav-bottom {
      margin: 2.5em 0 0 0;
      padding-top: 0.8em;
      border-top: 1px solid rgba(128, 128, 128, 0.2);
      text-align: right;
    }
    .looker-nav a {
      color: inherit !important;
      text-decoration: none !important;
      cursor: pointer;
    }
    .looker-nav a:hover {
      text-decoration: underline !important;
    }
    /* The hit the reader is at. A plain selection turns grey while the find field has the keyboard. */
    html.looker-at-hit ::selection {
      background-color: #ff9f0a !important;
      color: #000000 !important;
    }
    ::highlight(looker-find) {
      background-color: rgba(255, 214, 10, 0.38);
      color: inherit;
    }
    html.looker-dark ::highlight(looker-find) {
      background-color: rgba(255, 214, 10, 0.30);
      color: #ffffff;
    }
    html.looker-dark {
      color-scheme: dark;
      background-color: #1c1c1e !important;
    }
    html.looker-dark body {
      background-color: #1c1c1e !important;
      color: #e5e5e7 !important;
    }
    html.looker-dark body :where(*:not(img):not(svg):not(svg *):not(video):not(canvas):not(picture)) {
      background-color: transparent !important;
      color: #e5e5e7 !important;
      border-color: rgba(255, 255, 255, 0.2) !important;
    }
    html.looker-dark body a,
    html.looker-dark body a * {
      color: #64b5f6 !important;
    }
    html.looker-dark .looker-nav,
    html.looker-dark .looker-nav a {
      color: #98989d !important;
    }
    html.looker-dark img.looker-dark-backing,
    html.looker-dark svg.looker-dark-backing {
      background-color: #f2f2f2 !important;
      border-radius: 4px;
    }
    html.looker-dark img.looker-dark-backing-lg,
    html.looker-dark svg.looker-dark-backing-lg {
      background-color: #f2f2f2 !important;
      border-radius: 0;
      box-shadow: 0 0 0 6px #f2f2f2;
    }
    """

    /// Runs at `.atDocumentStart` so dark background and reader CSS apply before first paint.
    static func documentStartScriptSource(isDark: Bool) -> String {
        let escapedCSS = readerCSS
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")

        return """
        (function() {
          const XHTML_NS = "http://www.w3.org/1999/xhtml";
          const el = (tag) => document.createElementNS ? document.createElementNS(XHTML_NS, tag) : document.createElement(tag);

          function ensureStyle() {
            const root = document.head || document.documentElement;
            if (!root || document.getElementById("looker-book-style")) return;
            const style = el("style");
            style.id = "looker-book-style";
            style.textContent = `\(escapedCSS)`;
            if (root.firstChild) {
              root.insertBefore(style, root.firstChild);
            } else {
              root.appendChild(style);
            }
          }

          function setDark(dark) {
            if (document.documentElement) {
              document.documentElement.classList.toggle("looker-dark", !!dark);
            }
          }

          window.__lookerEnsureStyle = ensureStyle;
          window.__lookerSetDark = setDark;
          setDark(\(isDark ? "true" : "false"));
          ensureStyle();
        })();
        """
    }
}
