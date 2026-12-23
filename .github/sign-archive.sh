#!/bin/bash
# sign-archive.sh ARCHIVE TEAM: gives an archive built without signing the permissions the app needs.
# Nobody trusts this signature. Xcode replaces it with the App Store one during export and copies
# the permissions from it; without this step the app would lose the keychain, iCloud and the sandbox.
set -euo pipefail
archive=$1 team=$2
apps="$archive/Products/Applications"

sign() { # BUNDLE ENTITLEMENTS
  local rights; rights=$(mktemp)
  sed -e "s/\$(AppIdentifierPrefix)/$team./" -e "s/\$(TeamIdentifierPrefix)/$team./" "$2" > "$rights"
  if grep -q '\$(' "$rights"; then echo "::error::$2 has a variable this script does not know"; exit 1; fi
  codesign --force --sign - --options runtime --generate-entitlement-der --entitlements "$rights" "$1"
  codesign --verify --strict "$1"
  if ! diff <(plutil -convert xml1 -o - "$rights") <(codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -convert xml1 -o - -); then
    echo "::error::$1 did not get its permissions"; exit 1
  fi
  echo "Signed $(basename "$1") with $(grep -c '<key>' "$rights") permissions"
  rm -f "$rights"
}

if [ -d "$apps/Fiuuu.app/Contents" ]; then
  sign "$apps/Fiuuu.app" Mac/Fiuuu.entitlements
else
  sign "$apps/Fiuuu.app/PlugIns/FiuuuShare.appex" ShareExtension/FiuuuShare.entitlements
  sign "$apps/Fiuuu.app" iOS/Fiuuu.entitlements
fi
