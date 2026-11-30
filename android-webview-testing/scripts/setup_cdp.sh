#!/usr/bin/env bash
# Android 真机 WebView CDP 端口转发脚本
# 用法:
#   bash setup_cdp.sh [package_or_pid] [local_port]
# 环境变量:
#   ANDROID_SERIAL  多设备连接时指定设备序列号

set -euo pipefail

PKG_FILTER="${1:-}"
LOCAL_PORT="${2:-9222}"

if ! [[ "$LOCAL_PORT" =~ ^[0-9]+$ ]] || [ "$LOCAL_PORT" -lt 1 ] || [ "$LOCAL_PORT" -gt 65535 ]; then
  echo "[ERROR] local_port 必须为 1-65535 之间的数字，当前值: ${LOCAL_PORT}" >&2
  exit 1
fi

# 1. 检查 adb 是否安装
if ! command -v adb >/dev/null 2>&1; then
  echo "[ERROR] 未检测到 adb，请先参考 references/setup-guide.md 安装 android-platform-tools。" >&2
  exit 2
fi

# 2. 检查在线设备
DEVICES=$(adb devices | awk 'NR>1 && $2=="device" {print $1}' | tr -d '\r')
DEVICE_COUNT=$(printf '%s\n' "$DEVICES" | sed '/^$/d' | wc -l | tr -d ' ')

if [ "$DEVICE_COUNT" -eq 0 ]; then
  echo "[ERROR] 未检测到已授权的 Android 设备，请检查 USB 连接与「允许 USB 调试」授权：" >&2
  adb devices >&2
  exit 3
fi

ADB_ARGS=()
if [ -n "${ANDROID_SERIAL:-}" ]; then
  ADB_ARGS=(-s "$ANDROID_SERIAL")
elif [ "$DEVICE_COUNT" -gt 1 ]; then
  echo "[ERROR] 检测到多台在线设备，请通过 ANDROID_SERIAL 指定目标设备：" >&2
  adb devices -l >&2
  exit 4
else
  # 即使存在其他 offline/unauthorized 设备，显式绑定唯一在线设备避免多设备冲突
  ADB_ARGS=(-s "$DEVICES")
fi

adb_cmd() {
  adb "${ADB_ARGS[@]}" "$@"
}

# 3. 检查亮屏唤醒状态
WAKEFULNESS=$(adb_cmd shell dumpsys power 2>/dev/null | grep -m 1 -o "mWakefulness=[A-Za-z]*" | tr -d '\r' || true)
echo "[INFO] 设备状态: ${WAKEFULNESS:-unknown}"
if [ "$WAKEFULNESS" = "mWakefulness=Asleep" ] || [ "$WAKEFULNESS" = "mWakefulness=Dozing" ]; then
  echo "[WARN] 手机当前处于息屏状态，WebView 渲染线程可能被冻结导致 MCP 超时，请先手动点亮并解锁手机。"
else
  # 亮屏但停留在锁屏界面时 WebView 同样会暂停（不同 Android 版本字段不同，尽力检测）
  KEYGUARD=$(adb_cmd shell "dumpsys window; dumpsys activity activities" 2>/dev/null \
    | grep -m 1 -Eo "(mDreamingLockscreen|mShowingLockscreen|isStatusBarKeyguard|mKeyguardShowing)=true" || true)
  if [ -n "$KEYGUARD" ]; then
    echo "[WARN] 手机当前停留在锁屏界面（${KEYGUARD}），WebView 可能处于暂停状态，请先解锁手机。"
  fi
fi

# 4. 提取所有活跃 WebView DevTools Socket 并反查包名
SOCKETS=$(adb_cmd shell cat /proc/net/unix 2>/dev/null | grep -ao "webview_devtools_remote_[0-9]*" | tr -d '\r' | sort -u || true)

if [ -z "$SOCKETS" ]; then
  echo "[ERROR] 未找到任何活跃的 webview_devtools_remote_* Socket。" >&2
  echo "        请确认手机已打开待测 App 的 WebView 页面，且为开启 setWebContentsDebuggingEnabled(true) 的测试包。" >&2
  exit 5
