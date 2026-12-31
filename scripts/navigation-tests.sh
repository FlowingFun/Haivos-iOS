#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
device=$1
shift
xcrun simctl ui "$device" appearance light
xcrun simctl terminate "$device" app.haivos.ios || true
result=$(mktemp -d "$PWD/build/NavigationChecks.XXXXXX")
status=0
xcodebuild -project Haivos.xcodeproj -scheme NavigationChecks -configuration Debug \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath build/DerivedData \
    -parallel-testing-enabled NO -resultBundlePath "$result/tests.xcresult" \
    COMPILER_INDEX_STORE_ENABLE=NO "$@" test || status=$?
# Keep the menu captures and diagnostics even if a later assertion failed.
if [[ -d "$result/tests.xcresult" ]]; then
    xcrun xcresulttool export attachments --path "$result/tests.xcresult" --output-path "$result/attachments"
    python3 - "$result/attachments" <<'PY'
import json, pathlib, shutil, sys
folder = pathlib.Path(sys.argv[1])
for case in json.loads((folder / "manifest.json").read_text()):
    for item in case["attachments"]:
        path = folder / item["exportedFileName"]
        if path.suffix.lower() in {".png", ".jpeg", ".jpg", ".heic"}:
            label = pathlib.Path(item["suggestedHumanReadableName"]).stem.split("_")[0]
            name = label if label.startswith("nav") and label.isalnum() else path.stem
            shutil.copyfile(path, pathlib.Path("build/screens") / (name + path.suffix))
PY
fi
container=$(xcrun simctl get_app_container "$device" app.haivos.ios data || true)
if [[ -n "$container" ]]; then
    for log in "$container"/Documents/action-*.txt; do
        if test -f "$log"; then cp "$log" build/screens/; echo "GESTURE $(basename "$log") $(cat "$log")"; rm -f "$log"; fi
    done
fi
if [[ -f build/screens/action-havi-tab-flash.txt ]]; then
    echo "::error::The workspace tab strip was hidden while presenting or dismissing Havi activity"
    exit 1
fi
exit "$status"
