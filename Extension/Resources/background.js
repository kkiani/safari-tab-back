"use strict";

// Tracks most-recently-used tab order and mirrors it to the native app.
//
// Design: events are only hints. The script remembers nothing but the ORDER in
// which tab ids were viewed; every flush re-reads the real tabs from Safari and
// reconciles against them, so a missed or failed event (Safari doesn't always
// fire onActivated for ⌘T tabs, tabs.get can fail on the Start Page) heals on
// the very next event instead of leaving the list wrong.

const APP_ID = "app.ctrltabback.CtrlTabBack"; // ignored by Safari, required by the API
const KEEP = 64; // ids remembered across all windows
const SEND = 6;  // per window: current tab + 5 back

let order = [];  // tab ids, most recent first
let timer = 0;
let flushing = false;
let again = false;

function front(id) {
  if (id == null) return;
  const i = order.indexOf(id);
  if (i === 0) return;
  if (i > 0) order.splice(i, 1);
  order.unshift(id);
  if (order.length > KEEP) order.length = KEEP;
}

function forget(id) {
  const i = order.indexOf(id);
  if (i >= 0) order.splice(i, 1);
}

function schedule() {
  clearTimeout(timer);
  timer = setTimeout(flush, 25);
}

async function flush() {
  if (flushing) { again = true; return; }
  flushing = true;
  try {
    const [all, focused] = await Promise.all([
      browser.tabs.query({}),
      browser.tabs.query({ active: true, lastFocusedWindow: true }),
    ]);
    const live = new Map();
    for (const t of all) if (t.id != null && !t.incognito) live.set(t.id, t);

    // 1. Drop closed (or now-private) tabs.
    order = order.filter((id) => live.has(id));

    // 2. Every window's active tab must lead that window's history.
    for (const t of live.values()) {
      if (!t.active) continue;
      const lead = order.find((id) => live.get(id).windowId === t.windowId);
      if (lead !== t.id) front(t.id);
    }

    // 3. The front window's active tab is the global head (the app filters by its windowId).
    const head = focused[0];
    if (head && live.has(head.id)) front(head.id);

    // 4. Build the payload from live data, capped per window.
    //    `tabs` feeds ⌃⇥; `all` (every tab, unvisited ones last) feeds the ⌘O/⌘P panels.
    const pack = (t) => ({ id: t.id, windowId: t.windowId, title: t.title || "", url: t.url || "", favIconUrl: t.favIconUrl || "" });
    const tabs = [];
    const perWindow = new Map();
    for (const id of order) {
      const t = live.get(id);
      const n = perWindow.get(t.windowId) || 0;
      if (n === SEND) continue;
      perWindow.set(t.windowId, n + 1);
      tabs.push(pack(t));
    }
    const ordered = new Set(order);
    const rest = [...live.values()]
      .filter((t) => !ordered.has(t.id))
      .sort((a, b) => (b.lastAccessed || 0) - (a.lastAccessed || 0));
    const every = order.map((id) => live.get(id)).concat(rest).map(pack);

    browser.runtime.sendNativeMessage(APP_ID, { type: "mru", tabs, all: every }).catch(() => {});
    // Saved with URLs so a restart that reuses tab ids can't restore the wrong tabs.
    const saved = order.map((id) => [id, live.get(id).url || ""]);
    browser.storage.local.set({ order: saved }).catch(() => {});
  } catch (e) {
    dlog("flush failed: " + e);
  } finally {
    flushing = false;
    if (again) { again = false; schedule(); }
  }
}

function activate(tabId) {
  front(tabId);
  schedule();
  browser.tabs.update(tabId, { active: true }).catch((e) => {
    dlog("activate " + tabId + " failed: " + e);
    forget(tabId);
    schedule();
  });
}

