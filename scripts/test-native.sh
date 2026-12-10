#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"

# The hosted app detects XCTestConfigurationFilePath and uses synthetic data.
# No Codex installation or ChatGPT login is needed for these tests.
xcodegen generate
xcodebuild -project dotChat.xcodeproj -scheme dotChat -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode \
  CODE_SIGNING_ALLOWED=NO test "$@"
