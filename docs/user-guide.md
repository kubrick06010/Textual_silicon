---
layout: default
title: User guide
permalink: /user-guide/
---

# User guide

This guide covers the current Textual Silicon fork. It is deliberately conservative where behavior is still being compared with Textual 7.2.x.

## Installation

Download releases only from the project's [GitHub Releases](https://github.com/kubrick06010/Textual_silicon/releases) page. Before opening an archive:

1. Confirm that the release is intended for Apple Silicon (`arm64`).
2. Download the accompanying SHA-256 checksum when one is provided and verify the archive locally.
3. Keep in mind that current automated artifacts are ad hoc signed and not notarized. macOS may require an explicit user approval before opening them.
4. If Finder reports that `Textual.app` is damaged after the checksum passes, remove the quarantine flag from the extracted app in Terminal:

   ```sh
   xattr -dr com.apple.quarantine /path/to/Textual.app
   open /path/to/Textual.app
   ```

   This is a Gatekeeper workaround for the current prerelease distribution; it does not replace Developer ID signing and notarization.

Do not treat an ad hoc signed prerelease as a production or security-reviewed distribution. The release notes and the repository are the source of truth for each build.

## First connection

Create or select a network and provide the connection details supplied by your IRC network:

- server hostname and port;
- TLS or plain-text transport as required by the network;
- nickname and username;
- authentication details, if the network requires them; and
- channels to join after connecting.

IRC networks differ in their authentication and channel policies. If a connection fails, record the server response and the exact version before opening an issue, but redact credentials and private conversation content.

## Certificate authentication

For networks that require a client certificate, select an identity from the macOS Keychain in the server properties. The certificate must be intended for client authentication and its private key must be available to the same user account that runs Textual Silicon. Never attach a private key or certificate bundle to an issue.

## Bouncers

IRC bouncers such as ZNC can change playback, capability negotiation, and connection state. Follow the bouncer's own configuration instructions, then record whether the connection is direct or proxied when troubleshooting. Do not share bouncer passwords or certificates.

## File transfers

Textual supports IRC DCC file-transfer flows. Treat incoming transfers as untrusted: verify the sender, destination, and file before opening it. Do not accept a transfer merely because it appears in a trusted channel.

## Command reference

The command reference is built from the commands supported by the current application. For the less common defaults commands, the application itself exposes:

```text
/defaults help
/defaults features
```

Commands can vary with server capabilities, plugins, and build features. When documenting a new command, include its parser behavior and a focused test where possible.

For an offline manual notification smoke test, enter `/debug notify test`.
Textual emits synthetic highlight, private-message, connect and disconnect
events without connecting to a server, then asks whether the expected
notification was seen or heard. It creates a local `TextualTestUser` query and
inserts `NOTIFICATION_TEST_HIGHLIGHT` with the local nickname for visual
confirmation. The connect and disconnect cases temporarily mark the window
title with the corresponding diagnostic state. If no query can be created, the
highlight case uses the private-message path so the diagnostic remains safe
while disconnected.
The final yes/no results are printed in the active conversation. This test
records the developer's observation; it does not infer success from the absence
of an error.

## Keyboard shortcuts

Use the application menus as the authoritative source for the shortcuts enabled by the current build. macOS menu titles and configured key equivalents take precedence over a copied shortcut list. Report a shortcut conflict with the affected menu title and macOS version.

- **`⌘1`–`⌘9`:** Jump directly to the first through ninth channel or private message listed in the sidebar.
- **`⌥↑` (IRCv3 message focus):** Enter keyboard message navigation on the latest message in the active channel or query, move with `↑`/`↓`, press `R` to reply, `E` to react (`←`/`→` and `Return` to pick an emoji), or `Esc` / start typing to return to the input field.

## Text formatting

IRC formatting is interpreted by the server and by the active style. Test formatting in a low-risk channel before relying on it for moderation or automation, and remember that different clients may render the same formatting differently.

## Message presentation

Choose **Preferences > Style > General > Message presentation** to switch between the traditional `Classic IRC` layout and the denser `Chat` layout. `Classic IRC` remains the default. `Chat` uses compact sender and time columns and suppresses repeated metadata only for consecutive messages from the same sender. Ordinary messages and `/me` actions form separate groups; switching type, highlights, other events, date or session boundaries, and pauses longer than five minutes start a new visual group.

