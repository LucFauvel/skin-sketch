#!/bin/sh
# Generates SkinSketch.xcodeproj with a pinned, prebuilt XcodeGen.
# Homebrew has no Intel binary for it and spends 10 to 30 minutes compiling one.
set -eu
version=2.49.1
sha256=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
dir="${RUNNER_TEMP:-/tmp}/xcodegen-$version"
if [ ! -x "$dir/xcodegen/bin/xcodegen" ]; then
  mkdir -p "$dir"
  curl -fsSL --retry 3 -o "$dir/xcodegen.zip" \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
  echo "$sha256  $dir/xcodegen.zip" | shasum -a 256 -c -
  unzip -qo "$dir/xcodegen.zip" -d "$dir"
fi
"$dir/xcodegen/bin/xcodegen"
