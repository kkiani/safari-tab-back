# Ctrl+Tab Back: Reimplementation Spec

These documents describe Ctrl+Tab Back completely enough to rebuild it from scratch without reading the original code. They cover the behaviour, the architecture, the reasons for each decision (including approaches that were tried and dropped), the UI down to exact sizes and colours, and the build.

The spec is the source of truth. If you rebuild with an AI assistant, give it these files and ask it to follow them exactly. Wherever the spec lists a number, a key code or a message format, use it as written.

| File | Covers |
| --- | --- |
| [01-product.md](01-product.md) | What it does, keyboard behaviour, requirements, non-goals |
| [02-architecture.md](02-architecture.md) | Components, data flow, IPC protocol, design decisions and rejected alternatives |
| [03-safari-extension.md](03-safari-extension.md) | Web extension: manifest, recent-tab tracking, messages, native handler |
| [04-native-app.md](04-native-app.md) | Menu-bar app: event tap, switcher state machine, tab store, favicons, permissions |
| [05-ui.md](05-ui.md) | Switcher and search panels: layout, metrics, colours, type, positioning, mouse |
| [06-build-and-release.md](06-build-and-release.md) | Bundle layout, Info.plist keys, entitlements, signing, build script, CI |
| [07-testing.md](07-testing.md) | Acceptance criteria, manual test plan, known pitfalls |

## Suggested prompt

> Implement the macOS app described in the `specs/` folder. Read every file before writing code. Use Swift with AppKit (no SwiftUI) for the native app and plain JavaScript for the Safari Web Extension. Build with `swiftc` and a shell script, with no Xcode project. Follow the numbers, key codes, file names and message formats in the spec exactly. When you're done, walk through `07-testing.md` and tell me which checks you could verify yourself and which I need to do by hand.

## Glossary

- **MRU**: most recently used. Here it means tabs ordered by when you last viewed them, newest first.
- **Front window**: the Safari window that has keyboard focus.
- **Session**: one Ctrl+Tab interaction, from the first ⌃⇥ until the tab is switched or the panel is closed.
- **App Group container**: a folder that both the sandboxed extension and the app can read and write, at `~/Library/Group Containers/<group-id>/`.
- **Darwin notification**: a system-wide notification with a name but no data (`notify_post` / `notify_register_dispatch`). It's allowed from inside the app sandbox.
