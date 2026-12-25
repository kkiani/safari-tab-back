// Runs the real Extension/Resources/background.js against a fake Safari
// `browser` API, including Safari's misbehaviours, and checks what the
// script sends to the native app.  Run: node --test tests/
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const SOURCE = readFileSync(new URL("../Extension/Resources/background.js", import.meta.url), "utf8");
const tick = (ms = 60) => new Promise((r) => setTimeout(r, ms));

function event() {
  const fns = [];
  return { addListener: (f) => fns.push(f), fire: (...a) => fns.forEach((f) => f(...a)) };
}

/** A fake Safari. `quirks` switches on real-world misbehaviour. */
function fakeSafari({ tabs = [], focusedWindow = 1, saved = {}, quirks = {} } = {}) {
  const state = { tabs: new Map(), focusedWindow, sent: [], sentAll: [], duplicated: [], waiters: [], storage: { ...saved } };
  for (const t of tabs) state.tabs.set(t.id, { incognito: false, title: "", url: "", ...t });

  const ev = {
    onActivated: event(), onCreated: event(), onUpdated: event(), onRemoved: event(),
    onReplaced: event(), onAttached: event(), onDetached: event(),
    onFocusChanged: event(), onWindowRemoved: event(),
  };
  const copy = (t) => ({ ...t });

  const browser = {
    tabs: {
      query: async (q = {}) => [...state.tabs.values()]
        .filter((t) => q.active === undefined || t.active === q.active)
        .filter((t) => !q.lastFocusedWindow || t.windowId === state.focusedWindow)
        .filter((t) => q.windowId === undefined || t.windowId === q.windowId)
        .map(copy),
      get: async (id) => {
        if (quirks.getFails) throw new Error("no access");
        const t = state.tabs.get(id);
        if (!t) throw new Error("no tab");
        return copy(t);
      },
      update: async (id, { active, url }) => {
        const t = state.tabs.get(id);
        if (!t) throw new Error("no tab");
        if (url) t.url = url;
        if (active) {
          for (const o of state.tabs.values()) if (o.windowId === t.windowId) o.active = false;
          t.active = true;
          ev.onActivated.fire({ tabId: id, windowId: t.windowId });
        }
        return copy(t);
      },
      create: async ({ url, windowId = state.focusedWindow, active }) => {
        if (![...state.tabs.values()].some((o) => o.windowId === windowId)) throw new Error("no window");
        const id = Math.max(...state.tabs.keys()) + 1;
        if (active) for (const o of state.tabs.values()) if (o.windowId === windowId) o.active = false;
        const t = { id, windowId, active, url, title: "", incognito: false };
        state.tabs.set(id, t);
        ev.onCreated.fire(copy(t));
        return copy(t);
      },
      ...(quirks.noDuplicate ? {} : {
        duplicate: async (id) => { state.duplicated.push(id); },
      }),
      onActivated: ev.onActivated, onCreated: ev.onCreated, onUpdated: ev.onUpdated,
      onRemoved: ev.onRemoved, onReplaced: ev.onReplaced, onAttached: ev.onAttached, onDetached: ev.onDetached,
    },
    windows: { WINDOW_ID_NONE: -1, onFocusChanged: ev.onFocusChanged, onRemoved: ev.onWindowRemoved },
    storage: {
      local: {
        get: async (k) => (k in state.storage ? { [k]: state.storage[k] } : {}),
        set: async (o) => Object.assign(state.storage, JSON.parse(JSON.stringify(o))),
      },
    },
    runtime: {
      sendNativeMessage: (_app, msg) => {
        if (msg.type === "mru") state.sent.push(JSON.parse(JSON.stringify(msg.tabs))); // leave the vm realm
        if (msg.type === "mru") state.sentAll.push(JSON.parse(JSON.stringify(msg.all)));
        if (msg.type === "wait") return new Promise((resolve) => state.waiters.push(resolve));
        return Promise.resolve({ ok: true });
      },
    },
  };

  // --- user actions -------------------------------------------------------
  const sim = {
    state, ev,
    /** What the app would show: tabs of the window that owns the list's head. */
    get list() {
      const tabs = state.sent.at(-1) || [];
      if (!tabs.length) return [];
      return tabs.filter((t) => t.windowId === tabs[0].windowId).map((t) => t.id);
    },
    get last() { return state.sent.at(-1) || []; },
    clickTab(id) {
      const t = state.tabs.get(id);
      for (const o of state.tabs.values()) if (o.windowId === t.windowId) o.active = false;
      t.active = true;
      ev.onActivated.fire({ tabId: id, windowId: t.windowId });
    },
    /** ⌘T. Safari may skip onActivated and/or onCreated for the new tab. */
    newTab(id, windowId = state.focusedWindow) {
      for (const o of state.tabs.values()) if (o.windowId === windowId) o.active = false;
      const t = { id, windowId, active: true, incognito: false, title: "", url: "" };
      state.tabs.set(id, t);
      if (!quirks.noCreated) ev.onCreated.fire(copy(t));
      if (!quirks.noActivatedOnNewTab) ev.onActivated.fire({ tabId: id, windowId });
    },
    navigate(id, url, title) {
      const t = state.tabs.get(id);
      Object.assign(t, { url, title: "" });
      ev.onUpdated.fire(id, { status: "loading", url }, copy(t));
      t.title = title;
      ev.onUpdated.fire(id, { title }, copy(t));
      ev.onUpdated.fire(id, { status: "complete" }, copy(t));
    },
    closeTab(id) {
      const t = state.tabs.get(id);
      state.tabs.delete(id);
      if (t.active) {
        const next = [...state.tabs.values()].find((o) => o.windowId === t.windowId);
        if (next) { next.active = true; ev.onActivated.fire({ tabId: next.id, windowId: next.windowId }); }
      }
      ev.onRemoved.fire(id, { windowId: t.windowId });
    },
    focusWindow(wid) { state.focusedWindow = wid; ev.onFocusChanged.fire(wid); },
    sendCommand(cmd) { const w = state.waiters.shift(); assert.ok(w, "no pending wait"); w(cmd); },
  };

  const context = vm.createContext({ browser, setTimeout, clearTimeout, console, Promise, Map, Set, Array, Number, String, JSON });
  vm.runInContext(SOURCE, context, { filename: "background.js" });
  return sim;
}

