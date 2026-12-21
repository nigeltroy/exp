#!/bin/zsh
# The check every change goes through before it is installed on a phone:
#   1. build and run the unit tests (ExpTests)
#   2. run the UI tests (ExpUITests), which check layout such as where popups appear
#   3. export every screenshot the UI tests took, for a person to look over
# Usage: scripts/check.sh [simulator name]   (default: iPhone 18 Pro)
set -euo pipefail
cd "$(dirname "$0")/.."
SIM="${1:-iPhone 18 Pro}"
OUT="${CHECK_OUT:-build/check}"
rm -rf "$OUT" && mkdir -p "$OUT/screenshots"

xcodebuild test \
  -project Exp.xcodeproj -scheme Exp \
  -destination "platform=iOS Simulator,name=$SIM" \
  -derivedDataPath "${CHECK_DD:-build/dd}" \
  -resultBundlePath "$OUT/results.xcresult" \
  -parallel-testing-enabled NO \
  -quiet || STATUS=$?

xcrun xcresulttool export attachments \
  --path "$OUT/results.xcresult" --output-path "$OUT/screenshots" >/dev/null 2>&1 || true
# Keep only the screenshots the tests named, under their names.
/usr/bin/python3 - "$OUT/screenshots" <<'PY'
import json, os, re, sys
d = sys.argv[1]
for test in json.load(open(os.path.join(d, "manifest.json"))):
    for a in test["attachments"]:
        src = os.path.join(d, a["exportedFileName"])
        name = re.sub(r"_\d+_[0-9A-F-]{36}", "", a["suggestedHumanReadableName"])
        if name.endswith(".png") and not name.startswith(("Screenshot", "App UI", "Debug")):
            os.rename(src, os.path.join(d, name.replace("–", "-")))
        elif os.path.exists(src):
            os.remove(src)
os.remove(os.path.join(d, "manifest.json"))
PY

echo "Results:     $OUT/results.xcresult"
echo "Screenshots: $OUT/screenshots"
exit ${STATUS:-0}