fi

MATCHED_SOCKETS=()
MATCHED_INFO=()
EXACT_SOCKETS=()
EXACT_INFO=()
ALL_INFO=()

# 预先抓取一次进程表，避免高版本 Android 无法读 /proc/<pid>/cmdline 时在循环内重复调用 adb shell
PS_SNAPSHOT=$(adb_cmd shell "ps -A 2>/dev/null || ps 2>/dev/null" 2>/dev/null | tr -d '\r' || true)

while IFS= read -r sock; do
  [ -z "$sock" ] && continue
  pid="${sock#webview_devtools_remote_}"
  pkg=$(printf '%s\n' "$PS_SNAPSHOT" | awk -v p="$pid" '$2==p {print $NF; exit}' || true)
  if [ -z "$pkg" ]; then
    pkg=$(adb_cmd shell "cat /proc/${pid}/cmdline 2>/dev/null | tr '\0' ' '" 2>/dev/null | tr -d '\r' | awk '{print $1}' || true)
  fi
  pkg="${pkg:-<unknown>}"
  entry="  - ${sock}  (PID: ${pid}, Package: ${pkg})"
  ALL_INFO+=("$entry")

  if [ -n "$PKG_FILTER" ] && { [ "$pid" = "$PKG_FILTER" ] || [ "$pkg" = "$PKG_FILTER" ]; }; then
    EXACT_SOCKETS+=("$sock")
    EXACT_INFO+=("$entry")
  fi

  if [ -z "$PKG_FILTER" ] || printf '%s' "$pkg" | grep -qiF "$PKG_FILTER"; then
    MATCHED_SOCKETS+=("$sock")
    MATCHED_INFO+=("$entry")
  fi
done <<< "$SOCKETS"

if [ "${#EXACT_SOCKETS[@]}" -eq 1 ]; then
  MATCHED_SOCKETS=("${EXACT_SOCKETS[0]}")
  MATCHED_INFO=("${EXACT_INFO[0]}")
fi

if [ "${#MATCHED_SOCKETS[@]}" -eq 0 ]; then
  echo "[ERROR] 未找到匹配 '${PKG_FILTER}' 的 WebView 进程。当前活跃 WebView 列表：" >&2
  printf '%s\n' "${ALL_INFO[@]}" >&2
  exit 6
fi

if [ "${#MATCHED_SOCKETS[@]}" -gt 1 ]; then
  echo "[ERROR] 检测到多个匹配的 WebView 进程，请传入完整进程名或 PID 重试：" >&2
  printf '%s\n' "${MATCHED_INFO[@]}" >&2
  echo "示例: bash $0 <package_or_pid>" >&2
  exit 7
fi

TARGET_SOCKET="${MATCHED_SOCKETS[0]}"
echo "[INFO] 已锁定目标 WebView:"
printf '%s\n' "${MATCHED_INFO[0]}"

# 5. 检查本地端口是否被非 adb 进程占用（被占用时 adb forward 会绑定失败，需提前明确报错）
adb_cmd forward --remove "tcp:${LOCAL_PORT}" >/dev/null 2>&1 || true
if command -v lsof >/dev/null 2>&1; then
  PORT_HOLDER=$(lsof -nP -iTCP:"${LOCAL_PORT}" -sTCP:LISTEN 2>/dev/null \
    | awk 'NR>1 && $1!="adb" {print $1"(PID "$2")"}' | sort -u | tr '\n' ' ' || true)
  if [ -n "$PORT_HOLDER" ]; then
    echo "[ERROR] 本地端口 ${LOCAL_PORT} 已被其他程序占用: ${PORT_HOLDER}" >&2
    echo "        常见为开启了远程调试的本机 Chrome，请关闭该进程后重试，或传入第 2 个参数更换端口（需同步修改 MCP 的 --browserUrl）。" >&2
    exit 10
  fi
