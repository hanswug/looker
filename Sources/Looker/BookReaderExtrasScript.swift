// SPDX-License-Identifier: GPL-2.0-only
import Foundation

/// Document-end isolated-world script extension: CSS Custom Highlight API marks, exact-index
/// hit selection with context disambiguation, book `::first-letter` dark-mode inspection,
/// and dark-mode image/SVG backing.
enum BookReaderExtrasScript {
    static let source: String = """
    (function() {
      const L = window.__looker;
      if (!L) return;

      const BLOCK_TAGS = new Set([
        "address", "article", "aside", "blockquote", "br", "caption", "dd", "details",
        "dialog", "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form",
        "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "li", "main", "nav",
        "ol", "p", "pre", "section", "summary", "table", "tbody", "td", "tfoot", "th",
        "thead", "tr", "ul"
      ]);
      const SKIP_TAGS = new Set(["head", "script", "style"]);
      const WS_RE = /^[\\t\\n\\v\\f\\r \\u00A0\\u2002-\\u200A\\u202F\\u205F\\u3000]$/;
      const WS_RUN_RE = /[\\t\\n\\v\\f\\r \\u00A0\\u2002-\\u200A\\u202F\\u205F\\u3000]+/g;

      let textIndex = null;
      let activeNeedle = "";
      let activeMatches = [];
      let highlightTimer = 0;
      const firstLetterBlocks = new Set();

      // MARK: - Book ::first-letter / ::first-line inspection

      function splitSelectors(selectorText) {
        const out = [];
        let cur = "";
        let paren = 0;
        let bracket = 0;
        let quote = "";
        for (let i = 0; i < selectorText.length; i++) {
          const ch = selectorText[i];
          if (quote) {
            cur += ch;
            if (ch === quote && selectorText[i - 1] !== "\\\\") quote = "";
          } else if (ch === '"' || ch === "'") {
            quote = ch;
            cur += ch;
          } else if (ch === "(") {
            paren++;
            cur += ch;
          } else if (ch === ")") {
            paren = Math.max(0, paren - 1);
            cur += ch;
          } else if (ch === "[") {
            bracket++;
            cur += ch;
          } else if (ch === "]") {
            bracket = Math.max(0, bracket - 1);
            cur += ch;
          } else if (ch === "," && paren === 0 && bracket === 0) {
            if (cur.trim()) out.push(cur.trim());
            cur = "";
          } else {
            cur += ch;
          }
        }
        if (cur.trim()) out.push(cur.trim());
        return out;
      }

      function scanFirstLetterStyles() {
        firstLetterBlocks.clear();
        const darkRules = [];
        const seenSelectors = new Set();

        function walkRuleList(rules) {
          if (!rules) return;
          for (let i = 0; i < rules.length; i++) {
            const rule = rules[i];
            if (rule.type === CSSRule.STYLE_RULE && rule.selectorText) {
              if (/::?first-(?:letter|line)\\b/i.test(rule.selectorText)) {
                for (const sel of splitSelectors(rule.selectorText)) {
                  const isFirstLetter = /::?first-letter\\b/i.test(sel);
                  const isFirstLine = /::?first-line\\b/i.test(sel);
                  if (!isFirstLetter && !isFirstLine) continue;
                  if (!seenSelectors.has(sel)) {
                    seenSelectors.add(sel);
                    darkRules.push(`html.looker-dark ${sel} { color: #e5e5e7 !important; background-color: transparent !important; }`);
                  }
                  if (isFirstLetter) {
                    const hostSel = sel.replace(/::?first-letter\\b/gi, "").trim();
                    if (hostSel) {
                      try {
                        document.querySelectorAll(hostSel).forEach((node) => firstLetterBlocks.add(node));
                      } catch (_) {}
                    }
                  }
                }
              }
              if (rule.cssRules && rule.cssRules.length > 0) {
                walkRuleList(rule.cssRules);
              }
            } else if (rule.type === CSSRule.IMPORT_RULE && rule.styleSheet) {
              try { walkRuleList(rule.styleSheet.cssRules); } catch (_) {}
            } else if (rule.type === CSSRule.MEDIA_RULE) {
              let matches = true;
              try {
                if (rule.conditionText) matches = window.matchMedia(rule.conditionText).matches;
              } catch (_) {}
              if (matches) walkRuleList(rule.cssRules);
            } else if (rule.cssRules && rule.cssRules.length > 0) {
              walkRuleList(rule.cssRules);
            }
          }
        }

        const sheets = document.styleSheets || [];
        for (let i = 0; i < sheets.length; i++) {
          const sheet = sheets[i];
          const ownerId = sheet.ownerNode && sheet.ownerNode.id;
          if (ownerId === "looker-book-style" || ownerId === "looker-first-letter-style") continue;
          try {
            walkRuleList(sheet.cssRules);
          } catch (_) {}
        }

        const existing = document.getElementById("looker-first-letter-style");
        if (darkRules.length === 0) {
          if (existing) existing.remove();
          return;
        }
        const style = existing || L.el("style");
        style.id = "looker-first-letter-style";
        style.textContent = darkRules.join("\\n");
        if (!existing) (document.head || document.documentElement).appendChild(style);
      }

      function isInsideFirstLetterBlock(node) {
        if (firstLetterBlocks.size === 0) return false;
        let el = node && node.nodeType === Node.ELEMENT_NODE ? node : (node && node.parentElement);
        while (el && el !== document.body) {
          if (firstLetterBlocks.has(el)) return true;
          el = el.parentElement;
        }
        return false;
      }

      // MARK: - Unified DOM text index & CSS Custom Highlight API

      function foldStr(s) {
        return s.normalize("NFD").replace(/[\\u0300-\\u036f]/g, "").toLowerCase();
      }

      function foldQuery(q) {
        return foldStr(String(q || "").trim().replace(WS_RUN_RE, " "));
      }

      function buildTextIndex() {
        if (textIndex) return textIndex;
        let norm = "";
        const positions = [];
        let lastWasSpace = true;

        function pushSpace(node, start, end) {
          if (!lastWasSpace) {
            norm += " ";
            positions.push(node ? { node, start, end } : null);
            lastWasSpace = true;
          }
        }

        function walk(node) {
          if (!node) return;
          if (node.nodeType === Node.ELEMENT_NODE) {
            const tag = node.tagName.toLowerCase();
            if (SKIP_TAGS.has(tag)) return;
            if (node.classList && node.classList.contains("looker-nav")) return;
            const isBlock = BLOCK_TAGS.has(tag);
            if (isBlock) pushSpace(null, 0, 0);
            for (let c = node.firstChild; c; c = c.nextSibling) walk(c);
            if (isBlock) pushSpace(null, 0, 0);
          } else if (node.nodeType === Node.TEXT_NODE) {
            const raw = node.nodeValue || "";
            let i = 0;
            while (i < raw.length) {
              const cp = raw.codePointAt(i);
              const step = cp > 0xFFFF ? 2 : 1;
              const ch = raw.slice(i, i + step);
              if (WS_RE.test(ch)) {
                pushSpace(node, i, i + step);
              } else {
                const folded = foldStr(ch);
                for (let k = 0; k < folded.length; k++) {
                  norm += folded[k];
                  positions.push({ node, start: i, end: i + step });
                  lastWasSpace = false;
                }
              }
              i += step;
            }
          }
        }

        walk(document.body);
        if (norm.endsWith(" ")) {
          norm = norm.slice(0, -1);
          positions.pop();
        }
        textIndex = { norm, positions };
        return textIndex;
      }

      function computeMatches(needle) {
        if (needle === activeNeedle) return activeMatches;
        activeNeedle = needle;
        activeMatches = [];
        if (!needle) return activeMatches;
        const { norm } = buildTextIndex();
        let pos = 0;
        while (pos <= norm.length - needle.length) {
          const idx = norm.indexOf(needle, pos);
          if (idx < 0) break;
          activeMatches.push({ start: idx, end: idx + needle.length });
          pos = idx + needle.length;
        }
        return activeMatches;
      }

      function rangeForMatch(m) {
        const { positions } = buildTextIndex();
        let startPos = null;
        let endPos = null;
        for (let i = m.start; i < m.end; i++) {
          if (positions[i]) {
            if (!startPos) startPos = positions[i];
            endPos = positions[i];
          }
        }
        if (!startPos || !endPos) return null;
        const r = document.createRange();
        r.setStart(startPos.node, startPos.start);
        r.setEnd(endPos.node, endPos.end);
        return r;
      }

      function refreshHighlights() {
        if (typeof CSS === "undefined" || !CSS.highlights || typeof Highlight === "undefined") return;
        if (!activeNeedle || activeMatches.length === 0) {
          CSS.highlights.delete("looker-find");
          return;
        }
        const topBound = -window.innerHeight * 2;
        const bottomBound = window.innerHeight * 3;
        const n = activeMatches.length;

        // Binary search for the first match near or inside the viewport band.
        let lo = 0;
        let hi = n - 1;
        let first = n;
        while (lo <= hi) {
          const mid = (lo + hi) >> 1;
          const r = rangeForMatch(activeMatches[mid]);
          if (!r) { lo = mid + 1; continue; }
          const rect = r.getBoundingClientRect();
          if (rect.bottom >= topBound) {
            first = mid;
            hi = mid - 1;
          } else {
            lo = mid + 1;
          }
        }

        const ranges = [];
        for (let i = first; i < n; i++) {
          const r = rangeForMatch(activeMatches[i]);
          if (!r) continue;
          const rect = r.getBoundingClientRect();
          if (rect.top > bottomBound) break;
          if (rect.bottom < topBound) continue;
          // WebKit paints CSS highlights one letter off in blocks with ::first-letter; skip those.
          if (isInsideFirstLetterBlock(r.startContainer)) continue;
          ranges.push(r);
        }

        if (ranges.length > 0) {
          CSS.highlights.set("looker-find", new Highlight(...ranges));
        } else {
          CSS.highlights.delete("looker-find");
        }
      }

      function scheduleHighlightsRefresh() {
        if (!activeNeedle) return;
        if (highlightTimer) return;
        highlightTimer = setTimeout(() => {
          highlightTimer = 0;
          refreshHighlights();
        }, 80);
      }

      function setHighlights(query) {
        const needle = foldQuery(query);
        computeMatches(needle);
        refreshHighlights();
      }

      function clearHighlightsAndSelection() {
        activeNeedle = "";
        activeMatches = [];
        if (typeof CSS !== "undefined" && CSS.highlights) {
          CSS.highlights.delete("looker-find");
        }
        document.documentElement.classList.remove("looker-at-hit");
        const sel = window.getSelection();
        if (sel) sel.removeAllRanges();
      }

      function commonPrefix(a, b) {
        const n = Math.min(a.length, b.length);
        let k = 0;
        while (k < n && a.charCodeAt(k) === b.charCodeAt(k)) k++;
        return k;
      }

      function commonSuffix(a, b) {
        const n = Math.min(a.length, b.length);
        let k = 0;
        while (k < n && a.charCodeAt(a.length - 1 - k) === b.charCodeAt(b.length - 1 - k)) k++;
        return k;
      }

      function selectMatch(query, targetIndex, expectedCount, ctxBefore, ctxAfter) {
        const needle = foldQuery(query);
        const matches = computeMatches(needle);
        if (matches.length === 0) return false;

        let chosen = 0;
        if (matches.length === expectedCount && targetIndex >= 0 && targetIndex < matches.length) {
          chosen = targetIndex;
        } else {
          const { norm } = buildTextIndex();
          let bestScore = -1;
          let bestDist = Infinity;
          for (let i = 0; i < matches.length; i++) {
            const m = matches[i];
            const b = norm.slice(Math.max(0, m.start - 32), m.start);
            const a = norm.slice(m.end, m.end + 32);
            const score = commonSuffix(b, ctxBefore || "") + commonPrefix(a, ctxAfter || "");
            const dist = Math.abs(i - targetIndex);
            if (score > bestScore || (score === bestScore && dist < bestDist)) {
              bestScore = score;
              bestDist = dist;
              chosen = i;
            }
          }
        }

        const range = rangeForMatch(matches[chosen]);
        if (!range) return false;
        document.documentElement.classList.add("looker-at-hit");
        const sel = window.getSelection();
        if (sel) {
          sel.removeAllRanges();
          sel.addRange(range);
        }
        const rect = range.getBoundingClientRect();
        if (rect.top < 0 || rect.bottom > window.innerHeight) {
          const targetY = Math.max(0, window.scrollY + rect.top - window.innerHeight / 2 + rect.height / 2);
          window.scrollTo(0, targetY);
        }
        if (L.isSettled && L.isSettled()) L.captureAnchor();
        refreshHighlights();
        return true;
      }

      // MARK: - Dark-mode image & inline SVG backing

      function parseColorLuminance(str) {
        if (!str || str === "none" || str === "transparent") return null;
        const m = str.match(/rgba?\\(\\s*(\\d+(?:\\.\\d+)?)\\s*,\\s*(\\d+(?:\\.\\d+)?)\\s*,\\s*(\\d+(?:\\.\\d+)?)(?:\\s*,\\s*(\\d+(?:\\.\\d+)?))?\\s*\\)/i);
        if (!m) return null;
        const a = m[4] !== undefined ? Number(m[4]) : 1;
        if (a < 0.1) return null;
        return (0.2126 * Number(m[1]) + 0.7152 * Number(m[2]) + 0.0722 * Number(m[3])) / 255;
      }

      function applyInlineSVGBacking() {
        const isDark = !!(document.documentElement && document.documentElement.classList.contains("looker-dark"));
        const svgs = Array.from(document.querySelectorAll("svg"));
        for (const svg of svgs) {
          svg.classList.remove("looker-dark-backing", "looker-dark-backing-lg");
          if (!isDark) continue;
          if (svg.querySelector("image")) continue;
          const shapes = svg.querySelectorAll("path, circle, rect, polygon, polyline, line, ellipse, text, tspan, use");
          let sawPaint = false;
          let allLight = true;
          for (const sh of shapes) {
            const cs = getComputedStyle(sh);
            const fl = parseColorLuminance(cs.fill);
            const sl = parseColorLuminance(cs.stroke);
            if (fl !== null) { sawPaint = true; if (fl < 0.55) allLight = false; }
            if (sl !== null) { sawPaint = true; if (sl < 0.55) allLight = false; }
            if (!allLight) break;
          }
          if (sawPaint && allLight) continue;
          const rect = svg.getBoundingClientRect();
          svg.classList.add("looker-dark-backing");
          if (rect.width >= 80 && rect.height >= 40) {
            svg.classList.add("looker-dark-backing-lg");
          }
        }
      }

      function requestImageBacking() {
        applyInlineSVGBacking();
        const imgs = Array.from(document.querySelectorAll("img[src]"));
        const urls = [];
        const seen = new Set();
        for (const img of imgs) {
          if (img.src && img.src.startsWith("looker-book://") && !seen.has(img.src)) {
            seen.add(img.src);
            urls.push(img.src);
          }
        }
        if (urls.length > 0) {
          L.post({ type: "checkImages", urls });
        }
      }

      function applyImageBacking(results) {
        if (!results) return;
        const imgs = Array.from(document.querySelectorAll("img[src]"));
        for (const img of imgs) {
          if (!results[img.src]) continue;
          const rect = img.getBoundingClientRect();
          const w = rect.width || img.naturalWidth || 0;
          const h = rect.height || img.naturalHeight || 0;
          img.classList.add("looker-dark-backing");
          if (w >= 80 && h >= 40) {
            img.classList.add("looker-dark-backing-lg");
          }
        }
      }

      L.setHighlights = setHighlights;
      L.clearSelection = clearHighlightsAndSelection;
      L.selectMatch = selectMatch;
      L.scheduleHighlightsRefresh = scheduleHighlightsRefresh;
      L.applyImageBacking = applyImageBacking;
      L.onThemeChanged = () => {
        applyInlineSVGBacking();
      };
      L.onLayoutReady = () => {
        scanFirstLetterStyles();
        requestImageBacking();
      };
    })();
    """
}
