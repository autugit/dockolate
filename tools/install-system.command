#!/bin/bash
# ============================================================
# Dockolate 增量更新器（唯一更新入口 · G371）
# ============================================================
# 目标：无论更新多少次，系统里永远只有同一个 app —— /Applications/Dockolate.app。
#   · 中枢（provider `--serve` / 后台 `--hub`）与 GUI 同在 Dockolate.app 一个包里；
#     旧版独立的 DockolateHub.app、~/Applications 开发副本、旧 ~/Applications/_prev/*.app
#     一律归档进 状态目录/_archive/（不删，也不再让第二份 app 出现在 Finder/启动台）。
#   · 增量：逐文件 SHA-256 比较 build/Dockolate.app 与 /Applications/Dockolate.app，
#     只复制「变化 / 新增」的文件（临时文件 + 原子改名），消失的文件归档；
#     不整包 mv、不换路径、不换 bundle id、不换 LaunchAgent label。
#   · 无变化时不重签、不重启、不要密码；有变化时先停服务 → 快照旧包到 状态目录/_prev/
#     （留最近 3 份，可回滚）→ 差量同步 → 重签 → 收紧权限 → 按原状态拉起 → 校验。
# 用法：双击本文件（会要管理员密码），或
#   bash tools/install-system.command [--dry-run] [--src <app>] [--no-pause]
# 测试用覆盖（不改真实安装）：DOCKOLATE_APP_DST=/tmp/xxx/Dockolate.app → 沙箱模式
#   （不动 LaunchAgent、不停服务、不归档真实旧包；只验差量同步）
set -uo pipefail

PROJ="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJ"

APP_NAME="Dockolate"
DEFAULT_APP_DST="/Applications/Dockolate.app"
APP_DST="${DOCKOLATE_APP_DST:-$DEFAULT_APP_DST}"
SANDBOX=0
[[ "$APP_DST" != "$DEFAULT_APP_DST" ]] && SANDBOX=1
LEGACY_HUB_DST="/Applications/DockolateHub.app"
LABEL_GUI="io.github.autugit.dockolate"
LABEL_HUB="ai.local.model-hub"
LABEL_PROVIDER="ai.local.dockolate-provider"
PROVIDER_PORT="${DOCKOLATE_PROVIDER_PORT:-8010}"

SRC_APP="$PROJ/build/$APP_NAME.app"
DRY=0
NO_PAUSE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --src) shift; SRC_APP="${1:-}" ;;
    --src=*) SRC_APP="${1#--src=}" ;;
    --no-pause) NO_PAUSE=1 ;;
    *) echo "❌ 未知参数：$1"; exit 2 ;;
  esac
  shift
done

UID_NUM="$(id -u)"
if [[ "$UID_NUM" == "0" ]]; then
  CONSOLE_USER="${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || true)}"
  [[ "$CONSOLE_USER" == "root" ]] && CONSOLE_USER=""
  if [[ -n "$CONSOLE_USER" ]]; then
    UID_NUM="$(id -u "$CONSOLE_USER")"
    export HOME="$(eval echo "~$CONSOLE_USER")"
  fi
fi

SUP_DIR="$HOME/Library/Application Support/Dockolate"
ARCHIVE_DIR="$SUP_DIR/_archive"
PREV_DIR="$SUP_DIR/_prev"
if [[ "$SANDBOX" == "1" ]]; then
  ARCHIVE_DIR="$(dirname "$APP_DST")/_archive_test"
  PREV_DIR="$(dirname "$APP_DST")/_prev_test"
fi
STAMP="$(date +%Y%m%d-%H%M%S)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/dockolate-update.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

pause() { [[ "$NO_PAUSE" == "1" ]] && return 0; [[ -t 0 ]] && read -r -p "按回车关闭…" _ || true; return 0; }
die() { echo "❌ $*"; echo; pause; exit 1; }

[[ -x "$SRC_APP/Contents/MacOS/$APP_NAME" ]] || die "没有 $SRC_APP —— 先跑 ./build.sh"

SRC_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SRC_APP/Contents/Info.plist" 2>/dev/null || echo '?')"
CUR_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DST/Contents/Info.plist" 2>/dev/null || echo '未安装')"

