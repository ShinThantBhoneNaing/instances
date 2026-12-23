#!/bin/bash
# Build ~/Applications/Instances.app (native window, no Chrome).
set -e
cd "$(dirname "$0")"
A="$HOME/Applications/Instances.app"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
swiftc -O -target arm64-apple-macos13 main.swift -o "$A/Contents/MacOS/Instances" \
  -framework Cocoa -framework WebKit
cp ../build/Instances.icns "$A/Contents/Resources/Instances.icns"
cat > "$A/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Instances</string>
  <key>CFBundleDisplayName</key><string>Instances</string>
  <key>CFBundleIdentifier</key><string>local.odoo-cli.instances</string>
  <key>CFBundleExecutable</key><string>Instances</string>
  <key>CFBundleIconFile</key><string>Instances</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>2.0</string>
  <key>CFBundleShortVersionString</key><string>2.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
EOF
codesign --force -s - "$A"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$A"
echo "built $A"
