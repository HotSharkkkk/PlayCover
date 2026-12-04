#!/bin/bash
# Build the patched dependency in Xcode's derived files, leaving development checkouts alone.
set -euo pipefail

project_root=$(cd "$(dirname "$0")/.." && pwd -P)
mkdir -p "${1:?Expected a directory for the patched PlayTools XCFramework}"
output_dir=$(cd "$1" && pwd -P)
stage=$(mktemp -d "$output_dir/.build-playtools.XXXXXX")
trap 'rm -rf "$stage"' EXIT

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin"
cp "$project_root/Cartfile" "$project_root/Cartfile.resolved" "$stage/"
cd "$stage"
carthage checkout

# Carthage exports a working tree without a .git directory.
GIT_CEILING_DIRECTORIES="$stage" git -C Carthage/Checkouts/PlayTools apply \
    "$project_root/patches/playtools-unity-keyboard.patch"

# Keep the parent Xcode target's SDK and configuration out of the nested build.
env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" \
    DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}" \
    carthage build --no-use-binaries --use-xcframeworks --derived-data "$stage/DerivedData"

framework=PlayTools.xcframework
test -f "Carthage/Build/$framework/ios-arm64/PlayTools.framework/PlayTools"
rm -rf "$output_dir/$framework"
mv "Carthage/Build/$framework" "$output_dir/$framework"
