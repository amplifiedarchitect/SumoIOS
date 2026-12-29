#!/bin/bash
# ios-sign.sh ARCHIVE: on the Mac, signs an archive of ios-release.sh for the App Store: Sumo.ipa beside it.
# Apple signs with the certificate that it keeps for the company, so no key lies on this Mac. The App Store Connect key in
# ~/.private_keys gives the right to. SUMO_KEY_ISSUER is that key's issuer.
set -euo pipefail
source "$(dirname "$0")/ios-env.sh"
: "${SUMO_KEY_ISSUER:?}"
ARCHIVE=$1 RUN=$(dirname "$1")
KEY=$(ls ~/.private_keys/AuthKey_*.p8)
KEY_ID=${KEY##*AuthKey_} KEY_ID=${KEY_ID%.p8}
SIGNED=$RUN/signed.xcarchive IN=$SIGNED/Products/Applications/Client.app
trap 'say "FAILED at line $LINENO (see $RUN)"' ERR

# What an app may do is read from its signature, which this archive does not have yet.
rm -rf "$SIGNED" "$RUN/export"
cp -Rc "$ARCHIVE" "$SIGNED"
mark() { # BUNDLE ENTITLEMENTS
  local rights=$RUN/rights.plist
  sed "s/\$(SUMO_GROUP_ID)/group.com.sumo.browser/" "$APP/App/$2" > "$rights"
  # Apple gives this one only on request. Until it has, an app that asks for it is refused.
  /usr/libexec/PlistBuddy -c "Delete :com.apple.developer.web-browser" "$rights" 2> /dev/null || true
  codesign -f -s - --entitlements "$rights" "$1"
}
for part in "$IN"/Frameworks/*.framework "$IN"/PlugIns/*.appex; do codesign -f -s - "$part"; done
mark "$IN/PlugIns/AutoFillProvider.appex" AutoFillProvider/AutoFillProvider.entitlements
mark "$IN/PlugIns/BrowserIntents.appex" BrowserIntents/BrowserIntents.entitlements
mark "$IN/PlugIns/SumoWidgetsExtension.appex" SumoWidgets/SumoWidgets.entitlements
mark "$IN" iOS/Sumo.entitlements

cat > "$RUN/export.plist" <<END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>8QZN5SCN59</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
END
# Only our own keychain is searched: other projects' certificates are locked and not ours to use.
listed=()
while IFS= read -r keychain; do listed+=("$keychain"); done < <(security list-keychains -d user | sed 's/^ *"//; s/"$//')
trap 'security list-keychains -d user -s "${listed[@]}"' EXIT
security list-keychains -d user -s ~/sumo-build/sign/sumo.keychain-db
say "Apple signs"
nice -n 19 xcodebuild -exportArchive -archivePath "$SIGNED" -exportPath "$RUN/export" -exportOptionsPlist "$RUN/export.plist" \
  -allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$SUMO_KEY_ISSUER" \
  > "$RUN/sign.log" 2>&1
mv "$RUN"/export/*.ipa "$RUN/Sumo.ipa"
rm -rf "$SIGNED"
say "OK: $RUN/Sumo.ipa"
