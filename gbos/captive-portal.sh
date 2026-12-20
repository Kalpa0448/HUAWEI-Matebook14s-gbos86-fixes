#!/system/bin/sh
# gbOS86: 把 Android 的 captive portal（网络验证/门户探测）地址从 Google 默认换成国内可访问的。
# 默认会去请求 connectivitycheck.gstatic.com/generate_204 —— 在国内被墙，验证失败，
# 系统就认为"已连接但无法访问互联网"，网络图标/状态栏出现 "!"（感叹号）。
# 这里改成小米 MIUI 的 generate_204 地址（国内可直连）。
# 由 gbos.rc 的 gbos_captiveportal 服务在 boot_completed 后以 root 运行（oneshot）。
G0=/postinstall/gbos
[ -d $G0 ] || G0=/gbos/gbos
LOGDIR=$(ls -td $G0/logs/boot-* 2>/dev/null | head -1)
[ -d "$LOGDIR" ] || LOGDIR=/data/local/tmp
LOG="$LOGDIR/captive-portal.txt"

HTTP="http://connect.rom.miui.com/generate_204"
HTTPS="https://connect.rom.miui.com/generate_204"

# SettingsProvider 在 boot_completed 时可能还没完全就绪：重试，直到写入读回一致（最多 60 s）
i=0
while [ $i -lt 30 ]; do
  i=$((i+1))
  settings put global captive_portal_http_url "$HTTP" >/dev/null 2>&1
  if [ "$(settings get global captive_portal_http_url 2>/dev/null)" = "$HTTP" ]; then break; fi
  sleep 2
done

settings put global captive_portal_https_url "$HTTPS" >/dev/null 2>&1
settings put global captive_portal_fallback_url "$HTTP" >/dev/null 2>&1
settings put global captive_portal_other_fallback_urls "$HTTP" >/dev/null 2>&1

{
  echo "=== captive portal $(date) ==="
  echo "http_url  = $(settings get global captive_portal_http_url 2>&1)"
  echo "https_url = $(settings get global captive_portal_https_url 2>&1)"
  echo "fallback  = $(settings get global captive_portal_fallback_url 2>&1)"
  echo "other     = $(settings get global captive_portal_other_fallback_urls 2>&1)"
} >> "$LOG"
