#!/bin/sh
# Run by Xcode: builds the Rust engine for the platform being built.
set -eu

case "$PLATFORM_NAME" in
  iphonesimulator) target=aarch64-apple-ios-sim ;;
  iphoneos) target=aarch64-apple-ios ;;
  *) echo "error: unsupported platform $PLATFORM_NAME" >&2; exit 1 ;;
esac

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
# Xcode's SDKROOT would also be used for code that runs on the Mac.
unset SDKROOT
cd "$SRCROOT/bridge"
exec cargo build --release --locked --target "$target" --target-dir "$SRCROOT/../target/ios"