Changing the presentation updates open conversations without reloading their history. Bundled styles support both modes. A custom style that replaces the message template may need to adopt the current default template tokens before `Chat` can reproduce the same grouping and alignment.

## IRCv3 support

Textual Silicon negotiates modern IRCv3 capabilities automatically when advertised by your server or bouncer (use `/caps` to inspect active capabilities for the current connection):

- **Core messaging:** multiline `CAP LS 302`, dynamic `cap-notify`, spec-compliant `message-tags`, `msgid` deduplication, `server-time`, nested `batch`, `labeled-response`, and `standard-replies` (`FAIL` / `WARN` / `NOTE`).
- **Transport and authentication security:**
  - **`SASL SCRAM-SHA-256` (RFC 7677):** when a server advertises `SCRAM-SHA-256` in `sasl=...` and you authenticate with a password, Textual Silicon automatically prefers `SCRAM-SHA-256` over `PLAIN` so your password is never transmitted in plaintext (falling back to `PLAIN` if needed; client certificates still prefer `EXTERNAL`).
  - **`sts` (Strict Transport Security):** when connecting in plaintext to a server advertising `sts=port=...`, Textual Silicon aborts registration before sending credentials and upgrades immediately to TLS with certificate validation. Policies received over TLS (`sts=duration=...`) are cached locally per host and cleared automatically if the server advertises `duration=0`.
- **User identity and metadata:** `account-tag`, `account-notify`, `extended-join`, `invite-notify`, `setname`, `bot` (`BOT=` ISUPPORT and `@bot`), `extended-monitor`, and `echo-message`. `echo-message` is requested when the server also offers `message-tags`: your own messages then show once the server echoes them, carrying their `msgid`, which lets replies to them link back and lets you delete them. Turn it off in **Preferences › Advanced › Compatibility**.
- **Load Earlier Messages:** on servers with `chathistory`, **Channel › Load Earlier Messages** (⌥⌘L; also in the right-click menu of a channel or private conversation, and of the conversation itself) asks the server for the 100 messages before the oldest one shown and inserts them above it, dimmed as history, without moving what you are reading. They are not added to the local log, which already holds newer lines. Each time continues further back. If that part of the history holds only joins and quits hidden by your event filter, nothing is inserted and the conversation says so; choose it again to go further back. (⌘L stays **View › Mark Scrollback**.)
- **History and read synchronization:** `draft/chathistory` (`/chathistory [limit | latest | before | after | around | between | targets] ...`) with desktop-notification suppression during history batches, `draft/event-playback` (joins, parts, quits and other channel events in the history are shown as dimmed events and never change the member list; history is never highlighted), and bidirectional `draft/read-marker` (`MARKREAD`) synchronization across devices (including automatically dismissing delivered macOS Notification Center alerts for channels marked read elsewhere).
- **Replies and reactions (`+reply` and `+draft/react`):** on servers that negotiate `message-tags` and assign `msgid`, hover over any message to show an inline action bar right after the message text, or just above or below the message when it would cover the text (it hides while you select text; with **Reply**, 1-click quick reactions `👍 ❤️ 😂`, and `☺+` for more emojis), right-click it, `⌥+click` (or double-click the empty trailing space on a line) to reply immediately, or press `⌥↑` to navigate messages from the keyboard (`↑`/`↓`, `R` to reply, `E` to react, `Esc` to return):
  - Selecting **Reply** opens a reply bar above the message input showing the referenced author, snippet, and relative message age (highlighted in orange when quoting a message older than one hour). Press **Return** to send the reply with `@+reply=<msgid>`, click the bar to jump back to the original message, or press **Escape** / click **✕** to cancel. Pending replies are kept per channel or query.
  - Incoming `@+reply=` messages targeting one of your own recent messages automatically trigger a highlight, and incoming reactions to your messages trigger a highlight notification (suppressed during `chathistory` replay).
  - Selecting **React** (or clicking an existing reaction pill) sends an IRCv3 `TAGMSG` with `+draft/react` and `+reply` and updates compact reaction pills under the target message without adding noise to plain-text logs.
  - Power users and scripts can also use `/reply <msgid> <message>` and `/react <msgid> <emoji>`.
  - On legacy servers without `message-tags`, reply and reaction controls stay hidden automatically.
