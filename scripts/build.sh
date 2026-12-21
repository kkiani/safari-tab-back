#!/usr/bin/env bash
# Builds "Ctrl+Tab Back.app" (menu-bar app + embedded Safari Web Extension)
# straight from sources with swiftc — no Xcode project required.
#
# Env:
#   CONFIG=release|debug        (default release)
#   UNIVERSAL=1                 build arm64 + x86_64
#   SIGN_IDENTITY="..."         codesign identity; auto-detected, "-" = ad-hoc
#   TEAM_ID=XXXXXXXXXX          auto-detected from the identity
#   VERSION=1.2.3               default: VERSION file
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
CONFIG="${CONFIG:-release}"
VERSION="${VERSION:-$(cat "$ROOT/VERSION")}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || date +%Y%m%d%H%M)}"
MIN_OS="13.0"

APP_NAME="Ctrl+Tab Back"
APP_ID="app.ctrltabback.CtrlTabBack"
EXT_ID="$APP_ID.Extension"

# ---- signing ---------------------------------------------------------------
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  ids="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  SIGN_IDENTITY="$(grep -m1 -o '"Developer ID Application: [^"]*"' <<<"$ids" | tr -d '"' || true)"
  [[ -z "$SIGN_IDENTITY" ]] && SIGN_IDENTITY="$(grep -m1 -o '"Apple Development: [^"]*"' <<<"$ids" | tr -d '"' || true)"
  [[ -z "$SIGN_IDENTITY" ]] && SIGN_IDENTITY="-"
fi
if [[ -z "${TEAM_ID:-}" && "$SIGN_IDENTITY" != "-" ]]; then
  TEAM_ID="$(security find-certificate -c "$SIGN_IDENTITY" -p 2>/dev/null \
    | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p')"
fi
if [[ -n "${TEAM_ID:-}" ]]; then APP_GROUP="$TEAM_ID.app.ctrltabback"; else APP_GROUP="group.app.ctrltabback"; fi

# ---- compile ---------------------------------------------------------------
if [[ "${UNIVERSAL:-0}" == "1" ]]; then ARCHS=(arm64 x86_64); else ARCHS=("$(uname -m)"); fi
if [[ "$CONFIG" == "debug" ]]; then OPT=(-Onone -g -D DEBUG); else OPT=(-O -whole-module-optimization); fi
SDK="$(xcrun --sdk macosx --show-sdk-path)"

echo "▸ $APP_NAME $VERSION ($BUILD_NUMBER) · $CONFIG · ${ARCHS[*]}"
echo "▸ signing: $SIGN_IDENTITY  group: $APP_GROUP"

rm -rf "$BUILD/obj" && mkdir -p "$BUILD/obj"

compile() { # name out-binary extra-flags... -- sources...
  local name="$1"; shift
  local flags=() srcs=() slices=() pids=()
  while [[ "$1" != "--" ]]; do flags+=("$1"); shift; done; shift
  srcs=("$@")
  for arch in "${ARCHS[@]}"; do
    local out="$BUILD/obj/$name-$arch"
    xcrun swiftc "${OPT[@]}" -swift-version 5 -sdk "$SDK" -target "$arch-apple-macos$MIN_OS" \
      -module-name "$name" "${flags[@]}" -o "$out" "${srcs[@]}" &
    pids+=($!)
    slices+=("$out")
  done
  for pid in "${pids[@]}"; do wait "$pid" || { echo "✗ $name failed to compile" >&2; exit 1; }; done
  lipo -create "${slices[@]}" -output "$BUILD/obj/$name"
}

compile CtrlTabBack -framework AppKit -framework SafariServices -framework ServiceManagement -- \
  "$ROOT"/App/*.swift
compile CtrlTabBackExtension -application-extension -framework SafariServices \
  -Xlinker -e -Xlinker _NSExtensionMain -- "$ROOT"/Extension/*.swift

# ---- assemble --------------------------------------------------------------
APP="$BUILD/$APP_NAME.app"
APPEX="$APP/Contents/PlugIns/CtrlTabBackExtension.appex"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"

subst() {
  sed -e "s|@APP_ID@|$APP_ID|g" -e "s|@EXT_ID@|$EXT_ID|g" -e "s|@APP_GROUP@|$APP_GROUP|g" \
      -e "s|@VERSION@|$VERSION|g" -e "s|@BUILD@|$BUILD_NUMBER|g" "$1" > "$2"
}

cp "$BUILD/obj/CtrlTabBack" "$APP/Contents/MacOS/CtrlTabBack"
cp "$BUILD/obj/CtrlTabBackExtension" "$APPEX/Contents/MacOS/CtrlTabBackExtension"
subst "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"
subst "$ROOT/Extension/Info.plist" "$APPEX/Contents/Info.plist"
for f in "$ROOT"/Extension/Resources/*; do subst "$f" "$APPEX/Contents/Resources/$(basename "$f")"; done
printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint -s "$APP/Contents/Info.plist" "$APPEX/Contents/Info.plist"
python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$APPEX/Contents/Resources/manifest.json"

# ---- sign ------------------------------------------------------------------
subst "$ROOT/App/App.entitlements" "$BUILD/obj/app.entitlements"
subst "$ROOT/Extension/Extension.entitlements" "$BUILD/obj/ext.entitlements"
SIGN_FLAGS=(--force --timestamp=none)
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  SIGN_FLAGS=(--force --options runtime)
  if [[ "${NOTARIZE:-0}" == "1" ]]; then SIGN_FLAGS+=(--timestamp); else SIGN_FLAGS+=(--timestamp=none); fi
fi

codesign "${SIGN_FLAGS[@]}" --sign "$SIGN_IDENTITY" --entitlements "$BUILD/obj/ext.entitlements" "$APPEX"
codesign "${SIGN_FLAGS[@]}" --sign "$SIGN_IDENTITY" --entitlements "$BUILD/obj/app.entitlements" "$APP"
codesign --verify --strict --deep "$APP"

echo "✓ $APP ($(du -sh "$APP" | cut -f1))"
