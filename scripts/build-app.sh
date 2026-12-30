#!/bin/sh
# Builds dist/LiteNotch.app: Rust core (static library) + CLI + SwiftUI shell
# + the now-playing helper library.
# Usage: scripts/build-app.sh [--debug] [--bench]
#   --bench  dist/LiteNotch-bench.app, with the LITENOTCH_DATA_DIR and
#            LITENOTCH_BENCH_* switches scripts/bench.sh uses. The normal
#            build has none of them (see `Bench` in macos/Sources/LiteNotch).
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

PROFILE=release
CARGO_FLAGS=--release
SWIFT_CONFIG=release
BENCH=0
for ARG in "$@"; do
    case "$ARG" in
        --debug) PROFILE=debug CARGO_FLAGS= SWIFT_CONFIG=debug ;;
        --bench) BENCH=1 ;;
        *) echo "usage: scripts/build-app.sh [--debug] [--bench]" >&2; exit 2 ;;
    esac
done

# Liquid Glass is compiled in only with Swift 6.2+ (the macOS 26 SDK; see
# Glass.swift). `xcode-select` often still points at old Command Line Tools
# while a newer Xcode is installed, which silently builds an app without
# Glass. Use that Xcode then, unless DEVELOPER_DIR was set on purpose.
swift_version() {
    swift --version 2>&1 | sed -n 's/.*Apple Swift version \([0-9]*\.[0-9]*\).*/\1/p' | head -1
}
swift_has_glass() {
    V=$(swift_version)
    [ -n "$V" ] || return 1
    [ "${V%%.*}" -gt 6 ] || { [ "${V%%.*}" -eq 6 ] && [ "${V#*.}" -ge 2 ]; }
}
if [ -z "${DEVELOPER_DIR:-}" ] && ! swift_has_glass &&
    [ -d /Applications/Xcode.app/Contents/Developer ]; then
    OLD=$(swift_version)
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    echo "==> Using Xcode's Swift $(swift_version); the selected tools have Swift ${OLD:-unknown}"
fi
if ! swift_has_glass; then
    echo "warning: Swift $(swift_version) is older than 6.2; this build will have no Liquid Glass." >&2
    echo "         Install Xcode 26 or later, or run: sudo xcode-select -s /path/to/Xcode.app" >&2
fi

VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
APP=dist/LiteNotch.app
SWIFT_DEFINES=
if [ "$BENCH" = 1 ]; then
    APP=dist/LiteNotch-bench.app
    SWIFT_DEFINES="-Xswiftc -DLITENOTCH_BENCH"
fi

echo "==> Rust core and CLI ($PROFILE)"
# The CLI is built on its own so it does not pick up the app's frameworks.
cargo build --locked $CARGO_FLAGS -p litenotch-app
cargo build --locked $CARGO_FLAGS -p litenotch

echo "==> Shell ($SWIFT_CONFIG)"
# macOS gives an app the look and behaviour of the SDK recorded in its
# binary (LC_BUILD_VERSION). SwiftPM's newer build system (default from
# Swift 6.4) records the deployment target there instead of the SDK, so
# macOS 26+ treated the app as one built for macOS 14. State both.
MIN_OS=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' macos/Info.plist)
# Ask for the macOS SDK by name: a bare `xcrun` can resolve to the Command
# Line Tools' SDK path even with Xcode selected, which Xcode's tools then
# cannot find ("SDK ... cannot be located"). An SDKROOT set on purpose wins.
if [ -z "${SDKROOT:-}" ]; then
    SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
    export SDKROOT
fi
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
SDK_FLAGS="-Xlinker -platform_version -Xlinker macos -Xlinker $MIN_OS -Xlinker $SDK_VERSION"
# shellcheck disable=SC2086
LITENOTCH_RUST_LIB="$ROOT/target/$PROFILE" \
    swift build --package-path macos -c "$SWIFT_CONFIG" --product LiteNotch $SDK_FLAGS $SWIFT_DEFINES