- **Native multi-line messages (`draft/multiline`):** on servers advertising `draft/multiline` (`max-bytes` / `max-lines`), incoming multi-line batches render as a single entry with line breaks and blank lines preserved, and outgoing multi-line pastes within the server's limits are sent atomically in a single `BATCH` (with automatic `draft/multiline-concat` splitting for long lines and graceful fallback to traditional line-by-line sending when limits are exceeded or OTR encryption is active).
- **Profiles, avatars and display names (`draft/metadata-2`):** open **Server Properties › Profile** to set an avatar URL (a public `https://` link to a PNG, JPEG, GIF or WebP image), display name, status, homepage and nickname color for that server. Textual Silicon publishes them with `METADATA * SET` when you connect (and whenever you save while connected) and subscribes to the same keys from other people. Your own avatar, display name and color are shown next to your messages even on servers without `draft/metadata-2` (other people only see them where the server supports it). Untick **Publish profile on servers that support it** to keep the profile saved but neither published nor shown.
  - Other people's avatars, display names and chosen nickname colors appear next to their messages. Hovering over a nickname in the member list also shows their avatar, display name, status, homepage and account (rows without data are hidden). **Preferences › Advanced › Privacy** controls whose avatars are loaded (**Never**, **Only in private conversations** — the default — or **Everyone**), whether display names replace nicknames, and whether chosen colors are used. Avatars are downloaded by the app over `https` only, without cookies, refusing redirects to non-`https` addresses, images over 1 MB and anything that is not a PNG, JPEG, GIF or WebP image; they are kept in a memory cache you can clear from the same pane. Loading an avatar contacts a site the other person chose, which can reveal your IP address.
- **Deleting messages (`draft/message-redaction`):** on servers that support it, hover over one of your own messages and click **Delete** (or right-click it and choose **Delete Message…**), optionally give a reason, and confirm. Messages deleted by their author show "Message deleted by …"; messages removed by someone else (for example an operator) show "Message removed by …" and the reason. Other apps and on-disk logs may keep a copy. Deleting needs the server-assigned `msgid` of your own message, which is available when `echo-message` is enabled or the message came from `chathistory`. If the server refuses, Textual says why in the conversation (for example, many servers let you delete your own messages only while logged in to your account).
- **Renamed channels (`draft/channel-rename`):** when a channel is renamed, its window, autojoin entry and settings follow the new name instead of showing a part and a join.
- **Account registration (`draft/account-registration`):** while connected, click **Register Account…** in **Server Properties › Profile**, enter the account details (email when the server requires it) and, if asked, the verification code the server sends. The password is saved to your Keychain as the server's Personal Password.
- **Staying away across reconnects (`draft/pre-away`):** tick **Stay away when reconnecting** in **Server Properties › Profile** and, if you were away when the connection dropped, Textual Silicon reconnects already marked away with the same message. With `draft/pre-away` the away status is set before registration completes, so you never appear online; on other servers `AWAY` is sent right after connecting.
- **Private notices that refer to a channel (`+draft/channel-context`):** a private message or notice tagged with a channel you are in (typically from services or bots) is shown in that channel, prefixed with "(only you can see this)", instead of opening a separate query.
- **`UTF8ONLY`:** on servers advertising `UTF8ONLY`, Textual Silicon always sends and reads UTF-8 on that connection, regardless of the encoding chosen in Server Properties, and says so once in the server console.
- **Per-server capability exclusions:** use `/cap ignore <capability>`, `/cap unignore <capability>`, and `/cap ignored` to exclude specific IRCv3 capabilities on an individual server (persisted per server configuration; applied on reconnect).

## Join and leave messages

In busy channels, **Preferences › Advanced › Join and Leave Messages** can show join, part, quit and nickname messages **only from people active recently** (who spoke in the last 15 minutes, hour or day). People you have a private conversation open with are always shown, hidden events still update the member list, and kicks and mode changes are not affected. The existing switches to hide all of them (in Style, or per channel in Channel Properties) keep working.

## Typing indicators