# ---------- 1) 文件差量（不需要 sudo） ----------
list_files() {
  ( cd "$1" && find . -type f ! -path './Contents/_CodeSignature/*' ! -name '.DS_Store' | sed 's|^\./||' | LC_ALL=C sort )
}
sha_of() { shasum -a 256 "$1" | awk '{print $1}'; }

list_files "$SRC_APP" > "$TMP/new.txt"
if [[ -d "$APP_DST" ]]; then list_files "$APP_DST" > "$TMP/cur.txt"; else : > "$TMP/cur.txt"; fi
: > "$TMP/changed.txt"; : > "$TMP/added.txt"; : > "$TMP/same.txt"; : > "$TMP/removed.txt"

while IFS= read -r rel; do
  [[ -z "$rel" ]] && continue
  if [[ -f "$APP_DST/$rel" ]]; then
    if [[ "$(sha_of "$SRC_APP/$rel")" == "$(sha_of "$APP_DST/$rel")" ]]; then
      echo "$rel" >> "$TMP/same.txt"
    else
      echo "$rel" >> "$TMP/changed.txt"
    fi
  else
    echo "$rel" >> "$TMP/added.txt"
  fi
done < "$TMP/new.txt"

while IFS= read -r rel; do
  [[ -z "$rel" ]] && continue
  if ! grep -qxF -- "$rel" "$TMP/new.txt"; then echo "$rel" >> "$TMP/removed.txt"; fi
done < "$TMP/cur.txt"

n_changed=$(wc -l < "$TMP/changed.txt" | tr -d ' ')
n_added=$(wc -l < "$TMP/added.txt" | tr -d ' ')
n_removed=$(wc -l < "$TMP/removed.txt" | tr -d ' ')
n_same=$(wc -l < "$TMP/same.txt" | tr -d ' ')
n_delta=$((n_changed + n_added + n_removed))

# ---------- 2) 待归档的旧 app 包（只在真实安装时扫） ----------
: > "$TMP/legacy.txt"
if [[ "$SANDBOX" == "0" ]]; then
  shopt -s nullglob
  for p in "$LEGACY_HUB_DST" /Applications/_Dockolate*.app /Applications/DockolateHub*.app \
           "$HOME/Applications/$APP_NAME.app" "$HOME/Applications/DockolateHub.app" \
           "$HOME/Applications/_prev/"*.app; do
    [[ -d "$p" ]] || continue
    [[ "$p" == "$APP_DST" ]] && continue
    echo "$p" >> "$TMP/legacy.txt"
  done
  shopt -u nullglob
  LC_ALL=C sort -u "$TMP/legacy.txt" -o "$TMP/legacy.txt" 2>/dev/null || true
fi
n_legacy=$(wc -l < "$TMP/legacy.txt" | tr -d ' ')

# ---------- 3) LaunchAgent 期望内容（内容相同就不重写） ----------
PLIST_GUI="$HOME/Library/LaunchAgents/$LABEL_GUI.plist"
PLIST_HUB="$HOME/Library/LaunchAgents/$LABEL_HUB.plist"
PLIST_PROVIDER="$HOME/Library/LaunchAgents/$LABEL_PROVIDER.plist"

cat > "$TMP/gui.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL_GUI</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/open</string>
        <string>-W</string>
        <string>-a</string>
        <string>$DEFAULT_APP_DST</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
    <key>ProcessType</key><string>Interactive</string>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>StandardOutPath</key><string>$HOME/Library/Logs/Dockolate.out.log</string>
    <key>StandardErrorPath</key><string>$HOME/Library/Logs/Dockolate.err.log</string>
</dict>
</plist>
PLIST

cat > "$TMP/hub.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL_HUB</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DEFAULT_APP_DST/Contents/MacOS/$APP_NAME</string>
        <string>--hub</string>
        <string>--interval=5</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ThrottleInterval</key><integer>10</integer>
    <key>StandardOutPath</key><string>$HOME/Library/Logs/local-model-hub/hub.out</string>
    <key>StandardErrorPath</key><string>$HOME/Library/Logs/local-model-hub/hub.err</string>
