#!/bin/bash
set -euo pipefail

project_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${project_root}"

./scripts/build.sh Release
source_app="${project_root}/.build/xcode/Build/Products/Release/dotChat.app"
if [[ ! -d "${source_app}" ]]; then
  printf 'Release app was not produced: %s\n' "${source_app}" >&2
  exit 1
fi

./scripts/verify-icon.sh "${source_app}"

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${source_app}/Contents/Info.plist")"
if [[ ! "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.-]+)?$ ]]; then
  printf 'Unexpected app version: %s\n' "${version}" >&2
  exit 1
fi

output_dir="${project_root}/artifacts"
staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/dotchat-package.XXXXXX")"
trap 'rm -rf -- "${staging_dir}"' EXIT
mkdir -p "${output_dir}"
ditto "${source_app}" "${staging_dir}/dotChat.app"

# Apple Silicon needs a valid code signature. An ad-hoc signature is local
# integrity protection; it is not Developer ID signing or notarization.
codesign --force --deep --sign - --timestamp=none "${staging_dir}/dotChat.app"
codesign --verify --deep --strict "${staging_dir}/dotChat.app"

# Incremental builds can retain the original app directory timestamp across
# releases. Give the Dock a new modification date when the archive is installed.
touch "${staging_dir}/dotChat.app"

archive_name="dotChat-${version}-macOS-arm64.zip"
archive_path="${output_dir}/${archive_name}"
ditto -c -k --sequesterRsrc --keepParent "${staging_dir}/dotChat.app" "${archive_path}"
(
  cd "${output_dir}"
  shasum -a 256 "${archive_name}" > "${archive_name}.sha256"
)
printf 'Packaged %s\nChecksum %s.sha256\n' "${archive_path}" "${archive_path}"

# Local development builds can still be packaged on machines without signing material.
signature="${archive_path}.sig"
if [[ -f "${HOME}/Library/Application Support/dotChat Release Signing/ed25519.key" ]]; then
  ./scripts/sign-update.swift "$archive_path" App/Resources/update-public-key.txt
  printf 'Update signature %s\n' "$signature"
else
  rm -f "$signature"
  printf 'Local package only. The update signing key is not installed on this machine.\n'
fi
