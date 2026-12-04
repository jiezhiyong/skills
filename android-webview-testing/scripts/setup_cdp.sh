#!/usr/bin/env bash
# Android / HarmonyOS 真机 WebView (ArkWeb) CDP 端口转发脚本
# 用法:
#   bash setup_cdp.sh [package_or_pid] [local_port]
#   bash setup_cdp.sh --platform <auto|android|harmony> [package_or_pid] [local_port]
#   bash setup_cdp.sh --stop [--platform <auto|android|harmony>] [local_port]
# 环境变量:
#   DEVICE_PLATFORM  目标平台: auto(默认) | android | harmony
#   ANDROID_SERIAL   多台 Android 设备连接时指定序列号（同时隐式选择 android）
#   HDC_TARGET       多台 HarmonyOS 设备连接时指定 connect-key（同时隐式选择 harmony）

set -euo pipefail

PLATFORM="${DEVICE_PLATFORM:-auto}"
STOP_MODE=0
PKG_FILTER=""
LOCAL_PORT="9222"
POS_IDX=0

while [ $# -gt 0 ]; do
  case "$1" in
    --stop)
      STOP_MODE=1
      shift
      ;;
    --platform)
      if [ $# -lt 2 ]; then
        echo "[ERROR] --platform 缺少参数，可选值: auto | android | harmony" >&2
        exit 1
      fi
      PLATFORM="$2"
      shift 2
      ;;
    --platform=*)
      PLATFORM="${1#*=}"
      shift
      ;;
    -h|--help)
      echo "用法: bash $0 [--platform auto|android|harmony] [package_or_pid] [local_port]"
      echo "      bash $0 --stop [--platform auto|android|harmony] [local_port]"
      echo "环境变量: DEVICE_PLATFORM, ANDROID_SERIAL, HDC_TARGET"
      exit 0
      ;;
    *)
      if [ "$STOP_MODE" -eq 1 ]; then
        if [ "$POS_IDX" -eq 0 ]; then
          LOCAL_PORT="$1"
        fi
      else
        if [ "$POS_IDX" -eq 0 ]; then
          PKG_FILTER="$1"
        elif [ "$POS_IDX" -eq 1 ]; then
          LOCAL_PORT="$1"
        fi
      fi
      POS_IDX=$((POS_IDX + 1))
      shift
      ;;
  esac
done

case "$PLATFORM" in
  auto|android|harmony) ;;
  *)
    echo "[ERROR] 不支持的平台 '${PLATFORM}'，可选值: auto | android | harmony" >&2
    exit 1
    ;;
esac

if ! [[ "$LOCAL_PORT" =~ ^[0-9]+$ ]] || [ "$LOCAL_PORT" -lt 1 ] || [ "$LOCAL_PORT" -gt 65535 ]; then
  echo "[ERROR] local_port 必须为 1-65535 之间的数字，当前值: ${LOCAL_PORT}" >&2
  exit 1
fi

# 校验显式设备标识：参数均以引号整体传递，不存在 shell 注入；
# 仅拒绝以 - 开头（会被当作命令行 flag）或含换行/控制字符的值，兼容带空格、括号的无线调试 mDNS 序列号
validate_device_id() {
  local name="$1" value="$2"
  if [[ "$value" == -* ]] || [[ "$value" =~ [[:cntrl:]] ]]; then
    echo "[ERROR] ${name} 取值非法（不能以 - 开头或包含控制字符）: ${value}" >&2
    exit 1
  fi
}
[ -n "${ANDROID_SERIAL:-}" ] && validate_device_id ANDROID_SERIAL "$ANDROID_SERIAL"
[ -n "${HDC_TARGET:-}" ] && validate_device_id HDC_TARGET "$HDC_TARGET"

# 根据显式环境变量推断平台
if [ "$PLATFORM" = "auto" ]; then
  if [ -n "${ANDROID_SERIAL:-}" ] && [ -n "${HDC_TARGET:-}" ]; then
    echo "[ERROR] 同时设置了 ANDROID_SERIAL 与 HDC_TARGET，请通过 --platform android|harmony 明确指定目标平台。" >&2
    exit 1
  elif [ -n "${ANDROID_SERIAL:-}" ]; then
    PLATFORM="android"
  elif [ -n "${HDC_TARGET:-}" ]; then
    PLATFORM="harmony"
  fi
fi

# 1. 探测工具与在线设备
HAS_ADB=0
HAS_HDC=0
command -v adb >/dev/null 2>&1 && HAS_ADB=1
command -v hdc >/dev/null 2>&1 && HAS_HDC=1

