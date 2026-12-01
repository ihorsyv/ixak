#!/bin/bash
# Builds a standard macOS .pkg installer for IXAK.app: a single file that
# survives Telegram/AirDrop transfer intact (no folder/zip round trip to
# lose permissions in), opens in the familiar Installer.app wizard, and
# installs to /Applications. The package has no install scripts: the app is
# signed ad-hoc and verified below before packaging, so nothing needs to
# run as root after the Installer copies it - no Terminal needed either.
set -euo pipefail
cd "$(dirname "$0")/.."

./Scripts/build_app.sh release --universal

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
IDENTIFIER="com.ihorsyvash.ixak.installer"

# The project lives under ~/Desktop, which iCloud Drive syncs - its file
# provider daemon re-tags any bundle sitting there with FinderInfo/
# provenance xattrs, often within under a second of it landing on disk.
# codesign rejects a signed bundle carrying those ("resource fork, Finder
# information, or similar detritus not allowed"), and re-stripping in
# place here isn't enough: iCloud can win the race again before pkgbuild
# gets to read the tree. The only reliable fix is to stage, sign and
# package entirely outside the synced folder, in a plain /tmp directory,
# and only bring the finished single-file .pkg back into build/.
STAGING=$(mktemp -d)
trap 'rm -rf "$STAGING"' EXIT
PKGROOT="$STAGING/pkgroot"
mkdir -p "$PKGROOT/Applications"
cp -R "build/IXAK.app" "$PKGROOT/Applications/IXAK.app"

xattr -cr "$PKGROOT/Applications/IXAK.app"
codesign --force --deep -s - "$PKGROOT/Applications/IXAK.app"
if ! codesign --verify --deep --strict "$PKGROOT/Applications/IXAK.app" 2>/dev/null; then
    echo "error: IXAK.app still fails codesign verification after stripping xattrs - installer would be broken. Not packaging." >&2
    exit 1
fi

OUT="build/IXAK Installer.pkg"
rm -f "$OUT"

# pkgbuild's auto-inferred component plist marks .app bundles as
# relocatable by default: if Launch Services already knows a bundle with
# this identifier anywhere on disk (e.g. a copy run directly from this
# very build/ folder during development), the installer silently
# redirects the install there instead of /Applications, leaving the old
# copy in /Applications untouched. Forcing BundleIsRelocatable off makes the
# payload always land at the path the package actually declares.
COMPONENT_PLIST="$STAGING/component.plist"
pkgbuild --analyze --root "$PKGROOT" "$COMPONENT_PLIST"
/usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "$COMPONENT_PLIST"

pkgbuild \
    --root "$PKGROOT" \
    --component-plist "$COMPONENT_PLIST" \
    --identifier "$IDENTIFIER" \
    --version "$VERSION" \
    --install-location / \
    "$STAGING/component.pkg"

# Wrap it in a distribution package only to get "must-close": Installer.app
# asks to quit a running IXAK before replacing it, with no install scripts.
DISTRIBUTION="$STAGING/distribution.xml"
APP_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" Resources/Info.plist)
productbuild --synthesize --package "$STAGING/component.pkg" "$DISTRIBUTION"
sed -i '' "s|</installer-gui-script>|    <title>IXAK</title>\
    <pkg-ref id=\"$IDENTIFIER\">\
        <must-close>\
            <app id=\"$APP_ID\"/>\
        </must-close>\
    </pkg-ref>\
</installer-gui-script>|" "$DISTRIBUTION"
grep -q "<must-close>" "$DISTRIBUTION" || { echo "error: must-close was not added" >&2; exit 1; }
productbuild --distribution "$DISTRIBUTION" --package-path "$STAGING" "$STAGING/IXAK Installer.pkg"

cp "$STAGING/IXAK Installer.pkg" "$OUT"

echo "Built '$OUT'"
echo "Send it as-is (Telegram, AirDrop, etc.) - it's one file, no zip needed."
