#!/bin/zsh
set -eu
cd "${0:A:h}"
app="build/Pocket Framing.app"
mkdir -p "$app/Contents/MacOS"
usb_prefix=$(brew --prefix libusb)
clang -fobjc-arc -Wall -Werror -O2 -mmacosx-version-min=26.0 \
  -I"$usb_prefix/include/libusb-1.0" Camera.m FramingMonitor.m Main.m \
  "$usb_prefix/lib/libusb-1.0.a" -framework Cocoa -framework IOKit -framework Security \
  -o "$app/Contents/MacOS/PocketFraming"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
