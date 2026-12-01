#!/usr/bin/env bash
set -euo pipefail

# Vela 一键 Release 打包脚本
# 用法:
#   ./scripts/release.sh              # 默认读取版本号 (1.0.0) 并生成 Universal DMG + ZIP
#   ./scripts/release.sh 1.1.0        # 指定版本号构建
#   DEVELOPER_ID="Developer ID Application: ..." ./scripts/release.sh 1.1.0  # 可选正式签名

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="Vela"
BUNDLE_ID="com.zhaoxuping.vela"
MIN_MACOS="13.0"
APP_BUNDLE="$ROOT_DIR/${APP_NAME}.app"
DIST_DIR="$ROOT_DIR/dist"
DMG_ASSETS_DIR="$ROOT_DIR/assets/dmg"
BUILD_TMP="$(mktemp -d)"

cleanup() {
    rm -rf "$BUILD_TMP"
}
trap cleanup EXIT

# 1. 解析版本号
if [[ $# -ge 1 ]]; then
    VERSION="$1"
elif [[ -f "$APP_BUNDLE/Contents/Info.plist" ]]; then
    VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo "1.0.0")"
else
    VERSION="1.0.0"
fi

echo "==> Building ${APP_NAME} v${VERSION} (Universal: arm64 + x86_64, macOS ${MIN_MACOS}+)"

# 2. 检查依赖工具
if ! command -v create-dmg >/dev/null 2>&1; then
    echo "Error: create-dmg not found. Install via: brew install create-dmg" >&2
    exit 1
fi

# 3. 编译 Universal Release 二进制
echo "==> Compiling arm64..."
swiftc -O -target "arm64-apple-macos${MIN_MACOS}" "$ROOT_DIR/Vela.swift" -o "$BUILD_TMP/${APP_NAME}-arm64"

echo "==> Compiling x86_64..."
swiftc -O -target "x86_64-apple-macos${MIN_MACOS}" "$ROOT_DIR/Vela.swift" -o "$BUILD_TMP/${APP_NAME}-x86_64"

echo "==> Creating universal binary..."
lipo -create \
    "$BUILD_TMP/${APP_NAME}-arm64" \
    "$BUILD_TMP/${APP_NAME}-x86_64" \
    -output "$BUILD_TMP/${APP_NAME}"
strip -x "$BUILD_TMP/${APP_NAME}"

# 4. 组装 Vela.app
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BUILD_TMP/${APP_NAME}" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"

# 生成图标 (若尚未存在或 make_icon.swift 更新)
ICON_ICNS="$APP_BUNDLE/Contents/Resources/AppIcon.icns"
if [[ ! -f "$ICON_ICNS" || "$ROOT_DIR/make_icon.swift" -nt "$ICON_ICNS" ]]; then
    echo "==> Generating AppIcon.icns..."
    swift "$ROOT_DIR/make_icon.swift" "$BUILD_TMP/AppIcon.iconset" "$ICON_ICNS"
fi

# 写入/更新 Info.plist
cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>${APP_NAME}</string>
	<key>CFBundleDisplayName</key>
	<string>${APP_NAME}</string>
	<key>CFBundleIdentifier</key>
	<string>${BUNDLE_ID}</string>
	<key>CFBundleVersion</key>
	<string>${VERSION}</string>
	<key>CFBundleShortVersionString</key>
	<string>${VERSION}</string>
	<key>CFBundleExecutable</key>
	<string>${APP_NAME}</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>LSMinimumSystemVersion</key>
	<string>${MIN_MACOS}</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
EOF

# 5. 签名 (默认 Ad-hoc 免费版; 设置 DEVELOPER_ID 环境变量可切换正式签名)
if [[ -n "${DEVELOPER_ID:-}" ]]; then
    echo "==> Codesigning with Developer ID: ${DEVELOPER_ID}"
    codesign --force --deep --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP_BUNDLE"
else
    echo "==> Codesigning (ad-hoc)..."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

# 6. 生成/更新 Retina DMG 背景图
DMG_BG="$DMG_ASSETS_DIR/background.tiff"
if [[ ! -f "$DMG_BG" || "$ROOT_DIR/scripts/make_dmg_bg.swift" -nt "$DMG_BG" ]]; then
    echo "==> Generating Retina DMG background..."
    swift "$ROOT_DIR/scripts/make_dmg_bg.swift" "$DMG_ASSETS_DIR"
fi

# 7. 创建高颜值 DMG
mkdir -p "$DIST_DIR"
DMG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-universal.dmg"
ZIP_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-universal.zip"
rm -f "$DMG_PATH" "$ZIP_PATH"

# 准备干净的 staging 目录 (避免把多余文件打入 DMG)
DMG_STAGE="$BUILD_TMP/dmg_stage"
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/"

echo "==> Creating DMG: ${DMG_PATH}"
create-dmg \
    --volname "${APP_NAME}" \
    --volicon "$ICON_ICNS" \
    --background "$DMG_BG" \
    --window-pos 200 120 \
    --window-size 660 428 \
    --icon-size 104 \
    --text-size 13 \
    --icon "${APP_NAME}.app" 182 200 \
    --hide-extension "${APP_NAME}.app" \
    --app-drop-link 478 200 \
    --no-internet-enable \
    --hdiutil-quiet \
    "$DMG_PATH" \
    "$DMG_STAGE"

if [[ -n "${DEVELOPER_ID:-}" ]]; then
    echo "==> Signing DMG..."
    codesign --force --timestamp --sign "$DEVELOPER_ID" "$DMG_PATH"
fi

# 8. 同时生成 ZIP (保留符号链接与可执行权限)
echo "==> Creating ZIP: ${ZIP_PATH}"
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"

# 9. 生成 SHA256 校验文件
(
    cd "$DIST_DIR"
    shasum -a 256 "$(basename "$DMG_PATH")" "$(basename "$ZIP_PATH")" > SHA256SUMS.txt
)

echo ""
echo "✅ Release artifacts ready in dist/:"
ls -lh "$DIST_DIR"
echo ""
echo "SHA256:"
cat "$DIST_DIR/SHA256SUMS.txt"