list_adb_devices() {
  adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1}' | tr -d '\r' || true
}

# 白名单解析：仅接受整行为 connect-key 格式（序列号或 IP:端口）的行，
# 避免 [Empty]、[Fail]、Connect server failed 等服务端提示被误当成设备
list_hdc_devices() {
  hdc list targets 2>/dev/null | tr -d '\r' \
    | awk '{ gsub(/^[[:space:]]+|[[:space:]]+$/, "") } /^[A-Za-z0-9._:-]+$/ { print }' || true
}

count_lines() {
  printf '%s\n' "$1" | sed '/^$/d' | wc -l | tr -d ' '
}

cleanup_hdc_fport() {
  local target="$1" port="$2"
  local remotes
  remotes=$(hdc -t "$target" fport ls 2>/dev/null | tr -d '\r' \
    | awk -v lp="tcp:${port}" '{
        for (i = 1; i < NF; i++) {
          if ($i == lp) { print $(i + 1); break }
        }
      }' || true)
  if [ -n "$remotes" ]; then
    while IFS= read -r old_remote; do
      [ -z "$old_remote" ] && continue
      hdc -t "$target" fport rm "tcp:${port}" "$old_remote" >/dev/null 2>&1 || true
    done <<< "$remotes"
  fi
}

# --stop 模式：清理指定端口上对应平台（auto 时清理两侧）的转发规则后退出
if [ "$STOP_MODE" -eq 1 ]; then
  if [ "$HAS_ADB" -eq 1 ] && { [ "$PLATFORM" = "auto" ] || [ "$PLATFORM" = "android" ]; }; then
    if [ -n "${ANDROID_SERIAL:-}" ]; then
      adb -s "$ANDROID_SERIAL" forward --remove "tcp:${LOCAL_PORT}" >/dev/null 2>&1 || true
    else
      STOP_ADB_DEVS=$(list_adb_devices)
      if [ -n "$STOP_ADB_DEVS" ]; then
        while IFS= read -r d; do
          [ -z "$d" ] && continue
          adb -s "$d" forward --remove "tcp:${LOCAL_PORT}" >/dev/null 2>&1 || true
        done <<< "$STOP_ADB_DEVS"
      else
        adb forward --remove "tcp:${LOCAL_PORT}" >/dev/null 2>&1 || true
      fi
    fi
  fi
  if [ "$HAS_HDC" -eq 1 ] && { [ "$PLATFORM" = "auto" ] || [ "$PLATFORM" = "harmony" ]; }; then
    if [ -n "${HDC_TARGET:-}" ]; then
      cleanup_hdc_fport "$HDC_TARGET" "$LOCAL_PORT"
    else
      STOP_HDC_DEVS=$(list_hdc_devices)
      if [ -n "$STOP_HDC_DEVS" ]; then
        while IFS= read -r d; do
          [ -z "$d" ] && continue
          cleanup_hdc_fport "$d" "$LOCAL_PORT"
        done <<< "$STOP_HDC_DEVS"
      fi
    fi
  fi
  echo "[OK] 已清理本地端口 ${LOCAL_PORT} 的 CDP 转发规则（platform=${PLATFORM}）。"
  exit 0
fi

ADB_DEVICES=""
ADB_COUNT=0
HDC_DEVICES=""
HDC_COUNT=0

if [ "$PLATFORM" = "android" ]; then
  if [ "$HAS_ADB" -eq 0 ]; then
    echo "[ERROR] 未检测到 adb，请先参考 references/setup-guide.md 安装 android-platform-tools。" >&2
    exit 2
  fi
  ADB_DEVICES=$(list_adb_devices)
  ADB_COUNT=$(count_lines "$ADB_DEVICES")
elif [ "$PLATFORM" = "harmony" ]; then
  if [ "$HAS_HDC" -eq 0 ]; then
    echo "[ERROR] 未检测到 hdc，请先参考 references/setup-guide.md 安装 HarmonyOS Command Line Tools 或配置 DevEco Studio SDK toolchains。" >&2
    exit 2
  fi
  HDC_DEVICES=$(list_hdc_devices)
  HDC_COUNT=$(count_lines "$HDC_DEVICES")
