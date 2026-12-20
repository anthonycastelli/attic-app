#!/bin/bash
# Makes Attic's Mac disk image: a window with the app on the left, an arrow, and a link to
# Applications on the right, over Attic's own background. Signs it, and with --notarize has
# Apple notarize it and staples the ticket. --upload attaches it to the version's GitHub
# release, where the app's Update button finds it.
#
#   Tools/dmg/make-dmg.sh [options] path/to/Attic.app
#
# The app should already be signed with Developer ID (Xcode: Product › Archive, then
# Distribute App › Direct Distribution). Arranging the window drives Finder, so the first
# run asks to let Terminal control Finder.

set -euo pipefail

usage() {
    cat <<'EOF'
usage: Tools/dmg/make-dmg.sh [options] path/to/Attic.app

  -o, --output DIR        Where to put the image (default: build/dmg)
  -s, --sign IDENTITY     Signing identity (default: the keychain's Developer ID Application)
      --no-sign           Leave the image unsigned
  -n, --notarize PROFILE  Notarize with this notarytool keychain profile, then staple
                          (make one with: xcrun notarytool store-credentials PROFILE)
  -u, --upload            Attach the image to the vX.Y.Z GitHub release of attic-app
  -h, --help              Show this
EOF
}

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
output="$repo/build/dmg"
identity=""
sign=1
profile=""
upload=0
app=""

while [ $# -gt 0 ]; do
    case "$1" in
        -o|--output) output=$2; shift 2 ;;
        -s|--sign) identity=$2; shift 2 ;;
        --no-sign) sign=0; shift ;;
        -n|--notarize) profile=$2; shift 2 ;;
        -u|--upload) upload=1; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "make-dmg: unknown option $1" >&2; usage >&2; exit 64 ;;
        *) app=$1; shift ;;
    esac
done

if [ -z "$app" ] || [ ! -d "$app" ]; then
    usage >&2
    exit 64
fi
app=$(cd "$(dirname "$app")" && pwd)/$(basename "$app")
if [ "$sign" = 0 ] && [ -n "$profile" ]; then
    echo "make-dmg: notarizing needs a signed image; drop --no-sign" >&2
    exit 64
fi

# The window's layout. background.swift draws for the same size and icon centers.
volume="Attic"
width=640
height=400
app_x=160
app_y=185
apps_x=480
apps_y=185
icon_size=112

info="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$info")
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$info")
app_name=$(basename "$app")
name="Attic-$version-mac.dmg"
mkdir -p "$output"
dmg="$output/$name"

echo "make-dmg: $app_name $version ($build)"

# The app's own signature: a disk image can't fix an app Gatekeeper refuses.
if ! codesign --verify --deep --strict "$app" 2>/dev/null; then
    echo "make-dmg: $app_name isn't validly signed" >&2
    exit 1
fi
authority=$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=//p' | head -1)
case "$authority" in
    "Developer ID Application:"*) ;;
    *) echo "make-dmg: warning: $app_name is signed by \"$authority\", not Developer ID; other Macs will refuse it" >&2 ;;
esac

if [ "$sign" = 1 ] && [ -z "$identity" ]; then
    identity=$(security find-identity -v -p codesigning \
        | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
    if [ -z "$identity" ]; then
        echo "make-dmg: no Developer ID Application identity in the keychain; pass --sign or --no-sign" >&2
        exit 1
    fi
fi

# A volume already mounted under the same name would get this one's layout, or the other
# way round.
if [ -e "/Volumes/$volume" ]; then
    echo "make-dmg: /Volumes/$volume is already mounted; eject it first" >&2
    exit 1
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/attic-dmg.XXXXXX")
device=""
cleanup() {
    if [ -n "$device" ]; then hdiutil detach "$device" -force -quiet || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

# What goes on the disk: the app, a link to Applications and the hidden background.
stage="$work/stage"
mkdir -p "$stage/.background"
ditto "$app" "$stage/$app_name"
ln -s /Applications "$stage/Applications"

echo "make-dmg: drawing the background"
swift "$here/background.swift" "$work/background.png" 1
swift "$here/background.swift" "$work/background@2x.png" 2
tiffutil -cathidpicheck "$work/background.png" "$work/background@2x.png" \
    -out "$stage/.background/background.tiff" 2>/dev/null

echo "make-dmg: laying out the window"
rw="$work/rw.dmg"
hdiutil create -quiet -srcfolder "$stage" -volname "$volume" -fs HFS+ \
    -fsargs "-c c=64,a=16,e=16" -format UDRW -size "$(( $(du -sm "$stage" | cut -f1) + 20 ))m" "$rw"
mount="/Volumes/$volume"
# Newer macOS warns that hdiutil attach is deprecated, and names partitions by GUID rather
# than Apple_HFS, so find the disk by where it mounted.
device=$(hdiutil attach -readwrite -noverify -noautoopen "$rw" 2>/dev/null \
    | awk -v mount="$mount" '$NF == mount { sub(/s[0-9]+$/, "", $1); print $1; exit }')
if [ -z "$device" ] || [ ! -d "$mount" ]; then
    echo "make-dmg: couldn't mount the image" >&2
    exit 1
fi

# Finder writes the window's look into the disk's .DS_Store. The bounds are the window's
# frame on screen, so its content is the background's size.
left=200
top=120
osascript >/dev/null <<EOF
tell application "Finder"
    tell disk "$volume"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set viewOptions to icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to $icon_size
        set text size of viewOptions to 13
        set shows item info of viewOptions to false
        set shows icon preview of viewOptions to true
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "$app_name" of container window to {$app_x, $app_y}
        set position of item "Applications" of container window to {$apps_x, $apps_y}
        update without registering applications
        close
        -- Reopening forgets a size set before the first close, so set it last.
        open
        set bounds of container window to {$left, $top, $((left + width)), $((top + height))}
        delay 2
        close
    end tell
end tell
EOF

# Wait for Finder to write .DS_Store before ejecting.
for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ -f "$mount/.DS_Store" ] && break
    sleep 1
done
if [ ! -f "$mount/.DS_Store" ]; then
    echo "make-dmg: Finder didn't save the window's layout (allow Terminal to control Finder in System Settings › Privacy & Security › Automation)" >&2
    exit 1
fi
rm -rf "$mount/.fseventsd" "$mount/.Trashes"
# The disk's icon in Finder: the app's own. It goes on last: hdiutil create leaves it out
# of -srcfolder, and laying out the window loses one added earlier.
icon="$app/Contents/Resources/AppIcon.icns"
if [ -f "$icon" ]; then
    cp "$icon" "$mount/.VolumeIcon.icns"
    SetFile -a C "$mount"
fi
chmod -Rf go-w "$mount" 2>/dev/null || true
sync
hdiutil detach "$device" -quiet
device=""

echo "make-dmg: compressing"
rm -f "$dmg"
hdiutil convert -quiet "$rw" -format ULFO -o "$dmg"

if [ "$sign" = 1 ]; then
    echo "make-dmg: signing as $identity"
    codesign --force --sign "$identity" --timestamp "$dmg"
    codesign --verify --strict "$dmg"
fi

if [ -n "$profile" ]; then
    echo "make-dmg: notarizing (this takes a few minutes)"
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature -v "$dmg"
fi

if [ "$upload" = 1 ]; then
    echo "make-dmg: attaching to v$version"
    gh release upload "v$version" "$dmg" -R anthonycastelli/attic-app --clobber
fi

echo "make-dmg: $dmg"