# shellcheck disable=SC2086
BIN_DIR=$(LITENOTCH_RUST_LIB="$ROOT/target/$PROFILE" \
    swift build --package-path macos -c "$SWIFT_CONFIG" --show-bin-path $SDK_FLAGS $SWIFT_DEFINES)
BUILT_SDK=$(vtool -show-build "$BIN_DIR/LiteNotch" | awk '$1 == "sdk" { print $2; exit }')
if [ "$BUILT_SDK" != "$SDK_VERSION" ]; then
    echo "error: the app records SDK ${BUILT_SDK:-none}, expected $SDK_VERSION" >&2
    exit 1
fi

# The app people run must not carry the benchmark switches.
if [ "$BENCH" = 0 ] && strings "$BIN_DIR/LiteNotch" | grep -qE 'LITENOTCH_(BENCH_|DATA_DIR)'; then
    echo "error: the app still reads LITENOTCH_DATA_DIR or LITENOTCH_BENCH_*; build them only with --bench" >&2
    exit 1
fi

echo "==> Bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN_DIR/LiteNotch" "$APP/Contents/MacOS/LiteNotch"
# Not in MacOS/: the default filesystem is case-insensitive, so `litenotch`
# and `LiteNotch` cannot share a directory.
cp "target/$PROFILE/litenotch" "$APP/Contents/Helpers/litenotch"
# The now-playing helper is loaded into /usr/bin/perl at run time (see the
# comment at the top of the source file).
clang -dynamiclib -fobjc-arc -Os -fvisibility=hidden -framework Foundation \
    -o "$APP/Contents/Helpers/libnowplaying.dylib" macos/NowPlayingHelper/nowplaying.m
# The app icon: every size macOS asks for, from one 1024 px master.
ICONSET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET"
for SIZE in 16 32 128 256 512; do
    sips -z $SIZE $SIZE macos/Icon/AppIcon.png --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
    sips -z $((SIZE * 2)) $((SIZE * 2)) macos/Icon/AppIcon.png --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
# CFBundleVersion must be plain numbers; the version shown (About, Finder)
# keeps the pre-release suffix, so a beta says 0.3.0-beta, not 0.3.0.
BUNDLE_VERSION=${VERSION%%-*}
sed -e "s/@FULL_VERSION@/$VERSION/g" -e "s/@VERSION@/$BUNDLE_VERSION/g" macos/Info.plist > "$APP/Contents/Info.plist"
# LITENOTCH_NO_STRIP=1 keeps the symbols, so `sample` names Swift callers.
if [ "$PROFILE" = release ] && [ -z "${LITENOTCH_NO_STRIP:-}" ]; then
    strip -x "$APP/Contents/MacOS/LiteNotch"
fi
# Signature: LITENOTCH_SIGN_ID names a code-signing identity in the keychain
# (a self-signed certificate is enough); unset, the build is ad-hoc. macOS keeps
# permissions (Calendar, Accessibility, Automation, audio capture) per signing
# identity, so a fixed certificate keeps them across rebuilds and updates; an
# ad-hoc build is a new app to macOS each time. Gatekeeper still wants a
# Developer ID and notarization either way.
SIGN_ID=${LITENOTCH_SIGN_ID:--}
[ "$SIGN_ID" = - ] || echo "==> signing with \"$SIGN_ID\""
# The hardened runtime makes macOS refuse DYLD_* injection, so code that
# launches LiteNotch cannot borrow its Accessibility permission. The
# now-playing library is loaded by /usr/bin/perl, not by the app, so it is
# signed without it.
codesign --force --options runtime --sign "$SIGN_ID" "$APP/Contents/Helpers/litenotch"
codesign --force --sign "$SIGN_ID" "$APP/Contents/Helpers/libnowplaying.dylib"
# The two entitlements let macOS ask whether LiteNotch may control the
# terminal (to raise a session's window) and read the calendars; see
# macos/LiteNotch.entitlements.
codesign --force --options runtime --entitlements macos/LiteNotch.entitlements --sign "$SIGN_ID" "$APP"

du -sh "$APP" | awk '{print "==> " $2 " (" $1 ")"}'
