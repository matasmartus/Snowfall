#!/bin/zsh
# Builds Snowfall.app, which runs from anywhere by double-clicking (Apple silicon, macOS 14 or later).
set -e
cd "${0:A:h}"
rm -rf build; mkdir -p build/icon.iconset
APP=build/Snowfall.app
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o $APP/Contents/MacOS/Snowfall
swiftc -swift-version 5 Tools/icon.swift -o build/icon && build/icon build/icon.iconset
iconutil -c icns build/icon.iconset -o $APP/Contents/Resources/AppIcon.icns
cat > $APP/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Snowfall</string>
<key>CFBundleDisplayName</key><string>Snowfall</string>
<key>CFBundleIdentifier</key><string>local.snowfall.app</string>
<key>CFBundleExecutable</key><string>Snowfall</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - $APP
codesign --verify --strict $APP
rm -rf build/icon Snowfall.app Snowfall-Mac.zip
cp -R $APP Snowfall.app
ditto -c -k --keepParent Snowfall.app Snowfall-Mac.zip      # for sending; unzips to the one app
echo "Built Snowfall.app and Snowfall-Mac.zip"
