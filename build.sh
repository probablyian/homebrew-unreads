#!/bin/bash
# Usage: ./build.sh [--install | --dmg]
#   (none)     build build/Unreads.app
#   --install  also copy it to /Applications and launch it
#   --dmg      also package it as build/Unreads.dmg
#
# To share the .dmg with other people, sign and notarize it:
#   SIGN_ID="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=name ./build.sh --dmg
# NOTARY_PROFILE is a profile saved with: xcrun notarytool store-credentials
set -euo pipefail
cd "$(dirname "$0")"

mode="${1:-}"
case "$mode" in
  ""|--install|--dmg) ;;
  *) echo "Usage: ./build.sh [--install | --dmg]" >&2; exit 1 ;;
esac

version=$(cat VERSION)
swift build -c release --product Unreads
app=build/Unreads.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Unreads" "$app/Contents/MacOS/"
strip -Sx "$app/Contents/MacOS/Unreads"
cp Resources/*.svg Resources/AppIcon.icns LICENSE LICENSE-* "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Unreads</string>
  <key>CFBundleExecutable</key><string>Unreads</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>io.github.probablyian.unreads</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
# Light and dark versions of the app icon. Without them, macOS uses AppIcon.icns.
icons="$PWD/build/icons"
rm -rf "$icons"
mkdir -p "$icons"
if xcrun actool "$PWD/Artwork/AppIcon.icon" --compile "$icons" --app-icon AppIcon \
     --platform macosx --minimum-deployment-target 13.0 \
     --output-partial-info-plist "$icons/partial.plist" \
     --output-format human-readable-text --errors --warnings &&
   [[ -f "$icons/Assets.car" ]]; then
  cp "$icons/Assets.car" "$app/Contents/Resources/"
else
  echo "Note: could not build the light/dark icon, using the fixed one"
fi

if [[ -n "${SIGN_ID:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$app"
else
  codesign --force --sign - "$app"
fi
echo "Built $app"

if [[ "$mode" == "--install" ]]; then
  pkill -x Unreads || true
  rm -rf /Applications/Unreads.app
  cp -R "$app" /Applications/
  open /Applications/Unreads.app
fi

if [[ "$mode" == "--dmg" ]]; then
  dmg=build/Unreads.dmg
  work=$(cd "$(mktemp -d)" && pwd -P) # real path, so it matches the mount table
  volume="$work/volume"
  trap 'diskutil unmount force "$volume" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
  mkdir "$work/files"
  cp -R "$app" "$work/files/"
  ln -s /Applications "$work/files/Applications"
  cp Resources/AppIcon.icns "$work/files/.VolumeIcon.icns"

  # The disk's "has a custom icon" flag can only be set while it is mounted writable.
  set_disk_icon() {
    xattr -wx com.apple.FinderInfo \
      0000000000000000040000000000000000000000000000000000000000000000 "$volume" \
      || echo "Note: could not set the disk icon"
  }
  eject_disk() { diskutil eject "$volume" >/dev/null || { sleep 2; diskutil eject "$volume" >/dev/null; }; }

  with_diskutil() {
    mkdir -p "$volume" &&
      diskutil image create from --format RAW --volumeName Unreads "$work/files" "$work/new.dmg" &&
      diskutil image attach --nobrowse --mountPoint "$volume" "$work/new.dmg" >/dev/null &&
      set_disk_icon && eject_disk && rm -f "$dmg" &&
      diskutil image create from --format UDZO "$work/new.dmg" "$dmg"
  }

  # For macOS versions whose diskutil can't do this. Deprecated in macOS 27.
  with_hdiutil() {
    mkdir -p "$volume" &&
      hdiutil create -quiet -volname Unreads -srcfolder "$work/files" -format UDRW "$work/old.dmg" &&
      hdiutil attach -quiet -nobrowse -mountpoint "$volume" "$work/old.dmg" &&
      set_disk_icon && eject_disk &&
      hdiutil convert -quiet "$work/old.dmg" -ov -format UDZO -o "$dmg"
  }

  if with_diskutil; then
    echo "Disk image made with diskutil"
  else
    echo "diskutil could not make the image, trying hdiutil"
    diskutil unmount force "$volume" >/dev/null 2>&1 || true
    with_hdiutil
    echo "Disk image made with hdiutil"
  fi

  if [[ -n "${SIGN_ID:-}" ]]; then codesign --timestamp --sign "$SIGN_ID" "$dmg"; fi
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
  fi
  # Icon for the .dmg file itself. Finder metadata, so it is lost when the file is downloaded.
  osascript -l JavaScript - "$PWD/Resources/AppIcon.icns" "$PWD/$dmg" >/dev/null <<'JXA' || echo "Note: could not set the .dmg file icon"
ObjC.import("AppKit")
function run([icon, file]) {
  const image = $.NSImage.alloc.initWithContentsOfFile(icon)
  if (!$.NSWorkspace.sharedWorkspace.setIconForFileOptions(image, file, 0)) throw new Error("setIcon failed")
}
JXA
  echo "Built $dmg"
fi
