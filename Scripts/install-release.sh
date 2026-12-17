#!/bin/bash
set -euo pipefail

state="${LOOTRACK_DEPLOY_STATE:-$HOME/.lootrack-deploy}"
device="${LOOTRACK_DEVICE_ID:?Set LOOTRACK_DEVICE_ID to the CoreDevice identifier of the paired iPhone.}"
repository=espositoalessandro/Lootrack-swift
bundle_id=com.alessandroesposito.Lootrack
active_release="$state/release-current"
deployed_profile="$state/deployed.mobileprovision"

if [[ "${LOOTRACK_DEPLOY_LOCK_HELD:-}" != 1 ]]; then
    exec /usr/bin/lockf -k -t 5 "$state/deployment.lock" \
        /usr/bin/env LOOTRACK_DEPLOY_LOCK_HELD=1 /bin/bash "$0"
fi

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

profile_field() {
    security cms -D -i "$1" | plutil -extract "$2" raw -o - -
}

scratch="$(mktemp -d "$state/release.XXXXXX")"
keep_release=false
cleanup() {
    if [[ "$keep_release" != true ]]; then
        rm -rf "$scratch"
    fi
}
trap cleanup EXIT

response="$scratch/actions.json"
http_status="$(curl --silent --show-error --connect-timeout 10 --max-time 25 \
    --output "$response" --write-out '%{http_code}' \
    "https://api.github.com/repos/$repository/actions/workflows/release.yml/runs?branch=release&event=push&per_page=1")"
case "$http_status" in
    200) ;;
    404) exit 0 ;; # The first release push has yet to register the workflow.
    *) log "Could not read the GitHub release build status (HTTP $http_status)."; exit 1 ;;
esac

if [[ "$(plutil -extract workflow_runs.0.conclusion raw -o - "$response" 2>/dev/null || true)" != success ]]; then
    exit 0
fi

run_number="$(plutil -extract workflow_runs.0.run_number raw -o - "$response")"
commit="$(plutil -extract workflow_runs.0.head_sha raw -o - "$response")"
[[ "$run_number" =~ ^[1-9][0-9]*$ && "$commit" =~ ^[0-9a-f]{40}$ ]]

previous_run=0
previous_build=0
if [[ -d "$active_release" ]]; then
    previous_run="$(cat "$active_release/run-number")"
    previous_build="$(cat "$active_release/build-number")"
fi
if (( run_number <= previous_run )); then
    exit 0
fi

source="$scratch/source"
git clone --quiet --single-branch --branch release --depth 1 "https://github.com/$repository.git" "$source"
if [[ "$(git -C "$source" rev-parse HEAD)" != "$commit" ]]; then
    exit 0 # Wait for the new release tip's own build check.
fi

device_apps="$scratch/device-apps.json"
xcrun devicectl device info apps --device "$device" --timeout 20 \
    --filter "bundleIdentifier == \"$bundle_id\"" --json-output "$device_apps" >/dev/null
installed_build="$(plutil -extract result.apps.0.bundleVersion raw -o - "$device_apps" 2>/dev/null || true)"
installed_build="${installed_build:-0}"
if [[ ! "$installed_build" =~ ^[0-9]+$ ]]; then
    log "Cannot increment the installed build number $installed_build."
    exit 1
fi

build_number=$((180 + run_number))
if (( build_number <= previous_build )); then
    build_number=$((previous_build + 1))
fi
if (( build_number <= 10#$installed_build )); then
    build_number=$((10#$installed_build + 1))
fi

/bin/bash "$source/Scripts/prepare-currency-table.sh"
build_dir="$state/release-build"
log "Building release ${commit:0:7} as build $build_number."
xcodebuild \
    -project "$source/Lootrack.xcodeproj" \
    -scheme Lootrack \
    -configuration Debug \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$build_dir" \
    -hideShellScriptEnvironment \
    -allowProvisioningUpdates \
    CURRENT_PROJECT_VERSION="$build_number" \
    build

app="$build_dir/Build/Products/Debug-iphoneos/Lootrack.app"
profile="$app/embedded.mobileprovision"
test "$(plutil -extract CFBundleVersion raw -o - "$app/Info.plist")" = "$build_number"
identity="$(profile_field "$deployed_profile" Entitlements.application-identifier)"
test -n "$identity"
test "$(profile_field "$profile" Entitlements.application-identifier)" = "$identity"
previous_expiry="$(profile_field "$deployed_profile" ExpirationDate)"
expiry="$(profile_field "$profile" ExpirationDate)"
if [[ "$expiry" < "$previous_expiry" ]] || \
    (( $(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$expiry" +%s) <= $(date +%s) )); then
    log "Release build has an older or expired provisioning profile."
    exit 1
fi

printf '%s\n' "$run_number" > "$scratch/run-number"
printf '%s\n' "$build_number" > "$scratch/build-number"
cp "$profile" "$scratch/deployed.mobileprovision"
ln -s "$scratch" "$scratch/current"

xcrun devicectl device install app --device "$device" --timeout 60 "$app"

# Daily renewal uses this snapshot and build number until another release succeeds.
mv -fh "$scratch/current" "$active_release"
keep_release=true
cp "$scratch/deployed.mobileprovision" "$state/deployed.mobileprovision.tmp"
mv "$state/deployed.mobileprovision.tmp" "$deployed_profile"
rm -f "$state/pending.mobileprovision"
log "Installed Lootrack build $build_number. Provisioning expires $expiry."
