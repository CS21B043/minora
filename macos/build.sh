#!/bin/sh
# Builds "Open Multiple Tabs.app" (Apple silicon) from opentabs.s.
# Needs only the Xcode command line tools (xcode-select --install):
# clang is used as the assembler and linker driver; there is no C code.
set -eu
cd "$(dirname "$0")"

APP="build/Open Multiple Tabs.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

clang -arch arm64 -mmacosx-version-min=11.0 \
  -Wl,-x -Wl,-dead_strip \
  -o "$APP/Contents/MacOS/OpenTabs" opentabs.s \
  -framework AppKit -lobjc
strip -x "$APP/Contents/MacOS/OpenTabs"
cp Info.plist "$APP/Contents/"
cp ../assets/OpenTabs.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"      # ad-hoc signature (required on Apple silicon)

ls -l "$APP/Contents/MacOS/OpenTabs"
echo "Built $APP"
