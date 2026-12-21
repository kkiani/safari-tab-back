# 3. Safari Web Extension

## manifest.json

```json
{
  "manifest_version": 2,
  "name": "Ctrl+Tab Back",
  "description": "Jump back to your recently viewed Safari tabs with Ctrl+Tab.",
  "version": "<VERSION>",
  "background": { "scripts": ["background.js"], "persistent": true },
  "permissions": ["tabs", "nativeMessaging", "<all_urls>"]
}
```
- `<all_urls>` is needed because Safari only gives an extension tab `title`/`url` for sites the user has granted it access to. No content scripts are declared. The user must choose "Allow on Every Website" in Safari Settings → Extensions.
- `nativeMessaging` is needed for `sendNativeMessage`.

## background.js: state

- `order`: array of tab IDs, newest first. Holds at most **64** entries (`KEEP`) across all windows.
- `meta`: Map from tab ID to `{id, windowId, title, url, favIconUrl}`. Missing strings are stored as `""`.
- `SEND = 6`: maximum tabs per window included in each flush.

Helpers:
- `front(id)`: move or insert `id` at position 0. When over `KEEP`, drop from the end and delete those IDs from `meta`.
- `forget(id)`: remove from `order` and `meta`.
- `store(tab)`: if the tab is missing, has no `id`, or `tab.incognito` is true → return false. Otherwise update `meta` and return true.
- `push()`: debounce: cancel any pending timer, then call `flush()` after **25 ms**.
- `flush()`: walk `order`. Skip IDs without `meta`. Keep a per-window count and skip a tab once its window already has 6. Send `{type:"mru", tabs}` with `sendNativeMessage` and ignore errors.

## Event handling

| Event | Action |
| --- | --- |
| `tabs.onActivated({tabId})` | `front(tabId)`; `push()` straight away (order changed); then `tabs.get(tabId)` → `store()` succeeds ? `push()` : `forget()` + `push()` |
| `tabs.onUpdated(id, change, tab)` | Only for IDs in `meta`, and only if `change` has `title`, `url` or `favIconUrl`: `store(tab)`, `push()` |
| `tabs.onRemoved(id)` | `forget(id)`, `push()` |
| `tabs.onAttached(id, {newWindowId})` | If known: set `meta.windowId = newWindowId`, `push()` |
| `windows.onFocusChanged(wid)` | Ignore `WINDOW_ID_NONE`. Otherwise query the active tab of `wid` → `store()` → `front()` → `push()`. This is what makes `tabs[0]` the front window's tab. |

## Startup

1. `tabs.query({})`, sort ascending by `lastAccessed` (missing = 0), take the newest `KEEP`, and for each one `store()` + `front()`. The result is newest first.
2. `tabs.query({active:true, lastFocusedWindow:true})` → `store()` + `front()` that tab, so it's at position 0.
3. `push()`.
4. Send `log` "background started, N tabs".
5. Start the `poll()` loop.

## poll(): the command loop

```
lastSeq = 0
forever:
  try cmd = await sendNativeMessage({type:"wait", after:lastSeq})
  catch: log "wait failed: <err>"; sleep 500 ms; continue
  if cmd.type == "activate" and cmd.seq > lastSeq:
      lastSeq = cmd.seq
      activate(cmd.tabId)
```
`activate(tabId)`: `front(tabId)`, `push()`, then `tabs.update(tabId, {active:true})`. If that fails, log it, `forget(tabId)`, `push()`. Don't focus any window: switching stays inside the front window.

## Native handler (`SafariWebExtensionHandler`, Swift, inside the .appex)

- An `NSObject` conforming to `NSExtensionRequestHandling`, exported to Objective-C as `@objc(SafariWebExtensionHandler)` so the Info.plist principal class is just `SafariWebExtensionHandler`, independent of the module name.
- Read the message from `(context.inputItems.first as? NSExtensionItem)?.userInfo?[SFExtensionMessageKey] as? [String: Any]`.
- Reply by setting `NSExtensionItem().userInfo = [SFExtensionMessageKey: payload]` and calling `context.completeRequest(returningItems: [item])`. Each request must be completed **exactly once**.
- The App Group ID comes from the bundle's own Info.plist key `CTBAppGroup`. The folder is found with `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`.

Messages:
- `mru`: create the folder if needed, write `{"tabs": tabs}` to `mru.json` atomically, `notify_post("app.ctrltabback.mru")`, reply `{ok:true}`.
- `log`: `Logger(subsystem:"app.ctrltabback", category:"extension").notice("js: \(text, privacy: .public)")`, reply `{ok:true}`.
- `wait`: create a **Waiter** object:
  - All waiter work runs on one serial `DispatchQueue`. Each waiter keeps itself alive in a static dictionary until it finishes.
  - On start: if `cmd.json` has `seq > after` and `now − ts < 2 s`, finish with it straight away.
  - Otherwise `notify_register_dispatch("app.ctrltabback.cmd", &token, queue)`. On each notification, re-check `cmd.json` with the same rules and finish if it qualifies.
  - Also schedule `finish({type:"timeout"})` 25 s later.
  - `finish` runs once only (guarded by a `done` flag): `notify_cancel(token)`, reply, release itself.
- Any other message: reply `{ok:false}`.
- Swift module imports needed: `Foundation`, `SafariServices`, `notify`, `os`.
