#!/bin/zsh
# 一键编译打包 MacRemoteDockAutoShow.app
# 用法: ./build.sh [架构]   arch = x64 | arm64 | universal(默认，本机架构)
set -e
cd "$(dirname "$0")"

ARCH="${1:-universal}"
# 版本号优先取环境变量（CI 从 tag 注入），否则用默认值
VERSION="${APP_VERSION:-1.0.4}"

case "$ARCH" in
  x64)      TARGET="x86_64-apple-macos13.0" ;;
  arm64)    TARGET="arm64-apple-macos13.0" ;;
  universal) TARGET="" ;;   # 不指定 target 即编译为本机架构
  *) echo "未知架构: $ARCH (可选 x64 | arm64 | universal)"; exit 1 ;;
esac

echo "==> 编译 ($ARCH)"
if [[ -n "$TARGET" ]]; then
    swiftc -O -o /tmp/MacRemoteDockAutoShow_build MacRemoteDockAutoShow.swift -framework AppKit -target "$TARGET"
else
    swiftc -O -o /tmp/MacRemoteDockAutoShow_build MacRemoteDockAutoShow.swift -framework AppKit
fi

echo "==> 组装 bundle"
APPNAME="MacRemoteDockAutoShow"
[[ "$ARCH" != "universal" ]] && APPNAME="MacRemoteDockAutoShow-$ARCH"
rm -rf "$APPNAME.app"
mkdir -p "$APPNAME.app/Contents/MacOS" "$APPNAME.app/Contents/Resources"
cp /tmp/MacRemoteDockAutoShow_build "$APPNAME.app/Contents/MacOS/MacRemoteDockAutoShow"
[[ -f AppIcon.icns ]] && cp AppIcon.icns "$APPNAME.app/Contents/Resources/AppIcon.icns"
rm -f /tmp/MacRemoteDockAutoShow_build

cat > "$APPNAME.app/Contents/Info.plist" <<EOF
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
    <string>$VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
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

echo "==> 完成: $(pwd)/$APPNAME.app"
echo "    安装: cp -R $APPNAME.app /Applications/MacRemoteDockAutoShow.app && open /Applications/MacRemoteDockAutoShow.app"
