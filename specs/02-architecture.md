# 2. Architecture

## Components

One app bundle containing three parts:

1. **Background script** (`background.js`, Safari Web Extension, Manifest V2, persistent). It tracks the recent-tab order with the `browser.tabs` and `browser.windows` events, and it's the only part that can actually switch a Safari tab (`browser.tabs.update`).
2. **Native extension handler** (`SafariWebExtensionHandler`, a sandboxed `.appex` inside the app). This is the only native code the script can talk to (`browser.runtime.sendNativeMessage`). It acts as a relay between the script and the shared App Group folder.
3. **Menu-bar app** (`Ctrl+Tab Back.app`, `LSUIElement`, not sandboxed). It owns the global hotkey (a `CGEventTap`), the switcher panel (`NSPanel`), favicon caching and the menu-bar item.

```
                        ┌───────────────────────── Safari ─────────────────────────┐
                        │  background.js (persistent MV2)                          │
                        │    tabs.onActivated / onUpdated / onRemoved / onAttached │
                        │    windows.onFocusChanged                                │
                        └──────┬───────────────────────────────▲───────────────────┘
          sendNativeMessage    │ {type:"mru", tabs}             │ reply to {type:"wait"}
          (fire-and-forget)    │ {type:"wait", after}           │ = {type:"activate", seq, tabId}
                               ▼                                │
                 ┌──────────── CtrlTabBackExtension.appex (sandboxed) ───────────┐
                 │  "mru"  → write tabs.json + mru.json, notify_post(….mru)      │
                 │  "wait" → hold request; answer on notify(app.ctrltabback.cmd) │
                 │  "log"  → os_log                                             │
                 └──────┬──────────────────────────────────────▲────────────────┘
                        │  ~/Library/Group Containers/<TEAM>.app.ctrltabback/   │
                        │     mru.json, tabs.json  (extension → app)            │
                        │     cmd.json  (app → extension)                       │
                        ▼                                       │
                 ┌──────────── Ctrl+Tab Back.app (menu bar, not sandboxed) ─────┐
                 │  CGEventTap ⌃⇥ → Switcher state machine → SwitcherPanel      │
                 │  CGEventTap ⌘O ⌘P → Palette → PalettePanel                   │
                 │  TabStore (reads mru/tabs.json, writes cmd.json + notify)     │
                 │  FaviconCache (memory → ~/Library/Caches → network)           │
                 └──────────────────────────────────────────────────────────────┘
```

## Data flow