</dict>
</plist>
PLIST

cat > "$TMP/provider.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL_PROVIDER</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/osascript</string>
        <string>-l</string>
        <string>JavaScript</string>
        <string>-e</string>
        <string>ObjC.import("stdlib"); const r=$.system("exec $DEFAULT_APP_DST/Contents/MacOS/$APP_NAME --serve"); const s=r%128; $.exit(r===-1?1:(s===0?((r-s)/256)%256:128+s));</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>NO_PROXY</key><string>127.0.0.1,localhost,::1</string>
        <key>no_proxy</key><string>127.0.0.1,localhost,::1</string>
        <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
        <key>HOME</key><string>$HOME</string>
        <key>LANG</key><string>zh_CN.UTF-8</string>
    </dict>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ThrottleInterval</key><integer>10</integer>
    <key>StandardOutPath</key><string>$HOME/Library/Logs/dockolate-provider/launchd.out.log</string>
    <key>StandardErrorPath</key><string>$HOME/Library/Logs/dockolate-provider/launchd.err.log</string>
</dict>
</plist>
PLIST

AGENTS_CHANGED=0
plist_differs() { # 返回 0 = 需要写
  if [[ -f "$2" ]] && cmp -s "$1" "$2"; then return 1; fi
  return 0
}
if [[ "$SANDBOX" == "0" ]]; then
  plist_differs "$TMP/gui.plist" "$PLIST_GUI" && AGENTS_CHANGED=1
  plist_differs "$TMP/hub.plist" "$PLIST_HUB" && AGENTS_CHANGED=1
  plist_differs "$TMP/provider.plist" "$PLIST_PROVIDER" && AGENTS_CHANGED=1
fi

NEED_RESTART=0
[[ "$n_delta" -gt 0 ]] && NEED_RESTART=1
[[ "$n_legacy" -gt 0 ]] && NEED_RESTART=1
[[ "$AGENTS_CHANGED" == "1" ]] && NEED_RESTART=1

# 属主漂移自愈（G371b）：安装态必须是 root:wheel 只读；不是就补一次收紧（不重签、不重启服务）
OWNER_FIX=0
if [[ "$SANDBOX" == "0" && -d "$APP_DST" ]]; then
  cur_owner="$(stat -f '%Su:%Sg' "$APP_DST" 2>/dev/null || true)"
  [[ "$cur_owner" == "root:wheel" ]] || OWNER_FIX=1
fi

echo "==> 版本：$CUR_VER → ${SRC_VER}　（$APP_DST ← ${SRC_APP}）$([[ "$SANDBOX" == "1" ]] && echo '［沙箱］')"
echo "==> 文件差量：变化 $n_changed · 新增 $n_added · 消失 $n_removed · 未变 $n_same"
sed 's/^/   ~ /' "$TMP/changed.txt"
sed 's/^/   + /' "$TMP/added.txt"
sed 's/^/   - /' "$TMP/removed.txt"
echo "==> 待归档旧 app 包：$n_legacy 个"
if [[ "$n_legacy" -le 20 ]]; then
  sed 's/^/   ↦ /' "$TMP/legacy.txt"
else
  head -12 "$TMP/legacy.txt" | sed 's/^/   ↦ /'
  echo "   … 另 $((n_legacy - 12)) 个（全部归档，见 ${ARCHIVE_DIR}）"
fi
if [[ "$SANDBOX" == "0" ]]; then
  echo "==> LaunchAgent：$([[ "$AGENTS_CHANGED" == "1" ]] && echo '有变化（将重写）' || echo '未变')"
fi

if [[ "$DRY" == "1" ]]; then
  echo "==> 干跑（--dry-run）：未改动任何文件、未停任何进程"
  if [[ "$NEED_RESTART" == "1" ]]; then
    echo "   真实运行将：停服务 → 归档旧 app 包 → 差量同步 $n_delta 个文件 → 重签+收紧权限 → 写 LaunchAgent → 按原状态拉起 → 校验"
  elif [[ "$OWNER_FIX" == "1" ]]; then
    echo "   真实运行将：只收紧属主/权限（root:wheel 只读）——文件无变化、不重启服务"
  else
    echo "   真实运行：无变化（已是最新）"
  fi
  exit 0
