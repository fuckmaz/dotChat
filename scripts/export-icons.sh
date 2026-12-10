#!/bin/bash
set -euo pipefail

# Export the editable Icon Composer source using the renderer bundled with Xcode.
# `xcrun ictool` is the compiler shim; this is Icon Composer's image exporter.
project_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
developer_dir="$(xcode-select -p)"
xcode_contents="${developer_dir%/Developer}"
icon_tool="${xcode_contents}/Applications/Icon Composer.app/Contents/Executables/ictool"
icon_source="${project_root}/App/Resources/dotChatIcon.icon"
output_dir="${project_root}/assets/icons"

if [[ ! -x "${icon_tool}" ]]; then
  printf 'Icon Composer exporter not found in the selected Xcode: %s\n' "${icon_tool}" >&2
  exit 1
fi

mkdir -p "${output_dir}"
for appearance in Default Dark Monochrome; do
  case "${appearance}" in
    Default) filename="dotChat-default.png"; rendition="Default" ;;
    Dark) filename="dotChat-dark.png"; rendition="Dark" ;;
    # The authored dark icon is monochrome. System tinted renditions follow
    # the user's tint color, so export the neutral design using Dark instead.
    Monochrome) filename="dotChat-monochrome.png"; rendition="Dark" ;;
  esac
  "${icon_tool}" "${icon_source}" --export-image \
    --output-file "${output_dir}/${filename}" \
    --platform macOS --rendition "${rendition}" \
    --width 1024 --height 1024 --scale 1 --design-generation 27
done

printf 'Exported default, dark, and monochrome icons to %s\n' "${output_dir}"