**Keeping the list fresh (extension → app):**
1. A tab event fires. The script adjusts its order and schedules a flush 25 ms later (debounced).
2. Flush: re-read every tab from Safari, reconcile the order against them (drop closed tabs, put each window's active tab at the top of its history, front window first), then `sendNativeMessage({type:"mru", tabs:[…]})` built from that live data.
3. The handler writes `mru.json` atomically into the App Group folder, then calls `notify_post("app.ctrltabback.mru")`.
4. The app's `notify_register_dispatch` callback reloads `mru.json` (only if the bytes changed) and starts fetching favicons in the background.
5. When ⌃⇥ is pressed, the app reads `mru.json` again (same "only if changed" check) so the list is always current.

**Switching (app → extension):** a long-poll over the one channel that's known to work.
1. At startup the script calls `sendNativeMessage({type:"wait", after:lastSeq})`. The handler doesn't reply yet; it keeps the request open for up to 25 s.
2. The user picks a tab. The app writes `cmd.json` = `{type:"activate", seq, ts, tabId, windowId}` atomically, then calls `notify_post("app.ctrltabback.cmd")`.
3. The handler wakes up, reads `cmd.json`, and replies to the open request with it.
4. The script calls `browser.tabs.update(tabId, {active:true})`, saves `lastSeq = seq`, and immediately starts the next `wait`.
5. On timeout the handler replies `{type:"timeout"}` and the script just starts a new wait. If `sendNativeMessage` rejects, the script waits 500 ms and retries.

**Race protection:** a command written in the gap between one reply and the next `wait` would otherwise be lost. So every `wait` first checks `cmd.json` and replies straight away if its `seq > after` and its `ts` is less than 2 s old. The freshness check stops an old command from being replayed when the script restarts with `lastSeq = 0`.

## IPC contract

`mru.json` (written by the handler, read by the app):
```json
{ "tabs": [ { "id": 1953, "windowId": 12, "title": "Apple", "url": "https://www.apple.com/", "favIconUrl": "" } ] }
```
- Tabs in global recent-use order, newest first; **at most 6 per window**.
- `tabs[0]` is always the front window's current tab. The app shows only the tabs whose `windowId` equals `tabs[0].windowId`.

`tabs.json` (written by the handler just before `mru.json`, read by the app only when ⌘O or ⌘P opens): same shape, but holding **every** non-private tab: visited ones by recency, then unvisited ones by `lastAccessed`. It's a separate file so the ⌃⇥ read stays at about 1 KB.

`cmd.json` (written by the app, read by the handler):
```json
{ "type": "activate", "seq": 1766309767895, "ts": 1766309767.895, "tabId": 1953, "windowId": 12 }
```
- Other commands: `{"type":"open", "url", "windowId"}` (new tab), `{"type":"navigate", "url", "tabId", "windowId"}` (load in that tab), both http/https only, and `{"type":"duplicate", "tabId", "windowId"}`.
- `seq` = Unix time in **milliseconds**, which always increases, even across app restarts.
- `ts` = Unix time in seconds (a decimal), used for the 2 s freshness check.

Darwin notification names: `app.ctrltabback.mru`, `app.ctrltabback.cmd`.

Messages from the script to the handler (`browser.runtime.sendNativeMessage(APP_ID, msg)`; Safari ignores the `APP_ID` value, but the argument must be present):

| `type` | Fields | Reply |
| --- | --- | --- |
| `mru` | `tabs`, `all` | `{ok:true}` straight away |
| `wait` | `after` (int) | a command object, or `{type:"timeout"}` after 25 s |
| `log` | `text` | `{ok:true}`; the text goes to `os_log` (subsystem `app.ctrltabback`, public) |

## Design decisions

### Why the hotkey is native and not in the extension
- **Content-script `keydown` listener (rejected):** Safari handles ⌃⇥ as a menu shortcut before the page sees it, and content scripts don't run on the Start Page, on internal pages or while the address bar has focus. It would also mean injecting a script into every page, which goes against the "lightweight" requirement.
- **`commands` in manifest.json (rejected):** WebExtension commands can't bind Tab, and can't override a built-in Safari shortcut.
- **Chosen:** a `CGEventTap` at the session level, at the head of the queue, as a filtering (not listen-only) tap, so it can swallow ⌃⇥ before Safari gets it. It's active only while Safari or Safari Technology Preview is frontmost. That state is tracked from `NSWorkspace.didActivateApplicationNotification`, not checked on every key event.

### Why the UI is a native panel and not drawn in the page
- It works everywhere, including pages where the extension can't inject.
- It opens instantly with no browser round trip, and Safari keeps focus because the panel never activates.

### Why switching uses a long-poll instead of `SFSafariApplication.dispatchMessage`
- `dispatchMessage(withName:toExtensionWithIdentifier:userInfo:)` together with `browser.runtime.connectNative` is Apple's documented way for an app to message its extension. **In practice (macOS 27 / current Safari) it never delivered:** each call logged `XPC_ERROR_CONNECTION_INTERRUPTED` in the app, the completion handler reported no error, and the script's port listener never fired. Don't use it.
- **AppleScript (`tell application "Safari" to set current tab …`, rejected):** it needs Automation permission, takes tens of milliseconds, and AppleScript has no tab IDs, so tabs would have to be matched by URL, which breaks when two tabs share a URL.
- **Accessibility API (pressing tab-bar buttons, rejected):** fragile across Safari layouts (compact tabs, tab groups, vertical tabs).
- **Chosen:** a long-poll over `sendNativeMessage`, the direction already proven to work for the tab list. Switching costs one Darwin notification, one ~100-byte file read and one reply.

### Why the extension and the app share files plus notifications
- The handler is sandboxed. The App Group folder is the approved way for two processes from the same developer team to share data. Darwin notifications carry no data but are allowed in the sandbox, so they're used as the "something changed" signal, with the data in files.
- Files are written atomically (write to a temp file, then rename), so the reader never sees half a file.

### Why the extension reconciles instead of trusting events
- Safari's tab events are incomplete: a ⌘T tab may never get `onActivated`, and `tabs.get` fails on the Start Page. An event-driven list that caches tab details stays wrong after one missed event. That's the first version's bug: a new ⌘T tab was missing until you clicked away and back.
- So the script keeps only the view order and rebuilds everything else from `tabs.query` on each (debounced) change, enforcing "each window's active tab leads its history". Any event, even an unrelated one, corrects the list. It costs one `tabs.query` per flush, which takes milliseconds even with hundreds of tabs.
- The rule is enforced by automated tests that run the real script against a fake Safari with these quirks turned on (`make test`, also run in CI).

### Why the list is filtered per window in the app, but capped per window in the extension
- The extension doesn't know which window will be in front when ⌃⇥ is pressed, so it sends up to 6 tabs **per window** in one global order. The first entry is always the front window's current tab, because focusing a window makes its active tab the newest entry. So the app can filter with one comparison, without needing a separate "focused window" field.

### Why MV2 with a persistent background page
- The long-poll needs a background page that never unloads. Safari on macOS still supports `"persistent": true` with Manifest V2. A Manifest V3 non-persistent page would be unloaded and miss commands.

### Why the panel appears after a 120 ms delay
- Like ⌘⇥, a quick tap should switch with no visual flicker. If ⌃ is released (or ↵ pressed) within 120 ms, the pending show is cancelled. A second ⇥ shows the panel immediately.

### Why the search panels take the keyboard and the ⌃⇥ panel doesn't
- Typing needs a real text field: input methods, paste, dead keys, Persian. A `.nonactivatingPanel` with `canBecomeKey = true` receives keys while Safari stays the frontmost app, so the front-app checks keep working. The event tap passes everything through while a search panel is open, except the panel shortcuts and ⌃⇥.

### Why commands are sent as keystrokes
- Safari's extension API has no private window, sidebar, reopen or print. Sending Safari its own shortcut with `CGEvent.postToPid` needs only the Accessibility access the app already has, whereas AppleScript needs Automation access. The events carry a marker in `eventSourceUserData` so the tap doesn't catch the app's own ⌘P and ⌘O. The limit: a shortcut remapped in System Settings won't work from the list.

### Why there is no Remove Bookmark command
- Safari has no menu item, shortcut, AppleScript command or extension API that deletes a bookmark. Writing `Bookmarks.plist` is rejected: Safari keeps its own copy while running and syncs with iCloud, so an outside edit could be lost or damage bookmarks.

### Why bookmarks need Full Disk Access
- Safari doesn't offer extensions the `bookmarks` API, and macOS protects `~/Library/Safari/Bookmarks.plist`. Reading it is optional: without access, everything else works.

### Why there's no Xcode project
- A project file is hard to review and creates noisy diffs. `swiftc` can build both the app and the `.appex` directly (the appex is linked with `-application-extension -e _NSExtensionMain`). A shell script assembles the bundles, fills in the plist values, and signs. This keeps builds reproducible on CI with nothing but the Xcode command-line tools.
