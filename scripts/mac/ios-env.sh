# ios-env.sh: where things are on the build Mac, sourced first by the scripts here.
# shellcheck shell=bash
SUMO_BUILD=$HOME/sumo-build
TOOLS=$SUMO_BUILD/tools
IOS=$SUMO_BUILD/ios.noindex   # .noindex: Spotlight stays out
SRC=$IOS/src
BRAVE=$SRC/brave
BRAVE_TAG=v1.103.35
BRAVE_COMMIT=a16aa5b95e317e2562e365fba886fab75976a35e
APP=$BRAVE/ios/sumo-ios
OURS=$SUMO_BUILD/ios/source   # this repo's ios/, and the Shields lists
CPU=$(uname -m | sed 's/x86_64/x64/')
LOGS=$SUMO_BUILD/logs
SUMO_JOBS=${SUMO_JOBS:-2}

NODE_VERSION=26.15.1
export PATH=$TOOLS/node-v$NODE_VERSION-darwin-$CPU/bin:/usr/bin:/bin:/usr/sbin:/sbin
export DEPOT_TOOLS_METRICS=0

say() { echo "[$(date '+%m-%d %H:%M')] $*"; }
die() { say "FAILED: $*"; exit 1; }

# core KIND ARCH ENVIRONMENT: the C++ as frameworks, by Brave's own build; its log goes to $RUN/core.log.
core() {
  say "the core, $1 for $2 $3, $SUMO_JOBS jobs"
  (cd "$BRAVE" && pnpm run build "$1" --target_os=ios --target_arch="$2" --target_environment="$3" \
    $(sed -n 's/^[a-z]/--gn=&/p' "$OURS/gn-args.txt") "--ninja=j:$SUMO_JOBS" --ninja=k:0) > "$RUN/core.log" 2>&1
}
