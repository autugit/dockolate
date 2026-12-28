#!/bin/bash
# 编译 Dockolate 并组装 .app bundle（单 app：GUI 与中枢 --serve / --hub 在同一个包里）
# 用法：./build.sh              （只构建 → build/Dockolate.app）
#       ./build.sh --rollback   （打印最近一份旧包快照与回滚命令）
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="Dockolate"
BUNDLE_ID="io.github.autugit.dockolate"
VERSION="1.9.51"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
PREV_ROOT="$HOME/Library/Application Support/Dockolate/_prev"

if [[ "${1:-}" == "--rollback" ]]; then
  LATEST=$(ls -1dt "$PREV_ROOT"/$APP_NAME-*.app 2>/dev/null | head -1)
  [[ -n "$LATEST" ]] || { echo "没有可回滚的旧版本（$PREV_ROOT 为空）"; exit 1; }
  echo "最近快照：$LATEST"
  echo "回滚（同一条增量更新通道，原地覆盖回旧版）："
  echo "  bash tools/install-system.command --src \"$LATEST\""
  exit 0
fi

if [[ "${1:-}" == "--install" ]]; then
  echo "⛔ --install 已退役：装第二份 App 会破坏「只有一个 Dockolate.app」。"
  echo "   更新统一走增量原地更新：bash tools/install-system.command"
  exit 1
fi

echo "==> 清理"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译（swiftc -O，Swift 5 语言模式，多文件）"
swiftc -O -swift-version 5 \
  -target arm64-apple-macosx13.0 \
  -framework Cocoa \
  src/*.swift \
  -o "$APP/Contents/MacOS/$APP_NAME"

echo "==> 图标"
# build/ 是可删重建的缓存（不入库）：图标产物在 build/icon/ 里，清理 build/ 后必须能自愈。
# 缺 icns 时用源图自动重生成；生成后仍缺就直接失败——⛔ 不许构建出没有图标的 .app。
ICNS="build/icon/Dockolate.icns"
if [[ ! -f "$ICNS" ]]; then
  echo "    缺 Dockolate.icns，用 resources/icon-source.jpg 重生成"
  python3 tools/icon_from_image.py resources/icon-source.jpg build/icon --name=Dockolate --variant=dock --trim \
    || { echo "✗ Dockolate.icns 自动生成失败（检查 python3 / Pillow）"; exit 1; }
fi
if [[ ! -f "$ICNS" ]]; then
  echo "✗ 缺 icns，构建中止"
  exit 1
fi
cp "$ICNS" "$APP/Contents/Resources/Dockolate.icns"

echo "==> 打包签名表资源"
if [[ -f resources/adapters.json ]]; then
  cp resources/adapters.json "$APP/Contents/Resources/adapters.json"
else
  echo "    ⚠ 缺 resources/adapters.json：应用会只用内置默认判定"
fi

echo "==> 打包溢出指示器线稿（锥形瓶）"
if [[ -f resources/swap-flask.png ]]; then
  cp resources/swap-flask.png "$APP/Contents/Resources/swap-flask.png"
else
  echo "    ⚠ 缺 resources/swap-flask.png：溢出指示器会回退手绘水滴"
fi

echo "==> 写 Info.plist"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>       <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>        <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>        <string>$BUNDLE_ID</string>
    <key>CFBundleVersion</key>           <string>$VERSION</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleIconFile</key>          <string>Dockolate</string>
    <key>LSMinimumSystemVersion</key>    <string>13.0</string>
    <key>LSUIElement</key>               <false/>
    <key>NSHighResolutionCapable</key>   <true/>
    <key>NSPrincipalClass</key>          <string>NSApplication</string>
</dict>
</plist>
PLIST

# 单一 app 包（G371）：中枢（--serve / --hub / --cli）就是同一个二进制里的参数，
# ⛔ 不再产出第二个 DockolateHub.app（它会让系统里出现两个 app、两套升级路径）。

echo "==> 完整性清单（manifest：给 --doctor 与启动自检用）"
write_manifest() {
  local BUNDLE="$1" TARGET="$2"
  {
    echo '{'
    echo '  "generated_at": "'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'",'
    echo '  "files": ['
    # 只列**资源**：可执行文件的完整性由代码签名负责（内核 + codesign --verify）。
    local first=1 f hash size
    for f in "Contents/Resources/adapters.json" "Contents/Resources/Dockolate.icns"; do
      [[ -f "$BUNDLE/$f" ]] || continue
      hash=$(shasum -a 256 "$BUNDLE/$f" | awk '{print $1}')
      size=$(stat -f%z "$BUNDLE/$f")
      [[ $first -eq 1 ]] || echo ','
      first=0
      printf '    {"path": "%s", "sha256": "%s", "bytes": %s}' "$f" "$hash" "$size"
    done
    echo
    echo '  ]'
    echo '}'
  } > "$BUNDLE/$TARGET"
}
# manifest 必须在签名**之前**写：签名会把它封进资源封条。
write_manifest "$APP" "Contents/Resources/manifest.json"

echo "==> 本地 ad-hoc 签名"
codesign --force --deep --sign - "$APP" 2>&1 | grep -v "replacing existing signature" || true

echo "==> 产物：$(pwd)/$APP"
du -sh "$APP"
echo "更新（原地增量 → /Applications/Dockolate.app）：bash tools/install-system.command"
