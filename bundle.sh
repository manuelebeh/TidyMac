#!/bin/zsh
# Wraps the SwiftPM executable in a .app so it gets a bundle id, an icon and Dock presence.
#
#   UNIVERSAL=1      build for Apple silicon and Intel (default: this Mac only)
#   VERSION=1.2.3    default: the VERSION file
#   BUILD_NUMBER=42  default: the number of commits
#   SIGN_ID="Developer ID Application: …"   default: an ad hoc signature
set -e
cd "${0:a:h}"

VERSION=${VERSION:-$(<VERSION)}
BUILD_NUMBER=${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}
SIGN_ID=${SIGN_ID:--}
BUNDLE_ID=io.github.manuelebeh.TidyMac

# The command line tool carries its version in a section of its own, so it knows it wherever it is copied to. A file
# in build/ and not in a temporary folder: the linker reads it again for each architecture.
mkdir -p build
printf '%s' "$VERSION" > build/tidymac-version.txt

build_flags=(-c release)
if [[ -n $UNIVERSAL ]]; then build_flags+=(--arch arm64 --arch x86_64); fi
# The flags only reach the link of `tidymac-cli`: `TidyMac` is built from the same command and takes the section too,
# which is harmless there.
swift build $build_flags -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __tidymac_ver -Xlinker build/tidymac-version.txt

APP=build/TidyMac.app
BIN=$(swift build $build_flags --show-bin-path)
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/TidyMac" "$APP/Contents/MacOS/TidyMac"
# The command line tool, under the name people type.
cp "$BIN/tidymac-cli" "$APP/Contents/Helpers/tidymac"
cp Packaging/TidyMac.icns "$APP/Contents/Resources/TidyMac.icns"
cp -R Localization/*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
<key>CFBundleName</key><string>TidyMac</string>
<key>CFBundleExecutable</key><string>TidyMac</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>TidyMac</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>fr</string></array>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>TidyMac asks System Events to list and remove login items, and to restart your Mac when you request it.</string>
<key>NSDesktopFolderUsageDescription</key><string>TidyMac looks on your Desktop for large, old and duplicate files, and measures what it takes.</string>
<key>NSDocumentsFolderUsageDescription</key><string>TidyMac looks in Documents for large, old and duplicate files, and measures what it takes.</string>
<key>NSDownloadsFolderUsageDescription</key><string>TidyMac looks in Downloads for installers, large, old and duplicate files.</string>
<key>NSRemovableVolumesUsageDescription</key><string>TidyMac measures external drives and cleans their Trash when you ask.</string>
<key>NSNetworkVolumesUsageDescription</key><string>TidyMac reads network drives only when you choose to scan one.</string>
<key>CFBundleURLTypes</key><array><dict>
  <key>CFBundleURLName</key><string>$BUNDLE_ID</string>
  <key>CFBundleURLSchemes</key><array><string>tidymac</string></array>
</dict></array>
<key>NSServices</key><array><dict>
  <key>NSMenuItem</key><dict><key>default</key><string>Uninstall with TidyMac</string></dict>
  <key>NSMessage</key><string>uninstallApplications</string>
  <key>NSPortName</key><string>TidyMac</string>
  <key>NSRequiredContext</key><dict/>
  <key>NSSendFileTypes</key><array><string>com.apple.application-bundle</string></array>
</dict></array>
</dict></plist>
PL

# The hardened runtime is what notarization requires, so every build runs under the same rules as a release.
sign_flags=(--force --options runtime --sign "$SIGN_ID")
if [[ $SIGN_ID != - ]]; then sign_flags+=(--timestamp); fi
# Nested code is signed first, then sealed by the app's own signature.
codesign $sign_flags --identifier $BUNDLE_ID.cli "$APP/Contents/Helpers/tidymac"
codesign $sign_flags --entitlements Packaging/TidyMac.entitlements "$APP"
echo "$APP"
