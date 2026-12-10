#!/bin/zsh
# 签名 + 公证 + 装订 MacRemoteDockAutoShow.app
# 前提: 钥匙串含 Developer ID Application 证书; .env 含公证凭据
# 用法: ./sign.sh <app路径>   例: ./sign.sh MacRemoteDockAutoShow.app
set -e
cd "$(dirname "$0")"

APP="${1:-MacRemoteDockAutoShow.app}"
[[ -d "$APP" ]] || { echo "找不到 $APP"; exit 1; }

# 读取公证凭据：优先用环境变量（CI 场景），否则读 .env（本地场景）
if [[ -z "$APPLE_ID" && -f .env ]]; then
    export $(grep -v '^#' .env | xargs)
fi
[[ -n "$APPLE_ID" && -n "$APPLE_APP_SPECIFIC_PASSWORD" && -n "$TEAM_ID" ]] || {
    echo "缺少公证凭据（需要 APPLE_ID / APPLE_APP_SPECIFIC_PASSWORD / TEAM_ID 环境变量或 .env）"
    exit 1
}

SIGN_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | grep "Developer ID Application" | head -1 | awk '{print $2}')
if [[ -z "$SIGN_IDENTITY" && -z "$SIGNING_IDENTITY" ]]; then
    echo "钥匙串无 Developer ID Application 证书"; exit 1
fi
[[ -n "$SIGN_IDENTITY" ]] && echo "==> 本机签名身份: $SIGN_IDENTITY"

# 1) 深度签名（--deep 覆盖内嵌二进制; 硬化运行时; 非沙盒应用无需 entitlements）
# 签名身份可由环境变量 SIGNING_IDENTITY 指定（CI 导入证书后设置），否则自动探测
echo "==> codesign"
if [[ -n "$SIGNING_IDENTITY" ]]; then
    IDENTITY="$SIGNING_IDENTITY"
else
    IDENTITY=$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | awk '{print $2}')
fi
[[ -n "$IDENTITY" ]] || { echo "无可用签名身份"; exit 1; }
echo "==> 签名身份: $IDENTITY"
codesign --force --deep --sign "$IDENTITY" \
    --options runtime \
    --timestamp \
    "$APP"

# 验签
codesign --verify --deep --strict "$APP" && echo "==> 签名验证通过"

# 2) 公证（notarytool 只接受 zip/pkg/dmg，先压缩 app）
echo "==> 打包待公证 zip"
rm -f /tmp/notarize_upload.zip
ditto -c -k --sequesterRsrc --keepParent "$APP" /tmp/notarize_upload.zip

echo "==> 公证提交中（Apple 处理通常 1~5 分钟）..."
xcrun notarytool submit /tmp/notarize_upload.zip \
    --apple-id "$APPLE_ID" \
    --password "$APPLE_APP_SPECIFIC_PASSWORD" \
    --team-id "$TEAM_ID" \
    --wait
rm -f /tmp/notarize_upload.zip

# 3) 装订公证票据
echo "==> 装订票据"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP" && echo "==> 公证装订验证通过"

echo "==> 完成: $APP 已签名+公证+装订，可分发"
