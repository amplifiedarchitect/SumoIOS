#!/bin/bash
# ios-checkout.sh: on the Mac, the source that Sumo for iPhone is built on. Run again to resume.
#   1 Node and pnpm, the versions Brave asks for, in ~/sumo-build/tools
#   2 Chromium: a copy-on-write clone of the desktop's tree (nothing downloaded, no space taken), without Sumo's changes
#   3 Brave at BRAVE_TAG
#   4 Brave's own setup for the iPhone: the parts of Chromium that only iOS needs, Brave's patches, the hooks
set -euo pipefail
source "$(dirname "$0")/ios-env.sh"
NODE_SHA256=6c0bb15defe2f5ce840456c1fbb47a9e53a5783ae6a6da0014b73bb81f0d2d20   # darwin-arm64
trap 'say "FAILED at line $LINENO"' ERR

if ! command -v pnpm | grep -q "^$TOOLS/"; then
  say "Node $NODE_VERSION and pnpm"
  node=node-v$NODE_VERSION-darwin-$CPU
  curl -fsSL -o "$TOOLS/$node.tar.xz" "https://nodejs.org/dist/v$NODE_VERSION/$node.tar.xz"
  echo "$NODE_SHA256  $TOOLS/$node.tar.xz" | shasum -a 256 -c - > /dev/null
  tar -xJf "$TOOLS/$node.tar.xz" -C "$TOOLS"
  rm "$TOOLS/$node.tar.xz"
  npm install --silent --global pnpm@11
fi

if [[ ! -e $SRC/.cloned ]]; then
  say "Chromium, cloned from the desktop's tree"
  rm -rf "$SRC"
  mkdir -p "$SRC"
  find "$SUMO_BUILD/chromium-src.noindex/src" -mindepth 1 -maxdepth 1 ! -name out -print0 | xargs -0 -J % cp -c -R -p % "$SRC/"
  git -C "$SRC" reset -q --hard
  git -C "$SRC" clean -ffdq
  touch "$SRC/.cloned"
fi

if ! git -C "$BRAVE" cat-file -e "$BRAVE_COMMIT" 2>/dev/null; then
  say "Brave $BRAVE_TAG"
  rm -rf "$BRAVE"
  git clone -q --depth 1 --branch "$BRAVE_TAG" https://github.com/brave/brave-core.git "$BRAVE"
  [[ $(git -C "$BRAVE" rev-parse HEAD) == "$BRAVE_COMMIT" ]] || die "$BRAVE_TAG is another commit"
fi

say "Brave's setup for iOS"
cd "$BRAVE"
# By commit, not by tag: for a tag the setup downloads Chromium's whole history first.
echo "projects_chrome_revision=$(git -C "$SRC" rev-parse HEAD)" > .env
pnpm run init --target_os=ios --target_arch="$CPU" --no-history
[[ -d $SRC/ios/third_party && -f $SRC/out/ios_current_link/args.xcconfig ]] || die "the setup left no iOS parts"
say "OK: $(git -C "$SRC" describe --tags) with Brave $BRAVE_TAG"
