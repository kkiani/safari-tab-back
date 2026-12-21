# 1. Product

## Purpose

Safari has no "go back to the previous tab" shortcut. Its own ⌃⇥ moves to the next tab to the right, which is rarely the tab you want. Ctrl+Tab Back changes ⌃⇥ to work like ⌘⇥ does for apps: it switches by **recency**, not by position.

It does **one thing**: jump back through recently viewed tabs, at most **5 tabs back**, within the **current Safari window**.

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

## The list

- Row 1 is the current tab. Rows 2–6 are the previous tabs in the same window, newest first. That's 6 rows at most.
- Only tabs from the **front window** appear. Switching never jumps to another window.
- A tab dragged into another window becomes part of that window's history.
- Closed tabs disappear from the list straight away.
- Private-browsing tabs are never tracked.
- Each row shows: favicon, page title (or the URL, or "Untitled", when there's no title), and the URL without scheme, query or fragment (e.g. `mail.google.com/mail/u/0`).

## Non-functional requirements

- **Speed.** The hotkey decision runs synchronously in the key event callback and must take well under 1 ms: no network, no disk except a ~1 KB file read, and no Apple Events. A quick tap shows no UI at all. When the panel does appear, it appears in a single frame.
- **Lightweight.** No SwiftUI, Electron or WebView. One custom-drawn view. The app binary is about 400 KB. The extension is one ~3 KB background script, with **no content scripts**: nothing is injected into web pages.
- **Reliability.** The hotkey must also work on the Start Page, on `about:blank`, on PDFs, and while the address bar has focus. (This is why the hotkey lives in the native app; see 02-architecture.)
- **Privacy.** No analytics and no third-party services. The only network traffic is fetching each visited site's own favicon (`https://<host>/favicon.ico` or the URL Safari reports). Data stays in the App Group container and the local Caches folder.
- **Platform.** macOS 13 or later. Liquid Glass on macOS 26 or later, standard blur on older versions. Universal binary (arm64 + x86_64).

## Non-goals

- Switching across windows, searching tabs, listing more than 5 tabs back, or any settings UI.
- Chrome, Firefox or other browsers.
- Mac App Store distribution. The app needs Accessibility access and a global event tap, which the App Store sandbox doesn't allow.
