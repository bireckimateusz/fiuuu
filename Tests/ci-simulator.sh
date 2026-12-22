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
sudo mdutil -a -i off >/dev/null 2>&1 || true # nobody searches on this Mac
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl ui "$device" appearance "$2"
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100
# A fresh simulator starts hundreds of processes. Until they are done the machine stands still
# for minutes and every test runs out of time.
for minute in $(seq 1 20); do
  load=$(sysctl -n vm.loadavg | awk '{print int($2)}')
  echo "load $load after $minute min: $(ps -Aro pcpu=,comm= | head -4 | sed 's|/.*/||' | xargs)"
  [ "$load" -gt $((2 * $(sysctl -n hw.ncpu))) ] || break
  sleep 60
done
only=(); [ "$1" = iPhone ] || only=(-only-testing:FiuuuUITests)
status=0
# One more try, because the test tool itself gives up when the machine stands still.
xcodebuild test-without-building -project Fiuuu.xcodeproj -scheme Fiuuu -derivedDataPath build -resultBundlePath "result-$1.xcresult" \
  -destination "id=$device" -parallel-testing-enabled NO -retry-tests-on-failure -test-iterations 2 "${only[@]+"${only[@]}"}" | Tests/ci-filter.sh || status=$?
mkdir -p "screens/$1"
xcrun xcresulttool export attachments --path "result-$1.xcresult" --output-path "screens/$1"
cp ~/Library/Logs/DiagnosticReports/Fiuuu* "screens/$1" 2>/dev/null || true
exit $status
