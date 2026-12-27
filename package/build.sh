#!/bin/bash
# Builds out/KeyProxy.archive: the helper, the window and Caddy, signed locally. GitHub runs it (.github/workflows).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(cat package/version)
CADDY=2.11.9    # Apple silicon; the sum is from the release's own checksums file
CADDY_SHA512=166a8fdd183dc597ebe3a12d71e2e8eb313ab673ae8d3e286cb92bb0078d04233c23347543f7d7e8285b44136416e6718b0d106afe973de8ede4d81b6809c6bb

SAME=(-Xlinker -S -Xlinker -reproducible)    # no debug notes: they name the folder and time of the build
swift build -c release --arch arm64 "${SAME[@]}" --product Helper
swift build -c release --arch arm64 "${SAME[@]}" --product App
BUILT=$(swift build -c release --arch arm64 --show-bin-path) P=out/package
rm -rf out/package out/KeyProxy.archive
mkdir -p "$P/Key Proxy.app/Contents/MacOS" "$P/Key Proxy.app/Contents/Resources"

curl -q -fsSL --retry 3 -o out/caddy.tgz "https://github.com/caddyserver/caddy/releases/download/v$CADDY/caddy_${CADDY}_mac_arm64.tar.gz"
echo "$CADDY_SHA512  out/caddy.tgz" | shasum -a 512 -c -
tar -xzf out/caddy.tgz -C "$P" caddy LICENSE
mv "$P/LICENSE" "$P/Key Proxy.app/Contents/Resources/Caddy-LICENSE.txt"

cp package/icon.icns "$P/Key Proxy.app/Contents/Resources/"    # drawn by: Render icon
cp "$BUILT/Helper" "$P/helper"
cp "$BUILT/App" "$P/Key Proxy.app/Contents/MacOS/Key Proxy"
sed "s/VERSION/$VERSION/" package/Info.plist > "$P/Key Proxy.app/Contents/Info.plist"
# The hardened runtime keeps other programs' libraries out of ours, also without an Apple certificate.
codesign -f -s - -o runtime -i local.key-proxy.helper "$P/helper"
codesign -f -s - -o runtime "$P/Key Proxy.app"
codesign --verify --strict "$P/Key Proxy.app" "$P/helper"

chmod -R u=rwX,go=rX "$P"
# Not .tgz: Safari would unpack it by itself, and its sum would no longer match.
# One date and one order, so the same commit gives the same sum everywhere.
find "$P" -exec env TZ=UTC touch -h -t 202601010000 {} +
(cd "$P" && find . | LC_ALL=C sort) | COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname "" --gname "" --no-xattrs --no-acls --no-recursion \
    -cJf out/KeyProxy.archive -C "$P" -T -
shasum -a 256 out/KeyProxy.archive