On servers that support `message-tags`, Textual can show who is typing in the current conversation and let others see when you are typing. Both are set for all servers in **Preferences › Behavior** (**Show when others are typing** and **Notify others when you are typing**), and every channel inherits them.

In **Channel Properties › General**, each one has a menu with two choices: **Use default** follows Preferences, and **Never** turns it off in that channel only. The text under each menu shows the result: *Inherited: On*, *Inherited: Off* or *Off in this channel*. A channel can only turn them off; it cannot turn on what is off in Preferences. Channels that had the earlier **Don’t show…** or **Don’t notify…** boxes checked show **Never**.

From the input field, `/typing channel display never` and `/typing channel send never` do the same for the current channel, `default` returns them to the Preferences setting, and `/typing channel never` or `/typing channel default` changes both. `off` and `on` still work as aliases of `never` and `default`. `/typing` alone prints the current settings.

## Mentions

**Window › Mentions…** lists your highlights and private messages from every server, newest first, with the server, the channel or private conversation, the time and the message. Filter by text, show **Unread only**, or **Mark All as Read**. Double-click a mention to open its conversation; opening a conversation also marks its mentions as read. The list is kept in memory for the current session (up to 500 entries).

## Connection state in the sidebar

Each server in the sidebar shows its state before its name: a filled dot when connected, a dashed ring while connecting, a ring with a centre while waiting to reconnect, an empty ring when disconnected, and an exclamation mark when automatic reconnection stopped after a fatal error (for example a rejected login or a ban). While connected, a closed padlock means the connection uses TLS and an amber open padlock means it is not encrypted. Hover over the server for details.

## Reliability and macOS productivity

- **Wake-aware reconnection and backoff:** automatic reconnection uses progressive exponential backoff (20 s up to 5 minutes), defers timers that fire while your Mac is sleeping until ~8 seconds after wake, and stops automatically on fatal authentication rejections or server bans (`464`, `465`, `902`, K-line/G-line/flood errors) until you manually reconnect.
- **Primary nickname reclaim and query status:** if your configured primary nickname is taken during login (`433`), Textual Silicon watches for it via `MONITOR`, `QUIT`, and `NICK` and reclaims it automatically once free (cancelled immediately if you manually change nicknames with `/nick`). On servers supporting `MONITOR`, open private message queries also reflect when the other user goes offline or returns online.
- **Offline messages with inline Resend:** messages typed in a channel or query while disconnected are rendered as **Not sent** with an inline **Resend** action so you can deliver them in one click once reconnected.
- **Quick search:** run `/search [query]` to search the current conversation (or open the Find prompt when called with no arguments), or right-click any nickname and choose **Search Messages by `<nickname>`**.
- **Independent dark-mode style:** configure a separate conversation style for macOS Dark Mode using `/darkstyle <style>`, `/darkstyle list`, or `/darkstyle clear` (persisted under `Theme -> Dark Appearance Name`). When set, Textual Silicon switches styles automatically as macOS changes between Light and Dark appearance.
- **Native macOS Translate:** right-clicking selected text in a conversation preserves macOS's built-in **Translate** menu item alongside **Look Up** and **Search with Google**.

## Chat encryption

When the optional advanced-encryption components are present, private conversations may expose Off-the-Record (OTR) actions. Verify fingerprints with the other participant through an independent channel before treating a conversation as authenticated. OTR does not make a public channel private and does not protect against a compromised endpoint.

### FiSH encryption

FiSH encrypts the text of messages in a channel or private conversation with a shared key, and works with other clients that support it (mIRC with FiSH, HexChat, irssi, WeeChat and others). It is **compatibility encryption, not strong security**: it uses Blowfish, nothing detects altered messages, and anyone with the key can read the conversation. The server sees only encrypted text, but it still sees who talks to whom and when.