else
  # auto 模式：同时检查 adb 和 hdc
  if [ "$HAS_ADB" -eq 0 ] && [ "$HAS_HDC" -eq 0 ]; then
    echo "[ERROR] 未检测到 adb 或 hdc，请先参考 references/setup-guide.md 安装对应设备的命令行工具。" >&2
    exit 2
  fi
  if [ "$HAS_ADB" -eq 1 ]; then
    ADB_DEVICES=$(list_adb_devices)
    ADB_COUNT=$(count_lines "$ADB_DEVICES")
  fi
  if [ "$HAS_HDC" -eq 1 ]; then
    HDC_DEVICES=$(list_hdc_devices)
    HDC_COUNT=$(count_lines "$HDC_DEVICES")
  fi

  if [ "$ADB_COUNT" -gt 0 ] && [ "$HDC_COUNT" -gt 0 ]; then
    echo "[ERROR] 同时检测到 Android 与 HarmonyOS 在线设备，请通过 --platform 或环境变量指定目标平台：" >&2
    echo "  Android (adb): $(printf '%s' "$ADB_DEVICES" | tr '\n' ' ')" >&2
    echo "  HarmonyOS (hdc): $(printf '%s' "$HDC_DEVICES" | tr '\n' ' ')" >&2
    echo "示例: DEVICE_PLATFORM=harmony bash $0 ${PKG_FILTER}" >&2
    exit 4
  elif [ "$HDC_COUNT" -gt 0 ]; then
    PLATFORM="harmony"
  elif [ "$ADB_COUNT" -gt 0 ]; then
    PLATFORM="android"
  else
    echo "[ERROR] 未检测到已授权的 Android 或 HarmonyOS 在线设备，请检查 USB 连接与「允许 USB 调试」授权：" >&2
    [ "$HAS_ADB" -eq 1 ] && { echo "--- adb devices ---" >&2; adb devices >&2 || true; }
    [ "$HAS_HDC" -eq 1 ] && { echo "--- hdc list targets ---" >&2; hdc list targets >&2 || true; }
    exit 3
  fi
fi

# 2. 绑定目标设备与平台命令封装
DEVICE_ID=""
BRIDGE_PROC=""

if [ "$PLATFORM" = "android" ]; then
  if [ "$ADB_COUNT" -eq 0 ]; then
    echo "[ERROR] 未检测到已授权的 Android 设备，请检查 USB 连接与「允许 USB 调试」授权：" >&2
    adb devices >&2 || true
    exit 3
  fi
  if [ -n "${ANDROID_SERIAL:-}" ]; then
    DEVICE_ID="$ANDROID_SERIAL"
  elif [ "$ADB_COUNT" -gt 1 ]; then
    echo "[ERROR] 检测到多台 Android 在线设备，请通过 ANDROID_SERIAL 指定目标设备：" >&2
    adb devices -l >&2 || true
    exit 4
  else
    DEVICE_ID="$ADB_DEVICES"
  fi
  BRIDGE_PROC="adb"
  echo "[INFO] 目标平台: Android (adb), 设备: ${DEVICE_ID}"
else
  if [ "$HDC_COUNT" -eq 0 ]; then
    echo "[ERROR] 未检测到已授权的 HarmonyOS 设备，请检查 USB 连接、开发者模式与 USB 调试授权：" >&2
    hdc list targets >&2 || true
    exit 3
  fi
  if [ -n "${HDC_TARGET:-}" ]; then
    DEVICE_ID="$HDC_TARGET"
  elif [ "$HDC_COUNT" -gt 1 ]; then
    echo "[ERROR] 检测到多台 HarmonyOS 在线设备，请通过 HDC_TARGET 指定目标设备：" >&2
    hdc list targets -v >&2 || hdc list targets >&2 || true
    exit 4
  else
    DEVICE_ID="$HDC_DEVICES"
  fi
  BRIDGE_PROC="hdc"
  echo "[INFO] 目标平台: HarmonyOS (hdc), 设备: ${DEVICE_ID}"
fi

device_shell() {
  if [ "$PLATFORM" = "android" ]; then
    adb -s "$DEVICE_ID" shell "$@"
  else
    hdc -t "$DEVICE_ID" shell "$@"
  fi
}

