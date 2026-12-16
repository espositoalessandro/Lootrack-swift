#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/lootrack-provisioning.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT

xcrun swiftc -swift-version 5 -default-isolation MainActor \
    -enable-upcoming-feature NonisolatedNonsendingByDefault \
    -enable-upcoming-feature MemberImportVisibility \
    -D PROVISIONING_TESTS -module-cache-path "$build_dir/module-cache" \
    -o "$build_dir/test-provisioning" \
    Lootrack/Core/Provisioning/*.swift Tests/Provisioning/*.swift

"$build_dir/test-provisioning" "$@"
