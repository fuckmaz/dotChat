#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
xcodegen generate
configuration="${1:-Debug}"
actions=(build)
# Xcode can copy retired icons from assetcatalog_output into a fresh bundle.
# Never reuse those intermediate files for a distributable build.
if [[ "$configuration" == Release ]]; then
    actions=(clean build)
fi
xcodebuild -project dotChat.xcodeproj -scheme dotChat -configuration "$configuration" \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode \
  CODE_SIGNING_ALLOWED=NO "${actions[@]}"
