#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"

configuration="${1:-release}"
swift build -c "$configuration"

bin_dir=$(swift build -c "$configuration" --show-bin-path)
app="$PWD/build/CSV Viewer.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp "$bin_dir/CSVViewer" "$app/Contents/MacOS/CSVViewer"
cp "Resources/Info.plist" "$app/Contents/Info.plist"
if [[ -f "Resources/AppIcon.icns" ]]; then
    cp "Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
fi

identity="${CSVVIEWER_SIGN_IDENTITY:--}"
sign_args=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then
    sign_args+=(--options runtime --timestamp)
fi
codesign "${sign_args[@]}" "$app" >/dev/null

print "Built $app"
