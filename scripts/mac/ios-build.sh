#!/bin/bash
# ios-build.sh: on the Mac, the iPhone app for the simulator.
#   1 Sumo's source over Brave's (ios-source.sh)
#   2 the core: the C++ as frameworks, by Brave's own build
#   3 SumoLink's helper with Tor, as one library (ios-link.sh)
#   4 the app around them: the Swift project, by Xcode
#   5 the app opened in a simulator of its own; logs/ios-<time>/first.png
# SUMO_JOBS parallel jobs (default 2).
set -euo pipefail
source "$(dirname "$0")/ios-env.sh"
RUN=$LOGS/ios-$(date +%Y%m%d-%H%M)
HERE=$(cd "$(dirname "$0")" && pwd)
SIMULATOR="Sumo test"
mkdir -p "$RUN"
exec > >(tee -a "$RUN/progress.log") 2>&1
trap 'say "FAILED at line $LINENO (see $RUN)"' ERR

bash "$HERE/ios-source.sh"

core Component "$CPU" simulator
bash "$HERE/ios-link.sh"

say "the app"
device=$(xcrun simctl list devices | sed -n "s/^ *$SIMULATOR (\([0-9A-F-]*\)).*/\1/p" | head -1)
[[ -n $device ]] || device=$(xcrun simctl create "$SIMULATOR" "iPhone 17")
xcodebuild build -project "$APP/App/Client.xcodeproj" -scheme Debug -destination "id=$device" -jobs "$SUMO_JOBS" \
  -derivedDataPath "$IOS/derived" -clonedSourcePackagesDirPath "$IOS/packages" -skipPackagePluginValidation -skipMacroValidation \
  -IDEBuildingContinueBuildingAfterErrors=YES COMPILER_INDEX_STORE_ENABLE=NO > "$RUN/app.log" 2>&1

say "in the simulator"
app=$(find "$IOS/derived/Build/Products" -maxdepth 2 -name "*.app" | head -1)
id=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
xcrun simctl list devices | grep "$device.*(Booted)" > /dev/null && was_on=1 || was_on=
xcrun simctl bootstatus "$device" -b > /dev/null
xcrun simctl install "$device" "$app"
xcrun simctl launch "$device" "$id"
sleep 30
xcrun simctl io "$device" screenshot "$RUN/first.png"
xcrun simctl spawn "$device" launchctl list | grep "$id" > /dev/null || die "the app ended by itself"
[[ -n $was_on ]] || xcrun simctl shutdown "$device"
say "OK: $app"
