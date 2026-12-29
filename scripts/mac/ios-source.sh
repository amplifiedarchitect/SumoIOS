#!/bin/bash
# ios-source.sh: on the Mac, Sumo's source over Brave's. Git writes only the files that differ from the last time, so the
# next build is short.
set -euo pipefail
source "$(dirname "$0")/ios-env.sh"
STAGE=$IOS/stage
trap 'say "FAILED at line $LINENO"' ERR

say "Sumo's source"
cd "$BRAVE"
[[ ! -e $STAGE ]] || git worktree remove --force "$STAGE"
git worktree add -q --detach "$STAGE" "$BRAVE_COMMIT"
python3 "$OURS/source.py" apply "$STAGE"
git checkout -q --force --detach "$(git -C "$STAGE" rev-parse HEAD)"   # Xcode writes in its package list
git worktree remove --force "$STAGE"
mkdir -p "$APP/Sources/Sumo/Assets/ShieldsLists"
rsync -rc --delete "$OURS/lists/" "$APP/Sources/Sumo/Assets/ShieldsLists/"
pnpm run apply_patches
pnpm run ios_bootstrap --force