fi

if [[ "$NEED_RESTART" == "0" && "$OWNER_FIX" == "0" ]]; then
  echo "✅ 已是最新：$APP_DST 未变（${SRC_VER}）——未重签、未重启"
  pause
  exit 0
fi

# 真实安装固定走 sudo（/Applications 下 root:wheel + 归档只读旧包）；只有沙箱模式不用 sudo。
# ⛔ 别按「当前可写」猜免 sudo：那会在只读旧包归档 / 属主收紧上留半成品（G371 实测踩过）。
if [[ "$SANDBOX" == "1" ]]; then
  SUDO=""
else
  SUDO="sudo"
  echo "==> 需要管理员密码（更新 /Applications/Dockolate.app，属主 root:wheel）"
  sudo -v || die "没拿到管理员权限"
fi

# ---------- 4) 停服务（只停 Dockolate 自己的；沙箱不动） ----------
ps_pid_exact() { ps -Ao pid=,command= | awk -v c="$1" '{ pid=$1; $1=""; sub(/^ +/,""); if ($0 == c) { print pid; exit } }'; }
ps_pid_prefix() { ps -Ao pid=,command= | awk -v c="$1" '{ pid=$1; $1=""; sub(/^ +/,""); if (index($0, c) == 1) { print pid; exit } }'; }

OLD_GUI_PID=""; OLD_HUB_PID=""; OLD_PROVIDER_PID=""; OLD_LEGACY_PIDS=""
WAS_HUB=0; WAS_PROVIDER=0
if [[ "$SANDBOX" == "0" && "$NEED_RESTART" == "1" ]]; then
  OLD_GUI_PID="$(ps_pid_exact "$APP_DST/Contents/MacOS/$APP_NAME")"
  OLD_HUB_PID="$(ps_pid_prefix "$APP_DST/Contents/MacOS/$APP_NAME --hub")"
  OLD_LEGACY_PIDS="$(ps -Ao pid=,command= | awk -v c="$LEGACY_HUB_DST/Contents/MacOS/" '{ pid=$1; $1=""; sub(/^ +/,""); if (index($0, c) == 1) { print pid } }' | tr '\n' ' ')"
  OLD_PROVIDER_PID="$(lsof -nP -iTCP:$PROVIDER_PORT -sTCP:LISTEN -t 2>/dev/null | head -1 || true)"

  launchctl print "gui/$UID_NUM/$LABEL_HUB" >/dev/null 2>&1 && WAS_HUB=1
  launchctl print "gui/$UID_NUM/$LABEL_PROVIDER" >/dev/null 2>&1 && WAS_PROVIDER=1
  [[ -n "$OLD_HUB_PID" ]] && WAS_HUB=1
  [[ -n "$OLD_PROVIDER_PID" ]] && WAS_PROVIDER=1

  echo "==> 停服务（GUI / hub 后台 / provider）"
  launchctl bootout "gui/$UID_NUM/$LABEL_GUI" 2>/dev/null || true
  launchctl bootout "gui/$UID_NUM/$LABEL_HUB" 2>/dev/null || true
  launchctl bootout "gui/$UID_NUM/$LABEL_PROVIDER" 2>/dev/null || true

  # open -W 的 LaunchAgent bootout 只停 open 包装；GUI 进程还在
  [[ -n "$OLD_GUI_PID" ]] && kill -TERM "$OLD_GUI_PID" 2>/dev/null || true
  [[ -n "$OLD_HUB_PID" ]] && kill -TERM "$OLD_HUB_PID" 2>/dev/null || true
  for p in $OLD_LEGACY_PIDS; do kill -TERM "$p" 2>/dev/null || true; done
  sleep 1
  if [[ -n "$OLD_PROVIDER_PID" || "$WAS_PROVIDER" == "1" ]]; then
    WAITED=0
    while lsof -nP -iTCP:$PROVIDER_PORT -sTCP:LISTEN >/dev/null 2>&1; do
      if [[ "$WAITED" -ge 10 ]]; then
        die "provider 未停（$PROVIDER_PORT 仍被占用）——跳过替换，未改动 ${APP_DST}；先手动：launchctl bootout gui/$UID_NUM/$LABEL_PROVIDER"
      fi
      sleep 1
      WAITED=$((WAITED + 1))
    done
  fi
