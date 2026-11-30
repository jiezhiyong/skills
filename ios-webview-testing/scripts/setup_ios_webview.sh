#!/usr/bin/env bash
# iOS 真机 WKWebView / Safari CDP 桥接启动与诊断脚本
# 用法:
#   bash setup_ios_webview.sh [bundle_id_or_keyword] [local_port]
#   bash setup_ios_webview.sh --stop [local_port]
# 环境变量:
#   IOS_UDID  多台 iOS 设备同时连接时指定目标设备 UDID
# 说明:
#   - 桥接服务仅监听 127.0.0.1，不对外暴露端口。
#   - 所有 JSON 均先落盘到临时文件，再由固定的内联脚本以 json.load 只读解析，不执行任何外部数据。

set -euo pipefail

ACTION="start"
BUNDLE_FILTER=""
LOCAL_PORT="9223"

if [ "${1:-}" = "--stop" ]; then
  ACTION="stop"
  LOCAL_PORT="${2:-9223}"
else
  BUNDLE_FILTER="${1:-}"
  LOCAL_PORT="${2:-9223}"
fi

if ! [[ "$LOCAL_PORT" =~ ^[0-9]+$ ]] || [ "$LOCAL_PORT" -lt 1 ] || [ "$LOCAL_PORT" -gt 65535 ]; then
  echo "[ERROR] local_port 必须为 1-65535 之间的数字，当前值: ${LOCAL_PORT}" >&2
  exit 1
fi
if [ -n "${IOS_UDID:-}" ] && ! [[ "$IOS_UDID" =~ ^[A-Za-z0-9-]+$ ]]; then
  echo "[ERROR] IOS_UDID 格式非法（仅允许字母、数字与 -）: ${IOS_UDID}" >&2
  exit 1
fi

# 运行时文件放在当前用户私有目录，避免 /tmp 下可预测路径被伪造
RUN_DIR="${HOME}/.ios-webview-testing/run"
mkdir -p "$RUN_DIR"
chmod 700 "$RUN_DIR" 2>/dev/null || true
PID_FILE="${RUN_DIR}/cdp_${LOCAL_PORT}.pid"
UDID_FILE="${RUN_DIR}/cdp_${LOCAL_PORT}.udid"
LOG_FILE="${RUN_DIR}/cdp_${LOCAL_PORT}.log"

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# 仅当 PID 对应进程确为 pymobiledevice3 时才允许 kill，防止 PID 复用导致误杀
is_bridge_pid() {
  local pid="$1"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  ps -p "$pid" -o command= 2>/dev/null | grep -q 'pymobiledevice3'
}

port_listeners() {
  command -v lsof >/dev/null 2>&1 || return 0
  lsof -nP -t -iTCP:"${LOCAL_PORT}" -sTCP:LISTEN 2>/dev/null || true
}

wait_port_free() {
  local i
  for i in $(seq 1 15); do
    [ -z "$(port_listeners)" ] && return 0
    sleep 0.2
  done
  return 1
}

if [ "$ACTION" = "stop" ]; then
  STOPPED=0
  if [ -f "$PID_FILE" ]; then
    OLD_PID=$(cat "$PID_FILE" 2>/dev/null || true)
    if is_bridge_pid "$OLD_PID"; then
      kill "$OLD_PID" 2>/dev/null || true
      STOPPED=1
      echo "[INFO] 已停止 iOS CDP 桥接服务 (PID: ${OLD_PID}, Port: ${LOCAL_PORT})"
    fi
  fi
  # PID 文件丢失或失效时，按端口兜底清理残留的 pymobiledevice3 桥接进程
  for pid in $(port_listeners); do
    if is_bridge_pid "$pid"; then
      kill "$pid" 2>/dev/null || true
      STOPPED=1
      echo "[INFO] 已清理端口 ${LOCAL_PORT} 上残留的 pymobiledevice3 进程 (PID: ${pid})"
    fi
  done
  rm -f "$PID_FILE" "$UDID_FILE"
  if [ "$STOPPED" -eq 1 ]; then
    wait_port_free || echo "[WARN] 端口 ${LOCAL_PORT} 仍未释放，请稍后重试。" >&2
  else
    echo "[INFO] 端口 ${LOCAL_PORT} 上未发现运行中的 iOS CDP 桥接服务。"
  fi
  exit 0
fi

