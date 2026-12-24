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
  sudo pkill -STOP -x mediaanalysisd || true # it looks for faces in pictures and never finishes here
  load=$(sysctl -n vm.loadavg | awk '{print int($2)}')
  echo "load $load after $minute min: $(ps -Aro pcpu=,comm= | head -4 | sed 's|/.*/||' | xargs)"
  [ "$load" -gt $((2 * $(sysctl -n hw.ncpu))) ] || break
  sleep 60
done
# Tells a standing machine from a standing app when a test runs out of time.
mkdir -p "screens/$1"
(
  samples=0
  while sleep 20; do
    sudo pkill -STOP -x mediaanalysisd || true
    echo "$(date -u +%T) load $(sysctl -n vm.loadavg | awk '{print $2}'): $(ps -Aro pcpu=,comm= 2>/dev/null | head -5 | sed 's|/.*/||' | xargs)"
    for app in $(pgrep -x Fiuuu); do
      busy=$(ps -o pcpu= -p "$app" | awk '{print int($1)}') || true
      if [ "${busy:-0}" -gt 80 ] && [ "$samples" -lt 6 ]; then
        samples=$((samples + 1))
        sample "$app" 2 -file "screens/$1/busy-$samples.txt" >/dev/null 2>&1 || true
      fi
    done
  done
) > "screens/$1/machine.txt" 2>&1 &
trap "kill $! 2>/dev/null || true" EXIT
only=(); [ "$1" = iPhone ] || only=(-only-testing:FiuuuUITests)
run() {
  local result=$1; shift
  xcodebuild test-without-building -project Fiuuu.xcodeproj -scheme Fiuuu -derivedDataPath build -resultBundlePath "$result" \
    -destination "id=$device" -parallel-testing-enabled NO "$@" | Tests/ci-filter.sh
}
status=0
run "result-$1.xcresult" "${only[@]+"${only[@]}"}" || status=$?
failed=$(sed -nE "s|^Test Case '-\[([A-Za-z]+)\.([A-Za-z]+) (test[A-Za-z0-9]+)\]' failed.*|\1/\2/\3|p" xcodebuild.log | sort -u)
# The screen tests get one more try, because the machine sometimes fails to start the app at all.
if [ "$status" != 0 ] && [ -n "$failed" ] && ! grep -qv '^FiuuuUITests/' <<< "$failed"; then
  echo "Second try: $(xargs <<< "$failed")"
  again=()
  for test in $failed; do again+=("-only-testing:$test"); done
  status=0
  run "result-$1-again.xcresult" "${again[@]}" || status=$?
  mkdir -p "screens/$1-again"
  xcrun xcresulttool export attachments --path "result-$1-again.xcresult" --output-path "screens/$1-again"
fi
mkdir -p "screens/$1"
xcrun xcresulttool export attachments --path "result-$1.xcresult" --output-path "screens/$1"
cp ~/Library/Logs/DiagnosticReports/Fiuuu* "screens/$1" 2>/dev/null || true
exit $status
