#!/bin/zsh
# Builds what a release publishes into dist/: a universal app as a ZIP and a DMG, the command line tool on its own as a
# tar.gz, checksums, and the Homebrew cask and formula.
#
# Without credentials the app is signed ad hoc, and macOS asks people to approve it in System Settings.
# To sign and notarize, set:
#   SIGN_ID="Developer ID Application: …"
#   NOTARY_PROFILE=<name from `xcrun notarytool store-credentials`>
#     or APPLE_ID, APPLE_TEAM_ID and APPLE_APP_PASSWORD
set -euo pipefail
cd "${0:a:h}/.."

VERSION=${VERSION:-$(<VERSION)}
SIGN_ID=${SIGN_ID:--}
DIST=dist
ZIP="$DIST/TidyMac-$VERSION.zip"
DMG="$DIST/TidyMac-$VERSION.dmg"
APP=build/TidyMac.app

notary_flags=()
if [[ -n ${NOTARY_PROFILE:-} ]]; then
    notary_flags=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n ${APPLE_ID:-} ]]; then
    notary_flags=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD")
fi
if (( ${#notary_flags} )) && [[ $SIGN_ID == - ]]; then
    echo "Notarization needs a Developer ID signature: set SIGN_ID." >&2
    exit 1
fi

# `stapler` refuses a ticket Apple did not issue, so a rejected submission stops the script here.
notarize() {
    xcrun notarytool submit "$1" $notary_flags --wait
    xcrun stapler staple "$2"
}

rm -rf "$DIST"; mkdir -p "$DIST"
VERSION=$VERSION SIGN_ID=$SIGN_ID UNIVERSAL=1 ./bundle.sh

if (( ${#notary_flags} )); then
    ditto -c -k --keepParent "$APP" "$DIST/submission.zip"
    notarize "$DIST/submission.zip" "$APP"
    rm "$DIST/submission.zip"
fi
ditto -c -k --keepParent "$APP" "$ZIP"

# The command line tool without the app, for people who want only that, and for Homebrew's formula. It is the file that
# was inside the app when Apple checked it: notarization registers each executable by its hash, so the copy needs no
# submission of its own. A bare executable cannot be stapled, and Gatekeeper asks Apple about it the first time.
CLI_NAME=tidymac-$VERSION
CLI_TGZ="$DIST/$CLI_NAME.tar.gz"
cli_staging=$(mktemp -d)
trap 'rm -rf "$cli_staging" "${staging:-}"' EXIT
mkdir -p "$cli_staging/$CLI_NAME/completions"
cp "$APP/Contents/Helpers/tidymac" "$cli_staging/$CLI_NAME/tidymac"
cp LICENSE "$cli_staging/$CLI_NAME/LICENSE"
"$cli_staging/$CLI_NAME/tidymac" completion zsh > "$cli_staging/$CLI_NAME/completions/_tidymac"
"$cli_staging/$CLI_NAME/tidymac" completion bash > "$cli_staging/$CLI_NAME/completions/tidymac.bash"
"$cli_staging/$CLI_NAME/tidymac" completion fish > "$cli_staging/$CLI_NAME/completions/tidymac.fish"
# COPYFILE_DISABLE keeps the extended attributes out of the archive as `._` files.
COPYFILE_DISABLE=1 tar -czf "$CLI_TGZ" -C "$cli_staging" "$CLI_NAME"

staging=$(mktemp -d)
ditto "$APP" "$staging/TidyMac.app"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -volname TidyMac -srcfolder "$staging" -ov -format UDZO "$DMG"
if [[ $SIGN_ID != - ]]; then codesign --force --timestamp --sign "$SIGN_ID" "$DMG"; fi
if (( ${#notary_flags} )); then notarize "$DMG" "$DMG"; fi

(cd "$DIST" && shasum -a 256 "${ZIP:t}" "${DMG:t}" "${CLI_TGZ:t}" > SHA256SUMS.txt)
sha=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
sed -e "s/@VERSION@/$VERSION/g" -e "s/@SHA256@/$sha/" Packaging/tidymac.rb.template > "$DIST/tidymac.rb"
cli_sha=$(shasum -a 256 "$CLI_TGZ" | cut -d' ' -f1)
sed -e "s/@VERSION@/$VERSION/g" -e "s/@SHA256@/$cli_sha/" Packaging/tidymac-formula.rb.template > "$DIST/tidymac-formula.rb"

if (( ${#notary_flags} )); then
    spctl --assess --type execute "$APP"
    # What Gatekeeper says about the tool taken out of the archive: it must be known to Apple as notarized.
    check=$(mktemp -d)
    tar -xzf "$CLI_TGZ" -C "$check"
    spctl --assess --type execute --verbose "$check/$CLI_NAME/tidymac"
    rm -rf "$check"
else
    echo "Not notarized: macOS will ask people to approve the app in System Settings › Privacy & Security."
fi
ls -l "$DIST"
