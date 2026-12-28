#!/bin/bash
# 卸载 /Applications 里的 Dockolate（连同 LaunchAgent）。
# 状态文件（~/Library/Application Support/Dockolate）默认保留——那是你的配置与配方。
# 单 app（G371）：GUI 与中枢后台都在 /Applications/Dockolate.app 一个包里；旧 DockolateHub.app 已并入、不再有。
set -uo pipefail
UID_NUM="$(id -u)"
LABEL_GUI="io.github.autugit.dockolate"
LABEL_HUB="ai.local.model-hub"
LABEL_PROVIDER="ai.local.dockolate-provider"

echo "==> 需要管理员密码（删除 /Applications 下的 App）"
sudo -v || { echo "❌ 没拿到管理员权限"; exit 1; }

launchctl bootout "gui/$UID_NUM/$LABEL_GUI" 2>/dev/null || true
launchctl bootout "gui/$UID_NUM/$LABEL_HUB" 2>/dev/null || true
# provider（osascript → Dockolate --serve，KeepAlive）也要停：否则删包后它仍占着 8010 成孤儿
launchctl bootout "gui/$UID_NUM/$LABEL_PROVIDER" 2>/dev/null || true
for pid in $(pgrep -x Dockolate 2>/dev/null || true); do kill "$pid" 2>/dev/null || true; done
sleep 1

rm -f "$HOME/Library/LaunchAgents/$LABEL_GUI.plist" "$HOME/Library/LaunchAgents/$LABEL_HUB.plist"
sudo rm -rf /Applications/Dockolate.app

echo "✅ 已删除 /Applications/Dockolate.app 与 GUI / 中枢后台两个 LaunchAgent"
echo "   provider 的 LaunchAgent（${LABEL_PROVIDER}）只停不删，plist 保留在 ~/Library/LaunchAgents"
echo "   状态文件与归档保留在 ~/Library/Application Support/Dockolate（需要时手动删）"
echo "   旧包快照在 ~/Library/Application Support/Dockolate/_prev（bash tools/install-system.command --src <快照.app> 可回滚）"
read -r -p "按回车关闭…" _ || true
