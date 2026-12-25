# 4. Native menu-bar app

Swift 5 language mode, AppKit only. Source files and what each does:

| File | Responsibility |
| --- | --- |
| `main.swift` | `NSApplication.shared`, set delegate, `.accessory` activation policy, `run()` |
| `AppDelegate.swift` | `Config` constants, menu-bar item, Accessibility check, starting the event tap, login item |
| `KeyTap.swift` | `CGEventTap` and keyboard rules |
| `Switcher.swift` | Session state machine |
| `Page.swift` | `Page` protocol (title, URL, display helpers), `TabInfo` and `Bookmark` models |
| `TabStore.swift` | Reads `mru.json` and `tabs.json`, writes `cmd.json` |
| `Palette.swift` | ⌘O / ⌘P controller: query → rows → action |
| `PalettePanel.swift` | Search panel window with its text field |
| `PaletteSearch.swift` | Ranking and address detection (pure, tested) |
| `Commands.swift` | The ⌘P commands, and sending keystrokes to Safari |
| `Bookmarks.swift` | Reads Safari's bookmarks |
| `FaviconCache.swift` | Favicon fetching and caching |
| `SwitcherPanel.swift` | Panel window and its drawing view (see 05-ui.md) |

## Config

Read from the app's own Info.plist: `CTBAppGroup` (App Group ID) and `CTBExtensionID` (appex bundle ID). Constants: `notifyName = "app.ctrltabback.mru"`, `cmdNotify = "app.ctrltabback.cmd"`, `maxRows = 6`.

## Startup (`applicationDidFinishLaunching`)

1. `TabStore.start()`: load `mru.json`, register `notify_register_dispatch(mru, main queue) → reload()`.
2. Create the menu-bar item.
3. `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])`. If trusted, create and start `KeyTap`. If not, check `AXIsProcessTrusted()` every 1.5 s and start the tap once it's granted. **No relaunch needed.**

## Menu-bar item

- Icon: SF Symbol `arrow.uturn.backward.square`, template image, square length.
- The menu is rebuilt each time it opens (`menuNeedsUpdate`):
  1. "Ctrl+Tab Back" (disabled title)
  2. "Shortcuts active (⌃⇥, ⌘O, ⌘P)" (disabled) **or** "Grant Accessibility Access…" → prompt again and open `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`
     Then, only when bookmarks can't be read: "Grant Full Disk Access for Bookmarks…"
  3. separator
  4. "Safari Extension Settings…" → `SFSafariApplication.showPreferencesForExtension(withIdentifier: extensionID)`
  5. "Launch at Login" (checked when `SMAppService.mainApp.status == .enabled`; toggles register/unregister)
  6. separator
  7. "Quit" (⌘Q)

## KeyTap

- `CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: keyDown | keyUp | flagsChanged, callback, userInfo: Unmanaged.passUnretained(self))`. Add its run-loop source to the **main** run loop in `.commonModes`, then enable it.
- The callback is a top-level C-compatible function that recovers `self` from `refcon`.
- `safariFront: Bool` is set at init from `NSWorkspace.shared.frontmostApplication` and updated on `didActivateApplicationNotification`. Matching bundle IDs: `com.apple.Safari`, `com.apple.SafariTechnologyPreview`. When it becomes false during a session → `cancel()`.
- `swallowedDown: Set<Int64>`: key codes whose key-down was swallowed.

Key codes: Tab 48, Return 36, keypad Enter 76, Escape 53, Up 126, Down 125, j 38, k 40, o 31, p 35.

Handling order:
1. `tapDisabledByTimeout` / `tapDisabledByUserInput` → enable the tap again, pass the event through.
2. Safari not frontmost, or the event carries our own marker → pass.
3. `flagsChanged`: if a session is active and the flags no longer contain `.maskControl` → `commit()`. Always pass.
4. `keyDown`:
   - Tab with ⌃: close any search panel. `back = shift held`. If a session is active → `move(back ? -1 : +1)`. Else if `begin(reverse: back)` returns false → **pass** (nothing to go back to). Otherwise swallow, adding 48 to `swallowedDown`.
   - O or P with exactly ⌘, and no active session: toggle that search panel on the next main-loop turn (ignore auto-repeat) and swallow. Pass if the panel can't open.
   - No active session → pass.
   - Up/k → `move(-1)`; Down/j → `move(+1)`; Return/Enter → `commit()`; Esc → `cancel()`. Swallow these and add them to `swallowedDown`.
   - Any other key → `cancel()` and **pass**.
5. `keyUp`: if `swallowedDown.remove(code)` succeeds → swallow; otherwise pass.

Return `nil` to swallow and `Unmanaged.passUnretained(event)` to pass.

