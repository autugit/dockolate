#!/bin/bash
# 把仓内 build/ 的两个 app 装到 /Applications（需要 sudo）
#
# 为什么需要 sudo：/Applications 下的 Dockolate*.app 由 root 所有，且 macOS 的
# 「App 管理」保护不允许非授权进程改名/覆盖它们。
#
# 可重入设计（可以反复跑）：
#   · 目标二进制与源文件 sha256 相同 ⇒ 跳过，不重复搬；
#   · 旧包**改名挪进** ~/Applications/_prev/，不删除，可回滚；
#   · 搬 DockolateHub.app 前先 bootout 中枢 —— 运行中的 app bundle 会被系统挡住 mv；
#   · 装完自动把中枢 bootstrap 回来，并把新包属主改成 $SUDO_USER（以后升级免 sudo）。
#
# 用法：sudo bash install-to-applications.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/build"
DEST=/Applications
STAMP="$(date +%Y%m%d-%H%M%S)"
OWNER="${SUDO_USER:-$(id -un)}"
TARGET_UID="${SUDO_UID:-$(id -u)}"
# 注意：sudo 会把 $HOME 改成 /var/root，所以一律按 OWNER 反查家目录
OWNER_HOME="$(eval echo "~$OWNER")"
PREV="$OWNER_HOME/Applications/_prev"
HUB_LABEL="gui/$TARGET_UID/ai.local.model-hub"
HUB_PLIST="$OWNER_HOME/Library/LaunchAgents/ai.local.model-hub.plist"

for A in Dockolate DockolateHub; do
  [ -d "$SRC/$A.app" ] || { echo "✗ 找不到 $SRC/$A.app —— 先在仓里跑 bash build.sh"; exit 1; }
done
mkdir -p "$PREV"

sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }

# 清扫历史残留：/Applications 里 _Dockolate*.app 这类「旧版改名包」是早期替换流程留下的
# 孤儿（没有任何 LaunchAgent 引用），会让「应用程序」里堆出一排重复图标。
# 一律挪进 _prev 留档，不删除。
shopt -s nullglob
for STALE in "$DEST"/_Dockolate*.app; do
  NAME="$(basename "$STALE" .app)"
  if mv "$STALE" "$PREV/$NAME-$STAMP.app" 2>/dev/null; then
    echo "· 残留已归位 $PREV/$NAME-$STAMP.app"
  else
    echo "⚠ 残留 $NAME 挪不动（属主 root？先 sudo chown -R $OWNER \"$STALE\"）"
  fi
done
shopt -u nullglob

# 中枢在跑就先停：运行中的 app bundle 会让 mv 被系统拒掉
if launchctl print "$HUB_LABEL" >/dev/null 2>&1; then
  echo "· 先停中枢（$HUB_LABEL）"
  launchctl bootout "$HUB_LABEL" 2>/dev/null || true
  sleep 1
fi

FAILED=0
for A in Dockolate DockolateHub; do
  NEW="$SRC/$A.app/Contents/MacOS/Dockolate"
  CUR="$DEST/$A.app/Contents/MacOS/Dockolate"
  if [ -f "$CUR" ] && [ "$(sha "$CUR")" = "$(sha "$NEW")" ]; then
    echo "· $A.app 已是最新（sha 相同），跳过"
    chown -R "$OWNER" "$DEST/$A.app" 2>/dev/null || true
    continue
  fi
  if [ -d "$DEST/$A.app" ]; then
    if mv "$DEST/$A.app" "$PREV/$A-$STAMP.app"; then
      echo "· 旧包已挪到 $PREV/$A-$STAMP.app"
    else
      echo "✗ 挪走 $A.app 失败（旧包未动）"
      FAILED=1
      continue
    fi
  fi
  if cp -R "$SRC/$A.app" "$DEST/"; then
    chown -R "$OWNER" "$DEST/$A.app"
    echo "✓ 已安装 $DEST/$A.app（属主 $OWNER）"
  else
    echo "✗ 复制 $A.app 失败 —— 旧包在 $PREV/$A-$STAMP.app，可手动搬回"
    FAILED=1
  fi
done

# 中枢 bootstrap 回来（用安装后的新二进制）
if [ -f "$HUB_PLIST" ] && ! launchctl print "$HUB_LABEL" >/dev/null 2>&1; then
  if launchctl bootstrap "gui/$TARGET_UID" "$HUB_PLIST" 2>/dev/null; then
    echo "✓ 中枢已重新加载（新版二进制）"
  else
    echo "⚠ 中枢 bootstrap 失败，请手动：launchctl bootstrap gui/$TARGET_UID \"$HUB_PLIST\""
  fi
fi

# Dockolate 的 LaunchAgent 必须经 LaunchServices（open -W）拉起。
# 为什么：直接 exec 二进制时，Dock 不把该进程认作一个运行中的 app 实例，只显示钉住那条
# 静态 icns ⇒ 表现成「Dock 图标不动态了」（2026-11-19 实测：sample 里 animate/makeDockIcon
# 一直在跑，Dock 上却只有静态图标；改用 open 启动后运行实例那块才有四格水位）。
# 这里重写一份（可重入）：只在内容不是 open -W 版本时才替换，并重启 agent。
DOC_LABEL="io.github.autugit.dockolate"
DOC_PLIST="$OWNER_HOME/Library/LaunchAgents/$DOC_LABEL.plist"
if ! grep -q "/usr/bin/open" "$DOC_PLIST" 2>/dev/null; then
  echo "· 重写 Dockolate LaunchAgent（改为经 LaunchServices 启动）"
  mkdir -p "$OWNER_HOME/Library/LaunchAgents"
  [ -f "$DOC_PLIST" ] && cp "$DOC_PLIST" "$DOC_PLIST.bak.$STAMP"
  cat > "$DOC_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$DOC_LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/open</string>
        <string>-W</string>
        <string>-a</string>
        <string>/Applications/Dockolate.app</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key>
    <dict><key>SuccessfulExit</key><false/></dict>
    <key>ProcessType</key><string>Interactive</string>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>StandardOutPath</key><string>$OWNER_HOME/Library/Logs/Dockolate.out.log</string>
    <key>StandardErrorPath</key><string>$OWNER_HOME/Library/Logs/Dockolate.err.log</string>
</dict>
</plist>
PLIST
  chown "$OWNER" "$DOC_PLIST" 2>/dev/null || true
  launchctl bootout "gui/$TARGET_UID/$DOC_LABEL" 2>/dev/null || true
  sleep 1
  if launchctl bootstrap "gui/$TARGET_UID" "$DOC_PLIST" 2>/dev/null; then
    echo "✓ Dockolate 已按 open -W 重新加载"
  else
    echo "⚠ Dockolate bootstrap 失败，请手动：launchctl bootstrap gui/$TARGET_UID \"$DOC_PLIST\""
  fi
fi

echo
echo "版本核对（应与仓内 build/ 一致）："
for A in Dockolate DockolateHub; do
  V=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/$A.app/Contents/Info.plist" 2>/dev/null || echo '?')
  S=$(sha "$DEST/$A.app/Contents/MacOS/Dockolate")
  T=$(sha "$SRC/$A.app/Contents/MacOS/Dockolate")
  if [ "$S" = "$T" ]; then M="✓ 与仓内一致"; else M="✗ 与仓内不一致"; fi
  echo "  $A.app  版本 $V  ${S:0:12}  $M"
done
exit $FAILED
