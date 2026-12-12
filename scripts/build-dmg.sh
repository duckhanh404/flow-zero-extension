#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="2.0.0"
APP_NAME="FlowZero"
APP_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
FINAL_DMG="$ROOT_DIR/dist/${APP_NAME}-${VERSION}.dmg"

"$ROOT_DIR/scripts/build-app.sh"

WORK_DIR="$(mktemp -d)"
STAGE_DIR="$WORK_DIR/stage"
RW_DMG="$WORK_DIR/${APP_NAME}-rw.dmg"
MOUNT_DIR=""

cleanup() {
  if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then
    hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$STAGE_DIR"
ditto "$APP_DIR" "$STAGE_DIR/${APP_NAME}.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$FINAL_DMG"
echo "Creating read-write DMG..."
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE_DIR" -ov -format UDRW "$RW_DMG" >/dev/null

echo "Configuring DMG layout & volume icon..."
ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DIR="$(echo "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"

if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then
  if [ -f "$APP_DIR/Contents/Resources/AppIcon.icns" ]; then
    cp "$APP_DIR/Contents/Resources/AppIcon.icns" "$MOUNT_DIR/.VolumeIcon.icns"
    if command -v SetFile >/dev/null 2>&1; then
      SetFile -c icnC "$MOUNT_DIR/.VolumeIcon.icns" || true
      SetFile -a C "$MOUNT_DIR" || true
    fi
  fi

  VOL_NAME="$(basename "$MOUNT_DIR")"
  osascript >/dev/null 2>&1 <<EOF || true
tell application "Finder"
    tell disk "$VOL_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 760, 480}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 104
        set position of item "${APP_NAME}.app" of container window to {155, 165}
        set position of item "Applications" of container window to {405, 165}
        close
        open
        update without registering applications
        delay 1
    end tell
end tell
EOF

  sync
  hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet
  MOUNT_DIR=""
fi

echo "Compressing final DMG..."
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -ov -o "$FINAL_DMG" >/dev/null
hdiutil verify "$FINAL_DMG" >/dev/null

echo "Created installer: $FINAL_DMG"
ls -lh "$FINAL_DMG"