fi

# ---------- 5) 归档旧 app 包（不删） ----------
if [[ "$n_legacy" -gt 0 ]]; then
  echo "==> 归档旧 app 包 → $ARCHIVE_DIR"
  mkdir -p "$ARCHIVE_DIR"
  while IFS= read -r p; do
    [[ -d "$p" ]] || continue
    base="$(basename "$p")"
    dst="$ARCHIVE_DIR/${base%.app}-$STAMP.app"
    if $SUDO mv "$p" "$dst" 2>/dev/null; then
      $SUDO chown -R "$UID_NUM":staff "$dst" 2>/dev/null || true
      echo "   ↦ $dst"
    else
      echo "   ⚠ 归档失败（跳过）：$p"
    fi
  done < "$TMP/legacy.txt"
fi

# ---------- 6) 增量同步 ----------
if [[ "$n_delta" -gt 0 ]]; then
  echo "==> 快照旧包 → ${PREV_DIR}（留最近 3 份，回滚用）"
  mkdir -p "$PREV_DIR"
  if [[ -d "$APP_DST" ]]; then
    $SUDO cp -R "$APP_DST" "$PREV_DIR/$APP_NAME-$CUR_VER-$STAMP.app" || die "快照旧包失败"
    $SUDO chown -R "$UID_NUM":staff "$PREV_DIR/$APP_NAME-$CUR_VER-$STAMP.app" 2>/dev/null || true
    ls -1dt "$PREV_DIR/$APP_NAME-"*.app 2>/dev/null | tail -n +4 | while IFS= read -r old; do rm -rf "$old" 2>/dev/null || true; done
  fi

  echo "==> 差量同步（只复制变化/新增的文件）"
  for list in "$TMP/changed.txt" "$TMP/added.txt"; do
    while IFS= read -r rel; do
      [[ -z "$rel" ]] && continue
      dstdir="$(dirname "$APP_DST/$rel")"
      $SUDO mkdir -p "$dstdir" || die "mkdir 失败：$dstdir"
      $SUDO chmod u+w "$dstdir" 2>/dev/null || true
      $SUDO cp "$SRC_APP/$rel" "$APP_DST/$rel.upd-tmp" || die "复制失败：$rel"
      $SUDO chmod "$(stat -f '%Lp' "$SRC_APP/$rel")" "$APP_DST/$rel.upd-tmp" 2>/dev/null || true
      $SUDO chmod u+w "$APP_DST/$rel" 2>/dev/null || true
      $SUDO mv -f "$APP_DST/$rel.upd-tmp" "$APP_DST/$rel" || die "替换失败：$rel"
      echo "   ⇢ $rel"
    done < "$list"
  done

  if [[ "$n_removed" -gt 0 ]]; then
    echo "==> 归档消失的文件 → $ARCHIVE_DIR/removed-$STAMP/"
    while IFS= read -r rel; do
      [[ -z "$rel" ]] && continue
      dst="$ARCHIVE_DIR/removed-$STAMP/$rel"
      $SUDO mkdir -p "$(dirname "$dst")" 2>/dev/null || true
      $SUDO mv "$APP_DST/$rel" "$dst" 2>/dev/null || true
    done < "$TMP/removed.txt"
  fi

  echo "==> 重签 + 收紧权限（root:wheel，只读）"
  $SUDO codesign --force --deep --sign - "$APP_DST" 2>&1 | grep -v "replacing existing signature" || true
  if [[ "$SANDBOX" == "0" ]]; then
    $SUDO chown -R root:wheel "$APP_DST"
    $SUDO chmod -R go-w "$APP_DST"
    $SUDO chmod -R a-w "$APP_DST"
    $SUDO chmod -R u+rxX "$APP_DST" 2>/dev/null || true
  fi
fi

