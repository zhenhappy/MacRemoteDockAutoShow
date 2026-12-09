#!/bin/zsh
# 一键编译打包 MacRemoteDockAutoShow.app
set -e
cd "$(dirname "$0")"

echo "==> 编译"
swiftc -O -o /tmp/MacRemoteDockAutoShow_build MacRemoteDockAutoShow.swift -framework AppKit

echo "==> 组装 bundle"
rm -rf MacRemoteDockAutoShow.app
mkdir -p MacRemoteDockAutoShow.app/Contents/MacOS MacRemoteDockAutoShow.app/Contents/Resources
cp /tmp/MacRemoteDockAutoShow_build MacRemoteDockAutoShow.app/Contents/MacOS/MacRemoteDockAutoShow
rm -f /tmp/MacRemoteDockAutoShow_build

cat > MacRemoteDockAutoShow.app/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>MacRemoteDockAutoShow</string>
    <key>CFBundleDisplayName</key>
    <string>MacRemoteDockAutoShow</string>
    <key>CFBundleIdentifier</key>
    <string>com.zhenhappy.macremotedockautoshow</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleExecutable</key>
    <string>MacRemoteDockAutoShow</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "==> 完成: $(pwd)/MacRemoteDockAutoShow.app"
echo "    安装: cp -R MacRemoteDockAutoShow.app /Applications/ && open /Applications/MacRemoteDockAutoShow.app"
