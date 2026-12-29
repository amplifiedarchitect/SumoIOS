#!/bin/bash
# ios-link.sh: on the Mac, SumoLink's phone half as one library for the app: the helper (the browser repository's
# packages/link) with Tor inside. Tor and what it needs are built from their makers' sources, without Tor's GPL parts.
# The result is out/SumoLinkCore.xcframework, with the simulator's part and the iPhone's when both are built. Parts
# that are there already stay.
#
# Usage: ios-link.sh [simulator|device]
set -euo pipefail
source "$(dirname "$0")/ios-env.sh"
IOS_MIN=18.0
GO_VERSION=1.27.5
GO_SHA=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0
OPENSSL=openssl-3.5.10
OPENSSL_SHA=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
LIBEVENT=libevent-2.1.13-stable
LIBEVENT_SHA=f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c
TOR=tor-0.4.9.18
TOR_SHA=d40321e3b9fadd8783e2c9d1606586592f2c65184b1c6e81d1fbe3fd586cdc59

case ${1:-simulator} in
  simulator) SDK=iphonesimulator ARCH=arm64 GOARCH=arm64 OPENSSL_TARGET=iossimulator-arm64-xcrun
    MIN=-mios-simulator-version-min=$IOS_MIN ;;
  device) SDK=iphoneos ARCH=arm64 GOARCH=arm64 OPENSSL_TARGET=ios64-xcrun MIN=-miphoneos-version-min=$IOS_MIN ;;
  *) die "usage: ios-link.sh [simulator|device]" ;;
esac
WORK=$IOS/link/$SDK
OUT=$WORK/out
LOG=$LOGS/ios-link-$SDK.log
mkdir -p "$OUT" "$IOS/link/get"
trap 'say "FAILED at line $LINENO (see $LOG)"' ERR
SYSROOT=$(xcrun --sdk $SDK --show-sdk-path)
CC="xcrun -sdk $SDK clang -arch $ARCH $MIN"

# get URL SHA256: a source, checked against the sum of the release whose signature was checked.
get() {
  local file=$IOS/link/get/${1##*/}
  [[ -f $file ]] || { curl -sSfL -o "$file.part" "$1" && mv "$file.part" "$file"; }
  echo "$2  $file" | shasum -a 256 -c - >/dev/null || die "$file is not the file it should be"
  FILE=$file
}

# unpack NAME: the source of NAME, fresh.
unpack() {
  rm -rf "${WORK:?}/$1"
  tar -xzf "$FILE" -C "$WORK"
  cd "$WORK/$1"
}

: > "$LOG"
if [[ ! -f $OUT/lib/libcrypto.a ]]; then
  say "OpenSSL"
  get "https://github.com/openssl/openssl/releases/download/$OPENSSL/$OPENSSL.tar.gz" $OPENSSL_SHA
  unpack $OPENSSL
  ./Configure $OPENSSL_TARGET no-shared no-tests no-apps no-docs no-dso no-module no-legacy --prefix="$OUT" --libdir=lib "$MIN" >> "$LOG"
  make -j "$SUMO_JOBS" build_libs >> "$LOG" 2>&1
  make install_dev >> "$LOG" 2>&1
fi
if [[ ! -f $OUT/lib/libevent.a ]]; then
  say "Libevent"
  get "https://github.com/libevent/libevent/releases/download/release-${LIBEVENT#libevent-}/$LIBEVENT.tar.gz" $LIBEVENT_SHA
  unpack $LIBEVENT
  # pipe2 is in the SDK's library, not in its headers nor in the oldest iOS we support. The same for Tor.
  ./configure --host=$ARCH-apple-darwin --prefix="$OUT" --disable-shared --disable-openssl --disable-samples --disable-libevent-regress \
    ac_cv_func_pipe2=no CC="$CC" >> "$LOG" 2>&1
  make -j "$SUMO_JOBS" install >> "$LOG" 2>&1
fi
if [[ ! -f $OUT/lib/libtor.a ]]; then
  say "Tor"
  get "https://dist.torproject.org/$TOR.tar.gz" $TOR_SHA
  unpack $TOR
  # The answers: configure cannot run what it builds, and an app may not use the first two. Apple's timegm asks the
  # system for the time zone many times a call, half a minute for a list of relays; Tor then uses its own.
  ./configure --host=$ARCH-apple-darwin --prefix="$OUT" CC="$CC" \
    ac_cv_func__NSGetEnviron=no ac_cv_func_getentropy=no ac_cv_func_clock_gettime=yes ac_cv_func_pipe2=no ac_cv_func_timegm=no \
    --enable-static-openssl --with-openssl-dir="$OUT" --enable-static-libevent --with-libevent-dir="$OUT" \
    --disable-module-relay --disable-module-dirauth --disable-unittests --disable-tool-name-check --disable-system-torrc \
    --disable-asciidoc --disable-manpage --disable-html-manual --disable-lzma --disable-zstd >> "$LOG" 2>&1
  make -j "$SUMO_JOBS" libtor.a >> "$LOG" 2>&1
  cp src/feature/api/tor_api.h "$OUT/include/"
  cp libtor.a "$OUT/lib/"
fi

say "the helper"
if [[ ! -x $TOOLS/go$GO_VERSION/bin/go ]]; then
  get "https://go.dev/dl/go$GO_VERSION.darwin-arm64.tar.gz" $GO_SHA
  mkdir -p "$TOOLS/go$GO_VERSION" && tar -xzf "$FILE" -C "$TOOLS/go$GO_VERSION" --strip-components=1
fi
cd "$OURS/link"
FLAGS="-isysroot $SYSROOT -arch $ARCH $MIN"
CGO_ENABLED=1 GOOS=ios GOARCH=$GOARCH CC=$(xcrun --sdk $SDK --find clang) CGO_CFLAGS="$FLAGS -I$OUT/include" CGO_LDFLAGS="$FLAGS" \
  GOTOOLCHAIN=local GOFLAGS=-mod=readonly GOPATH=$TOOLS/gopath GOCACHE=$TOOLS/gocache GOMAXPROCS=$SUMO_JOBS \
  "$TOOLS/go$GO_VERSION/bin/go" build -trimpath -ldflags "-s -w" -buildmode=c-archive -o "$OUT/lib/libhelper.a" ./cmd/sumo-link-ios >> "$LOG" 2>&1

say "one library"
xcrun -sdk $SDK libtool -static -no_warning_for_no_symbols -o "$OUT/libSumoLinkCore.a" "$OUT"/lib/{libhelper,libtor,libevent,libssl,libcrypto}.a >> "$LOG" 2>&1
rm -rf "$OUT/headers" && mkdir "$OUT/headers"
cp "$OUT/lib/libhelper.h" "$OUT/headers/SumoLinkCore.h"
# The app needs no part of Tor's own header, which the helper's names.
sed -i '' '/#include <tor_api.h>/d' "$OUT/headers/SumoLinkCore.h"
cat > "$OUT/headers/module.modulemap" <<'MAP'
module SumoLinkCore {
  header "SumoLinkCore.h"
  link "z"
  link "resolv"
  link framework "CoreFoundation"
  link framework "Security"
  export *
}
MAP
framework=$SRC/out/SumoLinkCore.xcframework
libraries=()
for built in "$IOS"/link/iphone*/out; do
  [[ -f $built/libSumoLinkCore.a ]] && libraries+=(-library "$built/libSumoLinkCore.a" -headers "$built/headers")
done
rm -rf "$framework"
xcodebuild -create-xcframework "${libraries[@]}" -output "$framework" >> "$LOG" 2>&1
say "OK: $framework"
