# 6. Build and release

## Identifiers

| Thing | Value |
| --- | --- |
| App bundle | `Ctrl+Tab Back.app`, executable `CtrlTabBack`, ID `app.ctrltabback.CtrlTabBack` |
| Extension bundle | `Contents/PlugIns/CtrlTabBackExtension.appex`, executable `CtrlTabBackExtension`, ID `app.ctrltabback.CtrlTabBack.Extension` |
| App Group | `<TEAM_ID>.app.ctrltabback` when signed with a team; `group.app.ctrltabback` for ad-hoc builds |
| Minimum macOS | 13.0 |

Use your own reverse-DNS prefix if you publish a fork.

## Bundle layout

```
Ctrl+Tab Back.app/Contents/
  Info.plist
  PkgInfo                         "APPL????"
  MacOS/CtrlTabBack
  PlugIns/CtrlTabBackExtension.appex/Contents/
    Info.plist
    MacOS/CtrlTabBackExtension
    Resources/manifest.json
    Resources/background.js
```

## Info.plist values

App: `CFBundlePackageType APPL`, `LSUIElement true`, `NSPrincipalClass NSApplication`, `LSMinimumSystemVersion 13.0`, `LSApplicationCategoryType public.app-category.productivity`, plus the custom keys `CTBAppGroup` and `CTBExtensionID`.

Extension: `CFBundlePackageType XPC!`, `CTBAppGroup`, and
```xml
<key>NSExtension</key>
<dict>
  <key>NSExtensionPointIdentifier</key><string>com.apple.Safari.web-extension</string>
  <key>NSExtensionPrincipalClass</key><string>SafariWebExtensionHandler</string>
</dict>
```
Both: `CFBundleShortVersionString` = contents of the `VERSION` file; `CFBundleVersion` = git commit count (fall back to a timestamp).

Templates use `@APP_ID@`, `@EXT_ID@`, `@APP_GROUP@`, `@VERSION@` and `@BUILD@` placeholders, filled in with `sed` at build time. `manifest.json` gets `@VERSION@` too.

## Entitlements

- Extension: `com.apple.security.app-sandbox = true`, `com.apple.security.application-groups = [<group>]`.
- App: `com.apple.security.application-groups = [<group>]` only. **Not sandboxed** (it needs Accessibility and an event tap).

## Compiling (no Xcode project)

For each architecture (native only by default; `arm64` + `x86_64` when `UNIVERSAL=1`), compile in parallel and then `lipo -create`:

```sh
# app
xcrun swiftc -O -whole-module-optimization -swift-version 5 \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target <arch>-apple-macos13.0 \
  -module-name CtrlTabBack -framework AppKit -framework SafariServices -framework ServiceManagement \
  -o obj/CtrlTabBack-<arch> App/*.swift

# extension
xcrun swiftc -O -whole-module-optimization -swift-version 5 -sdk … -target <arch>-apple-macos13.0 \
  -module-name CtrlTabBackExtension -application-extension -framework SafariServices \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -o obj/CtrlTabBackExtension-<arch> Extension/*.swift
```
Wait on **each** background compile's PID and stop at the first failure. A bare `wait` returns 0 even when a job failed, and the build then dies later in `lipo` with a misleading error. Debug builds: `-Onone -g -D DEBUG`.

Check the result with `plutil -lint` on both Info.plists, and make sure `manifest.json` parses as JSON.

## Signing

Choose the identity automatically: `SIGN_IDENTITY` env var, else the first "Developer ID Application" identity, else the first "Apple Development" one, else `-` (ad-hoc). Read the team ID from the certificate's subject `OU` (`security find-certificate -c <identity> -p | openssl x509 -noout -subject`).

Order: sign the **appex first**, with its entitlements, then the app, with its entitlements. Don't use `--deep`. Real identities: `--force --options runtime`, plus `--timestamp` only when `NOTARIZE=1` (otherwise `--timestamp=none`). Ad-hoc: `--force --timestamp=none`. Finish with `codesign --verify --strict --deep`.

Consequences to document for users:
- Ad-hoc builds only load in Safari with *Develop → Developer Settings → Allow unsigned extensions*, which Safari resets every time it quits.
- Signing with the same certificate each time keeps the Accessibility permission across rebuilds. With ad-hoc signing, macOS asks again after every rebuild.

## Make targets

| Target | Does |
| --- | --- |
| `build` (default) | Incremental: depends on all sources, using a `build/.stamp` file as the target (a target name containing spaces breaks make) |
| `test` | `node --test tests/` (extension logic against a fake Safari) |
| `test-app` | Compiles and runs `tests/palette/main.swift` (search ranking, address detection, bookmark parsing) |
| `debug`, `universal` | Variants |
| `install` | Kill the running `CtrlTabBack`, `ditto` to `~/Applications`, register it with `lsregister -f -R`, `pluginkit -a <appex>` |
| `run` / `dev` | install, then `open` |
| `zip` | universal build → `build/CtrlTabBack-<version>.zip` (`ditto -c -k --keepParent`) |
| `watch` | `fswatch` on App/, Extension/ and scripts/ → `make run` on each change |
| `clean` | `rm -rf build` |

## CI (GitHub Actions)

- Runs on `push` to main, `v*` tags, pull requests and manual trigger. Runner: **`macos-26`**. The older runners' Xcode SDK doesn't have `NSGlassEffectView`, and compilation fails there unless the glass code is guarded by `#if compiler(>=6.2)`.
- Checkout with full history (`fetch-depth: 0`) so the build number is right.
- Optional signing: if the secret `MACOS_CERT_P12` (base64) is set, create a temporary keychain, import the certificate with `MACOS_CERT_PASSWORD`, and set the key partition list. (Repository secrets can't be referenced in a step's `if:`, so expose them as a job-level env flag first.)
- Run `make test` and `make test-app` before building.
- On a `v*` tag, write the version (without the `v`) into `VERSION`.
- `make zip` → upload `build/*.zip` as an artifact → on tags, `gh release create <tag> build/*.zip --generate-notes`.