# 1. 检查依赖
for bin in pymobiledevice3 python3 curl; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    echo "[ERROR] 未检测到 ${bin}，请由用户参考 references/setup-guide.md 自行安装后重试。" >&2
    exit 2
  fi
done

# 2. 检查 USB 连接的 iOS 设备
pymobiledevice3 usbmux list >"$TMP_DIR/devices.json" 2>/dev/null || echo "[]" >"$TMP_DIR/devices.json"
DEVICE_INFO=$(python3 - "$TMP_DIR/devices.json" "${IOS_UDID:-}" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        devs = json.load(f)
except Exception:
    devs = []
usb = [d for d in devs if isinstance(d, dict) and d.get("ConnectionType") == "USB"]
want = sys.argv[2].strip()
def line(d):
    return f"  - {d.get('DeviceName')} ({d.get('UniqueDeviceID')}) iOS {d.get('ProductVersion')}"
if not usb:
    print("NONE")
elif want:
    hit = [d for d in usb if want in (d.get("UniqueDeviceID"), d.get("Identifier"))]
    if not hit:
        print("NOT_FOUND")
        for d in usb:
            print(line(d))
    else:
        d = hit[0]
        print(f"OK|{d.get('UniqueDeviceID')}|{d.get('DeviceName')}|{d.get('ProductVersion')}")
elif len(usb) > 1:
    print("MULTI")
    for d in usb:
        print(line(d))
else:
    d = usb[0]
    print(f"OK|{d.get('UniqueDeviceID')}|{d.get('DeviceName')}|{d.get('ProductVersion')}")
PY
)

FIRST_LINE=$(printf '%s\n' "$DEVICE_INFO" | head -n 1)
case "$FIRST_LINE" in
  NONE)
    echo "[ERROR] 未检测到通过 USB 连接的 iOS 设备，请使用数据线连接并在手机端点击「信任」。" >&2
    exit 3 ;;
  MULTI)
    echo "[ERROR] 检测到多台 USB 连接的 iOS 设备，请通过 IOS_UDID 指定目标设备：" >&2
    printf '%s\n' "$DEVICE_INFO" | tail -n +2 >&2
    exit 4 ;;
  NOT_FOUND)
    echo "[ERROR] 未找到 IOS_UDID=${IOS_UDID} 对应的 USB 设备，当前在线设备：" >&2
    printf '%s\n' "$DEVICE_INFO" | tail -n +2 >&2
    exit 4 ;;
esac

TARGET_UDID=$(printf '%s' "$FIRST_LINE" | cut -d'|' -f2)
TARGET_NAME=$(printf '%s' "$FIRST_LINE" | cut -d'|' -f3)
TARGET_VER=$(printf '%s' "$FIRST_LINE" | cut -d'|' -f4)
echo "[INFO] 已锁定真机: ${TARGET_NAME} (UDID: ${TARGET_UDID}, iOS ${TARGET_VER})"

# 3. 若指定了 App 包名/关键字，输出签名信息（仅作参考，最终以可调试页面数为准）
if [ -n "$BUNDLE_FILTER" ]; then
  echo "[INFO] 检查目标 App 签名信息 (过滤: ${BUNDLE_FILTER})..."
  if pymobiledevice3 apps list --udid "$TARGET_UDID" --type User >"$TMP_DIR/apps.json" 2>/dev/null; then
    python3 - "$TMP_DIR/apps.json" "$BUNDLE_FILTER" <<'PY' || true
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        data = json.load(f)
except Exception:
    data = {}
flt = sys.argv[2].lower()
hits = []
for bid, info in (data or {}).items():
    name = info.get("CFBundleDisplayName") or info.get("CFBundleName") or ""
    if flt in bid.lower() or flt in name.lower():
        hits.append((bid, name, (info.get("Entitlements") or {}).get("get-task-allow")))
if not hits:
    print(f'[WARN] 未在已安装用户 App 中匹配到 "{sys.argv[2]}"（若调试 Safari 可忽略）。')
for bid, name, gta in hits:
    kind = "Development 调试签名" if gta is True else "非 Development 签名，如企业/Ad-Hoc/TestFlight"
    print(f"[INFO] {bid} ({name}): get-task-allow={gta}（{kind}）")
if any(g is not True for _, _, g in hits):
    print("       提示：iOS 16.4+ 下签名不是决定因素，App 代码设置 webView.isInspectable=YES 并打开 App 内 WebView 调试开关即可调试；")
    print("       以下方「可调试页面数」为准，为 0 时再按 references/setup-guide.md 排查。")