const tab = (id, windowId, active, url, extra = {}) =>
  ({ id, windowId, active, url, title: url.replace(/^https?:\/\//, ""), ...extra });

test("startup orders tabs by lastAccessed with the active tab first", async () => {
  const s = fakeSafari({ tabs: [
    tab(1, 1, false, "https://a.com", { lastAccessed: 100 }),
    tab(2, 1, true, "https://b.com", { lastAccessed: 300 }),
    tab(3, 1, false, "https://c.com", { lastAccessed: 200 }),
  ] });
  await tick();
  assert.deepEqual(s.list, [2, 3, 1]);
});

test("⌘T tab shows up after navigating, even when Safari skips onActivated and onCreated", async () => {
  const s = fakeSafari({
    tabs: [tab(1, 1, true, "https://a.com", { lastAccessed: 2 }), tab(2, 1, false, "https://b.com", { lastAccessed: 1 })],
    quirks: { noActivatedOnNewTab: true, noCreated: true, getFails: true },
  });
  await tick();
  s.newTab(10);
  s.navigate(10, "https://new.com", "New site");
  await tick();
  assert.deepEqual(s.list, [10, 1, 2]);
  assert.equal(s.last[0].url, "https://new.com");
  assert.equal(s.last[0].title, "New site");
});

test("⌘T Start Page tab is listed before any navigation", async () => {
  const s = fakeSafari({ tabs: [tab(1, 1, true, "https://a.com", { lastAccessed: 1 })], quirks: { getFails: true } });
  await tick();
  s.newTab(10);
  await tick();
  assert.deepEqual(s.list, [10, 1]);
});

test("title and URL changes of a listed tab are sent", async () => {
  const s = fakeSafari({ tabs: [tab(1, 1, true, "https://a.com", { lastAccessed: 2 }), tab(2, 1, false, "https://b.com", { lastAccessed: 1 })] });
  await tick();
  s.navigate(1, "https://a.com/page", "Page");
  await tick();
  assert.equal(s.last[0].title, "Page");
  assert.equal(s.last[0].url, "https://a.com/page");
});

test("history is per window and the front window leads", async () => {
  const s = fakeSafari({ tabs: [
    tab(1, 1, true, "https://a.com", { lastAccessed: 4 }), tab(2, 1, false, "https://b.com", { lastAccessed: 3 }),
    tab(5, 2, true, "https://x.com", { lastAccessed: 2 }), tab(6, 2, false, "https://y.com", { lastAccessed: 1 }),
  ] });
  await tick();
  assert.deepEqual(s.list, [1, 2]);
  s.focusWindow(2);
  await tick();
  assert.deepEqual(s.list, [5, 6]);
  s.clickTab(6);
  await tick();
  assert.deepEqual(s.list, [6, 5]);
  s.focusWindow(1);
  await tick();
  assert.deepEqual(s.list, [1, 2]);
});

test("at most 6 tabs per window are sent", async () => {
  const tabs = [];
  for (let i = 1; i <= 9; i++) tabs.push(tab(i, 1, i === 9, `https://s${i}.com`, { lastAccessed: i }));
  const s = fakeSafari({ tabs });
  await tick();
  assert.deepEqual(s.list, [9, 8, 7, 6, 5, 4]);
});

test("closed tabs disappear", async () => {
  const s = fakeSafari({ tabs: [
    tab(1, 1, true, "https://a.com", { lastAccessed: 3 }), tab(2, 1, false, "https://b.com", { lastAccessed: 2 }),
    tab(3, 1, false, "https://c.com", { lastAccessed: 1 }),
  ] });
  await tick();
  s.closeTab(2);
  await tick();
  assert.deepEqual(s.list, [1, 3]);
});

test("private tabs are never sent", async () => {
  const s = fakeSafari({ tabs: [
    tab(1, 1, true, "https://a.com", { lastAccessed: 2 }), tab(2, 1, false, "https://secret.com", { lastAccessed: 3, incognito: true }),
  ] });
  await tick();
  assert.ok(!s.last.some((t) => t.id === 2));
});

test("an activate command from the app switches the tab", async () => {
  const s = fakeSafari({ tabs: [tab(1, 1, true, "https://a.com", { lastAccessed: 2 }), tab(2, 1, false, "https://b.com", { lastAccessed: 1 })] });
  await tick();
  s.sendCommand({ type: "activate", seq: 5, tabId: 2 });
  await tick();
  assert.equal(s.state.tabs.get(2).active, true);
  assert.deepEqual(s.list, [2, 1]);
  // A replayed (older or equal) seq is ignored.
  s.sendCommand({ type: "activate", seq: 5, tabId: 1 });
  await tick();
  assert.equal(s.state.tabs.get(2).active, true);
});

test("saved order survives a reload, but not when a tab id was reused for another page", async () => {
  const saved = { order: [[2, "https://b.com"], [1, "https://a.com"], [3, "https://old.com"]] };
  const s = fakeSafari({ saved, tabs: [
    tab(1, 1, false, "https://a.com"), tab(2, 1, true, "https://b.com"), tab(3, 1, false, "https://reused.com"),
  ] });
  await tick();
  assert.deepEqual(s.list, [2, 1]);
});

test("`all` lists every tab: visited by recency, then unvisited, never private", async () => {
  const tabs = [];
  for (let i = 1; i <= 9; i++) tabs.push(tab(i, 1, i === 9, `https://s${i}.com`, { lastAccessed: i }));
  tabs.push(tab(20, 1, false, "https://never.com"), tab(21, 1, false, "https://secret.com", { incognito: true }));
  const s = fakeSafari({ tabs });
  await tick();
  assert.deepEqual(s.state.sentAll.at(-1).map((t) => t.id), [9, 8, 7, 6, 5, 4, 3, 2, 1, 20]);
  assert.equal(s.last.length, 6);
});

test("an open command creates a tab in the given window, http(s) only", async () => {
  const s = fakeSafari({ tabs: [tab(1, 1, true, "https://a.com"), tab(2, 2, true, "https://b.com")] });
  await tick();
  s.sendCommand({ type: "open", seq: 5, url: "https://new.com/", windowId: 2 });
  await tick();
  assert.equal(s.state.tabs.get(3).url, "https://new.com/");
  assert.equal(s.state.tabs.get(3).windowId, 2);
  s.sendCommand({ type: "open", seq: 6, url: "javascript:alert(1)", windowId: 2 });
  await tick();
  s.sendCommand({ type: "open", seq: 6, url: "https://replayed.com/", windowId: 2 });
  await tick();
  assert.equal(s.state.tabs.size, 3);
});

test("an open command still works when its window is gone", async () => {
  const s = fakeSafari({ tabs: [tab(1, 1, true, "https://a.com")] });
  await tick();
  s.sendCommand({ type: "open", seq: 5, url: "https://new.com/", windowId: 99 });
  await tick();
  assert.equal(s.state.tabs.get(2).windowId, 1);
});

test("a navigate command loads the address in the given tab, or a new one if it closed", async () => {
  const s = fakeSafari({ tabs: [tab(1, 1, true, "https://a.com")] });
  await tick();
  s.sendCommand({ type: "navigate", seq: 5, tabId: 1, windowId: 1, url: "https://new.com/" });
  await tick();
  assert.equal(s.state.tabs.get(1).url, "https://new.com/");
  assert.equal(s.state.tabs.size, 1);
  s.sendCommand({ type: "navigate", seq: 6, tabId: 1, windowId: 1, url: "javascript:alert(1)" });
  await tick();
  assert.equal(s.state.tabs.get(1).url, "https://new.com/");
  s.sendCommand({ type: "navigate", seq: 7, tabId: 99, windowId: 1, url: "https://other.com/" });
  await tick();
  assert.equal(s.state.tabs.get(2).url, "https://other.com/");
});

test("duplicate uses Safari's API, or opens the same URL when it is missing", async () => {
  const tabs = [tab(1, 1, true, "https://a.com")];
  const s = fakeSafari({ tabs });
  await tick();
  s.sendCommand({ type: "duplicate", seq: 5, tabId: 1 });
  await tick();
  assert.deepEqual(s.state.duplicated, [1]);

  const old = fakeSafari({ tabs, quirks: { noDuplicate: true } });
  await tick();
  old.sendCommand({ type: "duplicate", seq: 5, tabId: 1 });
  await tick();
  assert.equal(old.state.tabs.get(2).url, "https://a.com");
});
