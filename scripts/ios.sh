#!/usr/bin/env sh
# Builds the iOS app and runs its tests in a simulator.
#
#   scripts/ios.sh generate          create ios/RustyTracker.xcodeproj
#   scripts/ios.sh test [song]       run the tests; with an XM or MOD file, also
#                                    open it through the real file picker
#
# IOS_SIMULATOR picks the simulator by name or UDID; the default is the first
# available iPad.
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
APP_ID=works.yemelianov.RustyTracker
DERIVED="$ROOT/target/ios/xcode"

command -v xcodegen >/dev/null || { echo "xcodegen is required: brew install xcodegen" >&2; exit 1; }
(cd "$ROOT/ios" && xcodegen generate --quiet)
case "${1:-}" in
  generate) exit 0 ;;
  test) ;;
  *) sed -n '2,10p' "$0" >&2; exit 2 ;;
esac

SONG="${2:-}"
if [ -n "$SONG" ] && [ ! -f "$SONG" ]; then echo "no such file: $SONG" >&2; exit 1; fi

WANTED="${IOS_SIMULATOR:-iPad}"
DEVICE="$(xcrun simctl list devices available | grep -F "$WANTED" | sed -n 's/.*(\([0-9A-F-]\{36\}\)).*/\1/p' | head -1)"
[ -n "$DEVICE" ] || { echo "no available simulator matches '$WANTED'" >&2; exit 1; }
xcrun simctl bootstatus "$DEVICE" -b >/dev/null

run() {
  xcodebuild "$@" -project "$ROOT/ios/RustyTracker.xcodeproj" -scheme RustyTracker \
    -destination "id=$DEVICE" -derivedDataPath "$DERIVED" -parallel-testing-enabled NO -quiet
}

run build-for-testing

# The unit tests start without Xcode's launcher, which leaves test processes
# suspended while Developer Mode is off on the Mac.
PRODUCTS="$DERIVED/Build/Products/Debug-iphonesimulator"
PLATFORM="$(xcode-select -p)/Platforms/iPhoneSimulator.platform/Developer"
SIMCTL_CHILD_DYLD_FRAMEWORK_PATH="$PLATFORM/Library/Frameworks" \
SIMCTL_CHILD_DYLD_LIBRARY_PATH="$PLATFORM/usr/lib" \
  xcrun simctl spawn "$DEVICE" "$PLATFORM/Library/Xcode/Agents/xctest" "$PRODUCTS/RustyTrackerTests.xctest"

if [ -n "$SONG" ]; then
  if DevToolsSecurity -status 2>&1 | grep -q disabled; then
    echo "The file picker test needs Developer Mode: sudo DevToolsSecurity -enable" >&2
    exit 1
  fi
  xcrun simctl install "$DEVICE" "$PRODUCTS/RustyTracker.app"
  DOCUMENTS="$(xcrun simctl get_app_container "$DEVICE" "$APP_ID" data)/Documents"
  mkdir -p "$DOCUMENTS"
  cp "$SONG" "$DOCUMENTS/ui-test-song.${SONG##*.}"
  rm -rf "$DERIVED/ui.xcresult"
  run test-without-building -only-testing:RustyTrackerUITests -resultBundlePath "$DERIVED/ui.xcresult"
fi
echo "iOS tests passed"
