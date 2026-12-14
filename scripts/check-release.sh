#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 || -n "${GITHUB_ACTIONS:-}" ]]; then
  echo 'Run release verification locally on the Apple Silicon signing Mac.' >&2
  exit 1
fi

./scripts/test.sh
./scripts/package.sh
version="$(plutil -extract CFBundleShortVersionString raw .build/xcode/Build/Products/Release/dotChat.app/Contents/Info.plist)"
archive="dotChat-${version}-macOS-arm64.zip"
(cd artifacts && shasum -a 256 -c "$archive.sha256")
if [[ ! -s "artifacts/$archive.sig" ]]; then
  echo 'Missing release signature. Check the signing key on this Mac.' >&2
  exit 1
fi
export TEST_RUNNER_DOTCHAT_FIXTURE_VERSION="$version"
export TEST_RUNNER_DOTCHAT_SIGNED_FIXTURE="$PWD/artifacts/$archive"
./scripts/test-native.sh
