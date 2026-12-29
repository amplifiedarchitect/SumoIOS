#!/bin/bash
# ios-release.sh: on the Mac, the app as it goes to Apple: optimized, for real iPhones, as an archive that is not signed.
#   1 Sumo's source over Brave's (ios-source.sh)
#   2 the core, as Brave builds its own releases
#   3 SumoLink's helper with Tor (ios-link.sh)
#   4 the archive: logs/ios-release-<time>/Sumo.xcarchive
# SUMO_RELEASE the release's number, SUMO_UPDATE_PUBLIC_KEY the filter list feed's key, SUMO_JOBS parallel jobs (default 2).
set -euo pipefail
source "$(dirname "$0")/ios-env.sh"
: "${SUMO_RELEASE:?}" "${SUMO_UPDATE_PUBLIC_KEY:?}"
RUN=$LOGS/ios-release-$(date +%Y%m%d-%H%M)
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$RUN"
exec > >(tee -a "$RUN/progress.log") 2>&1
trap 'say "FAILED at line $LINENO (see $RUN)"' ERR

bash "$HERE/ios-source.sh"
core Release arm64 device
bash "$HERE/ios-link.sh" device

say "the app"
xcodebuild archive -project "$APP/App/Client.xcodeproj" -scheme Release -destination "generic/platform=iOS" -jobs "$SUMO_JOBS" \
  -archivePath "$RUN/Sumo.xcarchive" -derivedDataPath "$IOS/derived-release" -clonedSourcePackagesDirPath "$IOS/packages" \
  -skipPackagePluginValidation -skipMacroValidation COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO \
  "sumo_ios_marketing_version=1.103.$SUMO_RELEASE" "brave_version_build=$(date +%y%m%d%H%M)" \
  "SUMO_UPDATE_PUBLIC_KEY=$SUMO_UPDATE_PUBLIC_KEY" > "$RUN/app.log" 2>&1
say "OK: $RUN/Sumo.xcarchive"