## Switcher (state machine)

State: `active`, `items: [TabInfo]`, `selection: Int`, `pendingShow: DispatchWorkItem?`, `panel` (created lazily).

- `begin(reverse)`:
  1. `store.reload()`
  2. `current = store.tabs.first` (none → return false)
  3. `items = store.tabs.filter { $0.windowId == current.windowId }.prefix(6)`
  4. fewer than 2 items → return false
  5. `active = true`, `selection = reverse ? items.count − 1 : 1`
  6. schedule `show()` in **0.12 s**; return true
- `move(delta)`: `selection = (selection + delta + n) % n`, then `show()` straight away.
- `commit()`: take `items[selection]` and `items[0]`, call `end()`, return if they're the same tab, otherwise `store.activate(target)`.
- `cancel()` → `end()`.
- `end()`: `active = false`, cancel `pendingShow`, `panel.orderOut`.
- `show()`: cancel pending, `panel.render(items, selection, icons)`, then `present()` if not visible.
- Mouse pick (index) → set selection, `commit()`.
- Favicon observer → re-render if a session is active.

## Palette

- `toggle(mode)`: same mode while open → close. Otherwise reload bookmarks, read `windowTabs()`, build the row pool, show the panel (⌘O: with the current URL selected), search "".
- Text is folded for searching once: tabs per opening, bookmarks per load. Never per keystroke.
- `commit(index)`: close first, then act. Keystroke commands wait 50 ms so the keyboard is back with Safari, then go to the frontmost Safari's PID.
- `close()` clears `active` before hiding, because hiding makes the panel resign key, which calls `close()` again.

## Bookmarks

- `reload()` on a background queue; skipped when the file's modification date hasn't changed. A failed read gives `.noAccess`, a missing file an empty list.
- Take every root child except `com.apple.ReadingList`, `BookmarksBar` (Favorites) first. Flatten subfolders in place, keep only http(s) leaves (`URLString`, `URIDictionary.title`), drop repeated URLs.
- Logs only the count, or that access is off.
- Read once at launch too, so the menu knows the access state.

## TabStore

- `TabInfo: Decodable` with `id: Int`, `windowId: Int`, `title`, `url`, `favIconUrl: String?`.
  - `host` = `URL(string:url)?.host`, falling back to `url`.
  - `displayTitle` = title, else url, else "Untitled".
  - `displayURL` = url with everything up to `://` removed, cut at the first `?` or `#`, trailing `/` trimmed; host if that leaves nothing.
- `reload()`: read `mru.json`. Skip if the bytes are identical to last time; otherwise decode, replace `tabs`, and `icons.prefetch(tabs)`.
- `windowTabs()`: the front window's tabs from `mru.json` order, followed by the rest from `tabs.json`. Falls back to the `mru.json` tabs alone.
- `open(url)`, `navigate(tab, url)`, `duplicate(tab)`: the other commands, sent the same way as `activate`. Logs contain the type and tab ID, never URLs.
- `activate(tab)`: write `cmd.json` atomically (see the IPC contract in 02), `notify_post(cmdNotify)`, log `"activate tab <id>"` (public). Then `promote(tab)`: move (or insert) the tab at index 0 locally, so a quick second ⌃⇥ is correct before the extension's update arrives.
- Logging: `Logger(subsystem: "app.ctrltabback", category: "app")`.

## FaviconCache

- Memory dictionary, keyed per host (leading `www.` removed; characters other than letters, digits, `.` and `-` replaced with `_`).
- Disk: `~/Library/Caches/app.ctrltabback/favicons/<key>` as PNG.
- `image(for:)`: memory, then disk (loaded into memory on hit), else nil. It **never** touches the network; drawing never waits.
- `prefetch(tabs)`: for each http(s) tab with no cached icon, not already being fetched and not already failed: try `favIconUrl` (if any), then `<scheme>://<host>/favicon.ico`, one after the other.
- `URLSession(.ephemeral)`, 5 s timeout, at most 2 connections per host.
- Accept a response only if it's 2xx and `NSImage(data:)` decodes to a valid image with width > 0. Redraw it into a **64×64** image (high-quality interpolation), so ICO files with many sizes are reduced once and drawing stays cheap.
- On success, save to memory and disk and call the observers. When every candidate fails, add the host to the session's failed set (no retries until the app restarts).

## Permissions

- **Accessibility**: required for an event tap that can swallow keys. The app must not be sandboxed (sandboxed apps can't get this permission).
- **No Screen Recording**: the panel only reads window **bounds** from `CGWindowListCopyWindowInfo`, never titles.
- **Full Disk Access** (optional): only for searching Safari's bookmarks.
- **No Automation / Apple Events.**
