# 7. Testing

## Acceptance criteria

1. With Safari in front and two or more tabs viewed in the current window, a quick ⌃⇥ switches to the previously viewed tab, and the panel never appears.
2. Pressing it again switches back (it toggles between the two most recent tabs).
3. Holding ⌃ and pressing ⇥ 1–5 times then releasing ⌃ opens the tab that many steps back. The selection wraps round after the last row.
4. ⌃⇧⇥ starts at the oldest row and moves upward.
5. ↑/↓/j/k move the selection, ↵ switches, esc closes without switching, and any other key closes the panel and reaches the page.
6. With two Safari windows, the panel only lists tabs from the window in front, and switching never brings the other window forward.
7. Dragging a tab into another window moves it into that window's list.
8. Private-browsing tabs never appear.
9. In any other app, ⌃⇥ behaves as it normally does (e.g. moving between tabs in a terminal).
10. ⌃⇥ works on the Start Page and while the address bar has focus.
11. With only one tab, ⌃⇥ is passed to Safari unchanged.
12. The panel looks like `../screenshot.png`, appears over Safari's front window, and works over full-screen Safari.
13. Favicons appear once fetched. Until then, a letter tile with a stable colour is shown.
14. Granting Accessibility while the app is running starts the shortcut without a relaunch.

15. ⌘O lists every tab of the front window, including never-visited ones. ↵ on an empty query returns to the previous tab.
16. ⌘O opens with the current URL selected. A typed address, search or bookmark loads in the current tab; the same from ⌘P opens a new tab.
17. Every ⌘P command works. Print… and Open File… show Safari's dialogs and don't reopen the panel.
18. With Full Disk Access, both panels find bookmarks from any folder and ⌘P lists Favorites. Bookmarking the current page (⌘D or Add Bookmark…) makes it searchable without restarting Safari or closing the tab. Without it, both show the "Grant access" row. No lines appear around the panel's corners at any size.
19. Input methods, paste and Persian text work in the search field. Outside Safari, ⌘O and ⌘P are untouched.

## Automated tests (`make test`, `make test-app`)

`make test-app` compiles `Page`, `PaletteSearch` and `Bookmarks` with `tests/palette/main.swift`: ranking order, accents, Persian letter forms, address detection, search encoding and bookmark parsing.


`tests/background.test.mjs` uses `node:test` with no dependencies. It loads the real `background.js` into a `vm` context with a fake `browser` object that keeps its own tabs, windows, focus and storage, fires events, and records every `mru` payload. Quirks can be turned on: `noActivatedOnNewTab`, `noCreated`, `getFails`. Copy payloads out of the vm through JSON before asserting (arrays from another context fail `deepStrictEqual`). Wait about 60 ms after each action for the 25 ms debounce.

Required cases:
1. Startup orders tabs by `lastAccessed`, with the active tab first.
2. A ⌘T tab appears after navigating, with all three quirks on.
3. A ⌘T Start Page tab appears even before navigating.
4. Title and URL changes are sent.
5. History is per window; the front window leads; switching focus back and forth keeps each window's order.
6. At most 6 tabs per window.
7. Closed tabs disappear.
8. Private tabs are never sent.
9. An `activate` command switches the tab; a replayed `seq` is ignored.
10. A saved order is restored, except entries whose tab ID now belongs to a different URL.

11. `all` holds every non-private tab: visited by recency, then unvisited.
12. `open` creates a tab in the given window (or another if it's gone) and refuses non-http(s) URLs.
13. `navigate` loads in the given tab, or a new one if it closed, with the same URL check.
14. `duplicate` uses `tabs.duplicate`, or opens the same URL when that's missing.

Cases 2, 3 and 10 must **fail** against an event-only implementation. Check that once, so you know the tests can catch the bug.

## Offline render check

Build a small separate program that compiles `SwitcherPanel.swift`, `PalettePanel.swift`, `Commands.swift`, `Page.swift`, `TabStore.swift` and `FaviconCache.swift` with a stub `Config`. It fills `SwitcherView` with sample tabs (include one right-to-left title and one very long URL), places it on a grey layer with corner radius 24, and saves a PNG with `bitmapImageRepForCachingDisplay` + `cacheDisplay`. Compare the PNG with the reference screenshot. Glass doesn't render off-screen; that's expected.

## Diagnostics

- Every step logs under subsystem `app.ctrltabback`:
  ```sh
  /usr/bin/log show --last 10m --style compact --predicate 'subsystem == "app.ctrltabback"'
  ```
  Write the full path `/usr/bin/log`: in zsh, `log` is a built-in shell command and fails with "too many arguments".
- You should see an `app` line `activate tab <id>` and the extension's `js: background started, N tabs`. Script errors are forwarded as `js: …` lines.
- After changing `background.js`, Safari keeps running the old script until you quit and reopen it, or turn the extension off and on in Settings → Extensions. Rebuilding and reinstalling the app is not enough.

## Known pitfalls

- Safari may not fire `tabs.onActivated` for ⌘T tabs, and `tabs.get` can fail on the Start Page. Never build the list from events alone (see 03).
- `SFSafariApplication.dispatchMessage` → `connectNative` delivered nothing in testing (see 02-architecture). Don't use it.
- In Swift, `notify_post` / `notify_register_dispatch` need `import notify`.
- Without "Allow on Every Website" access, Safari leaves `title`/`url` empty. The panel then shows "Untitled" rows.
- macOS asks "would like to access data from other apps" if the app and extension aren't signed by the same team with a team-prefixed App Group.
- The event tap can be disabled by the system if the callback is slow. Re-enable it on `tapDisabledByTimeout`, and keep the callback free of network, Apple Events and heavy disk work.
