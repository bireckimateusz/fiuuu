#!/bin/sh
# Xcode build phase: builds the Rust core for the current platform and architectures.
set -eu
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

output="$SRCROOT/core/build/$PLATFORM_NAME"
mkdir -p "$output"
libraries=""
for arch in $ARCHS; do
  case "$PLATFORM_NAME-$arch" in
    iphoneos-arm64) target=aarch64-apple-ios ;;
    iphonesimulator-arm64) target=aarch64-apple-ios-sim ;;
    iphonesimulator-x86_64) target=x86_64-apple-ios ;;
    macosx-arm64) target=aarch64-apple-darwin ;;
    macosx-x86_64) target=x86_64-apple-darwin ;;
    *) echo "error: the Rust core has no target for $PLATFORM_NAME $arch" >&2; exit 1 ;;
  esac
  (
    cd "$SRCROOT/core"
    rustup target add "$target" >/dev/null 2>&1 || true
    # Cargo finds the right SDK itself; Xcode's value would break tools built for this Mac.
    env -u SDKROOT cargo build --locked --release --lib --target "$target"
  )
  libraries="$libraries $SRCROOT/core/target/$target/release/libfiuuu_core.a"
done

# Several targets may run this at once, so the finished file is moved into place.
part="$output/$TARGET_NAME.part"
lipo -create $libraries -output "$part"
mv "$part" "$output/libfiuuu_core.a"