# ---------- 6b) 属主漂移自愈（只收紧属主/权限，不重签、不重启服务） ----------
if [[ "$OWNER_FIX" == "1" && "$n_delta" == "0" && "$SANDBOX" == "0" ]]; then
  echo "==> 收紧属主/权限 → root:wheel 只读"
  $SUDO chown -R root:wheel "$APP_DST"
  $SUDO chmod -R go-w "$APP_DST"
  $SUDO chmod -R a-w "$APP_DST"
  $SUDO chmod -R u+rxX "$APP_DST" 2>/dev/null || true
fi

# ---------- 7) LaunchAgent（内容变了才写；沙箱不碰） ----------
if [[ "$SANDBOX" == "0" ]]; then
  mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/local-model-hub" \
           "$HOME/Library/Logs/dockolate-provider" 2>/dev/null || true
  if plist_differs "$TMP/gui.plist" "$PLIST_GUI"; then cp "$TMP/gui.plist" "$PLIST_GUI"; echo "   ✓ 写 $LABEL_GUI.plist"; fi
  if plist_differs "$TMP/hub.plist" "$PLIST_HUB"; then cp "$TMP/hub.plist" "$PLIST_HUB"; echo "   ✓ 写 $LABEL_HUB.plist"; fi
  if plist_differs "$TMP/provider.plist" "$PLIST_PROVIDER"; then cp "$TMP/provider.plist" "$PLIST_PROVIDER"; echo "   ✓ 写 $LABEL_PROVIDER.plist"; fi

  # ---------- 8) 按原状态拉起（只有重启路径才动服务；纯属主收紧不碰） ----------
  if [[ "$NEED_RESTART" == "1" ]]; then
    echo "==> 拉起服务（全部指向 ${APP_DST}）"
    launchctl bootstrap "gui/$UID_NUM" "$PLIST_GUI" 2>/dev/null || true
    if [[ "$WAS_HUB" == "1" ]]; then
      launchctl bootstrap "gui/$UID_NUM" "$PLIST_HUB" 2>/dev/null || true
    fi
    if [[ "$WAS_PROVIDER" == "1" ]]; then
      launchctl bootstrap "gui/$UID_NUM" "$PLIST_PROVIDER" 2>/dev/null || true
    fi
  fi
fi

# ---------- 9) 校验 ----------
FAILED=0
wait_pid_exact() {
  local t=0 pid=""
  while [[ $t -lt ${2:-15} ]]; do
    pid="$(ps_pid_exact "$1")"
    [[ -n "$pid" ]] && { echo "$pid"; return 0; }
    sleep 1; t=$((t + 1))
  done
  return 1
}
wait_pid_prefix() {
  local t=0 pid=""
  while [[ $t -lt ${2:-15} ]]; do
    pid="$(ps_pid_prefix "$1")"
    [[ -n "$pid" ]] && { echo "$pid"; return 0; }
    sleep 1; t=$((t + 1))
  done
  return 1
}

echo "==> 校验"
codesign --verify --deep --strict "$APP_DST" && echo "   ✓ 签名 OK" || { echo "   ⚠ 签名校验失败"; FAILED=1; }
echo "   版本 $SRC_VER · 属主 $($SUDO stat -f '%Su:%Sg' "$APP_DST" 2>/dev/null || echo '?')"

