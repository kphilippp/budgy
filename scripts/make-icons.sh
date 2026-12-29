#!/bin/zsh
# Draws every Home Screen icon from the list in ColorStyle.swift: normal, dark and tinted, 1024 x 1024, no transparency.
set -e
cd "${0:h}/.."
tool=$(mktemp -d)
swiftc scripts/make-icons/main.swift budgy/Views/Components/ColorStyle.swift -o $tool/icons
$tool/icons budgy/Assets.xcassets
rm -r $tool