- **Set a key:** **Channel › Encryption (FiSH) › Set Encryption Key…** (also in the right-click menu of a channel or private conversation in the sidebar), or type `/setkey key` in that conversation. Choose **CBC**; if the others cannot read your messages, their client may only support **ECB**, the older mode; with `/setkey`, write `ecb:key` for ECB (`cbc:key` or no prefix is CBC). Keys are stored in the Keychain unless you turn that off in the sheet. Share keys privately, never in the conversation itself. Keys with spaces can only be set in the sheet.
- **Key exchange (DH1080):** in a private conversation, **Key Exchange (DH1080)…** or `/keyx` agrees on a key with the other person automatically, if their client supports it. Nothing proves who answered, so someone able to change messages between you (such as a server operator) could read the conversation.
- **What you see:** a green padlock after the channel or conversation name in the sidebar; **FiSH (CBC)** or **FiSH (ECB)** in the title bar, which opens the key sheet when clicked; and a padlock at the start of each message that was encrypted (styles with their own padlock show theirs instead). Messages that cannot be decrypted (the sender uses a different key) are shown as such, not as unreadable text. Messages without a padlock in an encrypted conversation were sent unencrypted.
- **Other commands:** `/delkey` removes the key; `/key` shows whether a key is set, its mode and where it is kept (never the key itself). Each command takes an optional channel or nickname first, as in `/setkey alice key`.
- With a key set, a message that cannot be encrypted is not sent at all.

## Scripts and styles

Textual supports custom styles and scripts. Treat both as code: install only content you trust, review permissions and network access, and keep backups before changing a working configuration.

The application can load custom scripts from the macOS application-scripts directory associated with the installed bundle. The exact bundle identifier is part of the ongoing identity migration, so use the installation's current documentation and do not assume that a directory from another Textual build is interchangeable.

For style and script questions, include the relevant file and the application version. Do not upload private logs or credentials with a report.

## Chat filters

The Chat Filter add-on can match message content or sender information and apply actions to matching events. The help buttons in the add-on point to these sections:

- [matching rules](#chat-filter-matching);
- [actions](#chat-filter-actions);
- [sender matching](#chat-filter-senders); and
- [forwarding to another destination](#chat-filter-forwarding).

### Chat filter matching

Define a match that is as narrow as possible for the events you intend to filter. Test it in a low-risk channel before enabling it broadly. Preserve the original pattern when reporting a problem, but remove private names or message content.

### Chat filter actions

An action changes how a matching event is displayed or handled. Review the selected action and its destination before saving the filter; an overly broad rule can hide or redirect messages unexpectedly.

### Chat filter senders

Sender constraints limit a filter to selected users or identities. Prefer stable, intentional identifiers over a broad wildcard when the network supports changing nicknames.

### Chat filter forwarding

Forwarding can disclose message content to another destination. Confirm the destination and its access policy before enabling it, and never forward credentials or private conversations without consent.

## Preferences and data

Back up preferences, connections, styles, plugins, and logs before changing builds or testing a migration. The project aims to retain useful compatibility with Textual 7.2.x, but the migration is not considered complete until it has been verified on representative data.

Keep old and new installations isolated while bundle identifiers, App Groups, Keychain access, and migration rules are being finalized. Do not delete the original data to solve a startup or migration problem.

### Data migration

Some builds may offer to move files between legacy and sandboxed locations. Read the prompt, keep the original copy until the new build has been tested, and record the source and destination versions if the migration fails. A migration prompt is not proof that every preference, plugin, log, or credential was copied safely.

## Troubleshooting

When reporting a reproducible problem, include:

- the app version or commit;
- macOS version and Mac model;
- whether the build is Apple Silicon or translated;
- exact steps to reproduce;
- the expected and observed result; and
- relevant logs with credentials, license keys, private messages, and personal information removed.

If the app cannot connect, also include the network type, port and TLS mode, but never include passwords, SASL secrets, or private certificates.

### Network timeouts

Check the hostname, port, TLS mode, local firewall, and the IRC network's availability before increasing a timeout. A longer timeout can make a failed connection appear hung and does not repair certificate, authentication, or server-capability problems.

## Getting help

Use the [GitHub issue tracker](https://github.com/kubrick06010/Textual_silicon/issues) for bugs and feature requests. Community discussion is available in `#textual` on `irc.libera.chat`. Security vulnerabilities must be reported privately according to [SECURITY.md](https://github.com/kubrick06010/Textual_silicon/blob/master/SECURITY.md). The project's current data-handling notice is [Privacy and data](https://kubrick06010.github.io/Textual_silicon/privacy/).
