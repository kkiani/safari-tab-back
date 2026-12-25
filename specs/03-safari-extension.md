# 3. Safari Web Extension

## manifest.json

```json
{
  "manifest_version": 2,
  "name": "Ctrl+Tab Back",
  "description": "Jump back to your recently viewed Safari tabs with Ctrl+Tab.",
  "version": "<VERSION>",
  "background": { "scripts": ["background.js"], "persistent": true },
  "permissions": ["tabs", "storage", "nativeMessaging", "<all_urls>"]
}
```
- `<all_urls>` is needed because Safari only gives an extension tab `title`/`url` for sites the user has granted it access to. No content scripts are declared. The user must choose "Allow on Every Website" in Safari Settings → Extensions.
- `nativeMessaging` is needed for `sendNativeMessage`; `storage` for saving the order across extension reloads.

## background.js: design rule

**Events are hints, Safari's live tab list is the truth.** The script stores only the *order* tab IDs were viewed in. Every flush re-reads every tab with `tabs.query` and reconciles the order against it. Never cache titles or URLs, and never treat an event as reliable. Safari is known to:
- skip `tabs.onActivated` (and sometimes `tabs.onCreated`) for a tab opened with ⌘T,
- fail `tabs.get` on its Start Page and other internal pages.

The first version built its list incrementally from events and cached tab details on activation. A ⌘T tab then stayed missing from the list until you clicked away and back with the mouse. The tests in `tests/background.test.mjs` reproduce that bug, and must fail against an event-only design.

## State

- `order`: array of tab IDs, newest first, at most **64** (`KEEP`) across all windows. Nothing else is stored per tab.
- `SEND = 6`: maximum tabs per window in each payload.

Helpers: `front(id)` moves or inserts at position 0 and trims to `KEEP`; `forget(id)` removes; `schedule()` debounces `flush()` by **25 ms**.

## flush(): reconcile, then send

Only one flush runs at a time. A flush requested while another is running sets a flag, and a new flush is scheduled when the current one ends.

1. In parallel: `all = tabs.query({})` and `focused = tabs.query({active:true, lastFocusedWindow:true})`. Make `live`: a map of ID → tab, excluding tabs with no `id` and `incognito` tabs.
2. **Drop dead IDs**: keep only IDs in `live`.
3. **Self-heal per window**: for every active tab `t` in `live`, find the first ID in `order` whose live `windowId` is `t.windowId`. If it isn't `t.id`, call `front(t.id)`. (Only windows whose history is wrong get changed, so correct windows keep their order.)
4. **Front window leads**: if `focused[0]` is in `live`, `front(focused[0].id)`. The app relies on `tabs[0]` being the front window's current tab.
5. **Build the payload from live data**: walk `order`, skip a tab once its window already has 6, and send `{id, windowId, title, url, favIconUrl}` (missing strings become `""`) with `sendNativeMessage({type:"mru", tabs, all})`. `all` is every tab in `live`: those in `order` first, then the others by `lastAccessed`, newest first. Ignore send errors.
6. **Persist**: `storage.local.set({order: [[id, url], …]})`. URLs are saved with IDs so a restart that reuses tab IDs can't restore the wrong tabs.
7. On any error, log `flush failed: …` through the `log` message.

## Events

Each one only adjusts `order` where obvious and then calls `schedule()`. Reconciliation does the rest.

| Event | Action |
| --- | --- |
| `tabs.onActivated({tabId})` | `front(tabId)`, schedule |
| `tabs.onCreated(tab)` | if `tab.active`: `front(tab.id)`; schedule |
| `tabs.onUpdated(id, change, tab)` | schedule if `change` has `url`, `title`, `favIconUrl` or `status`, or if `tab.active` |
| `tabs.onRemoved(id)` | `forget(id)`, schedule |
| `tabs.onReplaced(added, removed)` | replace `removed` with `added` in place, schedule |
| `tabs.onAttached`, `tabs.onDetached`, `windows.onRemoved` | schedule |
| `windows.onFocusChanged(wid)` | ignore `WINDOW_ID_NONE`, otherwise schedule |

## Startup

1. Read `storage.local.order`. Keep only `[id, url]` entries where a live tab with that ID still has that URL.
2. Append live tabs not already listed that have a `lastAccessed` value, newest first. Trim to `KEEP`.
3. `await flush()` (this also brings each window's active tab and the front window to the top).
4. Send `log` "background started, N tabs", then start `poll()`.

## poll(): the command loop

```
lastSeq = 0
forever:
  try cmd = await sendNativeMessage({type:"wait", after:lastSeq})
  catch: log "wait failed: <err>"; sleep 500 ms; continue
  if not (cmd.seq > lastSeq): continue
  lastSeq = cmd.seq
  activate → activate(tabId); open → openTab(url, windowId);
  navigate → navigate(tabId, url, windowId); duplicate → duplicate(tabId)
```
`activate(tabId)`: `front(tabId)`, `schedule()`, then `tabs.update(tabId, {active:true})`. If that fails, log it, `forget(tabId)`, `schedule()`. Don't focus any window: switching stays inside the front window.

`openTab(url, windowId)`: refuse anything but http(s), then `tabs.create({url, windowId, active:true})`; if that fails, retry without `windowId`. `navigate(tabId, url, windowId)`: same scheme check, then `tabs.update(tabId, {url})`; if the tab is gone, `openTab`. `duplicate(tabId)`: `tabs.duplicate`; if it's missing or fails, `openTab` with the tab's URL.

## Native handler (`SafariWebExtensionHandler`, Swift, inside the .appex)

- An `NSObject` conforming to `NSExtensionRequestHandling`, exported to Objective-C as `@objc(SafariWebExtensionHandler)` so the Info.plist principal class is just `SafariWebExtensionHandler`, independent of the module name.
- Read the message from `(context.inputItems.first as? NSExtensionItem)?.userInfo?[SFExtensionMessageKey] as? [String: Any]`.
- Reply by setting `NSExtensionItem().userInfo = [SFExtensionMessageKey: payload]` and calling `context.completeRequest(returningItems: [item])`. Each request must be completed **exactly once**.
- The App Group ID comes from the bundle's own Info.plist key `CTBAppGroup`. The folder is found with `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`.

Messages:
- `mru`: create the folder if needed, write `{"tabs": all}` to `tabs.json`, then `{"tabs": tabs}` to `mru.json` atomically, `notify_post("app.ctrltabback.mru")`, reply `{ok:true}`.
- `log`: `Logger(subsystem:"app.ctrltabback", category:"extension").notice("js: \(text, privacy: .public)")`, reply `{ok:true}`.
- `wait`: create a **Waiter** object:
  - All waiter work runs on one serial `DispatchQueue`. Each waiter keeps itself alive in a static dictionary until it finishes.
  - On start: if `cmd.json` has `seq > after` and `now − ts < 2 s`, finish with it straight away.
  - Otherwise `notify_register_dispatch("app.ctrltabback.cmd", &token, queue)`. On each notification, re-check `cmd.json` with the same rules and finish if it qualifies.
  - Also schedule `finish({type:"timeout"})` 25 s later.
  - `finish` runs once only (guarded by a `done` flag): `notify_cancel(token)`, reply, release itself.
- Any other message: reply `{ok:false}`.
- Swift module imports needed: `Foundation`, `SafariServices`, `notify`, `os`.
