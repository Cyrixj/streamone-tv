#!/usr/bin/env bash
set -euo pipefail

export_root="${1:?Specify a directory for the tvOS runtime export}"

for attempt in 1 2 3; do
    export_path="$export_root/attempt-$attempt"
    mkdir -p "$export_path"
    if ! xcodebuild -downloadPlatform tvOS -exportPath "$export_path"; then
        echo "::warning::The tvOS runtime download command returned an error on attempt $attempt."
    fi

    # Xcode can export the complete bundle and still return an error when a
    # subsequent CoreSimulator connection fails. Import verifies the export.
    runtime_bundle="$(find "$export_path" -maxdepth 1 -name '*.exportedBundle' -print -quit)"
    if [[ -n "$runtime_bundle" ]] && xcodebuild -importPlatform "$runtime_bundle"; then
        xcrun simctl list runtimes
        exit 0
    fi

    if [[ "$attempt" -lt 3 ]]; then
        sleep "$((attempt * 5))"
    fi
done

echo '::error::Xcode could not download and import an available tvOS Simulator runtime.'
exit 1
