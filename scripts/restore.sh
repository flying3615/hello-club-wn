#!/bin/bash
# Brings the booking setup back after a restart (or any time something looks off).
# Safe to run repeatedly: it only starts, installs or reloads what is missing or outdated.
#
#   npm run restore
#
# It also installs a login item (com.hermes.hello-club.restore) that runs this script
# every time you log in, so after a restart logging in is enough.
set -u

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
DOMAIN="gui/$(id -u)"
AGENTS_DIR="$HOME/Library/LaunchAgents"
LAUNCHD_DIR="$PROJECT/state/launchd"
CDP="http://127.0.0.1:9223"
PROFILE="$PROJECT/state/chrome-cdp-profile"
RESTORE_LABEL="com.hermes.hello-club.restore"
WARNINGS=0

ok()   { echo "✓ $*"; }
warn() { echo "! $*"; WARNINGS=$((WARNINGS + 1)); }
cdp_ready() { /usr/bin/curl -sf --max-time 2 "$CDP/json/version" >/dev/null 2>&1; }
loaded() { /bin/launchctl print "$DOMAIN/$1" >/dev/null 2>&1; }

echo "Hello Club 恢复检查 $(date '+%Y-%m-%d %H:%M:%S')"

# 1. Dedicated Chrome with the debugging port.
if cdp_ready; then
  ok "专用 Chrome 已连接"
elif [ ! -d "$PROFILE" ]; then
  warn "找不到专用 Chrome 资料夹：$PROFILE"
else
  /usr/bin/open -na "Google Chrome" --args \
    --user-data-dir="$PROFILE" \
    --remote-debugging-port=9223 \
    --remote-debugging-address=127.0.0.1
  for _ in $(seq 1 30); do
    cdp_ready && break
    sleep 1
  done
  if cdp_ready; then ok "已打开专用 Chrome"; else warn "专用 Chrome 30 秒内没有就绪，请手动检查"; fi
fi

# 2. Scheduled tasks: install, load, or reload when the project's copy changed.
# A booking run in progress is never interrupted.
for task in weekend monday panel dispatcher; do
  label="com.hermes.hello-club.$task"
  src="$LAUNCHD_DIR/$task.plist"
  dst="$AGENTS_DIR/$label.plist"
  if [ ! -f "$src" ]; then
    warn "缺少配置文件 $src"
    continue
  fi
  changed=0
  if ! cmp -s "$src" "$dst"; then
    mkdir -p "$AGENTS_DIR"
    cp "$src" "$dst"
    changed=1
  fi
  if loaded "$label"; then
    if [ "$changed" = 1 ]; then
      if /bin/launchctl print "$DOMAIN/$label" 2>/dev/null | grep -q "state = running" && [ "$task" != panel ]; then
        warn "$label 正在运行，配置已更新，下次运行后再重新加载"
        continue
      fi
      /bin/launchctl bootout "$DOMAIN/$label" >/dev/null 2>&1
      sleep 1
      if /bin/launchctl bootstrap "$DOMAIN" "$dst" 2>/dev/null; then ok "$label 配置已更新并重新加载"; else warn "$label 重新加载失败"; fi
    else
      ok "$label 已加载"
    fi
  elif /bin/launchctl bootstrap "$DOMAIN" "$dst" 2>/dev/null; then
    ok "$label 已加载"
  else
    warn "$label 加载失败"
  fi
done

# 3. Repeating wake (needs sudo to change, so only checked here).
if /usr/bin/pmset -g sched 2>/dev/null | grep -qiE "wake(orpoweron|poweron)? at 6:56AM"; then
  ok "Mac 每周 06:56 定时唤醒"
else
  warn "没有找到 06:56 定时唤醒，请运行：sudo pmset repeat wakeorpoweron MSU 06:56:00"
fi

# 4. Login item that runs this script after every restart.
restore_plist="$AGENTS_DIR/$RESTORE_LABEL.plist"
mkdir -p "$AGENTS_DIR" "$LAUNCHD_DIR/logs"
cat > "$restore_plist.tmp" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$RESTORE_LABEL</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$PROJECT/scripts/restore.sh</string></array>
  <key>WorkingDirectory</key><string>$PROJECT</string>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>StandardOutPath</key><string>$LAUNCHD_DIR/logs/$RESTORE_LABEL.out.log</string>
  <key>StandardErrorPath</key><string>$LAUNCHD_DIR/logs/$RESTORE_LABEL.err.log</string>
</dict></plist>
PLIST
if cmp -s "$restore_plist.tmp" "$restore_plist"; then
  rm -f "$restore_plist.tmp"
else
  mv "$restore_plist.tmp" "$restore_plist"
fi
if loaded "$RESTORE_LABEL"; then
  ok "登录时自动恢复已启用"
elif /bin/launchctl bootstrap "$DOMAIN" "$restore_plist" 2>/dev/null; then
  ok "已启用登录时自动恢复（以后重启只要登录即可）"
else
  warn "登录时自动恢复启用失败"
fi

if [ "$WARNINGS" = 0 ]; then
  echo "全部就绪。"
else
  echo "有 $WARNINGS 项需要处理，见上面带 ! 的行。"
fi
exit 0