PY
  else
    echo "[WARN] 获取已安装 App 列表失败，跳过签名信息检查。"
  fi
fi

# 4. 检查本地端口状态：若已有 pymobiledevice3 CDP 服务运行则复用
is_bridge_ready() {
  curl -s --max-time 2 "http://127.0.0.1:${LOCAL_PORT}/json/version" -o "$TMP_DIR/version.json" 2>/dev/null || return 1
  grep -q '"User-Agent"[[:space:]]*:[[:space:]]*"pymobiledevice3"' "$TMP_DIR/version.json"
}

if is_bridge_ready; then
  OLD_UDID=$(cat "$UDID_FILE" 2>/dev/null || true)
  if [ -n "$OLD_UDID" ] && [ "$OLD_UDID" != "$TARGET_UDID" ]; then
    echo "[ERROR] 端口 ${LOCAL_PORT} 上的桥接服务连接的是另一台设备 (${OLD_UDID})，" >&2
    echo "        请先执行: bash $0 --stop ${LOCAL_PORT}，再重新运行本脚本。" >&2
    exit 11
  fi
  echo "[INFO] 端口 ${LOCAL_PORT} 已有 pymobiledevice3 CDP 服务运行，直接复用。"
else
  HOLDERS=$(port_listeners)
  if [ -n "$HOLDERS" ]; then
    echo "[ERROR] 本地端口 ${LOCAL_PORT} 已被其他程序占用 (PID: $(echo $HOLDERS))。" >&2
    echo "        请关闭该进程后重试，或传入第 2 个参数更换端口（需同步修改 ios-webview MCP 的 --browserUrl）。" >&2
    exit 10
  fi

  nohup pymobiledevice3 webinspector cdp --udid "$TARGET_UDID" --host 127.0.0.1 --port "$LOCAL_PORT" >"$LOG_FILE" 2>&1 </dev/null &
  NEW_PID=$!
  echo "$NEW_PID" >"$PID_FILE"
  echo "$TARGET_UDID" >"$UDID_FILE"
  echo "[INFO] 正在启动 iOS CDP 桥接服务 (PID: ${NEW_PID}, 127.0.0.1:${LOCAL_PORT})..."

  READY=0
  for _ in $(seq 1 20); do
    sleep 0.5
    if is_bridge_ready; then
      READY=1
      break
    fi
    if ! kill -0 "$NEW_PID" 2>/dev/null; then
      echo "[ERROR] CDP 桥接服务启动失败，日志 (${LOG_FILE}) 末尾如下：" >&2
      tail -n 20 "$LOG_FILE" >&2 || true
      rm -f "$PID_FILE" "$UDID_FILE"
      exit 8
    fi
  done

  if [ "$READY" -ne 1 ]; then
    kill "$NEW_PID" 2>/dev/null || true
    rm -f "$PID_FILE" "$UDID_FILE"
    echo "[ERROR] 等待 http://127.0.0.1:${LOCAL_PORT}/json/version 超时，已停止本次启动的进程，请检查日志: ${LOG_FILE}" >&2
    exit 8
  fi
fi

echo "[OK] iOS CDP 握手成功 (http://127.0.0.1:${LOCAL_PORT})"

# 5. 列出当前可调试页面（只读解析页面标题/URL/ID）
curl -s --max-time 3 "http://127.0.0.1:${LOCAL_PORT}/json" -o "$TMP_DIR/pages.json" 2>/dev/null || echo "[]" >"$TMP_DIR/pages.json"
python3 - "$TMP_DIR/pages.json" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        pages = json.load(f)
except Exception:
    pages = []
if not isinstance(pages, list):
    pages = []
print(f"[INFO] 当前可调试页面总数: {len(pages)}")
if not pages:
    print("  (无) 请依次确认：")
    print("    1) 手机已亮屏解锁，并停留在目标网页/WebView；")
    print("    2) App 内置的 WebView 调试开关（Debug Tools/开发者设置）已打开，并重新进入 H5 页面；")
    print("    3) 已开启「设置 → App → Safari 浏览器 → 高级 → 网页检查器」；")
    print("    4) App 代码已设置 webView.isInspectable=YES（且未仅限 #ifdef DEBUG），详见 references/setup-guide.md。")
else:
    for p in pages:
        title = (p.get("title") or "<无标题>")[:80]
        url = (p.get("url") or "")[:160]
        print(f"  * [{p.get('id') or ''}] {title}  {url}")
PY
