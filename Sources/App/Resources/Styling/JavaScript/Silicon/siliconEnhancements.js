/* Textual Silicon — Conversation enhancements & IRCv3 interactive UI (theme-agnostic)
 *
 * Injected into every channel WebView as a WKUserScript (see
 * TVCLogViewInternalWK2.m). It enhances the rendered conversation of ANY active
 * style without replacing the style, overriding its scripts.js, or touching
 * plain-text logs or persistence:
 *
 * 1. Backtick code cards (gated by window.__siliconCodeCardsEnabled /
 *    "Silicon Conversation Enhancements"): inline `code` and fenced ```code```.
 * 2. IRCv3 +reply & +react UI (gated per-connection by SiliconIRCv3.setEnabled
 *    when the server negotiates message-tags):
 *    - Clickable reply reference chips on lines with data-reply-to
 *    - Live reaction pills with tooltips and 1-click reaction forwarding
 *    - Subtle hover toolbar (Reply + Quick Emoji picker) on lines with data-msgid
 *    - Right-click context metadata for the native macOS NSMenu
 *
 * Pure helpers are exported for headless unit testing under Node; browser
 * bootstrap is skipped there.
 */

(function () {
	"use strict";

	var QUICK_INLINE_REACTIONS = ["\uD83D\uDC4D", "\u2764\uFE0F", "\uD83D\uDE02"];
	var QUICK_REACTIONS = ["\uD83D\uDC4D", "\u2764\uFE0F", "\uD83D\uDE02", "\uD83D\uDC40", "\uD83C\uDF89", "\uD83D\uDE80", "\uD83D\uDD25", "\u2705"];
	var MAX_SNIPPET_LENGTH = 140;
	var MAX_CACHED_REACTION_MESSAGES = 512;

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

	/* --- Pure helpers: message metadata & reply/reaction DOM ------------ */

	function normalizeSnippet(text, maxLength) {
		if (typeof text !== "string") {
			return "";
		}

		var collapsed = text.replace(/\s+/g, " ").trim();

		if (maxLength && collapsed.length > maxLength) {
			return collapsed.slice(0, maxLength - 1).trim() + "\u2026";
		}

		return collapsed;
	}

	function elementHasClass(el, className) {
		if (el == null) {
			return false;
		}

		if (el.classList && el.classList.contains) {
			return el.classList.contains(className);
		}

		var cls = (typeof el.className === "string") ? el.className : "";
		return (" " + cls + " ").indexOf(" " + className + " ") !== -1;
	}

	function collectVisibleMessageText(container) {
		if (container == null) {
			return "";
		}

		var parts = [];

		(function walk(node) {
			for (var child = node.firstChild; child; child = child.nextSibling) {
				if (child.nodeType === 3) {
					var val = (child.nodeValue != null) ? child.nodeValue : child.textContent;
					if (val) {
						parts.push(val);
					}
				} else if (child.nodeType === 1) {
					var tag = (child.tagName || child.nodeName || "").toLowerCase();

					if (tag === "br") {
						parts.push(" ");
						continue;
					}

					if (elementHasClass(child, "senderContainer") ||
						elementHasClass(child, "silicon-reply-ref") ||
						elementHasClass(child, "silicon-reactions") ||
						elementHasClass(child, "silicon-hover-anchor") ||
						elementHasClass(child, "silicon-hover-actions") ||
						elementHasClass(child, "silicon-unsent-badge") ||
						elementHasClass(child, "inlineMediaContainer"))
					{
						continue;
					}

					walk(child);
				}
			}
		})(container);

		return parts.join("");
	}

	function getMessageBodyContainer(lineElement) {
		if (lineElement == null || lineElement.querySelector == null) {
			return null;
		}

		return lineElement.querySelector(".innerMessage") || lineElement.querySelector(".message");
	}

	function extractLineMetadata(lineElement) {
		if (lineElement == null || lineElement.getAttribute == null) {
			return null;
		}

		var msgId = lineElement.getAttribute("data-msgid");

		if (!msgId) {
			return null;
		}

		var nickname = "";
		var senderEl = lineElement.querySelector ? lineElement.querySelector(".sender") : null;

		if (senderEl) {
			nickname = (senderEl.getAttribute && senderEl.getAttribute("data-nickname")) || "";

			if (!nickname) {
				var chatNick = senderEl.querySelector ? senderEl.querySelector(".chatNickname") : null;
				nickname = (chatNick && chatNick.textContent) ? chatNick.textContent : (senderEl.textContent || "");
			}

			nickname = normalizeSnippet(nickname, 64);
		}

		var body = getMessageBodyContainer(lineElement);
		var preview = normalizeSnippet(collectVisibleMessageText(body), MAX_SNIPPET_LENGTH);
		var rawTimestamp = lineElement.getAttribute("data-timestamp");
		var parsedTimestamp = rawTimestamp ? Number(rawTimestamp) : 0;
		var timestamp = (isFinite(parsedTimestamp) && parsedTimestamp > 0) ? parsedTimestamp : 0;

		return {
			messageId: msgId,
			nickname: nickname,
			preview: preview,
			timestamp: timestamp
		};
	}

	function findLineByMessageId(messageId, root) {
		if (!messageId || root == null || root.querySelectorAll == null) {
			return null;
		}

		var candidates = root.querySelectorAll("div.line[data-msgid]");

		for (var i = 0; i < candidates.length; i++) {
			if (candidates[i].getAttribute && candidates[i].getAttribute("data-msgid") === messageId) {
				return candidates[i];
			}
		}

		return null;
	}

	/* --- DOM transform: code cards -------------------------------------- */

	/* Wrap backtick-delimited code inside a rendered message element.
	 * Only descends into plain containers, never into <a> links, existing
	 * <code> elements, or Silicon IRCv3 widgets. */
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

					if (tag === "a" || tag === "code" || tag === "button" || tag === "input") {
						continue;
					}

					if (elementHasClass(child, "silicon-reply-ref") ||
						elementHasClass(child, "silicon-reactions") ||
						elementHasClass(child, "silicon-hover-anchor") ||
						elementHasClass(child, "silicon-hover-actions") ||
						elementHasClass(child, "silicon-unsent-badge") ||
						elementHasClass(child, "senderContainer"))
					{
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

	/* --- DOM transform: IRCv3 reply chips & reaction pills -------------- */

	function populateReplyChip(chipElement, targetMeta, doc) {
		while (chipElement.firstChild) {
			chipElement.removeChild(chipElement.firstChild);
		}

		var icon = doc.createElement("span");
		icon.className = "silicon-reply-icon";
		icon.appendChild(doc.createTextNode("\u21A9"));
		chipElement.appendChild(icon);

		if (targetMeta && targetMeta.nickname) {
			var author = doc.createElement("span");
			author.className = "silicon-reply-author";
			author.appendChild(doc.createTextNode(targetMeta.nickname));
			chipElement.appendChild(author);
		}

		var snippet = doc.createElement("span");
		snippet.className = "silicon-reply-snippet";

		if (targetMeta && targetMeta.preview) {
			snippet.appendChild(doc.createTextNode(targetMeta.preview));
			chipElement.setAttribute("data-resolved", "1");
			chipElement.setAttribute("role", "button");
			chipElement.setAttribute("tabindex", "0");
			chipElement.setAttribute("title", "Jump to referenced message: " + targetMeta.preview);
		} else {
			/* The original is not in this view (older than the loaded history, or one of our own
			 messages sent without echo-message, which never gets a msgid). Not a link. */
			snippet.appendChild(doc.createTextNode("Reply to a message not shown here"));
			chipElement.setAttribute("data-resolved", "0");
			chipElement.removeAttribute("role");
			chipElement.removeAttribute("tabindex");
			chipElement.setAttribute("title", "The original message is not in this view. It may be older than the history loaded, or one of your own messages sent while echo-message was off.");
		}

		chipElement.appendChild(snippet);
	}

	function attachReplyChipIfNeeded(lineElement, root, doc, onJump) {
		if (lineElement == null || lineElement.getAttribute == null || doc == null) {
			return;
		}

		if (lineElement.getAttribute("data-silicon-reply") === "1") {
			return;
		}

		var replyToId = lineElement.getAttribute("data-reply-to");

		if (!replyToId) {
			return;
		}

		var body = getMessageBodyContainer(lineElement);

		if (body == null) {
			return;
		}

		var targetLine = findLineByMessageId(replyToId, root);
		var targetMeta = targetLine ? extractLineMetadata(targetLine) : null;

		var chip = doc.createElement("span");
		chip.className = "silicon-reply-ref";
		chip.setAttribute("data-reply-target", replyToId);

		populateReplyChip(chip, targetMeta, doc);

		if (typeof onJump === "function" && chip.addEventListener) {
			chip.addEventListener("click", function (ev) {
				if (ev && ev.stopPropagation) {
					ev.stopPropagation();
				}
				if (chip.getAttribute("data-resolved") === "1") {
					onJump(replyToId);
				}
			});
			chip.addEventListener("keydown", function (ev) {
				if (ev && (ev.key === "Enter" || ev.key === " ") && chip.getAttribute("data-resolved") === "1") {
					ev.preventDefault();
					onJump(replyToId);
				}
			});
		}

		if (body.firstChild) {
			body.insertBefore(chip, body.firstChild);
		} else {
			body.appendChild(chip);
		}

		lineElement.setAttribute("data-silicon-reply", "1");
	}

	function renderReactionsOnLine(lineElement, reactions, doc, onReact, onOpenPicker) {
		if (lineElement == null || doc == null) {
			return;
		}

		var body = getMessageBodyContainer(lineElement);

		if (body == null) {
			return;
		}

		var existing = body.querySelector ? body.querySelector(".silicon-reactions") : null;

		if (!Array.isArray(reactions) || reactions.length === 0) {
			if (existing && existing.parentNode) {
				existing.parentNode.removeChild(existing);
			}
			return;
		}

		var container = existing;

		if (container == null) {
			container = doc.createElement("span");
			container.className = "silicon-reactions";

			var mediaContainer = body.querySelector ? body.querySelector(".inlineMediaContainer") : null;

			if (mediaContainer && mediaContainer.parentNode === body) {
				body.insertBefore(container, mediaContainer);
			} else {
				body.appendChild(container);
			}
		} else {
			while (container.firstChild) {
				container.removeChild(container.firstChild);
			}
		}

		var msgId = lineElement.getAttribute ? lineElement.getAttribute("data-msgid") : "";

		reactions.forEach(function (entry) {
			if (entry == null || typeof entry.emoji !== "string" || entry.emoji.length === 0) {
				return;
			}

			var count = (typeof entry.count === "number" && entry.count > 0) ? entry.count : 1;
			var users = Array.isArray(entry.users) ? entry.users : [];
			var mine = entry.mine === true;

			var pill = doc.createElement("button");
			pill.type = "button";
			pill.className = "silicon-react-pill" + (mine ? " silicon-react-mine" : "");

			if (users.length > 0) {
				pill.setAttribute("title", users.join(", "));
			}

			var emojiSpan = doc.createElement("span");
			emojiSpan.className = "silicon-react-emoji";
			emojiSpan.appendChild(doc.createTextNode(entry.emoji));

			var countSpan = doc.createElement("span");
			countSpan.className = "silicon-react-count";
			countSpan.appendChild(doc.createTextNode(String(count)));

			pill.appendChild(emojiSpan);
			pill.appendChild(countSpan);

			if (typeof onReact === "function" && pill.addEventListener && msgId) {
				pill.addEventListener("click", function (ev) {
					if (ev && ev.stopPropagation) {
						ev.stopPropagation();
					}
					onReact(msgId, entry.emoji);
				});
			}

			container.appendChild(pill);
		});

		if (typeof onOpenPicker === "function" && msgId) {
			var addBtn = doc.createElement("button");
			addBtn.type = "button";
			addBtn.className = "silicon-react-pill silicon-react-add";
			addBtn.setAttribute("title", "Add reaction");
			addBtn.appendChild(doc.createTextNode("+"));

			if (addBtn.addEventListener) {
				addBtn.addEventListener("click", function (ev) {
					if (ev && ev.stopPropagation) {
						ev.stopPropagation();
					}
					onOpenPicker(lineElement);
				});
			}

			container.appendChild(addBtn);
		}
	}

	/* Line types that carry user-authored conversation content. */
	var ENHANCED_LINE_TYPES = { privmsg: true, action: true, notice: true };

	function isCodeCardsEnabled() {
		if (typeof window !== "undefined" && window.__siliconCodeCardsEnabled === false) {
			return false;
		}

		return true;
	}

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

		if (isCodeCardsEnabled()) {
			var body = getMessageBodyContainer(lineElement);

			if (body) {
				processMessageElement(body, doc);
			}
		}

		lineElement.setAttribute("data-silicon-cc", "1");
	}

	/* --- DOM transform: Offline unsent badge & Resend action ----------- */

	function attachUnsentBadgeIfNeeded(lineElement, doc, onResend) {
		if (lineElement == null || lineElement.getAttribute == null || doc == null) {
			return false;
		}

		if (lineElement.getAttribute("data-silicon-unsent-rendered") === "1") {
			return false;
		}

		var token = lineElement.getAttribute("data-unsent-token");

		if (!token) {
			return false;
		}

		var body = getMessageBodyContainer(lineElement);

		if (body == null) {
			return false;
		}

		if (lineElement.classList && lineElement.classList.add) {
			lineElement.classList.add("silicon-unsent-line");
		} else if (!elementHasClass(lineElement, "silicon-unsent-line")) {
			lineElement.className = (lineElement.className ? (lineElement.className + " ") : "") + "silicon-unsent-line";
		}

		var badge = doc.createElement("span");
		badge.className = "silicon-unsent-badge";
		badge.setAttribute("data-unsent-badge", token);

		var status = doc.createElement("span");
		status.className = "silicon-unsent-label";
		status.appendChild(doc.createTextNode("Not sent"));
		badge.appendChild(status);

		var sep = doc.createElement("span");
		sep.className = "silicon-unsent-sep";
		sep.appendChild(doc.createTextNode(" \u00B7 "));
		badge.appendChild(sep);

		var btn = doc.createElement("button");
		btn.type = "button";
		btn.className = "silicon-unsent-resend-btn";
		btn.setAttribute("data-unsent-token", token);
		btn.setAttribute("title", "Resend message");
		btn.appendChild(doc.createTextNode("Resend"));

		if (typeof onResend === "function" && btn.addEventListener) {
			btn.addEventListener("click", function (ev) {
				if (ev && ev.stopPropagation) {
					ev.stopPropagation();
				}
				onResend(token);
			});
		}

		badge.appendChild(btn);
		body.appendChild(badge);
		lineElement.setAttribute("data-silicon-unsent-rendered", "1");

		return true;
	}

	function markUnsentLineResolved(root, token, doc) {
		if (!token || root == null || root.querySelectorAll == null) {
			return false;
		}

		var lines = root.querySelectorAll("div.line[data-unsent-token]");
		var updated = false;

		for (var i = 0; i < lines.length; i++) {
			var line = lines[i];

			if (!line.getAttribute || line.getAttribute("data-unsent-token") !== token) {
				continue;
			}

			if (line.removeAttribute) {
				line.removeAttribute("data-unsent-token");
			} else if (line.setAttribute) {
				line.setAttribute("data-unsent-token", "");
			}

			if (line.classList && line.classList.remove) {
				line.classList.remove("silicon-unsent-line");
			}

			var badge = line.querySelector ? line.querySelector(".silicon-unsent-badge") : null;

			if (badge) {
				while (badge.firstChild) {
					badge.removeChild(badge.firstChild);
				}

				if (badge.classList && badge.classList.add) {
					badge.classList.add("silicon-unsent-resolved");
				} else {
					badge.className = "silicon-unsent-badge silicon-unsent-resolved";
				}

				if (doc && doc.createTextNode) {
					badge.appendChild(doc.createTextNode("Resent"));
				}
			}

			updated = true;
		}

		return updated;
	}

	/* --- Pure helpers: Keyboard focus & empty-area gesture checks ------ */

	function findFocusableMessageLines(root) {
		if (root == null || root.querySelectorAll == null) {
			return [];
		}

		var candidates = root.querySelectorAll("div.line[data-msgid]");
		var lines = [];

		for (var i = 0; i < candidates.length; i++) {
			var line = candidates[i];
			var lineType = line.getAttribute ? line.getAttribute("data-line-type") : null;

			if (!lineType || ENHANCED_LINE_TYPES[lineType] === true) {
				lines.push(line);
			}
		}

		return lines;
	}

	function computeNextFocusIndex(lines, currentLine, direction) {
		if (!lines || lines.length === 0) {
			return -1;
		}

		var currentIndex = currentLine ? lines.indexOf(currentLine) : -1;

		if (currentIndex === -1) {
			return lines.length - 1;
		}

		if (direction === "up") {
			return Math.max(0, currentIndex - 1);
		}

		if (direction === "down") {
			return Math.min(lines.length - 1, currentIndex + 1);
		}

		return currentIndex;
	}

	/* First candidate that covers none of the obstacles, else the one that covers the least.
	 * A bar slightly taller than a row of text may graze the next row: that is not covering it. */
	function chooseActionBarPosition(candidates, width, height, obstacles, viewportHeight) {
		var best = candidates[0];
		var bestCovered = Infinity;

		for (var i = 0; i < candidates.length; i++) {
			var c = candidates[i];

			if (i > 0 && (c.top < 0 || c.top + height > viewportHeight)) {
				continue;
			}

			var covered = 0;

			for (var j = 0; j < obstacles.length; j++) {
				var o = obstacles[j];
				var x = Math.min(o.right, c.left + width) - Math.max(o.left, c.left);
				var y = Math.min(o.bottom, c.top + height) - Math.max(o.top, c.top);

				if (x > 1 && y > (o.bottom - o.top) * 0.3) {
					covered += x * y;
				}
			}

			if (covered < bestCovered) {
				best = c;
				bestCovered = covered;
			}
		}

		return best;
	}

	function isEmptyLineClickTarget(lineElement, target) {
		if (lineElement == null || target == null) {
			return false;
		}

		if (target === lineElement) {
			return true;
		}

		if (target.parentNode === lineElement) {
			var tag = (target.tagName || target.nodeName || "").toLowerCase();

			if (tag === "p") {
				return true;
			}
		}

		return false;
	}

	/* --- Node export (tests) ------------------------------------------- */

	if (typeof module !== "undefined" && module.exports) {
		module.exports = {
			splitByBacktickCode: splitByBacktickCode,
			processMessageElement: processMessageElement,
			processLineElement: processLineElement,
			normalizeSnippet: normalizeSnippet,
			extractLineMetadata: extractLineMetadata,
			findLineByMessageId: findLineByMessageId,
			attachReplyChipIfNeeded: attachReplyChipIfNeeded,
			renderReactionsOnLine: renderReactionsOnLine,
			attachUnsentBadgeIfNeeded: attachUnsentBadgeIfNeeded,
			markUnsentLineResolved: markUnsentLineResolved,
			findFocusableMessageLines: findFocusableMessageLines,
			computeNextFocusIndex: computeNextFocusIndex,
			chooseActionBarPosition: chooseActionBarPosition,
			isEmptyLineClickTarget: isEmptyLineClickTarget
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
			"  text-indent: 0;",
			"  white-space: pre-wrap;",
			"  padding: 7px 10px;",
			"  margin: 3px 0;",
			"  overflow-x: auto;",
			"}",
			"body[data-appearance=\"dark\"] .silicon-code {",
			"  background-color: rgba(255, 255, 255, 0.08);",
			"  border-color: rgba(255, 255, 255, 0.16);",
			"}",
			/* Nickname indentation sets a negative text-indent on the line, which is inherited:
			   without this reset the start of the text is drawn outside the widget and clipped. */
			".silicon-reply-ref,",
			".silicon-reactions,",
			".silicon-hover-anchor,",
			".silicon-unsent-badge {",
			"  text-indent: 0;",
			"}",
			/* IRCv3 reply reference chip */
			".silicon-reply-ref {",
			"  display: flex;",
			"  align-items: flex-start;",
			"  box-sizing: border-box;",
			"  gap: 5px;",
			"  width: fit-content;",
			"  max-width: 100%;",
			"  margin: 0 0 3px 0;",
			"  padding: 2px 8px 2px 6px;",
			"  border-left: 2.5px solid rgba(56, 132, 255, 0.72);",
			"  border-radius: 0 5px 5px 0;",
			"  background-color: rgba(127, 127, 127, 0.10);",
			"  font-size: 0.86em;",
			"  line-height: 1.35;",
			"  opacity: 0.82;",
			"  cursor: pointer;",
			"  user-select: none;",
			"  -webkit-user-select: none;",
			"}",
			".silicon-reply-ref:hover {",
			"  opacity: 1;",
			"  background-color: rgba(56, 132, 255, 0.16);",
			"}",
			/* The original is not in this view: not a link */
			".silicon-reply-ref[data-resolved=\"0\"] {",
			"  cursor: default;",
			"  opacity: 0.6;",
			"  border-left-color: rgba(127, 127, 127, 0.55);",
			"}",
			".silicon-reply-ref[data-resolved=\"0\"]:hover {",
			"  opacity: 0.6;",
			"  background-color: rgba(127, 127, 127, 0.10);",
			"}",
			".silicon-reply-ref[data-resolved=\"0\"] .silicon-reply-icon {",
			"  color: inherit;",
			"}",
			".silicon-reply-icon {",
			"  color: #4b8ff7;",
			"  flex-shrink: 0;",
			"}",
			".silicon-reply-author {",
			"  font-weight: 600;",
			"  flex-shrink: 0;",
			"}",
			/* Wraps up to three rows, then ends in an ellipsis (full preview in the tooltip) */
			".silicon-reply-snippet {",
			"  display: -webkit-box;",
			"  -webkit-box-orient: vertical;",
			"  -webkit-line-clamp: 3;",
			"  min-width: 0;",
			"  overflow: hidden;",
			"  white-space: normal;",
			"  overflow-wrap: anywhere;",
			"}",
			/* Flash highlight when jumping to referenced message */
			"@keyframes silicon-reply-flash-anim {",
			"  0% { background-color: rgba(56, 132, 255, 0.28); }",
			"  100% { background-color: transparent; }",
			"}",
			"div.line.silicon-reply-flash {",
			"  animation: silicon-reply-flash-anim 1.3s ease;",
			"}",
			/* IRCv3 reaction pills */
			".silicon-reactions {",
			"  display: flex;",
			"  flex-wrap: wrap;",
			"  gap: 4px;",
			"  margin-top: 3px;",
			"}",
			".silicon-react-pill {",
			"  display: inline-flex;",
			"  align-items: center;",
			"  gap: 4px;",
			"  padding: 1px 7px;",
			"  border-radius: 999px;",
			"  border: 1px solid rgba(127, 127, 127, 0.28);",
			"  background-color: rgba(127, 127, 127, 0.10);",
			"  color: inherit;",
			"  font-family: -apple-system, BlinkMacSystemFont, sans-serif;",
			"  font-size: 0.85em;",
			"  line-height: 1.4;",
			"  cursor: pointer;",
			"  user-select: none;",
			"  -webkit-user-select: none;",
			"}",
			".silicon-react-pill:hover {",
			"  border-color: rgba(56, 132, 255, 0.72);",
			"  background-color: rgba(56, 132, 255, 0.16);",
			"}",
			".silicon-react-pill.silicon-react-mine {",
			"  border-color: rgba(56, 132, 255, 0.65);",
			"  background-color: rgba(56, 132, 255, 0.20);",
			"}",
			".silicon-react-count {",
			"  font-size: 0.9em;",
			"  font-weight: 600;",
			"  font-variant-numeric: tabular-nums;",
			"}",
			".silicon-react-add {",
			"  display: none;",
			"  padding: 1px 6px;",
			"  opacity: 0.72;",
			"}",
			"body[data-silicon-ircv3=\"1\"] .silicon-react-add {",
			"  display: inline-flex;",
			"}",
			/* Inline-anchored hover action toolbar right after message text
			   (zero layout footprint via 0x0 anchor; placed clear of the text on hover/focus) */
			"body[data-silicon-ircv3=\"1\"] div.line[data-msgid] {",
			"  position: relative;",
			"}",
			"div.line.silicon-kb-focus {",
			"  outline: 2px solid rgba(56, 132, 255, 0.78);",
			"  outline-offset: -2px;",
			"  border-radius: 5px;",
			"  background-color: rgba(56, 132, 255, 0.08);",
			"}",
			".silicon-hover-anchor {",
			"  position: relative;",
			"  display: none;",
			"  width: 0;",
			"  height: 0;",
			"  vertical-align: middle;",
			"  overflow: visible;",
			"  user-select: none;",
			"  -webkit-user-select: none;",
			"}",
			"body[data-silicon-ircv3=\"1\"] .silicon-hover-anchor {",
			"  display: inline-block;",
			"}",
			/* Until it is shown in a calculated position, the bar is parked on the side of the anchor
			   where overflow cannot be scrolled to. Even a moment outside of the view is enough for
			   WebKit to keep a horizontal scroller. */
			".silicon-hover-actions {",
			"  position: absolute;",
			"  right: 0;",
			"  top: 0;",
			"  display: inline-flex;",
			"  align-items: center;",
			"  gap: 1px;",
			"  padding: 1px 3px;",
			"  border-radius: 7px;",
			"  background-color: rgba(250, 251, 252, 0.96);",
			"  border: 1px solid rgba(0, 0, 0, 0.14);",
			"  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.16);",
			"  z-index: 30;",
			"  white-space: nowrap;",
			"  font-family: -apple-system, BlinkMacSystemFont, sans-serif;",
			"  opacity: 0;",
			"  pointer-events: none;",
			"}",
			"body[dir=\"rtl\"] .silicon-hover-actions {",
			"  right: auto;",
			"  left: 0;",
			"}",
			"body[data-appearance=\"dark\"] .silicon-hover-actions {",
			"  background-color: rgba(42, 44, 50, 0.97);",
			"  border-color: rgba(255, 255, 255, 0.15);",
			"  box-shadow: 0 3px 11px rgba(0, 0, 0, 0.44);",
			"}",
			"body[data-silicon-ircv3=\"1\"] div.line[data-msgid]:hover .silicon-hover-actions,",
			"body[data-silicon-ircv3=\"1\"] div.line[data-msgid].silicon-picker-open .silicon-hover-actions,",
			"body[data-silicon-ircv3=\"1\"] div.line[data-msgid].silicon-kb-focus .silicon-hover-actions {",
			"  transition: opacity 0.1s ease;",
			"  opacity: 1;",
			"  pointer-events: auto;",
			"}",
			"body[data-silicon-ircv3=\"1\"] div.line[data-msgid]:hover .silicon-hover-actions.silicon-bar-placed,",
			"body[data-silicon-ircv3=\"1\"] div.line[data-msgid].silicon-picker-open .silicon-hover-actions.silicon-bar-placed,",
			"body[data-silicon-ircv3=\"1\"] div.line[data-msgid].silicon-kb-focus .silicon-hover-actions.silicon-bar-placed {",
			"  right: auto;",
			"  left: var(--silicon-bar-left);",
			"  top: var(--silicon-bar-top);",
			"}",
			/* Never in the way while text is being selected with the mouse */
			"body[data-silicon-ircv3=\"1\"][data-silicon-selecting=\"1\"] div.line[data-msgid] .silicon-hover-actions {",
			"  opacity: 0;",
			"  pointer-events: none;",
			"}",
			".silicon-hover-btn {",
			"  border: 0;",
			"  background: transparent;",
			"  color: inherit;",
			"  font-family: inherit;",
			"  font-size: 11.5px;",
			"  line-height: 1;",
			"  padding: 3px 5px;",
			"  border-radius: 5px;",
			"  cursor: pointer;",
			"  display: inline-flex;",
			"  align-items: center;",
			"  gap: 3px;",
			"}",
			".silicon-hover-btn.silicon-quick-emoji {",
			"  font-size: 13px;",
			"  padding: 2px 4px;",
			"}",
			".silicon-hover-sep {",
			"  width: 1px;",
			"  height: 12px;",
			"  background-color: rgba(127, 127, 127, 0.28);",
			"  margin: 0 2px;",
			"}",
			".silicon-hover-btn:hover {",
			"  background-color: rgba(56, 132, 255, 0.18);",
			"  color: #4b8ff7;",
			"}",
			".silicon-emoji-popover {",
			"  position: absolute;",
			"  top: calc(100% + 4px);",
			"  left: 0;",
			"  display: none;",
			"  align-items: center;",
			"  gap: 2px;",
			"  padding: 3px 5px;",
			"  border-radius: 8px;",
			"  background-color: rgba(250, 251, 252, 0.98);",
			"  border: 1px solid rgba(0, 0, 0, 0.14);",
			"  box-shadow: 0 8px 20px rgba(0, 0, 0, 0.25);",
			"  z-index: 40;",
			"}",
			".silicon-emoji-popover.silicon-popover-align-right {",
			"  left: auto;",
			"  right: 0;",
			"}",
			".silicon-emoji-popover.silicon-popover-above {",
			"  top: auto;",
			"  bottom: calc(100% + 4px);",
			"}",
			"body[data-appearance=\"dark\"] .silicon-emoji-popover {",
			"  background-color: rgba(38, 40, 46, 0.98);",
			"  border-color: rgba(255, 255, 255, 0.16);",
			"  box-shadow: 0 8px 24px rgba(0, 0, 0, 0.5);",
			"}",
			"div.line.silicon-picker-open .silicon-emoji-popover {",
			"  display: inline-flex;",
			"}",
			".silicon-emoji-btn {",
			"  border: 0;",
			"  background: transparent;",
			"  font-size: 15px;",
			"  padding: 3px 4px;",
			"  border-radius: 5px;",
			"  cursor: pointer;",
			"}",
			".silicon-emoji-btn:hover,",
			".silicon-emoji-btn.silicon-emoji-kb-active {",
			"  background-color: rgba(56, 132, 255, 0.22);",
			"}",
			".silicon-emoji-btn.silicon-emoji-kb-active {",
			"  outline: 1.5px solid #4b8ff7;",
			"}",
			".silicon-emoji-more {",
			"  font-size: 13px;",
			"  opacity: 0.78;",
			"}",
			/* Offline unsent message indicator & inline Resend action */
			"div.line.silicon-unsent-line .message {",
			"  opacity: 0.72;",
			"}",
			".silicon-unsent-badge {",
			"  display: inline-flex;",
			"  align-items: center;",
			"  gap: 2px;",
			"  margin-left: 8px;",
			"  padding: 1px 7px;",
			"  border-radius: 999px;",
			"  border: 1px solid rgba(255, 149, 0, 0.45);",
			"  background-color: rgba(255, 149, 0, 0.12);",
			"  font-family: -apple-system, BlinkMacSystemFont, sans-serif;",
			"  font-size: 0.82em;",
			"  line-height: 1.35;",
			"  vertical-align: baseline;",
			"  user-select: none;",
			"  -webkit-user-select: none;",
			"}",
			".silicon-unsent-badge.silicon-unsent-resolved {",
			"  border-color: rgba(127, 127, 127, 0.28);",
			"  background-color: rgba(127, 127, 127, 0.10);",
			"  opacity: 0.7;",
			"}",
			".silicon-unsent-label {",
			"  color: #d97706;",
			"  font-weight: 500;",
			"}",
			"body[data-appearance=\"dark\"] .silicon-unsent-label {",
			"  color: #fbbf24;",
			"}",
			".silicon-unsent-resend-btn {",
			"  border: 0;",
			"  background: transparent;",
			"  color: #3884ff;",
			"  font-family: inherit;",
			"  font-size: inherit;",
			"  font-weight: 600;",
			"  padding: 0 2px;",
			"  cursor: pointer;",
			"  text-decoration: underline;",
			"}",
			".silicon-unsent-resend-btn:hover {",
			"  opacity: 0.82;",
			"}",
			/* IRCv3 draft/chathistory: messages replayed by the server are dimmed */
			"div.line.silicon-server-history {",
			"  opacity: 0.62;",
			"}",
			/* IRCv3 draft/metadata-2 avatars (data: URIs only, provided by the app) */
			".silicon-avatar {",
			"  display: inline-block;",
			"  width: 1.35em;",
			"  height: 1.35em;",
			"  border-radius: 50%;",
			"  object-fit: cover;",
			"  vertical-align: middle;",
			"  margin-right: 0.35em;",
			"  box-shadow: 0 0 0 1px rgba(127, 127, 127, 0.25);",
			"}",
			"div.line[data-grouped=\"true\"] .silicon-avatar {",
			"  visibility: hidden;",
			"}",
			/* IRCv3 draft/message-redaction */
			".silicon-redacted {",
			"  font-style: italic;",
			"  opacity: 0.75;",
			"}",
			"div.line[data-silicon-redacted=\"1\"] .silicon-hover-anchor,",
			"div.line[data-silicon-redacted=\"1\"] .silicon-reactions {",
			"  display: none !important;",
			"}",
			".silicon-hover-btn.silicon-delete-btn,",
			".silicon-hover-sep.silicon-delete-sep {",
			"  display: none;",
			"}",
			".silicon-hover-btn.silicon-delete-btn {",
			"  color: #d2493f;",
			"}",
			"body[data-silicon-redact=\"1\"] div.line[data-member-type=\"myself\"] .silicon-hover-btn.silicon-delete-btn {",
			"  display: inline-flex;",
			"}",
			"body[data-silicon-redact=\"1\"] div.line[data-member-type=\"myself\"] .silicon-hover-sep.silicon-delete-sep {",
			"  display: inline-block;",
			"}"
		].join("\n");

		var ircv3Enabled = false;
		var reactionsByMsgId = Object.create(null);
		var reactionCacheOrder = [];
		var openPickerLine = null;
		var focusedLine = null;
		var kbEmojiIndex = -1;

		/* IRCv3 profiles (draft/metadata-2) and redactions (draft/message-redaction) */
		var redactionEnabled = false;
		var profilesByNick = Object.create(null);
		var redactionsByMsgId = Object.create(null);
		var redactionOrder = [];
		var MAX_CACHED_REDACTIONS = 500;
		var SAFE_PROFILE_COLOR = /^#[0-9a-f]{6}$/;
		var SAFE_AVATAR_DATA_URI = /^data:image\/(png|jpeg|gif|webp);base64,[A-Za-z0-9+\/=]+$/;

		function postToNative(handlerName, payload) {
			try {
				if (window.webkit &&
					window.webkit.messageHandlers &&
					window.webkit.messageHandlers[handlerName])
				{
					window.webkit.messageHandlers[handlerName].postMessage(payload);
				}
			} catch (err) {
				/* Ignore bridge errors if view is tearing down. */
			}
		}

		function getBuffer() {
			return document.getElementById("messageBuffer") || document.body;
		}

		function clearPickerKeyboardHighlight(lineElement) {
			if (!lineElement || !lineElement.querySelectorAll) {
				return;
			}

			var btns = lineElement.querySelectorAll(".silicon-emoji-btn.silicon-emoji-kb-active");

			for (var i = 0; i < btns.length; i++) {
				btns[i].classList.remove("silicon-emoji-kb-active");
			}
		}

		function closeOpenPicker() {
			if (openPickerLine) {
				clearPickerKeyboardHighlight(openPickerLine);
				openPickerLine.classList.remove("silicon-picker-open");
				openPickerLine = null;
			}

			kbEmojiIndex = -1;
		}

		function collectClientRects(node, into) {
			var rects = node.getClientRects();

			for (var i = 0; i < rects.length; i++) {
				if (rects[i].width > 0 && rects[i].height > 0) {
					into.push(rects[i]);
				}
			}
		}

		/* Rectangles of the rendered text of a line, without our own widgets */
		function collectTextRects(lineElement) {
			var rects = [];
			var body = getMessageBodyContainer(lineElement);

			if (body == null) {
				return rects;
			}

			(function walk(node) {
				for (var child = node.firstChild; child; child = child.nextSibling) {
					if (child.nodeType === 3) {
						if (/\S/.test(child.nodeValue || "")) {
							var range = document.createRange();
							range.selectNodeContents(child);
							collectClientRects(range, rects);
						}
					} else if (child.nodeType === 1 &&
							   elementHasClass(child, "silicon-hover-anchor") === false &&
							   elementHasClass(child, "inlineMediaContainer") === false)
					{
						walk(child);
					}
				}
			})(body);

			return rects;
		}

		function collectLinkRects(lineElement) {
			var rects = [];

			if (lineElement && elementHasClass(lineElement, "line")) {
				var links = lineElement.querySelectorAll("a");

				for (var i = 0; i < links.length; i++) {
					collectClientRects(links[i], rects);
				}
			}

			return rects;
		}

		/* Place the action bar where it covers neither the text of its own message nor a link of
		 the messages next to it: after the text when it fits, otherwise above or below it. */
		function positionActionBar(lineElement) {
			if (!lineElement || !lineElement.querySelector) {
				return;
			}

			var bar = lineElement.querySelector(".silicon-hover-actions");

			if (!bar || !bar.getBoundingClientRect) {
				return;
			}

			var viewportWidth = document.documentElement.clientWidth || window.innerWidth || 0;
			var viewportHeight = document.documentElement.clientHeight || window.innerHeight || 0;

			if (viewportWidth <= 0 || viewportHeight <= 0) {
				return;
			}

			/* The messages may have a scroller of their own, which the viewport width includes */
			var rightEdge = Math.min(viewportWidth, getBuffer().getBoundingClientRect().right) - 10;
			var size = bar.getBoundingClientRect();
			var anchor = bar.parentNode.getBoundingClientRect();
			var inlineTop = anchor.top - size.height / 2;
			var textRects = collectTextRects(lineElement);
			var textTop = inlineTop;
			var textBottom = inlineTop + size.height;

			for (var i = 0; i < textRects.length; i++) {
				textTop = (i === 0) ? textRects[i].top : Math.min(textTop, textRects[i].top);
				textBottom = (i === 0) ? textRects[i].bottom : Math.max(textBottom, textRects[i].bottom);
			}

			var left = Math.max(0, Math.min(anchor.left + 8, rightEdge - size.width));

			var position = chooseActionBarPosition([
				{ left: left, top: inlineTop },
				{ left: left, top: textTop - size.height },
				{ left: left, top: textBottom }
			], size.width, size.height, textRects.concat(
				collectLinkRects(lineElement.previousElementSibling),
				collectLinkRects(lineElement.nextElementSibling)
			), viewportHeight);

			bar.style.setProperty("--silicon-bar-left", Math.round(position.left - anchor.left) + "px");
			bar.style.setProperty("--silicon-bar-top", Math.round(position.top - anchor.top) + "px");
			bar.classList.add("silicon-bar-placed");
		}

		function positionEmojiPopover(lineElement) {
			if (!lineElement || !lineElement.querySelector) {
				return;
			}

			var pop = lineElement.querySelector(".silicon-emoji-popover");

			if (!pop || !pop.getBoundingClientRect) {
				return;
			}

			pop.classList.remove("silicon-popover-align-right");
			pop.classList.remove("silicon-popover-above");

			var viewportWidth = document.documentElement.clientWidth || window.innerWidth || 0;
			var viewportHeight = document.documentElement.clientHeight || window.innerHeight || 0;
			var rect = pop.getBoundingClientRect();

			if (viewportWidth > 0 && rect.right > viewportWidth - 10) {
				pop.classList.add("silicon-popover-align-right");
			}

			if (viewportHeight > 0 && rect.bottom > viewportHeight - 10) {
				pop.classList.add("silicon-popover-above");
			}
		}

		function setPickerKeyboardIndex(lineElement, index) {
			if (!lineElement || !lineElement.querySelectorAll) {
				return;
			}

			clearPickerKeyboardHighlight(lineElement);

			var btns = lineElement.querySelectorAll(".silicon-emoji-popover .silicon-emoji-btn");

			if (btns.length === 0) {
				kbEmojiIndex = -1;
				return;
			}

			var wrapped = ((index % btns.length) + btns.length) % btns.length;
			kbEmojiIndex = wrapped;
			btns[wrapped].classList.add("silicon-emoji-kb-active");
		}

		function clearKeyboardFocus(notifyNative, focusInput) {
			closeOpenPicker();

			if (focusedLine) {
				focusedLine.classList.remove("silicon-kb-focus");
				focusedLine = null;
			}

			if (notifyNative) {
				postToNative("leaveMessageFocus", [focusInput === true]);
			}
		}

		function setKeyboardFocusLine(lineElement) {
			if (focusedLine && focusedLine !== lineElement) {
				focusedLine.classList.remove("silicon-kb-focus");
			}

			focusedLine = lineElement;

			if (focusedLine) {
				focusedLine.classList.add("silicon-kb-focus");

				if (focusedLine.scrollIntoView) {
					focusedLine.scrollIntoView({ behavior: "smooth", block: "nearest" });
				}

				positionActionBar(focusedLine);
			}
		}

		function togglePickerForLine(lineElement, selectFirstForKeyboard) {
			if (ircv3Enabled === false || lineElement == null) {
				return;
			}

			if (openPickerLine === lineElement && selectFirstForKeyboard !== true) {
				closeOpenPicker();
				return;
			}

			closeOpenPicker();
			positionActionBar(lineElement);
			openPickerLine = lineElement;
			lineElement.classList.add("silicon-picker-open");
			positionEmojiPopover(lineElement);

			if (selectFirstForKeyboard === true) {
				setPickerKeyboardIndex(lineElement, 0);
			}
		}

		function handleKeyboardCommand(command) {
			if (ircv3Enabled === false) {
				clearKeyboardFocus(true, true);
				return false;
			}

			var buffer = getBuffer();

			if (command === "escape") {
				if (openPickerLine) {
					closeOpenPicker();
					return true;
				}

				clearKeyboardFocus(true, true);
				return true;
			}

			if (command === "enter") {
				closeOpenPicker();
				var allLines = findFocusableMessageLines(buffer);

				if (allLines.length === 0) {
					clearKeyboardFocus(true, true);
					return false;
				}

				setKeyboardFocusLine(allLines[allLines.length - 1]);
				return true;
			}

			if (focusedLine == null || (focusedLine.parentNode == null)) {
				var fallbackLines = findFocusableMessageLines(buffer);

				if (fallbackLines.length === 0) {
					clearKeyboardFocus(true, true);
					return false;
				}

				setKeyboardFocusLine(fallbackLines[fallbackLines.length - 1]);
			}

			if (command === "up" || command === "down") {
				closeOpenPicker();
				var lines = findFocusableMessageLines(buffer);
				var nextIdx = computeNextFocusIndex(lines, focusedLine, command);

				if (nextIdx >= 0 && nextIdx < lines.length) {
					setKeyboardFocusLine(lines[nextIdx]);
					return true;
				}

				return false;
			}

			if (command === "left" || command === "right") {
				if (openPickerLine === focusedLine) {
					var delta = (command === "left") ? -1 : 1;
					var startIdx = (kbEmojiIndex >= 0) ? (kbEmojiIndex + delta) : 0;
					setPickerKeyboardIndex(focusedLine, startIdx);
					return true;
				}

				return false;
			}

			if (command === "react") {
				togglePickerForLine(focusedLine, true);
				return true;
			}

			if (command === "reply") {
				var targetForReply = focusedLine;
				clearKeyboardFocus(true, true);
				triggerReplyForLine(targetForReply);
				return true;
			}

			if (command === "return") {
				if (openPickerLine === focusedLine && kbEmojiIndex >= 0) {
					var pickerBtns = focusedLine.querySelectorAll(".silicon-emoji-popover .silicon-emoji-btn");
					var chosenBtn = pickerBtns[kbEmojiIndex];
					clearKeyboardFocus(true, true);

					if (chosenBtn && chosenBtn.click) {
						chosenBtn.click();
					}

					return true;
				}

				var resendBtn = focusedLine.querySelector ? focusedLine.querySelector(".silicon-unsent-resend-btn") : null;

				if (resendBtn && resendBtn.click) {
					clearKeyboardFocus(true, true);
					resendBtn.click();
					return true;
				}

				var replyLine = focusedLine;
				clearKeyboardFocus(true, true);
				triggerReplyForLine(replyLine);
				return true;
			}

			return false;
		}

		function triggerReplyForLine(lineElement) {
			if (ircv3Enabled === false) {
				return;
			}

			closeOpenPicker();

			var meta = extractLineMetadata(lineElement);

			if (meta == null) {
				return;
			}

			postToNative("beginReplyToMessage", [meta.messageId, meta.nickname, meta.preview, meta.timestamp]);
		}

		function triggerReaction(messageId, emoji) {
			if (ircv3Enabled === false || !messageId) {
				return;
			}

			var trimmed = (typeof emoji === "string") ? emoji.trim() : "";

			if (!trimmed || /\s/.test(trimmed)) {
				return;
			}

			closeOpenPicker();
			postToNative("sendReactionToMessage", [messageId, trimmed]);
		}

		function jumpToMessage(messageId) {
			if (!messageId) {
				return false;
			}

			var targetLine = findLineByMessageId(messageId, getBuffer());

			if (targetLine == null) {
				return false;
			}

			if (typeof TextualScroller !== "undefined" && TextualScroller.scrollElementToCenter) {
				TextualScroller.scrollElementToCenter(targetLine);
			} else if (targetLine.scrollIntoView) {
				targetLine.scrollIntoView({ behavior: "smooth", block: "center" });
			}

			targetLine.classList.remove("silicon-reply-flash");
			void targetLine.offsetWidth;
			targetLine.classList.add("silicon-reply-flash");

			return true;
		}

		function attachHoverActionsIfNeeded(lineElement) {
			if (lineElement == null || lineElement.getAttribute == null) {
				return;
			}

			if (lineElement.getAttribute("data-silicon-actions") === "1") {
				return;
			}

			var msgId = lineElement.getAttribute("data-msgid");

			if (!msgId) {
				return;
			}

			var lineType = lineElement.getAttribute("data-line-type");

			if (lineType && ENHANCED_LINE_TYPES[lineType] !== true) {
				return;
			}

			var anchor = document.createElement("span");
			anchor.className = "silicon-hover-anchor";

			var bar = document.createElement("span");
			bar.className = "silicon-hover-actions";

			var replyBtn = document.createElement("button");
			replyBtn.type = "button";
			replyBtn.className = "silicon-hover-btn";
			replyBtn.setAttribute("title", "Reply to message (\u2325+click)");
			replyBtn.appendChild(document.createTextNode("\u21A9 Reply"));
			replyBtn.addEventListener("click", function (ev) {
				ev.stopPropagation();
				clearKeyboardFocus(true, true);
				triggerReplyForLine(lineElement);
			});

			bar.appendChild(replyBtn);

			var sep = document.createElement("span");
			sep.className = "silicon-hover-sep";
			bar.appendChild(sep);

			QUICK_INLINE_REACTIONS.forEach(function (emoji) {
				var quickBtn = document.createElement("button");
				quickBtn.type = "button";
				quickBtn.className = "silicon-hover-btn silicon-quick-emoji";
				quickBtn.setAttribute("title", "React with " + emoji);
				quickBtn.appendChild(document.createTextNode(emoji));
				quickBtn.addEventListener("click", function (ev) {
					ev.stopPropagation();
					clearKeyboardFocus(true, true);
					triggerReaction(msgId, emoji);
				});
				bar.appendChild(quickBtn);
			});

			var reactBtn = document.createElement("button");
			reactBtn.type = "button";
			reactBtn.className = "silicon-hover-btn";
			reactBtn.setAttribute("title", "More reactions\u2026");
			reactBtn.appendChild(document.createTextNode("\u263A+"));
			reactBtn.addEventListener("click", function (ev) {
				ev.stopPropagation();
				togglePickerForLine(lineElement, false);
			});

			var popover = document.createElement("div");
			popover.className = "silicon-emoji-popover";
			popover.addEventListener("click", function (ev) {
				ev.stopPropagation();
			});

			QUICK_REACTIONS.forEach(function (emoji) {
				var btn = document.createElement("button");
				btn.type = "button";
				btn.className = "silicon-emoji-btn";
				btn.appendChild(document.createTextNode(emoji));
				btn.addEventListener("click", function (ev) {
					ev.stopPropagation();
					clearKeyboardFocus(true, true);
					triggerReaction(msgId, emoji);
				});
				popover.appendChild(btn);
			});

			var moreBtn = document.createElement("button");
			moreBtn.type = "button";
			moreBtn.className = "silicon-emoji-btn silicon-emoji-more";
			moreBtn.setAttribute("title", "Other emoji\u2026");
			moreBtn.appendChild(document.createTextNode("\u2026"));
			moreBtn.addEventListener("click", function (ev) {
				ev.stopPropagation();
				clearKeyboardFocus(true, true);
				closeOpenPicker();
				postToNative("promptReactionForMessage", [msgId]);
			});
			popover.appendChild(moreBtn);

			bar.appendChild(reactBtn);
			bar.appendChild(popover);

			/* IRCv3 draft/message-redaction: only shown on our own messages (CSS) */
			var deleteSep = document.createElement("span");
			deleteSep.className = "silicon-hover-sep silicon-delete-sep";
			bar.appendChild(deleteSep);

			var deleteBtn = document.createElement("button");
			deleteBtn.type = "button";
			deleteBtn.className = "silicon-hover-btn silicon-delete-btn";
			deleteBtn.setAttribute("title", "Delete this message for everyone\u2026");
			deleteBtn.appendChild(document.createTextNode("Delete"));
			deleteBtn.addEventListener("click", function (ev) {
				ev.stopPropagation();
				clearKeyboardFocus(true, false);

				if (redactionEnabled !== true) {
					return;
				}

				var deleteMeta = extractLineMetadata(lineElement);

				postToNative("redactMessage", [msgId, deleteMeta ? deleteMeta.preview : ""]);
			});
			bar.appendChild(deleteBtn);

			anchor.appendChild(bar);

			var body = getMessageBodyContainer(lineElement);

			if (body != null) {
				var reactionsNode = body.querySelector ? body.querySelector(".silicon-reactions") : null;
				var mediaNode = body.querySelector ? body.querySelector(".inlineMediaContainer") : null;
				var refNode = reactionsNode || mediaNode;

				if (refNode && refNode.parentNode === body) {
					body.insertBefore(anchor, refNode);
				} else {
					body.appendChild(anchor);
				}
			} else {
				lineElement.appendChild(anchor);
			}

			/* Keep the action bar inside the view and clear of the message text */
			lineElement.addEventListener("mouseenter", function () {
				if (ircv3Enabled) {
					positionActionBar(lineElement);
				}
			}, false);

			/* Option+click anywhere on a message line triggers quick Reply */
			lineElement.addEventListener("click", function (ev) {
				if (ircv3Enabled && ev && ev.altKey && !ev.metaKey && !ev.ctrlKey) {
					ev.preventDefault();
					ev.stopPropagation();
					clearKeyboardFocus(true, true);
					triggerReplyForLine(lineElement);
				}
			}, false);

			/* Double-click on empty trailing area of a line triggers Reply without breaking word selection */
			lineElement.addEventListener("dblclick", function (ev) {
				if (ircv3Enabled && ev && isEmptyLineClickTarget(lineElement, ev.target)) {
					if (window.getSelection) {
						try { window.getSelection().removeAllRanges(); } catch (e) {}
					}
					clearKeyboardFocus(true, true);
					triggerReplyForLine(lineElement);
				}
			}, false);

			lineElement.setAttribute("data-silicon-actions", "1");
		}

		function resolvePendingReplyChipsForTarget(lineElement) {
			var msgId = lineElement.getAttribute ? lineElement.getAttribute("data-msgid") : null;

			if (!msgId) {
				return;
			}

			var buffer = getBuffer();

			if (buffer == null || buffer.querySelectorAll == null) {
				return;
			}

			var unresolved = buffer.querySelectorAll(".silicon-reply-ref[data-resolved=\"0\"]");

			if (unresolved.length === 0) {
				return;
			}

			var meta = extractLineMetadata(lineElement);

			if (meta == null) {
				return;
			}

			for (var i = 0; i < unresolved.length; i++) {
				if (unresolved[i].getAttribute("data-reply-target") === msgId) {
					populateReplyChip(unresolved[i], meta, document);
				}
			}
		}

		function triggerResend(token) {
			if (!token) {
				return;
			}

			postToNative("resendUnsentMessage", [token]);
		}

		function lineSenderElement(lineElement) {
			if (lineElement == null || lineElement.querySelector == null) {
				return null;
			}

			return lineElement.querySelector(".sender[data-nickname]");
		}

		function rememberOriginal(element, attributeName, value) {
			if (!element.hasAttribute(attributeName)) {
				element.setAttribute(attributeName, value);
			}

			return element.getAttribute(attributeName);
		}

		function decorateSender(lineElement) {
			var sender = lineSenderElement(lineElement);

			if (sender == null) {
				return;
			}

			var nickname = sender.getAttribute("data-nickname") || "";
			var profile = profilesByNick[nickname.toLowerCase()] || null;
			var displayName = (profile && typeof profile.displayName === "string" && profile.displayName.length > 0) ? profile.displayName : null;

			/* Display name (text only; never HTML) */
			var chatNick = sender.querySelector(".chatNickname");

			if (chatNick) {
				var originalChat = rememberOriginal(chatNick, "data-silicon-original", chatNick.textContent);
				chatNick.textContent = displayName || originalChat;
			}

			var classicNick = sender.querySelector(".classicNickname");

			if (classicNick) {
				var originalClassic = rememberOriginal(classicNick, "data-silicon-original", classicNick.textContent);

				if (displayName && nickname.length > 0 && originalClassic.indexOf(nickname) >= 0) {
					classicNick.textContent = originalClassic.replace(nickname, displayName);
				} else {
					classicNick.textContent = originalClassic;
				}
			}

			if (displayName) {
				sender.setAttribute("title", nickname);
				sender.setAttribute("data-silicon-title", "1");
			} else if (sender.getAttribute("data-silicon-title") === "1") {
				sender.removeAttribute("title");
				sender.removeAttribute("data-silicon-title");
			}

			/* Nickname color chosen by the user (#rrggbb only) */
			var originalColor = rememberOriginal(sender, "data-silicon-original-color", sender.style.color || "");
			var color = (profile && typeof profile.color === "string" && SAFE_PROFILE_COLOR.test(profile.color)) ? profile.color : null;

			sender.style.color = color || originalColor;

			/* Avatar (raster data: URI only) */
			var container = sender.parentNode;

			if (container == null) {
				return;
			}

			var image = container.querySelector ? container.querySelector("img.silicon-avatar") : null;
			var avatar = (profile && typeof profile.avatar === "string" && SAFE_AVATAR_DATA_URI.test(profile.avatar)) ? profile.avatar : null;

			if (avatar) {
				if (image == null) {
					image = document.createElement("img");
					image.className = "silicon-avatar";
					image.setAttribute("alt", "");
					image.setAttribute("aria-hidden", "true");
					container.insertBefore(image, sender);
				}

				if (image.getAttribute("src") !== avatar) {
					image.setAttribute("src", avatar);
				}
			} else if (image && image.parentNode) {
				image.parentNode.removeChild(image);
			}
		}

		function redactionPlaceholderText(redactedBy, originalSender, reason) {
			var redactor = (typeof redactedBy === "string") ? redactedBy.trim() : "";
			var author = (typeof originalSender === "string") ? originalSender.trim() : "";
			var why = (typeof reason === "string") ? reason.trim() : "";
			var text;

			if (redactor.length === 0) {
				text = "Message deleted";
			} else if (author.length === 0 || author.toLowerCase() === redactor.toLowerCase()) {
				text = "Message deleted by " + redactor;
			} else {
				text = "Message removed by " + redactor;
			}

			if (why.length > 0) {
				text += ". Reason: " + why;
			}

			return text;
		}

		function applyRedactionToLine(lineElement, entry) {
			if (lineElement == null || entry == null || lineElement.getAttribute("data-silicon-redacted") === "1") {
				return;
			}

			var body = getMessageBodyContainer(lineElement);

			if (body == null) {
				return;
			}

			var sender = lineSenderElement(lineElement);
			var author = sender ? (sender.getAttribute("data-nickname") || "") : "";

			if (openPickerLine === lineElement) {
				closeOpenPicker();
			}

			if (focusedLine === lineElement) {
				clearKeyboardFocus(true, false);
			}

			while (body.firstChild) {
				body.removeChild(body.firstChild);
			}

			var placeholder = document.createElement("span");
			placeholder.className = "silicon-redacted";
			placeholder.appendChild(document.createTextNode(redactionPlaceholderText(entry.by, author, entry.reason)));
			body.appendChild(placeholder);

			lineElement.setAttribute("data-silicon-redacted", "1");
		}

		function cacheRedaction(messageId, entry) {
			if (!redactionsByMsgId[messageId]) {
				if (redactionOrder.length >= MAX_CACHED_REDACTIONS) {
					var oldest = redactionOrder.shift();

					if (oldest) {
						delete redactionsByMsgId[oldest];
					}
				}

				redactionOrder.push(messageId);
			}

			redactionsByMsgId[messageId] = entry;
		}

		function sendersForNickname(nickname) {
			var buffer = getBuffer();

			if (buffer == null || buffer.querySelectorAll == null) {
				return [];
			}

			if (window.CSS && typeof window.CSS.escape === "function") {
				return buffer.querySelectorAll(".sender[data-nickname=\"" + window.CSS.escape(nickname) + "\" i]");
			}

			var key = nickname.toLowerCase();
			var matches = [];
			var all = buffer.querySelectorAll(".sender[data-nickname]");

			for (var i = 0; i < all.length; i++) {
				if ((all[i].getAttribute("data-nickname") || "").toLowerCase() === key) {
					matches.push(all[i]);
				}
			}

			return matches;
		}

		function enhanceLine(lineElement) {
			if (lineElement == null || lineElement.getAttribute == null) {
				return;
			}

			processLineElement(lineElement, document);
			attachReplyChipIfNeeded(lineElement, getBuffer(), document, jumpToMessage);
			attachHoverActionsIfNeeded(lineElement);
			attachUnsentBadgeIfNeeded(lineElement, document, triggerResend);
			resolvePendingReplyChipsForTarget(lineElement);

			var msgId = lineElement.getAttribute("data-msgid");

			if (msgId && reactionsByMsgId[msgId]) {
				renderReactionsOnLine(
					lineElement,
					reactionsByMsgId[msgId],
					document,
					triggerReaction,
					togglePickerForLine
				);
			}

			decorateSender(lineElement);

			if (msgId && redactionsByMsgId[msgId]) {
				applyRedactionToLine(lineElement, redactionsByMsgId[msgId]);
			}
		}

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
				enhanceLine(lines[i]);
			}
		}

		function cacheReactions(messageId, reactions) {
			if (!reactionsByMsgId[messageId]) {
				if (reactionCacheOrder.length >= MAX_CACHED_REACTION_MESSAGES) {
					var oldest = reactionCacheOrder.shift();
					if (oldest) {
						delete reactionsByMsgId[oldest];
					}
				}
				reactionCacheOrder.push(messageId);
			}

			reactionsByMsgId[messageId] = reactions;
		}

		/* Public API invoked from Objective-C (TVCLogController) */
		window.SiliconIRCv3 = {
			setEnabled: function (enabled) {
				ircv3Enabled = (enabled === true);

				if (document.body) {
					document.body.setAttribute("data-silicon-ircv3", ircv3Enabled ? "1" : "0");
				}

				if (ircv3Enabled === false) {
					clearKeyboardFocus(true, false);
				}
			},

			updateReactions: function (messageId, reactions) {
				if (typeof messageId !== "string" || messageId.length === 0) {
					return;
				}

				var safeList = Array.isArray(reactions) ? reactions : [];
				cacheReactions(messageId, safeList);

				var targetLine = findLineByMessageId(messageId, getBuffer());

				if (targetLine) {
					renderReactionsOnLine(
						targetLine,
						safeList,
						document,
						triggerReaction,
						togglePickerForLine
					);
				}
			},

			jumpToMessage: function (messageId) {
				return jumpToMessage(messageId);
			},

			markUnsentResolved: function (token) {
				return markUnsentLineResolved(getBuffer(), token, document);
			},

			/* Load Earlier Messages: the oldest line in the view as [msgid, timestamp].
			 Oldest by time, not the first in the document: local notices such as
			 "History from the server" carry the time they were printed and can sit
			 above older lines. */
			oldestLineReference: function () {
				var lines = getBuffer().querySelectorAll("div.line[data-timestamp]");
				var oldestLine = null;
				var oldestTime = 0;

				for (var i = 0; i < lines.length; i++) {
					var time = parseFloat(lines[i].getAttribute("data-timestamp"));

					if (isNaN(time) || time <= 0) {
						continue;
					}

					if (oldestLine === null || time < oldestTime) {
						oldestLine = lines[i];
						oldestTime = time;
					}
				}

				if (oldestLine === null) {
					return ["", ""];
				}

				return [oldestLine.getAttribute("data-msgid") || "", oldestLine.getAttribute("data-timestamp") || ""];
			},

			/* Load Earlier Messages: insert lines above the oldest one, keeping the
			 reading position. Unlike MessageBuffer.bufferElementPrepend this never
			 trims the buffer (which could remove what was just inserted). */
			insertEarlierLines: function (html, lineNumbers) {
				if (typeof html !== "string" || html.length === 0) {
					return;
				}

				var buffer = getBuffer();
				var scroller = document.scrollingElement || document.documentElement;

				var heightBefore = scroller.scrollHeight;
				var topBefore = scroller.scrollTop;

				buffer.insertAdjacentHTML("afterbegin", html);

				var added = scroller.scrollHeight - heightBefore;

				if (added > 0) {
					scroller.scrollTop = topBefore + added;
				}

				var numbers = Array.isArray(lineNumbers) ? lineNumbers : [];

				try {
					if (typeof _MessageBuffer !== "undefined") {
						_MessageBuffer._bufferCurrentSize += numbers.length;
					}

					_Textual.messageAddedToView(numbers, false);
				} catch (error) {
					console.error(error);
				}
			},

			setRedactionEnabled: function (enabled) {
				redactionEnabled = (enabled === true);

				if (document.body) {
					document.body.setAttribute("data-silicon-redact", redactionEnabled ? "1" : "0");
				}
			},

			updateProfile: function (profile) {
				if (profile == null || typeof profile.nickname !== "string" || profile.nickname.length === 0) {
					return;
				}

				var key = profile.nickname.toLowerCase();
				var entry = {
					displayName: (typeof profile.displayName === "string") ? profile.displayName : null,
					color: (typeof profile.color === "string") ? profile.color : null,
					avatar: (typeof profile.avatar === "string") ? profile.avatar : null
				};

				if (entry.displayName || entry.color || entry.avatar) {
					profilesByNick[key] = entry;
				} else {
					delete profilesByNick[key];
				}

				var senders = sendersForNickname(profile.nickname);

				for (var i = 0; i < senders.length; i++) {
					var line = findAncestorLine(senders[i]);

					if (line) {
						decorateSender(line);
					}
				}
			},

			markRedacted: function (messageId, redactedBy, reason) {
				if (typeof messageId !== "string" || messageId.length === 0) {
					return;
				}

				var entry = {
					by: (typeof redactedBy === "string") ? redactedBy : null,
					reason: (typeof reason === "string") ? reason : null
				};

				cacheRedaction(messageId, entry);

				var targetLine = findLineByMessageId(messageId, getBuffer());

				if (targetLine) {
					applyRedactionToLine(targetLine, entry);
				}
			},

			keyboardCommand: function (command) {
				return handleKeyboardCommand(command);
			},

			clearKeyboardFocus: function () {
				clearKeyboardFocus(false, false);
			}
		};

		function findAncestorLine(node) {
			var current = node;

			while (current && current !== document.body) {
				if (current.nodeType === 1 &&
					current.tagName &&
					current.tagName.toLowerCase() === "div" &&
					elementHasClass(current, "line"))
				{
					return current;
				}

				current = current.parentNode;
			}

			return null;
		}

		function start() {
			try {
				injectStyleOnce();

				if (document.body) {
					document.body.setAttribute("data-silicon-ircv3", ircv3Enabled ? "1" : "0");
					document.body.setAttribute("data-silicon-redact", redactionEnabled ? "1" : "0");
				}

				var buffer = getBuffer();

				if (buffer == null) {
					return;
				}

				processContainer(buffer);

				document.addEventListener("click", function () {
					closeOpenPicker();

					if (focusedLine) {
						clearKeyboardFocus(true, false);
					}
				}, false);

				document.addEventListener("keydown", function (ev) {
					if (ev && ev.key === "Escape") {
						closeOpenPicker();
					}
				}, false);

				/* Positions calculated for another width may be outside of the view */
				window.addEventListener("resize", function () {
					var placed = document.querySelectorAll(".silicon-bar-placed");

					for (var i = 0; i < placed.length; i++) {
						placed[i].classList.remove("silicon-bar-placed");
					}

					if (openPickerLine || focusedLine) {
						positionActionBar(openPickerLine || focusedLine);
					}
				}, false);

				/* Hide the action bars from the moment a text selection starts until it ends. */
				function setSelecting(selecting) {
					if (selecting) {
						document.body.setAttribute("data-silicon-selecting", "1");
					} else if (document.body.hasAttribute("data-silicon-selecting")) {
						document.body.removeAttribute("data-silicon-selecting");
					}
				}

				document.addEventListener("mousedown", function (ev) {
					var onBar = ev.target && ev.target.closest && ev.target.closest(".silicon-hover-actions");

					setSelecting(ev.button === 0 && ev.ctrlKey === false && !onBar);
				}, true);

				document.addEventListener("mouseup", function () {
					setSelecting(false);
				}, true);

				/* The button may have been released outside of the view */
				document.addEventListener("mousemove", function (ev) {
					if (ev.buttons === 0) {
						setSelecting(false);
					}
				}, true);

				/* Provide message context to TVCLogPolicy right before WebKit builds the native NSMenu. */
				document.addEventListener("contextmenu", function (ev) {
					closeOpenPicker();

					if (focusedLine) {
						clearKeyboardFocus(true, false);
					}

					var line = ev ? findAncestorLine(ev.target) : null;
					var meta = line ? extractLineMetadata(line) : null;

					if (meta) {
						postToNative("setContextMessage", [meta.messageId, meta.nickname, meta.preview, meta.timestamp]);
					} else {
						postToNative("setContextMessage", [null]);
					}
				}, true);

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
								enhanceLine(node);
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
