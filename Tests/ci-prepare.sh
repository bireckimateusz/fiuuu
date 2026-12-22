#!/bin/sh
# GitHub's Mac: pick the newest Xcode, start the demo server and pass its address to the tests.
set -eu
xcode=$(ls -d /Applications/Xcode_26*.app 2>/dev/null | sort -V | tail -1 || true)
[ -z "$xcode" ] || sudo xcode-select -s "$xcode"
xcodebuild -version
# Not every image of GitHub's Mac has Rust.
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:$PATH"
command -v rustup || brew install --quiet rustup
rustup show active-toolchain || rustup toolchain install
python3 -m venv "$RUNNER_TEMP/python"
"$RUNNER_TEMP/python/bin/pip" install -q -r core/tests/servers/requirements.txt
export FIUUU_TEST_PYTHON="$RUNNER_TEMP/python/bin/python"
# xcodebuild hands TEST_RUNNER_X to the test process as X.
Tests/demo-server.sh "$RUNNER_TEMP/demo" | sed 's/^/TEST_RUNNER_/' | tee -a "$GITHUB_ENV"