# 3. 检查亮屏唤醒状态
if [ "$PLATFORM" = "android" ]; then
  WAKEFULNESS=$(device_shell dumpsys power 2>/dev/null | grep -m 1 -o "mWakefulness=[A-Za-z]*" | tr -d '\r' || true)
  echo "[INFO] 设备状态: ${WAKEFULNESS:-unknown}"
  if [ "$WAKEFULNESS" = "mWakefulness=Asleep" ] || [ "$WAKEFULNESS" = "mWakefulness=Dozing" ]; then
    echo "[WARN] 手机当前处于息屏状态，WebView 渲染线程可能被冻结导致 MCP 超时，请先手动点亮并解锁手机。"
  else
    # 亮屏但停留在锁屏界面时 WebView 同样会暂停（不同 Android 版本字段不同，尽力检测）
    KEYGUARD=$(device_shell "dumpsys window; dumpsys activity activities" 2>/dev/null \
      | grep -m 1 -Eo "(mDreamingLockscreen|mShowingLockscreen|isStatusBarKeyguard|mKeyguardShowing)=true" || true)
    if [ -n "$KEYGUARD" ]; then
      echo "[WARN] 手机当前停留在锁屏界面（${KEYGUARD}），WebView 可能处于暂停状态，请先解锁手机。"
    fi
  fi
else
  # HarmonyOS: 通过 PowerManagerService (SA 3301) 查询电源状态（不同版本输出字段可能不同，尽力检测）
  #   亮屏态: AWAKE / DIM；息屏或休眠态: INACTIVE / STAND_BY / DOZE / SLEEP / HIBERNATE / FREEZE / SHUTDOWN
  POWER_STATE=$(device_shell "hidumper -s 3301 -a -a" 2>/dev/null \
    | grep -m 1 -Eo "Current State:[[:space:]]*[A-Za-z_]+" | tr -d '\r' || true)
  echo "[INFO] 设备状态: ${POWER_STATE:-unknown}"
  if [ -z "$POWER_STATE" ]; then
    echo "[INFO] 未能从 hidumper 识别电源状态，请人工确认手机已亮屏解锁。"
  elif printf '%s' "$POWER_STATE" | grep -qiE "INACTIVE|STAND_?BY|DOZE|SLEEP|HIBERNATE|FREEZE|SHUTDOWN"; then
    echo "[WARN] 手机当前处于息屏/休眠状态，ArkWeb 渲染线程可能被冻结导致 MCP 超时，请先手动点亮并解锁手机。"
  else
    # 亮屏但停留在锁屏界面时 ArkWeb 同样可能暂停（ScreenLock 服务 SA 3704，字段随版本变化，尽力检测）
    SCREEN_LOCKED=$(device_shell "hidumper -s 3704 -a -all" 2>/dev/null \
      | grep -m 1 -Eio "screen_?locked[^A-Za-z0-9]*(true|1)([^A-Za-z0-9]|$)" | tr -d '\r' || true)
    if [ -n "$SCREEN_LOCKED" ]; then
      echo "[WARN] 手机当前停留在锁屏界面（${SCREEN_LOCKED}），ArkWeb 可能处于暂停状态，请先解锁手机。"
    fi
  fi
fi

# 4. 提取所有活跃 WebView / ArkWeb DevTools Socket 并反查包名
SOCKETS=$(device_shell cat /proc/net/unix 2>/dev/null | grep -ao "webview_devtools_remote_[0-9]*" | tr -d '\r' | sort -u || true)

if [ -z "$SOCKETS" ]; then
  echo "[ERROR] 未找到任何活跃的 webview_devtools_remote_* Socket。" >&2
  if [ "$PLATFORM" = "android" ]; then
    echo "        请确认手机已打开待测 App 的 WebView 页面，且为开启 setWebContentsDebuggingEnabled(true) 的测试包。" >&2
  else
    echo "        请确认手机已打开待测 App 的 ArkWeb 页面，且已开启 webview.WebviewController.setWebDebuggingAccess(true)。" >&2
  fi
  exit 5
fi

MATCHED_SOCKETS=()
MATCHED_INFO=()
EXACT_SOCKETS=()
EXACT_INFO=()
ALL_INFO=()

if [ "$PLATFORM" = "android" ]; then
  PS_SNAPSHOT=$(device_shell "ps -A 2>/dev/null || ps -ef 2>/dev/null || ps 2>/dev/null" 2>/dev/null | tr -d '\r' || true)
else
  # HarmonyOS 的 ps -A 会将 CMD 截断为 15 字符（如 .tongcheng.hmos），必须优先用 ps -ef 获取完整包名
  PS_SNAPSHOT=$(device_shell "ps -ef 2>/dev/null || ps -A 2>/dev/null || ps 2>/dev/null" 2>/dev/null | tr -d '\r' || true)
fi

