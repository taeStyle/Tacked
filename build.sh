#!/bin/zsh
# build/Tacked.app 을 만든다.
set -e
cd "${0:A:h}"
source ./sign.sh
NAME=$(/usr/libexec/PlistBuddy -c "Print CFBundleName" Info.plist)
A="build/$NAME.app"
rm -rf "$A"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp Info.plist "$A/Contents/"
swiftc -O -swift-version 5 -suppress-warnings -target arm64-apple-macosx15.0 -parse-as-library \
  Lang.swift Shortcut.swift Capture.swift Editor.swift Pin.swift Record.swift App.swift -o "$A/Contents/MacOS/$NAME"
sign_args
codesign --force $SIGN "$A"
echo "built $A"