fi

# 6. 建立转发并验证 CDP 握手
adb_cmd forward "tcp:${LOCAL_PORT}" "localabstract:${TARGET_SOCKET}" >/dev/null
echo "[INFO] 端口转发已建立: tcp:${LOCAL_PORT} -> localabstract:${TARGET_SOCKET}"

VERSION_JSON=$(curl -s --max-time 3 "http://127.0.0.1:${LOCAL_PORT}/json/version" || true)
if [ -z "$VERSION_JSON" ]; then
  echo "[ERROR] 无法连接 http://127.0.0.1:${LOCAL_PORT}/json/version，请确认手机未息屏且页面未关闭。" >&2
  exit 8
fi

if ! printf '%s' "$VERSION_JSON" | grep -q '"Android-Package"'; then
  echo "[ERROR] 端口 ${LOCAL_PORT} 返回的不是 Android WebView 响应（缺少 Android-Package 字段），可能连到了本机 Chrome：" >&2
  echo "$VERSION_JSON" >&2
  exit 9
fi

echo "[OK] CDP 握手成功:"
echo "$VERSION_JSON"

# 7. 标记前台可见页（App 常预加载多个隐藏 WebView、叠加多个容器，MCP 的 [selected] 与 visibilityState 均不可靠）
#    前台页 = attached && visible && !empty；attached 但 !visible 为被上层容器遮挡的页面
PAGES_JSON=$(curl -s --max-time 3 "http://127.0.0.1:${LOCAL_PORT}/json" || true)
if [ -n "$PAGES_JSON" ]; then
  printf '%s\n' "$PAGES_JSON" | awk '
    function flush_obj() {
      if (otype == "page") {
        total++
        if (desc ~ /\\"attached\\":true/ && desc !~ /\\"empty\\":true/) {
          t = (title != "" ? title : "<无标题>")
          if (desc ~ /\\"visible\\":true/) {
            fg_count++
            sy = "0"; sw = "?"; sh = "?"
            if (match(desc, /\\"screenY\\":[0-9]+/)) { sy = substr(desc, RSTART + 12, RLENGTH - 12) }
            if (match(desc, /\\"width\\":[0-9]+/))   { sw = substr(desc, RSTART + 10, RLENGTH - 10) }
            if (match(desc, /\\"height\\":[0-9]+/))  { sh = substr(desc, RSTART + 11, RLENGTH - 11) }
            fg[fg_count] = "  * " t "  " url "\n    WebView 屏幕区域: y=" sy " w=" sw " h=" sh "（y 即原生 tap 坐标的顶部偏移）"
          } else {
            bg_count++
            bg[bg_count] = "[INFO] 被遮挡的下层容器页: " t "  " substr(url, 1, 100)
          }
        }
      }
      otype = ""; title = ""; url = ""; desc = ""
    }
    /"type"[[:space:]]*:/        { s = $0; sub(/.*"type"[[:space:]]*:[[:space:]]*"/, "", s); sub(/".*/, "", s); otype = s }
    /"title"[[:space:]]*:/       { s = $0; sub(/.*"title"[[:space:]]*:[[:space:]]*"/, "", s); sub(/",?[[:space:]]*$/, "", s); title = s }
    /"url"[[:space:]]*:/         { s = $0; sub(/.*"url"[[:space:]]*:[[:space:]]*"/, "", s); sub(/",?[[:space:]]*$/, "", s); url = s }
    /"description"[[:space:]]*:/ { desc = $0 }
    /^[[:space:]]*\}/            { flush_obj() }
    END {
      print "[INFO] WebView 页面总数: " (total + 0)
      print "[INFO] 前台可见页（attached && visible）:"
      if (fg_count > 0) {
        for (i = 1; i <= fg_count; i++) print fg[i]
      } else {
        print "  (无) 请确认手机已亮屏解锁并停留在目标 H5 页面"
      }
      for (i = 1; i <= bg_count; i++) print bg[i]
    }
  ' || true
fi
