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

## Offline render check

Build a small separate program that compiles `SwitcherPanel.swift`, `TabStore.swift` and `FaviconCache.swift` with a stub `Config`. It fills `SwitcherView` with sample tabs (include one right-to-left title and one very long URL), places it on a grey layer with corner radius 24, and saves a PNG with `bitmapImageRepForCachingDisplay` + `cacheDisplay`. Compare the PNG with the reference screenshot. Glass doesn't render off-screen; that's expected.

## Diagnostics

- Every step logs under subsystem `app.ctrltabback`:
  ```sh
  /usr/bin/log show --last 10m --style compact --predicate 'subsystem == "app.ctrltabback"'
  ```
  Write the full path `/usr/bin/log`: in zsh, `log` is a built-in shell command and fails with "too many arguments".
- You should see an `app` line `activate tab <id>` and the extension's `js: background started, N tabs`. Script errors are forwarded as `js: …` lines.
- After changing `background.js`, Safari keeps running the old script until you quit and reopen it, or turn the extension off and on in Settings → Extensions. Rebuilding and reinstalling the app is not enough.

## Known pitfalls

- `SFSafariApplication.dispatchMessage` → `connectNative` delivered nothing in testing (see 02-architecture). Don't use it.
- In Swift, `notify_post` / `notify_register_dispatch` need `import notify`.
- Without "Allow on Every Website" access, Safari leaves `title`/`url` empty. The panel then shows "Untitled" rows.
- macOS asks "would like to access data from other apps" if the app and extension aren't signed by the same team with a team-prefixed App Group.
- The event tap can be disabled by the system if the callback is slow. Re-enable it on `tapDisabledByTimeout`, and keep the callback free of network, Apple Events and heavy disk work.
