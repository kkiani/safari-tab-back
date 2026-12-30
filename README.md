# Ctrl+Tab Back for Safari

![Ctrl+Tab Back switcher in Safari](screenshot.png)

Press **⌃⇥** in Safari to jump back to the tab you were on before, within the current window. Keep holding ⌃ and press ⇥ again to go further back, up to **5 tabs**. Let go of ⌃ to switch.

| Key | Action |
| --- | --- |
| ⌃⇥ (tap) | Switch straight to the previous tab, with no panel |
| ⌃ held + ⇥ / ⌃⇧⇥ | Move forward or back through the list |
| ↑ ↓ or j k | Move through the list (j down, k up) |
| ↵ or releasing ⌃ | Open the selected tab |
| esc | Close the panel without switching |
| Mouse | Hover to select, click to open |

## Search: ⌘O and ⌘P

- **⌘O** works like an address bar. It opens with the current page's address selected, ready to copy or type over, and searches the current window's tabs and all your bookmarks. ↵ switches to a tab, or loads a bookmark, address or Google search **in the current tab**.
- **⌘P** does the same, but opens pages **in a new tab**, and also lists actions (new tab, new private window, close, reopen, duplicate, copy address, add or show bookmarks, …) and your Favorites.

↑ ↓ (or ⌃N ⌃P) move, ↵ or a click opens, esc closes, and pressing the same shortcut again closes too.

Both replace Safari's own shortcuts while Safari is in front: **Print…** and **Open File…** are in the ⌘P list instead.

## Don't want to run this code? Rebuild it yourself

You don't have to trust this code or its build script to use the idea. The [`specs/`](specs/) folder describes the whole app in plain language: behaviour, architecture and the reasons behind each decision, the UI down to exact sizes and colours, the build and the tests.

If you're not comfortable building this code on your machine, give the specs to an AI assistant you trust and have it reimplement the app from scratch. Then review what it wrote and build that. [`specs/README.md`](specs/README.md) includes a ready-made prompt to start from.

## How it works

The full design, including the decisions behind it, is in [`specs/02-architecture.md`](specs/02-architecture.md).

```
Safari ──tab events──▶ background.js ──sendNativeMessage {mru}──▶ Extension handler (sandboxed)
                           ▲      │                                 │ mru.json + notify_post
                           │      └── sendNativeMessage {wait} ──┐  ▼
                           │          (held open, long-poll)     │  App Group folder
           tabs.update ◀───┴──── reply {activate, tabId} ◀───────┘  ▲ cmd.json + notify_post
                                                                    │
                                              Ctrl+Tab Back.app (menu bar): CGEventTap ⌃⇥ ⌘O ⌘P · NSPanel UI
```

- **Native hotkey.** A session event tap takes ⌃⇥, ⌘O and ⌘P only while Safari is the frontmost app. Everywhere else your keys go through untouched. Because the app catches the key itself, the shortcuts also work on the Start Page and while the address bar has focus, where page scripts can't run.
- **Native UI.** The panel is a borderless, non-activating `NSPanel`, so Safari keeps focus. It uses Liquid Glass on macOS 26 and later (standard blur on older versions) and draws everything in one `draw(_:)` pass, with no SwiftUI, Auto Layout or WebView.
- **Instant.** The tab list is pushed to the app ahead of time (a JSON file of about 1 KB). To switch, the app answers a request the extension keeps open, so a switch is one notification and one small file read. Favicons are fetched in the background, scaled to 64 px and cached on disk. A quick ⌃⇥ tap switches tabs without drawing anything.
- **Small.** The app bundle is about 560 KB (arm64) and the extension script is under 10 KB. Nothing runs inside your web pages.

## Build

You need Xcode or the Command Line Tools on macOS 13 or later. There is no Xcode project: `scripts/build.sh` compiles with `swiftc`, assembles the bundle and signs it.

```sh
make            # build → build/Ctrl+Tab Back.app (incremental)
make run        # build, install to ~/Applications, register, launch
make watch      # rebuild, reinstall and relaunch whenever a source changes (brew install fswatch)
make universal  # arm64 + x86_64
make zip        # universal build zipped for distribution
make test       # extension logic against a fake, deliberately buggy Safari (Node 20+)
make test-app   # search ranking, address detection, bookmark parsing
make debug
make clean
```

Signing is picked up automatically. The script uses a *Developer ID Application* certificate if you have one, then *Apple Development*, then ad-hoc. The team ID is read from the certificate and becomes the App Group prefix (`<TEAM>.app.ctrltabback`). You can override this with `SIGN_IDENTITY=… TEAM_ID=…`.

**CI.** `.github/workflows/build.yml` runs the tests and builds a universal zip on every push and pull request, uploads it as an artifact, and publishes a GitHub Release when you push a `v*` tag. To sign in CI, add `MACOS_CERT_P12` (base64) and `MACOS_CERT_PASSWORD` as repository secrets. Without them the CI build is ad-hoc signed.

## First run

1. Run `make run`. A ↩︎ icon appears in the menu bar.
2. Allow **Accessibility** when macOS asks. The event tap needs it. You can also open it from the menu: *Grant Accessibility Access…*
3. In Safari, go to **Settings → Extensions**, turn on **Ctrl+Tab Back**, and set website access to **Allow on Every Website**. Safari only shares tab titles and URLs with extensions that have this access. The extension never injects anything into pages.
4. To search your bookmarks: turn on **Ctrl+Tab Back** in **System Settings → Privacy & Security → Full Disk Access**, then relaunch the app. macOS protects Safari's bookmarks file this way. The app only reads it.
5. Optional: in the menu, turn on **Launch at Login**.

Notes:
- Builds signed ad-hoc (no certificate) only load in Safari if you turn on *Develop → Developer Settings → Allow unsigned extensions*. Safari resets that setting every time it quits.
- Signing with the same certificate each time keeps the Accessibility permission across rebuilds. With ad-hoc signing, macOS asks for it again after every rebuild.
- Private windows aren't tracked. Used there, ⌃⇥, ⌘O and ⌘P act on the tabs of your last normal window.
- This app takes over Safari's built-in ⌃⇥ (*Show Next Tab*). ⌘⇧] still works for that.
