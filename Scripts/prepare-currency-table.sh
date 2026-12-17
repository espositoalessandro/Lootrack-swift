#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
output=Lootrack/Core/Currency/ISOCurrencyMinorUnits.generated.swift
if [[ -s "$output" ]]; then
    exit 0
fi

temporary_dir="$(mktemp -d)"
trap 'rm -rf "$temporary_dir"' EXIT

curl --fail --silent --show-error --location --retry 2 --max-time 60 \
    'https://www.six-group.com/dam/download/financial-information/data-center/iso-currrency/lists/list-one.xml' \
    --output "$temporary_dir/list-one.xml"
python3 Scripts/generate-currency-minor-units.py "$temporary_dir/list-one.xml" > "$temporary_dir/currency.swift"
mv "$temporary_dir/currency.swift" "$output"
