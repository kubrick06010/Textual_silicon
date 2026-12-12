/* Textual Silicon — Conversation enhancements (theme-agnostic)
 *
 * Injected into every channel WebView as a WKUserScript (see
 * TVCLogViewInternalWK2.m), gated by the "Silicon Conversation Enhancements"
 * user default. It enhances the rendered conversation of ANY active style
 * without replacing the style, overriding its scripts.js, or touching the
 * IRC protocol, logs or persistence.
 *
 * Increment 1 — "code cards": backtick-delimited code in a message
 * (inline `like this` and fenced ```like this```) is rendered as a monospace
 * chip/block. Detection runs on the already-rendered DOM and only ever wraps
 * plain text nodes, so links, colors and mIRC formatting are preserved.
 *
 * The transform core (splitByBacktickCode / processMessageElement) is exported
 * for headless unit testing under Node; the browser bootstrap is skipped there.
 */

(function () {
	"use strict";

	/* --- Pure core: split a string into plain/code segments ------------- */

	/* Returns an array of { text, code:boolean, block:boolean } segments.
	 * Fenced runs (```) are matched first and marked block; inline runs (`)
	 * are matched within the remaining plain text. Unmatched or empty
	 * delimiters are left as literal text. */
	function splitByBacktickCode(text) {
		var segments = [];

		if (typeof text !== "string" || text.indexOf("`") === -1) {
			if (text) {
				segments.push({ text: text, code: false, block: false });
			}
			return segments;
		}

		/* Phase 1: fenced (```). */
		var fencedParts = [];
		var cursor = 0;

		while (true) {
			var fenceStart = text.indexOf("```", cursor);

			if (fenceStart === -1) {
				fencedParts.push({ text: text.slice(cursor), code: false });
				break;
			}

			var fenceEnd = text.indexOf("```", fenceStart + 3);

			if (fenceEnd === -1) {
				/* No closing fence: remainder is plain text. */
				fencedParts.push({ text: text.slice(cursor), code: false });
				break;
			}

			if (fenceStart > cursor) {
				fencedParts.push({ text: text.slice(cursor, fenceStart), code: false });
			}

			var fenced = text.slice(fenceStart + 3, fenceEnd);

			if (fenced.length > 0) {
				fencedParts.push({ text: fenced, code: true, block: true });
			} else {
				/* Empty fence: keep the delimiters as literal text. */
				fencedParts.push({ text: text.slice(fenceStart, fenceEnd + 3), code: false });
			}

			cursor = fenceEnd + 3;
		}

		/* Phase 2: inline (`) within the plain parts only. */
		fencedParts.forEach(function (part) {
			if (part.code) {
				segments.push({ text: part.text, code: true, block: part.block === true });
				return;
			}

			var source = part.text;
			var at = 0;

			while (true) {
				var open = source.indexOf("`", at);

				if (open === -1) {
					if (at < source.length) {
						segments.push({ text: source.slice(at), code: false, block: false });
					}
					break;
				}

				var close = source.indexOf("`", open + 1);

				if (close === -1) {
					segments.push({ text: source.slice(at), code: false, block: false });
					break;
				}

				if (open > at) {
					segments.push({ text: source.slice(at, open), code: false, block: false });
				}

				var inline = source.slice(open + 1, close);

				if (inline.length > 0) {
					segments.push({ text: inline, code: true, block: false });
				} else {
					segments.push({ text: source.slice(open, close + 1), code: false, block: false });
				}

				at = close + 1;
			}
		});

		return segments;
	}

	/* --- DOM transform -------------------------------------------------- */

	/* Wrap backtick-delimited code inside a rendered message element.
	 * Only descends into plain containers, never into <a> links or an
	 * existing <code> element, so rendered links/effects stay intact. */
	function processMessageElement(messageElement, doc) {
		if (messageElement == null || doc == null) {
			return;
		}

		var textNodes = [];

		(function collect(node) {
			for (var child = node.firstChild; child; child = child.nextSibling) {
				if (child.nodeType === 3) {
					textNodes.push(child);
				} else if (child.nodeType === 1) {
					var tag = (child.tagName || child.nodeName || "").toLowerCase();

					if (tag === "a" || tag === "code") {
						continue;
					}

					collect(child);
				}
			}
		})(messageElement);

		textNodes.forEach(function (textNode) {
			var value = (textNode.nodeValue != null) ? textNode.nodeValue : textNode.textContent;

			if (typeof value !== "string" || value.indexOf("`") === -1) {
				return;
			}

			var segments = splitByBacktickCode(value);

			var hasCode = segments.some(function (segment) { return segment.code; });

			if (hasCode === false) {
				return;
			}

			var fragment = doc.createDocumentFragment();

			segments.forEach(function (segment) {
				if (segment.code) {
					var code = doc.createElement("code");

					code.className = "silicon-code" + (segment.block ? " silicon-code-block" : "");
					code.appendChild(doc.createTextNode(segment.text));

					fragment.appendChild(code);
				} else {
					fragment.appendChild(doc.createTextNode(segment.text));
				}
			});

			if (textNode.parentNode) {
				textNode.parentNode.replaceChild(fragment, textNode);
			}
		});
	}

	/* Line types that carry user-authored conversation content. */
	var ENHANCED_LINE_TYPES = { privmsg: true, action: true, notice: true };

	function processLineElement(lineElement, doc) {
		if (lineElement == null || lineElement.getAttribute == null) {
			return;
		}

		if (lineElement.getAttribute("data-silicon-cc") === "1") {
			return;
		}

		var lineType = lineElement.getAttribute("data-line-type");

		if (lineType && ENHANCED_LINE_TYPES[lineType] !== true) {
			lineElement.setAttribute("data-silicon-cc", "1");
			return;
		}

		var body = null;

		if (lineElement.querySelector) {
			body = lineElement.querySelector(".innerMessage") || lineElement.querySelector(".message");
		}

		if (body) {
			processMessageElement(body, doc);
		}

		lineElement.setAttribute("data-silicon-cc", "1");
	}

	/* --- Node export (tests) ------------------------------------------- */

	if (typeof module !== "undefined" && module.exports) {
		module.exports = {
			splitByBacktickCode: splitByBacktickCode,
			processMessageElement: processMessageElement,
			processLineElement: processLineElement
		};
	}

	/* --- Browser bootstrap --------------------------------------------- */

	if (typeof document === "undefined" || typeof window === "undefined") {
		return;
	}

	try {
		var STYLE_ID = "silicon-enhancements-style";
		var STYLE_CSS = [
			".silicon-code {",
			"  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;",
			"  font-size: 0.92em;",
			"  padding: 1px 5px;",
			"  border-radius: 5px;",
			"  background-color: rgba(127, 127, 127, 0.14);",
			"  border: 1px solid rgba(127, 127, 127, 0.22);",
			"}",
			".silicon-code-block {",
			"  display: block;",
			"  white-space: pre-wrap;",
			"  padding: 7px 10px;",
			"  margin: 3px 0;",
			"  overflow-x: auto;",
			"}",
			"body[data-appearance=\"dark\"] .silicon-code {",
			"  background-color: rgba(255, 255, 255, 0.08);",
			"  border-color: rgba(255, 255, 255, 0.16);",
			"}"
		].join("\n");

		function injectStyleOnce() {
			if (document.getElementById(STYLE_ID)) {
				return;
			}

			var style = document.createElement("style");
			style.id = STYLE_ID;
			style.type = "text/css";
			style.appendChild(document.createTextNode(STYLE_CSS));

			(document.head || document.documentElement).appendChild(style);
		}

		function processContainer(container) {
			if (container == null || container.querySelectorAll == null) {
				return;
			}

			var lines = container.querySelectorAll("div.line");

			for (var i = 0; i < lines.length; i++) {
				processLineElement(lines[i], document);
			}
		}

		function start() {
			try {
				injectStyleOnce();

				var buffer = document.getElementById("messageBuffer") || document.body;

				if (buffer == null) {
					return;
				}

				processContainer(buffer);

				if (typeof MutationObserver === "undefined") {
					return;
				}

				var observer = new MutationObserver(function (mutations) {
					for (var m = 0; m < mutations.length; m++) {
						var added = mutations[m].addedNodes;

						for (var n = 0; n < added.length; n++) {
							var node = added[n];

							if (node.nodeType !== 1) {
								continue;
							}

							if (node.classList && node.classList.contains("line")) {
								processLineElement(node, document);
							} else {
								processContainer(node);
							}
						}
					}
				});

				observer.observe(buffer, { childList: true, subtree: true });
			} catch (innerError) {
				/* Never let an enhancement failure break the conversation view. */
			}
		}

		if (document.readyState === "loading") {
			document.addEventListener("DOMContentLoaded", start);
		} else {
			start();
		}
	} catch (error) {
		/* Swallow: enhancements are strictly additive and optional. */
	}
})();
