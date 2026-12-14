#!/bin/bash
set -euo pipefail

app="${1:?Pass the built dotChat.app}"
plist="$app/Contents/Info.plist"
icon=dotChatMonochrome
resources="$app/Contents/Resources"
icons=("$resources"/*.icns)
if [[ "${#icons[@]}" -ne 1 || "${icons[0]}" != "$resources/$icon.icns" || ! -s "${icons[0]}" ||
      "$(plutil -extract CFBundleIconName raw "$plist")" != "$icon" ||
      "$(plutil -extract CFBundleIconFile raw "$plist")" != "$icon" ]]; then
    echo "Expected only $icon.icns in $app. Clean the build products before packaging." >&2
    exit 1
fi

source_json="$(dirname "$0")/../App/Resources/$icon.icon/icon.json"
for index in 0 1 2; do
    if [[ "$(plutil -extract "fill-specializations.$index.value.solid" raw "$source_json")" != "srgb:0.03529,0.03529,0.03529,1.00000" ]]; then
        echo "Every app icon appearance must use the near-black background." >&2
        exit 1
    fi
done
