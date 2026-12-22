#!/bin/bash
# usage: ci-simulator.sh iPhone|iPad light|dark
set -euo pipefail
device=$(xcrun simctl list devices available --json | python3 -c '
import json, sys
wanted = sys.argv[1]
runtimes = json.load(sys.stdin)["devices"]
found = [d for name in sorted(runtimes, reverse=True) if "iOS" in name for d in runtimes[name] if d["name"].startswith(wanted)]
favourite = [d for d in found if d["name"].endswith("Pro") or "13-inch" in d["name"]]
chosen = (favourite or found)[0]
print(chosen["name"], file=sys.stderr)
print(chosen["udid"])' "$1")
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl ui "$device" appearance "$2"
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100
only=(); [ "$1" = iPhone ] || only=(-only-testing:FiuuuUITests)
status=0
xcodebuild test-without-building -project Fiuuu.xcodeproj -scheme Fiuuu -derivedDataPath build -resultBundlePath "result-$1.xcresult" \
  -destination "id=$device" "${only[@]+"${only[@]}"}" | Tests/ci-filter.sh || status=$?
mkdir -p "screens/$1"
xcrun xcresulttool export attachments --path "result-$1.xcresult" --output-path "screens/$1"
cp ~/Library/Logs/DiagnosticReports/Fiuuu* "screens/$1" 2>/dev/null || true
exit $status
