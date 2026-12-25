#!/bin/bash
# Makes build/Flit-<version>.dmg, signed and notarised so it opens without warnings.
# Built for the chip of the Mac it runs on, so run it on Apple silicon.
# Needs, once:
#   1. A "Developer ID Application" certificate: Xcode > Settings > Accounts > Manage Certificates > +
#   2. Notary login saved in the keychain: xcrun notarytool store-credentials flit
# DRYRUN=1 skips both and makes an unsigned test image. Never publish that one.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -n "${DRYRUN:-}" ]; then
    SIGN_ID=- scripts/build.sh
else
    id="$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')"
    if [ -z "$id" ]; then echo "No Developer ID Application certificate found. See the top of this script." >&2; exit 1; fi
    SIGN_ID="$id" TIMESTAMP=1 scripts/build.sh
fi
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' build/Flit.app/Contents/Info.plist)"
dmg="build/Flit-$version${DRYRUN:+-unsigned-test}.dmg"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp -R build/Flit.app "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Flit -srcfolder "$stage" -format UDZO "$dmg"
if [ -z "${DRYRUN:-}" ]; then
    codesign --sign "$id" --timestamp "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "${NOTARY_PROFILE:-flit}" --wait
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi
echo "Made $dmg ($(du -h "$dmg" | cut -f1 | tr -d ' '))"
shasum -a 256 "$dmg"
