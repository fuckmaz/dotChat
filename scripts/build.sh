#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
xcodegen generate
xcodebuild -project dotChat.xcodeproj -scheme dotChat -configuration "${1:-Debug}" -derivedDataPath .build/xcode CODE_SIGNING_ALLOWED=NO build
