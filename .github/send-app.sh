#!/bin/bash
# send-app.sh NAME: signs archives/NAME.tgz for the App Store and sends it to Apple.
# Needs TEAM, KEY_ID, ISSUER, KEY_FILE and RUNNER_TEMP in the environment.
set -uo pipefail
name=$1 archive="$RUNNER_TEMP/$1.xcarchive" options="$RUNNER_TEMP/$1.plist"
rm -rf "$archive" "$options"
tar -xzf "archives/$name.tgz" -C "$RUNNER_TEMP" && .github/sign-archive.sh "$archive" "$TEAM" || exit 1
/usr/libexec/PlistBuddy -c 'Add :method string app-store-connect' -c 'Add :destination string upload' \
  -c 'Add :signingStyle string automatic' -c "Add :teamID string $TEAM" "$options" > /dev/null

# Apple sometimes refuses the login once and accepts the same key a moment later.
for try in 1 2 3 4; do
  log="$RUNNER_TEMP/$name-$try.log"
  # An export that hangs is stopped after 15 minutes.
  perl -e 'alarm 900; exec @ARGV' xcodebuild -exportArchive -archivePath "$archive" -exportPath "$RUNNER_TEMP/export-$name-$try" \
    -exportOptionsPlist "$options" -allowProvisioningUpdates \
    -authenticationKeyPath "$KEY_FILE" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER" 2>&1 | tee "$log"
  code=${PIPESTATUS[0]}
  [ "$code" = 0 ] && { echo "::notice::$name is with Apple"; exit 0; }
  # What Apple said, without addresses, keys and tokens: this log is public.
  details=$(sed -nE 's/.*Created bundle at path "([^"]+)".*/\1/p' "$log" | tail -1)
  if [ -d "$details" ]; then
    echo "What Apple said (try $try):"
    grep -rhoE '(resultString|userString|NSLocalizedDescription|NSLocalizedRecoverySuggestion|NSLocalizedFailureReason|"(status|code|title|detail)"|statusCode|Status Code|httpCode)[^,;}]{0,250}|(GET|POST|PATCH|DELETE)? ?https://[a-z0-9.]*apple.com/[A-Za-z0-9/_.-]*|[^"]{0,80}(app|application) group[^"]{0,120}' "$details" |
      sed -E 's/[^ "]+@[^ "]+/(address)/g; s/[A-Za-z0-9_-]{40,}/(token)/g' | sort | uniq -c | sort -rn | head -40
  fi
  # Only a refused login, a lost connection or a hang (142) is worth another try.
  [ "$code" = 142 ] || grep -q "Authentication failed\|timed out\|network connection" "$log" || exit 1
  [ "$try" -lt 4 ] && sleep $((try * 45))
done
exit 1