function openTab(url, windowId) {
  if (!/^https?:\/\//i.test(url)) return dlog("open refused: not http(s)");
  const create = (props) => browser.tabs.create({ url, active: true, ...props });
  // The window may have closed in the meantime: fall back to Safari's own choice.
  create({ windowId }).catch(() => create({})).catch((e) => dlog("open failed: " + e)).then(schedule);
}

function navigate(tabId, url, windowId) {
  if (!/^https?:\/\//i.test(url)) return dlog("navigate refused: not http(s)");
  // The tab may have closed in the meantime: open a new one instead of losing the address.
  browser.tabs.update(tabId, { url }).catch(() => openTab(url, windowId)).then(schedule);
}

async function duplicate(tabId) {
  try {
    await browser.tabs.duplicate(tabId);
  } catch (e) { // missing or refused in some Safari versions
    const t = (await browser.tabs.query({}).catch(() => [])).find((o) => o.id === tabId);
    if (t && t.url) openTab(t.url, t.windowId);
    else dlog("duplicate " + tabId + " failed: " + e);
  }
  schedule();
}

// --- events: hints that something changed --------------------------------

browser.tabs.onActivated.addListener(({ tabId }) => { front(tabId); schedule(); });
browser.tabs.onCreated.addListener((t) => { if (t.active) front(t.id); schedule(); });
browser.tabs.onUpdated.addListener((id, change, t) => {
  if (change.url !== undefined || change.title !== undefined || change.favIconUrl !== undefined ||
      change.status !== undefined || (t && t.active)) schedule();
});
browser.tabs.onRemoved.addListener((id) => { forget(id); schedule(); });
browser.tabs.onReplaced.addListener((added, removed) => {
  const i = order.indexOf(removed);
  if (i >= 0) order[i] = added;
  schedule();
});
browser.tabs.onAttached.addListener(schedule);
browser.tabs.onDetached.addListener(schedule);
browser.windows.onFocusChanged.addListener((wid) => { if (wid !== browser.windows.WINDOW_ID_NONE) schedule(); });
browser.windows.onRemoved.addListener(schedule);

// --- commands from the native app ------------------------------------------
// Long-poll: the handler holds each "wait" request open and answers the
// instant the app posts a command, so switching costs one IPC hop.

let lastSeq = 0;

function dlog(text) {
  browser.runtime.sendNativeMessage(APP_ID, { type: "log", text: String(text) }).catch(() => {});
}

async function poll() {
  for (;;) {
    let cmd;
    try {
      cmd = await browser.runtime.sendNativeMessage(APP_ID, { type: "wait", after: lastSeq });
    } catch (e) {
      dlog("wait failed: " + e);
      await new Promise((r) => setTimeout(r, 500));
      continue;
    }
    if (!cmd || !(cmd.seq > lastSeq)) continue; // timeout or replay
    lastSeq = cmd.seq;
    if (cmd.type === "activate") activate(Number(cmd.tabId));
    else if (cmd.type === "open") openTab(String(cmd.url), Number(cmd.windowId));
    else if (cmd.type === "navigate") navigate(Number(cmd.tabId), String(cmd.url), Number(cmd.windowId));
    else if (cmd.type === "duplicate") duplicate(Number(cmd.tabId));
  }
}

// --- startup --------------------------------------------------------------
// Restore the saved order (survives Safari reloading the extension), then let
// Safari's lastAccessed fill in anything we never saw. flush() drops dead ids.

(async () => {
  try {
    const saved = await browser.storage.local.get("order").catch(() => ({}));
    const tabs = await browser.tabs.query({});
    const urlOf = new Map(tabs.map((t) => [t.id, t.url || ""]));
    const restored = (Array.isArray(saved.order) ? saved.order : [])
      .filter((e) => Array.isArray(e) && urlOf.get(e[0]) === e[1])
      .map((e) => e[0]);
    const seen = new Set(restored);
    const rest = tabs
      .filter((t) => !seen.has(t.id) && t.lastAccessed)
      .sort((a, b) => b.lastAccessed - a.lastAccessed)
      .map((t) => t.id);
    order = restored.concat(rest).slice(0, KEEP);
  } catch (_) {}
  await flush();
  dlog("background started, " + order.length + " tabs");
  poll();
})();
