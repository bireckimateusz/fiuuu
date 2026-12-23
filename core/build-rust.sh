#!/bin/sh
# Xcode build phase: builds the Rust core for the current platform and architectures.
set -eu
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

output="$SRCROOT/core/build/$PLATFORM_NAME"
mkdir -p "$output"
if [ "${FIUUU_CORE_READY:-}" = yes ] && [ -f "$output/libfiuuu_core.a" ]; then
  # The release workflow builds the core on another machine, away from the signing key.
  exit 0
fi
cargo=$(command -v cargo) || { echo "error: install Rust from https://rustup.rs to build the transfer core" >&2; exit 1; }
tools=$(dirname "$cargo")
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
    # Xcode's own settings would leak into the tools that Cargo builds for this Mac.
    env -i HOME="$HOME" PATH="$tools:/usr/bin:/bin:/usr/sbin:/sbin" \
      ${CARGO_HOME:+CARGO_HOME="$CARGO_HOME"} \
      ${RUSTUP_HOME:+RUSTUP_HOME="$RUSTUP_HOME"} \
      ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} \
      ${MACOSX_DEPLOYMENT_TARGET:+MACOSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET"} \
      ${IPHONEOS_DEPLOYMENT_TARGET:+IPHONEOS_DEPLOYMENT_TARGET="$IPHONEOS_DEPLOYMENT_TARGET"} \
      sh -c 'rustup target add "$1" >/dev/null 2>&1 || true; exec cargo build --locked --release --lib --target "$1"' sh "$target"
  )
  libraries="$libraries $SRCROOT/core/target/$target/release/libfiuuu_core.a"
done

# Several targets may run this at once, so the finished file is moved into place.
part="$output/$TARGET_NAME.part"
lipo -create $libraries -output "$part"
mv "$part" "$output/libfiuuu_core.a"
