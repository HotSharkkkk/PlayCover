#!/bin/sh
set -eu

# Build the test with the same Objective-C source compiled into PlayTools.
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
source_path=PlayTools/Controls/PTFakeTouch
if [ "$#" -eq 0 ]; then
    # The fork carries these two new PlayTools source files in its dependency patch.
    git init --quiet "$build_dir"
    git -C "$build_dir" apply --include="$source_path/PCUnityKeyboardAssertionHandler.*" \
        "$repo_root/patches/playtools-unity-keyboard.patch"
    source_dir="$build_dir/$source_path"
else
    source_dir="$1/$source_path"
fi
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror -framework Foundation \
    -I "$source_dir" "$source_dir/PCUnityKeyboardAssertionHandler.m" \
    "$repo_root/tests/unity-keyboard/main.m" -o "$build_dir/test"

# Class registration and thread-local assertion handlers must start fresh for each mode.
for mode in disabled early late; do
    "$build_dir/test" "$mode"
done