lookup_process_name() {
  printf '%s\n' "$PS_SNAPSHOT" | awk -v p="$1" '
    NR == 1 {
      pid_col = 2; name_col = 0
      for (i = 1; i <= NF; i++) {
        if ($i == "PID") pid_col = i
        if ($i == "NAME" || $i == "CMD" || $i == "COMMAND" || $i == "ARGS") { name_col = i }
      }
      next
    }
    $pid_col == p { print (name_col > 0 && name_col <= NF ? $name_col : $NF); exit }
  ' || true
}

while IFS= read -r sock; do
  [ -z "$sock" ] && continue
  pid="${sock#webview_devtools_remote_}"
  pkg=$(lookup_process_name "$pid")
  if [ -z "$pkg" ]; then
    raw_cmd=$(device_shell "cat /proc/${pid}/cmdline 2>/dev/null | tr '\0' ' '" 2>/dev/null | tr -d '\r' | awk '{print $1}' || true)
    # hdc shell 会将远端 stderr 混入 stdout，过滤 shell 报错文本（如 /bin/sh: ...）
    if [ -n "$raw_cmd" ] && ! printf '%s' "$raw_cmd" | grep -qE '^(/bin/)?(sh|ash|mksh|bash):'; then
      pkg="$raw_cmd"
    fi
  fi
  # 已退出进程的残留 socket（ps 与 /proc 均无记录）跳过，避免干扰真实活跃进程
  if [ -z "$pkg" ] && [ -n "$PS_SNAPSHOT" ]; then
    continue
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

# 5. 清理同端口旧转发规则，并检查本地端口是否被非桥接进程占用
if [ "$PLATFORM" = "android" ]; then
  adb -s "$DEVICE_ID" forward --remove "tcp:${LOCAL_PORT}" >/dev/null 2>&1 || true
else
  # hdc fport rm 需要同时指定 local 与 remote 节点，先从 fport ls 中查出旧规则
  cleanup_hdc_fport "$DEVICE_ID" "$LOCAL_PORT"
fi

if command -v lsof >/dev/null 2>&1; then
  PORT_HOLDER=$(lsof -nP -iTCP:"${LOCAL_PORT}" -sTCP:LISTEN 2>/dev/null \
    | awk -v bp="$BRIDGE_PROC" 'NR>1 && $1!=bp {print $1"(PID "$2")"}' | sort -u | tr '\n' ' ' || true)
  if [ -n "$PORT_HOLDER" ]; then
    echo "[ERROR] 本地端口 ${LOCAL_PORT} 已被其他程序占用: ${PORT_HOLDER}" >&2
    echo "        常见为开启了远程调试的本机 Chrome 或另一平台桥接进程，请关闭该进程后重试，或传入第 2 个参数更换端口（需同步修改 MCP 的 --browserUrl）。" >&2
    exit 10
  fi
fi

# 6. 建立转发并验证 CDP 握手
if [ "$PLATFORM" = "android" ]; then
  FWD_RC=0
  FWD_OUT=$(adb -s "$DEVICE_ID" forward "tcp:${LOCAL_PORT}" "localabstract:${TARGET_SOCKET}" 2>&1) || FWD_RC=$?
  if [ "$FWD_RC" -ne 0 ]; then
    echo "[ERROR] adb forward 建立转发失败（exit ${FWD_RC}）: ${FWD_OUT}" >&2
    exit 8
  fi
else
  # set -e 下需显式捕获退出码，否则 hdc 返回非 0 时脚本会静默退出
  FPORT_RC=0
  FPORT_OUT=$(hdc -t "$DEVICE_ID" fport "tcp:${LOCAL_PORT}" "localabstract:${TARGET_SOCKET}" 2>&1) || FPORT_RC=$?
  if [ "$FPORT_RC" -ne 0 ] || printf '%s' "$FPORT_OUT" | grep -qiE "\[Fail\]|fail|error"; then
    echo "[ERROR] hdc fport 建立转发失败（exit ${FPORT_RC}）: ${FPORT_OUT}" >&2
    exit 8
  fi
fi
echo "[INFO] 端口转发已建立: tcp:${LOCAL_PORT} -> localabstract:${TARGET_SOCKET}"

