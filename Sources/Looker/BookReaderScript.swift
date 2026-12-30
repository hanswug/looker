// SPDX-License-Identifier: GPL-2.0-only
import Foundation

/// Document-end isolated-world script: table wrappers, chapter nav, keyboard stepping,
/// top-line reflow anchor, and hidden-safe ready notification.
enum BookReaderScript {
    static let documentEndSource: String = """
    (function() {
      const XHTML_NS = "http://www.w3.org/1999/xhtml";
      const loadId = Number(new URLSearchParams(location.search).get("load") || "0");
      const post = (msg) => {
        try {
          msg.loadId = loadId;
          window.webkit.messageHandlers.\(BookReaderAssets.messageHandlerName).postMessage(msg);
        } catch (_) {}
      };
      const el = (tag) => document.createElementNS ? document.createElementNS(XHTML_NS, tag) : document.createElement(tag);

      if (window.__lookerEnsureStyle) window.__lookerEnsureStyle();

      function wrapTables() {
        const tables = Array.from(document.querySelectorAll("table"));
        for (const table of tables) {
          if (table.closest(".looker-table-wrap")) continue;
          if (table.parentElement && table.parentElement.closest("table")) continue;
          const wrap = el("div");
          wrap.className = "looker-table-wrap";
          table.parentNode.insertBefore(wrap, table);
          wrap.appendChild(table);
        }
      }

      function maxScroll() {
        return Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
      }

      function scrollFraction() {
        const max = maxScroll();
        return max > 0 ? Math.min(1, Math.max(0, window.scrollY / max)) : 0;
      }

      function setDark(dark) {
        if (window.__lookerSetDark) {
          window.__lookerSetDark(dark);
        } else if (document.documentElement) {
          document.documentElement.classList.toggle("looker-dark", !!dark);
        }
        if (window.__looker && window.__looker.onThemeChanged) {
          window.__looker.onThemeChanged();
        }
      }

      function setNav(prevLabel, nextLabel) {
        if (!document.body) return;
        document.querySelectorAll(".looker-nav").forEach((n) => n.remove());
        if (prevLabel) {
          const nav = el("nav");
          nav.className = "looker-nav looker-nav-top";
          const a = el("a");
          a.href = "#";
          a.textContent = prevLabel;
          a.addEventListener("click", (e) => {
            e.preventDefault();
            post({ type: "nav", dir: -1, edge: "top" });
          });
          nav.appendChild(a);
          document.body.insertBefore(nav, document.body.firstChild);
        }
        if (nextLabel) {
          const nav = el("nav");
          nav.className = "looker-nav looker-nav-bottom";
          const a = el("a");
          a.href = "#";
          a.textContent = nextLabel;
          a.addEventListener("click", (e) => {
            e.preventDefault();
            post({ type: "nav", dir: 1, edge: "top" });
          });
          nav.appendChild(a);
          document.body.appendChild(nav);
        }
      }

      // MARK: - Top-line reflow anchor

      let settled = false;
      let restoringAnchor = false;
      let reportTimer = 0;
      let topAnchor = null;

      function captureAnchor() {
        if (!document.body) return;
        const bodyRect = document.body.getBoundingClientRect();
        const xs = [
          Math.max(8, bodyRect.left + 24),
          Math.min(window.innerWidth - 8, bodyRect.left + bodyRect.width * 0.5),
        ];
        const ys = [10, 22, 38];
        if (document.caretRangeFromPoint) {
          for (const y of ys) {
            for (const x of xs) {
              const range = document.caretRangeFromPoint(x, y);
              if (range && range.startContainer && range.startContainer.nodeType === Node.TEXT_NODE) {
                const node = range.startContainer;
                if (node.parentElement && node.parentElement.closest(".looker-nav")) continue;
                const r = document.createRange();
                const off = Math.min(range.startOffset, Math.max(0, node.length - 1));
                r.setStart(node, off);
                r.setEnd(node, Math.min(node.length, off + 1));
                const rect = r.getBoundingClientRect();
                if (rect.height > 0 && rect.bottom > 0 && rect.top < window.innerHeight) {
                  topAnchor = { node, offset: off, top: rect.top, width: window.innerWidth };
                  return;
                }
              }
            }
          }
        }
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
        let node;
        while ((node = walker.nextNode())) {
          if (!node.nodeValue || !node.nodeValue.trim()) continue;
          if (node.parentElement && node.parentElement.closest(".looker-nav, script, style")) continue;
          const r = document.createRange();
          r.selectNodeContents(node);
          const rect = r.getBoundingClientRect();
          if (rect.bottom > 2 && rect.height > 0) {
            topAnchor = { node, offset: 0, top: rect.top, width: window.innerWidth };
            return;
          }
        }
      }

      let restoreTimer = 0;

      function restoreAnchor() {
        if (!settled || !topAnchor || !topAnchor.node || !topAnchor.node.isConnected) return;
        topAnchor.width = window.innerWidth;
        const node = topAnchor.node;
        const off = Math.min(topAnchor.offset, Math.max(0, node.length - 1));
        const r = document.createRange();
        r.setStart(node, off);
        r.setEnd(node, Math.min(node.length, off + 1));
        const rect = r.getBoundingClientRect();
        if (rect.height > 0) {
          const delta = rect.top - topAnchor.top;
          if (Math.abs(delta) > 1) {
            restoringAnchor = true;
            window.scrollBy(0, delta);
            clearTimeout(restoreTimer);
            restoreTimer = setTimeout(() => { restoringAnchor = false; }, 50);
          }
        }
        clearTimeout(reportTimer);
        reportTimer = setTimeout(() => post({ type: "scroll", fraction: scrollFraction() }), 60);
        if (window.__looker && window.__looker.scheduleHighlightsRefresh) {
          window.__looker.scheduleHighlightsRefresh();
        }
      }

      function markSettled() {
        settled = true;
        captureAnchor();
      }

      function scrollToFraction(fraction) {
        const f = Math.min(1, Math.max(0, Number(fraction) || 0));
        window.scrollTo(0, maxScroll() * f);
        if (settled) captureAnchor();
      }

      function scrollToFragment(fragment) {
        if (!fragment) return;
        let target = document.getElementById(fragment);
        if (!target) {
          const named = document.getElementsByName(fragment);
          if (named && named.length > 0) target = named[0];
        }
        if (target && target.scrollIntoView) {
          target.scrollIntoView({ block: "start" });
          if (settled) captureAnchor();
        }
      }

      window.__looker = {
        el,
        post,
        setDark,
        setNav,
        scrollToFraction,
        scrollToFragment,
        scrollFraction,
        markSettled,
        captureAnchor,
        restoreAnchor,
        isSettled: () => settled
      };

      wrapTables();

      let scrollTimer = 0;
      window.addEventListener("scroll", () => {
        if (restoringAnchor) return;
        if (settled) {
          if (topAnchor && Math.abs(window.innerWidth - topAnchor.width) > 0.5) {
            restoreAnchor();
            return;
          }
          captureAnchor();
        }
        if (window.__looker.scheduleHighlightsRefresh) {
          window.__looker.scheduleHighlightsRefresh();
        }
        if (scrollTimer) return;
        scrollTimer = setTimeout(() => {
          scrollTimer = 0;
          post({ type: "scroll", fraction: scrollFraction() });
        }, 40);
      }, { passive: true });

      window.addEventListener("resize", () => {
        restoreAnchor();
      });

      document.addEventListener("keydown", (e) => {
        if (e.metaKey || e.ctrlKey || e.altKey || e.repeat) return;
        const tag = (e.target && e.target.tagName || "").toLowerCase();
        if (tag === "input" || tag === "textarea" || tag === "select") return;

        if (e.key === "ArrowLeft") {
          e.preventDefault();
          post({ type: "nav", dir: -1, edge: "top" });
          return;
        }
        if (e.key === "ArrowRight") {
          e.preventDefault();
          post({ type: "nav", dir: 1, edge: "top" });
          return;
        }
        const atBottom = window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 2;
        const atTop = window.scrollY <= 1;

        if ((e.key === " " && !e.shiftKey) || e.key === "PageDown" || e.key === "ArrowDown") {
          if (atBottom) {
            e.preventDefault();
            post({ type: "nav", dir: 1, edge: "top" });
          }
        } else if ((e.key === " " && e.shiftKey) || e.key === "PageUp" || e.key === "ArrowUp") {
          if (atTop) {
            e.preventDefault();
            post({ type: "nav", dir: -1, edge: "bottom" });
          }
        }
      });

      function waitForLayout() {
        const imgs = Array.from(document.querySelectorAll("img"));
        const imgPromises = imgs.map((img) => {
          if (img.complete) return Promise.resolve();
          return new Promise((res) => {
            img.addEventListener("load", res, { once: true });
            img.addEventListener("error", res, { once: true });
          });
        });
        const fontsReady = document.fonts ? document.fonts.ready.catch(() => {}) : Promise.resolve();
        const timeout = new Promise((res) => setTimeout(res, 800));
        Promise.race([Promise.all([fontsReady, ...imgPromises]), timeout]).then(() => {
          // Use setTimeout instead of requestAnimationFrame so hidden/covered panels still finish restore.
          setTimeout(() => {
            if (window.__looker.onLayoutReady) window.__looker.onLayoutReady();
            post({ type: "ready" });
          }, 0);
        });
      }

      if (document.readyState === "complete") {
        waitForLayout();
      } else {
        window.addEventListener("load", waitForLayout, { once: true });
      }
    })();
    """
}
