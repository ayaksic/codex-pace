#!/bin/zsh

set -euo pipefail

project_dir="${0:A:h:h}"
python3 "$project_dir/Scripts/sync-version.py" --check
app_bundle="$project_dir/dist/Codex Pace.app"
contents_dir="$app_bundle/Contents"
macos_dir="$contents_dir/MacOS"
resources_dir="$contents_dir/Resources"
cli_dir="$project_dir/dist/bin"
build_configuration="${CONFIGURATION:-release}"
build_dir="$project_dir/.build/$build_configuration"
source_revision="$(git -C "$project_dir" rev-parse HEAD 2>/dev/null || true)"
build_number="$(git -C "$project_dir" rev-list --count HEAD 2>/dev/null || true)"
source_state="clean"

if [[ -z "$source_revision" || -z "$build_number" ]]; then
    source_revision="unknown"
    build_number="1"
    source_state="unknown"
elif [[ -n "$(git -C "$project_dir" status --porcelain --untracked-files=normal)" ]]; then
    source_state="modified"
fi

# Finder-launched updates and terminal builds share this checkout's preference.
if [[ "$source_state" == unknown ]]; then
    signing_identity="-"
elif signing_identity="$(git -C "$project_dir" config --local --get codexpace.signingIdentity)"; then
    if ! [[ "$signing_identity" =~ '^[[:xdigit:]]{40}$' ]]; then
        echo "Set codexpace.signingIdentity to the certificate fingerprint from security find-identity -v -p codesigning." >&2
        exit 1
    fi
elif [[ $? == 1 ]]; then
    signing_identity="-"
else
    echo "Could not read the checkout's signing preference." >&2
    exit 1
fi

swift build --package-path "$project_dir" --configuration "$build_configuration" --product CodexPaceMenu
swift build --package-path "$project_dir" --configuration "$build_configuration" --product codex-pace

case "$app_bundle" in
    "$project_dir/dist/"*) ;;
    *)
        echo "Refusing to replace an unexpected app path: $app_bundle" >&2
        exit 1
        ;;
esac

rm -rf "$app_bundle"
mkdir -p "$macos_dir" "$resources_dir" "$cli_dir"
cp "$build_dir/CodexPaceMenu" "$macos_dir/Codex Pace"
cp "$build_dir/codex-pace" "$cli_dir/codex-pace"
cp "$project_dir/Scripts/prepare-update.sh" "$resources_dir/"
cp "$project_dir/Resources/Info.plist" "$contents_dir/Info.plist"
# SwiftPM resources (including locally supplied licensed fonts) travel with the app.
cp -R "$build_dir/CodexPace_CodexPaceUI.bundle" "$resources_dir/"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$contents_dir/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CodexPaceSourceRevision $source_revision" "$contents_dir/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CodexPaceSourceState $source_state" "$contents_dir/Info.plist"
swift "$project_dir/Scripts/generate-icon.swift" \
    "$project_dir/Resources/AppIconSource.png" \
    "$resources_dir/AppIcon.icns"

sign_args=()
icloud_profile="$(git -C "$project_dir" config --local --path --get codexpace.iCloudProfile || true)"
entitlements_file="$(mktemp "$project_dir/.build/pace-entitlements.XXXXXX")"
trap '/bin/rm -f "$entitlements_file"' EXIT
python3 "$project_dir/Scripts/prepare-icloud-signing.py" "$contents_dir" "$entitlements_file" "$signing_identity" "$icloud_profile"
if [[ -s "$entitlements_file" ]]; then
    sign_args=(--entitlements "$entitlements_file" --generate-entitlement-der)
fi
/usr/bin/codesign --force --sign "$signing_identity" "${sign_args[@]}" "$app_bundle"
codesign --verify --deep --strict "$app_bundle"

echo "$app_bundle"
echo "$cli_dir/codex-pace"
