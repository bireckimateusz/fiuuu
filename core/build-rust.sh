#!/bin/sh
set -eu

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

case "${PLATFORM_NAME:-}" in
  iphoneos)
    rust_target="aarch64-apple-ios"
    rust_arch="arm64"
    sdk_name="iphoneos"
    min_flag="-miphoneos-version-min=${IPHONEOS_DEPLOYMENT_TARGET:-18.0}"
    ;;
  iphonesimulator)
    sdk_name="iphonesimulator"
    case "${CURRENT_ARCH:-arm64}" in
      arm64) rust_target="aarch64-apple-ios-sim"; rust_arch="arm64"; min_flag="-mios-simulator-version-min=${IPHONEOS_DEPLOYMENT_TARGET:-18.0}" ;;
      x86_64) rust_target="x86_64-apple-ios"; rust_arch="x86_64"; min_flag="-mios-simulator-version-min=${IPHONEOS_DEPLOYMENT_TARGET:-18.0}" ;;
      *) echo "Unsupported simulator architecture: ${CURRENT_ARCH}" >&2; exit 1 ;;
    esac
    ;;
  *) echo "Fiuuu supports iOS builds only." >&2; exit 1 ;;
esac

sdk_path=$(xcrun --sdk "$sdk_name" --show-sdk-path)
clang_path=$(xcrun --sdk "$sdk_name" --find clang)
ar_path=$(xcrun --sdk "$sdk_name" --find ar)
target_env=$(printf '%s' "$rust_target" | tr '[:lower:]-' '[:upper:]_')
cflags="-isysroot $sdk_path -arch $rust_arch $min_flag"
export SDKROOT="$sdk_path"
export "CC_${target_env}=$clang_path"
export "AR_${target_env}=$ar_path"
export "CFLAGS_${target_env}=$cflags"
export "CARGO_TARGET_${target_env}_LINKER=$clang_path"
export RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-isysroot -C link-arg=$sdk_path -C link-arg=-arch -C link-arg=$rust_arch -C link-arg=$min_flag"

if ! rustup target list --installed | grep -Fxq "$rust_target"; then
  rustup target add "$rust_target"
fi

cargo build \
  --manifest-path "$SRCROOT/core/Cargo.toml" \
  --locked \
  --release \
  --lib \
  --target "$rust_target"

output_dir="$SRCROOT/core/build/$PLATFORM_NAME/$rust_arch"
mkdir -p "$output_dir"
cp "$SRCROOT/core/target/$rust_target/release/libfiuuu_core.a" "$output_dir/libfiuuu_core.a"