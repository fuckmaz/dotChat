#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
xcrun swift test --package-path Packages/DotChatCore
