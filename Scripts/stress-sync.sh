#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
if ! xcrun --find xcodebuild >/dev/null 2>&1; then
    echo "Select a full Xcode installation or set DEVELOPER_DIR to its Contents/Developer directory." >&2
    exit 1
fi

core=Lootrack/Core
currency_table="$core/Currency/ISOCurrencyMinorUnits.generated.swift"
if [[ ! -f "$currency_table" ]]; then
    echo "Generate $currency_table with Scripts/generate-currency-minor-units.py before running the sync tests." >&2
    exit 1
fi

build_dir="$(mktemp -d "${TMPDIR:-/tmp}/lootrack-sync.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT

xcrun swiftc -O -swift-version 5 -default-isolation MainActor \
    -enable-upcoming-feature NonisolatedNonsendingByDefault \
    -enable-upcoming-feature MemberImportVisibility \
    -module-cache-path "$build_dir/module-cache" \
    -o "$build_dir/stress-sync" \
    "$core"/Currency/*.swift \
    "$core"/LocalPersistance/{Models,Queries,Services}/*.swift \
    "$core/Logging/AppLogger.swift" \
    "$core"/Sync/{ConflictResolution,LocalSyncStore,SyncEngine,SyncReconciler}.swift \
    "$core"/Sync/Mutation/*.swift \
    "$core/Sync/Remote/SyncProvider.swift" \
    "$core/Sync/Remote/GoogleSheets/GoogleSheetsClient.swift" \
    Tests/SyncStress/*.swift

"$build_dir/stress-sync"