if [[ "$SANDBOX" == "0" && "$NEED_RESTART" == "1" ]]; then
  NEW_GUI_PID="$(wait_pid_exact "$APP_DST/Contents/MacOS/$APP_NAME" 15 || true)"
  echo "   GUI pid：${OLD_GUI_PID:-—} → ${NEW_GUI_PID:-无}"

  if [[ "$WAS_HUB" == "1" ]]; then
    NEW_HUB_PID="$(wait_pid_prefix "$APP_DST/Contents/MacOS/$APP_NAME --hub" 15 || true)"
    echo "   hub 后台 pid：${OLD_HUB_PID:-—} → ${NEW_HUB_PID:-无}"
    if [[ -z "$NEW_HUB_PID" ]]; then echo "   ⚠ hub 后台没起来"; FAILED=1; fi
  fi

  if [[ "$WAS_PROVIDER" == "1" ]]; then
    WAITED=0; NEW_PROVIDER_PID=""
    while [[ -z "$NEW_PROVIDER_PID" ]]; do
      NEW_PROVIDER_PID="$(lsof -nP -iTCP:$PROVIDER_PORT -sTCP:LISTEN -t 2>/dev/null | head -1 || true)"
      [[ -n "$NEW_PROVIDER_PID" ]] && break
      if [[ "$WAITED" -eq 3 ]]; then launchctl kickstart -k "gui/$UID_NUM/$LABEL_PROVIDER" 2>/dev/null || true; fi
      [[ "$WAITED" -ge 15 ]] && break
      sleep 1; WAITED=$((WAITED + 1))
    done
    if [[ -z "$NEW_PROVIDER_PID" ]]; then
      echo "   ⚠ provider 未在 15s 内重新监听 $PROVIDER_PORT"; FAILED=1
    else
      PROVIDER_CMD="$(ps -o command= -p "$NEW_PROVIDER_PID" 2>/dev/null || true)"
      if [[ -n "$OLD_PROVIDER_PID" && "$NEW_PROVIDER_PID" == "$OLD_PROVIDER_PID" ]]; then
        echo "   ⚠ provider pid 未变（${NEW_PROVIDER_PID}）——旧二进制仍在跑"; FAILED=1
      elif [[ "$PROVIDER_CMD" != *"$APP_DST/Contents/MacOS/$APP_NAME"* || "$PROVIDER_CMD" != *"--serve"* ]]; then
        echo "   ⚠ provider 命令不符（pid ${NEW_PROVIDER_PID}）：$PROVIDER_CMD"; FAILED=1
      else
        PRESP="$(curl --noproxy '*' -s -w '\n%{http_code}' -m 3 http://127.0.0.1:$PROVIDER_PORT/v1/models 2>/dev/null || true)"
        PHTTP="${PRESP##*$'\n'}"
        PN="$(printf '%s' "$PRESP" | grep -o '"id"[[:space:]]*:' | wc -l | tr -d ' ' || true)"
        if [[ "$PHTTP" == "200" && "${PN:-0}" -ge 3 ]]; then
          echo "   ✓ provider pid ${OLD_PROVIDER_PID:-—} → $NEW_PROVIDER_PID · /v1/models 200（$PN 条）"
        else
          echo "   ⚠ provider /v1/models 校验未过：http=${PHTTP:-无} 条数=${PN:-0}"; FAILED=1
        fi
      fi
    fi
  fi

fi

if [[ "$SANDBOX" == "0" ]]; then
  LEFTOVER_HUB="$(ps -Ao command= | grep -c "[D]ockolateHub.app" || true)"
  echo "   DockolateHub.app 进程数：$LEFTOVER_HUB"
  [[ "${LEFTOVER_HUB:-0}" != "0" ]] && FAILED=1
  echo "   /Applications 里的 Dockolate 包：$(ls -d /Applications/*[Dd]ockolate*.app 2>/dev/null | tr '\n' ' ')"
fi

echo
if [[ "$FAILED" == "0" ]]; then
  if [[ "$SANDBOX" == "1" ]]; then
    echo "✅ 沙箱差量同步完成：$APP_DST = ${SRC_VER}（变化 $n_changed · 新增 $n_added · 消失 $n_removed · 未变 ${n_same}）"
  elif [[ "$NEED_RESTART" == "0" && "$OWNER_FIX" == "1" ]]; then
    echo "✅ 属主/权限已收紧：$APP_DST = ${SRC_VER}（root:wheel 只读，未重签、未重启）"
  else
    echo "✅ 增量更新完成：$APP_DST = ${SRC_VER}（同一个 app，原地替换 $n_delta 个文件；归档旧包 $n_legacy 个）"
  fi
else
  echo "⚠ 更新已写入，但校验有未过项（见上）。回滚：bash tools/install-system.command --src \"$PREV_DIR/$APP_NAME-$CUR_VER-*.app\""
fi
echo "   以后更新：./build.sh && bash tools/install-system.command"
echo
pause
exit $FAILED
