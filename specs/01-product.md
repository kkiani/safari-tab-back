# 1. Product

## Purpose

Safari has no "go back to the previous tab" shortcut. Its own ⌃⇥ moves to the next tab to the right, which is rarely the tab you want. Ctrl+Tab Back changes ⌃⇥ to work like ⌘⇥ does for apps: it switches by **recency**, not by position.

Its main job: jump back through recently viewed tabs, at most **5 tabs back**, within the **current Safari window**. Two searchable panels build on the same data: **⌘O** (tabs, bookmarks, addresses, web search) and **⌘P** (the same plus commands).

## Keyboard behaviour

All of this applies only while Safari is the frontmost app. In every other app, keys pass through untouched.

| Input | Result |
| --- | --- |
| Tap ⌃⇥ and release ⌃ within 120 ms | Switch straight to the previous tab. The panel never appears. |
| Hold ⌃, press ⇥ | Panel opens with row 2 (the previous tab) selected. Each extra ⇥ moves the selection down one row, wrapping round. |
| Hold ⌃, press ⇧⇥ | Opens with the **last** row selected. Each extra ⇧⇥ moves the selection up, wrapping round. |
| ↑ / k | Move selection up (wraps) |
| ↓ / j | Move selection down (wraps) |
| Release ⌃ | Switch to the selected tab |
| ↵ (Return or keypad Enter) | Switch to the selected tab |
| esc | Close the panel without switching |
| Any other key while the panel is open | Close the panel without switching, and pass the key on to Safari |
| Hover over a row | Select it |
| Click a row | Switch to that tab |
| Safari stops being frontmost (e.g. ⌘⇥) | Close the panel without switching |

Rules:
- j/k match **physical key positions** (ANSI key codes 38 and 40), so they work in any input language (Persian, Dutch, …).
- If the front window has fewer than 2 known tabs, ⌃⇥ is **passed through** to Safari unchanged, so Safari's own behaviour still works.
- Selecting the current tab (row 1) and confirming does nothing.
- Each key-up whose key-down was swallowed is swallowed too, so Safari and the page never see a stray key-up.

## Search panels (⌘O and ⌘P)

| | ⌘O | ⌘P |
| --- | --- | --- |
| Placeholder and icon | "Search or enter address", globe | "Search commands, tabs and the web", ellipsis |
| Field when opened | The current page's full URL, all selected, so ⌘C copies it and typing replaces it | Empty |
| Until you type, or with an empty query | Every tab of the front window, most recent first, **current tab last** (so ⌘O ↵ returns to the previous tab) | Commands, then tabs in the same order, then Safari Favorites |
| Typing | Matching tabs and **all** bookmarks, plus an "Open *address*" or "Search for *text*" row | The same, plus matching commands |
| Bookmarks, addresses and searches open in | The **current tab** | A **new tab** |

- Only ⌘ alone counts (⇧⌘P etc. reach Safari). The same shortcut again closes the panel; the other one changes mode and clears the query.
- ↑/↓ and ⌃P/⌃N move (wrapping), ↵ or a click commits, esc closes. Clicking elsewhere or leaving Safari closes. ⌃⇥ closes the panel and starts the switcher. j/k are ordinary letters here.
- Choosing a tab switches to it; the current tab does nothing. Bookmarks are listed even when their page is open (so a new one shows up at once); choosing one of those switches to its tab.
- Commands: New Tab ⌘T, New Window ⌘N, New Private Window ⇧⌘N, Toggle Sidebar ⇧⌘L, Close Tab ⌘W, Reopen Last Closed Tab ⇧⌘T, Duplicate Tab, Copy Page Address, Reload Page ⌘R, Add Bookmark… ⌘D, Show Bookmarks ⌃⌘1, Print…, Open File…. Duplicate, Copy and Add Bookmark are hidden when the current tab isn't a web page.
- With no tab data (extension off), ⌘O passes through to Safari.
- Bookmarks come from every folder (not the Reading List), each URL once, Favorites first.
- At most 50 matches. "Search for" comes after them but never below the 8th row, so it's always visible. "Open" comes first, or second when a tab with exactly that address (ignoring scheme, `www.` and a trailing `/`) is open.
- Without Full Disk Access, both lists end with "Grant access to search your bookmarks…", which opens that System Settings pane.
- **Matching**: ignores case, accents, width, the half-space, and Arabic vs Persian ي/ی and ك/ک. Every typed word must match the title, host or URL. Score per word: title prefix 0, word prefix 1, host 2, other substring 3; lowest total first, ties keep the original order.
- **Address or search**: text without spaces that starts with http(s)://, or whose host has a dot and a top-level part containing a letter, opens as an address (https by default). `localhost` and IPv4 addresses use http. Anything else is a Google search.

## The ⌃⇥ list

- Row 1 is the current tab. Rows 2–6 are the previous tabs in the same window, newest first. That's 6 rows at most.
- Only tabs from the **front window** appear. Switching never jumps to another window.
- A tab dragged into another window becomes part of that window's history.
- Closed tabs disappear from the list straight away.
- Private-browsing tabs are never tracked. Known limitation: the app can't tell that a private window is in front, so its shortcuts then act on the last normal window.
- Each row shows: favicon, page title (or the URL, or "Untitled", when there's no title), and the URL without scheme, query or fragment (e.g. `mail.google.com/mail/u/0`).

## Non-functional requirements

- **Speed.** The hotkey decision runs synchronously in the key event callback and must take well under 1 ms: no network, no disk except a ~1 KB file read, and no Apple Events. A quick tap shows no UI at all. When the panel does appear, it appears in a single frame.
- **Lightweight.** No SwiftUI, Electron or WebView. One custom-drawn view. The app bundle is about 560 KB. The extension is one small background script (under 10 KB), with **no content scripts**: nothing is injected into web pages.
- **Reliability.** The hotkey must also work on the Start Page, on `about:blank`, on PDFs, and while the address bar has focus. (This is why the hotkey lives in the native app; see 02-architecture.)
- **Privacy.** No analytics and no third-party services. The only network traffic is fetching favicons from the sites themselves (`https://<host>/favicon.ico` or the URL Safari reports), for tabs, and for bookmarks only while their row is on screen. Typed text leaves the app only when you choose "Search for" or "Open", and is never logged. Bookmarks are read from Safari's bookmarks file, never written or copied elsewhere. Data stays in the App Group container and the local Caches folder.
- **Platform.** macOS 13 or later. Liquid Glass on macOS 26 or later, standard blur on older versions. Universal binary (arm64 + x86_64).

## Non-goals

- Switching across windows, listing more than 5 tabs back in the ⌃⇥ panel, or any settings UI.
- Chrome, Firefox or other browsers.
- Mac App Store distribution. The app needs Accessibility access and a global event tap, which the App Store sandbox doesn't allow.
