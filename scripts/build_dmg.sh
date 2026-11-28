#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd "${script_dir}/.." && pwd)"
cd "$project_dir"

source "${script_dir}/config.sh"

app_name="${APP_NAME}"
app_display_name="${APP_DISPLAY_NAME:-$app_name}"
build_dir="build"
app_dir="${build_dir}/${app_display_name}.app"

# Build release app bundle for RELEASE_ARCHS (default: arm64 x86_64).
ARCHS="${RELEASE_ARCHS:-arm64 x86_64}" "${script_dir}/build.sh"

dmg_name="${app_name}-${VERSION}.dmg"
dmg_path="${build_dir}/${dmg_name}"
rw_dmg="${build_dir}/${app_name}-${VERSION}-rw.dmg"
stage_dir="$(mktemp -d "${TMPDIR:-/tmp}/${app_name}_dmg.XXXXXX")"
mount_point=""

cleanup() {
    if [[ -n "$mount_point" && -d "$mount_point" ]]; then
        hdiutil detach "$mount_point" -quiet 2>/dev/null || hdiutil detach "$mount_point" -force -quiet 2>/dev/null || true
    fi
    rm -rf "$stage_dir" "$rw_dmg"
}
trap cleanup EXIT

rm -f "$dmg_path" "$rw_dmg"

printf '%s\n' "Staging ${dmg_name}..."
cp -R "$app_dir" "${stage_dir}/${app_display_name}.app"
ln -s /Applications "${stage_dir}/Applications"

bg_file=""
if [[ -f "Resources/dmg_background.png" ]]; then
    mkdir -p "${stage_dir}/.background"
    if [[ -f "Resources/dmg_background@2x.png" ]] && command -v tiffutil >/dev/null 2>&1; then
        tiffutil -cathidpicheck "Resources/dmg_background.png" "Resources/dmg_background@2x.png" \
            -out "${stage_dir}/.background/background.tiff" >/dev/null 2>&1
        bg_file="background.tiff"
    else
        cp "Resources/dmg_background.png" "${stage_dir}/.background/background.png"
        bg_file="background.png"
    fi
fi

if [[ -f "${app_dir}/Contents/Resources/AppIcon.icns" ]]; then
    cp "${app_dir}/Contents/Resources/AppIcon.icns" "${stage_dir}/.VolumeIcon.icns"
fi

# Calculate image size with headroom for HFS+ metadata and .DS_Store.
stage_kb="$(du -sk "$stage_dir" | awk '{print $1}')"
dmg_mb=$(((stage_kb + 20480) / 1024))
[[ "$dmg_mb" -lt 32 ]] && dmg_mb=32

printf '%s\n' "Creating read-write disk image (${dmg_mb} MB)..."
hdiutil create \
    -srcfolder "$stage_dir" \
    -volname "$app_display_name" \
    -fs HFS+ \
    -fsargs "-c c=64,a=16,e=16" \
    -format UDRW \
    -size "${dmg_mb}m" \
    "$rw_dmg" >/dev/null

attach_output="$(hdiutil attach -readwrite -noverify -noautoopen "$rw_dmg")"
mount_point="$(printf '%s\n' "$attach_output" | awk '/\/Volumes\// {sub(/^.*\/Volumes\//, "/Volumes/"); print; exit}')"

if [[ -n "$mount_point" && -d "$mount_point" ]]; then
    if [[ -f "${mount_point}/.VolumeIcon.icns" ]] && command -v SetFile >/dev/null 2>&1; then
        SetFile -c icnC "${mount_point}/.VolumeIcon.icns" 2>/dev/null || true
        SetFile -a C "$mount_point" 2>/dev/null || true
    fi

    if [[ -n "$bg_file" ]]; then
        printf '%s\n' "Applying Finder DMG layout..."
        disk_name="$(basename "$mount_point")"
        osascript <<EOF >/dev/null 2>&1 || printf '%s\n' "Warning: Finder layout styling skipped." >&2
tell application "Finder"
    tell disk "${disk_name}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 860, 520}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 96
        set text size of viewOptions to 12
        set background picture of viewOptions to file ".background:${bg_file}"
        set position of item "${app_display_name}.app" of container window to {180, 196}
        set position of item "Applications" of container window to {480, 196}
        close
        open
        update without registering applications
        delay 1
        close
    end tell
end tell
EOF
    fi

    sync
    hdiutil detach "$mount_point" -quiet || hdiutil detach "$mount_point" -force -quiet
    mount_point=""
fi

printf '%s\n' "Compressing ${dmg_name}..."
hdiutil convert "$rw_dmg" -format UDZO -imagekey zlib-level=9 -o "$dmg_path" >/dev/null
rm -f "$rw_dmg"

printf '%s\n' "✅ DMG complete:"
printf '%s\n' "   - ${dmg_path}"
