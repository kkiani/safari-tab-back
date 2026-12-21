"use strict";

// Tracks most-recently-used tab order and mirrors it to the native app.
// The native app owns the Ctrl+Tab hotkey and UI; this script only keeps
// the list fresh and activates a tab when the app asks it to.

const APP_ID = "app.ctrltabback.CtrlTabBack"; // ignored by Safari, required by the API
const KEEP = 64; // ids remembered across all windows
const SEND = 6;  // per window: current tab + 5 back

const order = [];          // tab ids, most recent first
const meta = new Map();    // id -> { id, windowId, title, url, favIconUrl }
let timer = 0;

const pick = (t) => ({
  id: t.id,
  windowId: t.windowId,
  title: t.title || "",
  url: t.url || "",
  favIconUrl: t.favIconUrl || "",
});

function front(id) {
  const i = order.indexOf(id);
  if (i === 0) return;
  if (i > 0) order.splice(i, 1);
  order.unshift(id);
  while (order.length > KEEP) meta.delete(order.pop());
}

function forget(id) {
  const i = order.indexOf(id);
  if (i >= 0) order.splice(i, 1);
  meta.delete(id);
}

function store(tab) {
  if (!tab || tab.id == null || tab.incognito) return false;
  meta.set(tab.id, pick(tab));
  return true;
}

function push() {
  clearTimeout(timer);
  timer = setTimeout(flush, 25);
}

// Global MRU order, capped per window. The first entry is the focused window's
// current tab, so the app keeps only entries sharing its windowId.
function flush() {
  const tabs = [];
  const perWindow = new Map();
  for (const id of order) {
    const m = meta.get(id);
    if (!m) continue;
    const n = perWindow.get(m.windowId) || 0;
    if (n === SEND) continue;
    perWindow.set(m.windowId, n + 1);
    tabs.push(m);
  }
  browser.runtime.sendNativeMessage(APP_ID, { type: "mru", tabs }).catch(() => {});
}

function activate(tabId) {
  front(tabId);
  push();
  browser.tabs.update(tabId, { active: true }).catch((e) => { dlog("activate " + tabId + " failed: " + e); forget(tabId); push(); });
}

// --- tab events -----------------------------------------------------------

browser.tabs.onActivated.addListener(({ tabId }) => {
  front(tabId);
  browser.tabs.get(tabId).then((t) => { if (store(t)) push(); else { forget(tabId); push(); } }, () => {});
  push();
});

browser.tabs.onUpdated.addListener((id, change, tab) => {
  if (!meta.has(id)) return;
  if (change.title !== undefined || change.url !== undefined || change.favIconUrl !== undefined) {
    if (tab) store(tab);
    push();
  }
});

browser.tabs.onRemoved.addListener((id) => { forget(id); push(); });

// A tab dragged to another window joins that window's history.
browser.tabs.onAttached.addListener((id, { newWindowId }) => {
  const m = meta.get(id);
  if (m) { m.windowId = newWindowId; push(); }
});

browser.windows.onFocusChanged.addListener((wid) => {
  if (wid === browser.windows.WINDOW_ID_NONE) return;
  browser.tabs.query({ active: true, windowId: wid }).then(([t]) => {
    if (store(t)) { front(t.id); push(); }
  }, () => {});
});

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
    if (cmd && cmd.type === "activate" && cmd.seq > lastSeq) {
      lastSeq = cmd.seq;
      activate(Number(cmd.tabId));
    }
  }
}

// --- startup --------------------------------------------------------------

(async () => {
  try {
    const tabs = await browser.tabs.query({});
    const cur = await browser.tabs.query({ active: true, lastFocusedWindow: true });
    tabs.sort((a, b) => (a.lastAccessed || 0) - (b.lastAccessed || 0));
    for (const t of tabs.slice(-KEEP)) if (store(t)) front(t.id);
    if (cur[0] && store(cur[0])) front(cur[0].id);
    push();
  } catch (_) {}
  dlog("background started, " + order.length + " tabs");
  poll();
})();
