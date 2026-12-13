#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

xcodebuild -version
xcrun swift-format lint --strict --recursive "Japanese Shadowing"

device=${SIMULATOR_UDID:-$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime, candidates in devices.items():
    if runtime.endswith(".iOS-26-4"):
        for device in candidates:
            if "iPhone" in device["deviceTypeIdentifier"]:
                print(device["udid"])
                sys.exit(0)
sys.exit("Install an iOS 26.4 iPhone simulator or set SIMULATOR_UDID.")
')}
project=(-project "Japanese Shadowing/Japanese Shadowing.xcodeproj" -scheme "Japanese Shadowing")
xcodebuild "${project[@]}" -configuration Debug -destination "platform=iOS Simulator,id=$device" \
    -parallel-testing-enabled NO clean test
xcodebuild "${project[@]}" -configuration Release -destination 'generic/platform=iOS Simulator' build