# 二次确认本地端口的监听者确实是桥接进程（adb / hdc），防止握手请求落到本机 Chrome 等其他程序
if command -v lsof >/dev/null 2>&1; then
  LISTENERS=$(lsof -nP -iTCP:"${LOCAL_PORT}" -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {print $1}' | sort -u | tr '\n' ' ' || true)
  if [ -n "$LISTENERS" ] && ! printf ' %s ' "$LISTENERS" | grep -q " ${BRIDGE_PROC} "; then
    echo "[ERROR] 本地端口 ${LOCAL_PORT} 的监听进程为 ${LISTENERS}，不是 ${BRIDGE_PROC}，转发可能未生效。" >&2
    exit 10
  fi
fi

VERSION_JSON=$(curl -s --max-time 3 "http://127.0.0.1:${LOCAL_PORT}/json/version" || true)
if [ -z "$VERSION_JSON" ]; then
  echo "[ERROR] 无法连接 http://127.0.0.1:${LOCAL_PORT}/json/version，请确认手机未息屏且页面未关闭。" >&2
  exit 8
fi

if [ "$PLATFORM" = "android" ]; then
  if ! printf '%s' "$VERSION_JSON" | grep -q '"Android-Package"'; then
    echo "[ERROR] 端口 ${LOCAL_PORT} 返回的不是 Android WebView 响应（缺少 Android-Package 字段），可能连到了本机 Chrome：" >&2
    echo "$VERSION_JSON" >&2
    exit 9
  fi
else
  # HarmonyOS ArkWeb 的 /json/version 不包含 Android-Package，校验标准 CDP 字段
  if ! printf '%s' "$VERSION_JSON" | grep -q '"Browser"' || ! printf '%s' "$VERSION_JSON" | grep -q '"Protocol-Version"'; then
    echo "[ERROR] 端口 ${LOCAL_PORT} 返回的不是有效的 ArkWeb CDP 响应：" >&2
    echo "$VERSION_JSON" >&2
    exit 9
  fi
  # 桌面 Chrome 同样具备上述字段，额外通过 User-Agent 排除桌面浏览器（同时排除含 OpenHarmony/HarmonyOS/ArkWeb/Mobile 的移动端 UA 防误杀）
  if printf '%s' "$VERSION_JSON" | grep -qE '"User-Agent"[^}]*(Macintosh|Windows NT|X11)' \
     && ! printf '%s' "$VERSION_JSON" | grep -qiE '"User-Agent"[^}]*(OpenHarmony|HarmonyOS|ArkWeb|Mobile)'; then
    echo "[ERROR] 端口 ${LOCAL_PORT} 返回的是桌面浏览器响应（User-Agent 为桌面系统），可能连到了本机 Chrome：" >&2
    echo "$VERSION_JSON" >&2
    exit 9
  fi
fi

echo "[OK] CDP 握手成功:"
echo "$VERSION_JSON"

# 7. 标记前台可见页
#    Android: 前台页 = attached && visible && !empty；attached 但 !visible 为被上层容器遮挡的页面
#    HarmonyOS ArkWeb: 优先按相同规则解析；若 description 不含 attached/visible 字段，则列出全部 page 目标
PAGES_JSON=$(curl -s --max-time 3 "http://127.0.0.1:${LOCAL_PORT}/json" || true)
if [ -n "$PAGES_JSON" ]; then
  printf '%s\n' "$PAGES_JSON" | awk '
    function flush_obj() {
      if (otype == "page") {
        total++
        t = (title != "" ? title : "<无标题>")
        if (desc ~ /\\"attached\\":/) {
          has_vis_meta = 1
          if (desc ~ /\\"attached\\":true/ && desc !~ /\\"empty\\":true/) {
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
        } else {
          plain_count++
          plain[plain_count] = "  * " t "  " url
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
      if (has_vis_meta) {
        print "[INFO] 前台可见页（attached && visible）:"
        if (fg_count > 0) {
          for (i = 1; i <= fg_count; i++) print fg[i]
        } else {
          print "  (无) 请确认手机已亮屏解锁并停留在目标 H5 页面"
        }
        for (i = 1; i <= bg_count; i++) print bg[i]
      } else {
        print "[INFO] 可调试页面列表:"
        if (plain_count > 0) {
          for (i = 1; i <= plain_count; i++) print plain[i]
        } else {
          print "  (无) 请确认手机已亮屏解锁并停留在目标 H5 页面"
        }
      }
      # 混合场景：部分页面带可见性元数据、部分不带时，后者单独列出，避免遗漏
      if (has_vis_meta && plain_count > 0) {
        print "[INFO] 其他未提供可见性信息的页面（请按 URL / 标题判断）:"
        for (i = 1; i <= plain_count; i++) print plain[i]
      }
    }
  ' || true
fi
