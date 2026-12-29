#!/usr/bin/env bash
# build-sumo-ios.sh: Sumo for iPhone, started from Linux and run on a Mac (`ssh minimac`).
# Everything goes through its watcher: lowest priority, one job at a time, paused while memory, swap or disk run short
# (scripts/mac/job-watch.sh in the workspace).
#
# Usage: build-sumo-ios.sh checkout    the source, once and for each new Brave version
#        build-sumo-ios.sh build       Sumo's source, and the app for the simulator   SUMO_JOBS=<n> parallel jobs (default 2)
#        build-sumo-ios.sh release     the optimized app for real iPhones, not signed; the number is in ../ios/RELEASE
#        build-sumo-ios.sh link        only SumoLink's library for the simulator; build makes it too
#        build-sumo-ios.sh status      the machine and the newest run
set -euo pipefail
cd "$(dirname "$0")"
source "${SUMO_PATHS:-../../sumo/scripts/sumo-paths.sh}"   # SUMO_REPO, the browser's repository
SHIELDS=$SUMO_REPO/packages/browser/sumo/overlay/chrome/browser/sumo_shields
BASE=sumo-build   # in the Mac's home folder
case ${1:-} in
  checkout | build | release | link)
    settings=SUMO_JOBS=${SUMO_JOBS:-2}
    [[ $1 != release ]] || settings+=" SUMO_RELEASE=$(cat ../ios/RELEASE) SUMO_UPDATE_PUBLIC_KEY=$SUMO_UPDATE_PUBLIC_KEY"
    ssh minimac "bash $BASE/job-watch.sh idle" || { echo "the Mac is busy: one job at a time" >&2; exit 1; }
    rsync -a --delete --chmod=go-w --exclude=/source mac/ "minimac:$BASE/ios/"
    rsync -a --delete --chmod=go-w --exclude=__pycache__ --exclude=/lists --exclude=/link ../ios/ "minimac:$BASE/ios/source/"
    rsync -a --delete --chmod=go-w "$SUMO_REPO/packages/link/" "minimac:$BASE/ios/source/link/"
    rsync -a --chmod=go-w "$SHIELDS/filters/sumo_scriptlets.txt" "$SHIELDS/resources/sumo_resources.json" "minimac:$BASE/ios/source/lists/"
    ssh minimac "cd $BASE && $settings bash job-watch.sh run logs/ios-$1.log bash ios/ios-$1.sh" ;;
  status) ssh minimac "cd $BASE && bash job-watch.sh status; tail -5 \"\$(ls -t logs/ios-*.log | head -1)\"" ;;
  *) sed -n 's/^# \{0,1\}//p' "$0" | sed -n '6,10p' >&2; exit 2 ;;
esac
