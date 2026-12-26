#!/usr/bin/env sh
# Builds the iOS app and runs its tests in a simulator.
#
#   scripts/ios.sh generate          create ios/RustyTracker.xcodeproj
#   scripts/ios.sh test [song]       run the tests; with an XM file, also open,
#                                    edit and save it through the real file
#                                    pickers
#   scripts/ios.sh install [device]  put the app on a paired iPhone or iPad;
#                                    DEVELOPMENT_TEAM is the signing team's ID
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
  install)
    : "${DEVELOPMENT_TEAM:?set it to the team ID shown in Xcode under Settings, Accounts}"
    PHONE="${2:-$(xcrun devicectl list devices 2>/dev/null | grep physical | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -1)}"
    [ -n "$PHONE" ] || { echo "no paired iPhone or iPad" >&2; exit 1; }
    xcodebuild build -project "$ROOT/ios/RustyTracker.xcodeproj" -scheme RustyTracker -configuration Release \
      -destination "generic/platform=iOS" -derivedDataPath "$DERIVED" -quiet \
      -allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic
    xcrun devicectl device install app --device "$PHONE" "$DERIVED/Build/Products/Release-iphoneos/RustyTracker.app"
    exit 0 ;;
  *) sed -n '2,12p' "$0" >&2; exit 2 ;;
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

# Xcode 27 beta starts test processes suspended and may never resume them. This
# resumes ours, in this simulator only.
resume_launches() {
  while sleep 1; do
    ps -Ao pid=,stat=,command= |
      awk -v device="$DEVICE" '$2 ~ /^T/ && index($0, device) && /RustyTracker(UITests-Runner)?\.app\// { print $1 }' |
      while read -r pid; do kill -CONT "$pid" 2>/dev/null || true; done
  done
}

run build-for-testing

# The unit tests start without Xcode's launcher; see resume_launches.
PRODUCTS="$DERIVED/Build/Products/Debug-iphonesimulator"
PLATFORM="$(xcode-select -p)/Platforms/iPhoneSimulator.platform/Developer"
SIMCTL_CHILD_DYLD_FRAMEWORK_PATH="$PLATFORM/Library/Frameworks" \
SIMCTL_CHILD_DYLD_LIBRARY_PATH="$PLATFORM/usr/lib" \
  xcrun simctl spawn "$DEVICE" "$PLATFORM/Library/Xcode/Agents/xctest" "$PRODUCTS/RustyTrackerTests.xctest"

if [ -n "$SONG" ]; then
  xcrun simctl install "$DEVICE" "$PRODUCTS/RustyTracker.app"
  DATA="$(xcrun simctl get_app_container "$DEVICE" "$APP_ID" data)"
  DOCUMENTS="$DATA/Documents"
  mkdir -p "$DOCUMENTS"
  # A run that failed halfway leaves its unsaved song.
  xcrun simctl terminate "$DEVICE" "$APP_ID" 2>/dev/null || true
  rm -rf "$DATA/Library/Application Support/Draft"
  cp "$SONG" "$DOCUMENTS/ui-test-song.${SONG##*.}"
  python3 - "$DOCUMENTS/ui-test-sound.wav" <<'EOF'
import sys, wave
with wave.open(sys.argv[1], "wb") as sound:
    sound.setparams((1, 2, 22050, 0, "NONE", ""))
    sound.writeframes(b"".join((n % 100 * 200 - 10000).to_bytes(2, "little", signed=True) for n in range(2000)))
EOF
  rm -rf "$DERIVED/ui.xcresult"
  resume_launches &
  RESUMER=$!
  trap 'kill "$RESUMER" 2>/dev/null || true' EXIT
  run test-without-building -only-testing:RustyTrackerUITests -resultBundlePath "$DERIVED/ui.xcresult"
  if cmp -s "$SONG" "$DOCUMENTS/ui-test-song.xm"; then
    echo "the edited song was not saved over the one that was opened" >&2
    exit 1
  fi
fi
echo "iOS tests passed"
