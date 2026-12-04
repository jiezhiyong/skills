# 环境安装与配置引导（`adb` / `hdc` & `android-webview` MCP）

仅在检测到本机未安装对应设备工具（Android 与 HarmonyOS 4.x 及以下用 `adb`；HarmonyOS NEXT 5.x+ 用 `hdc`）或当前会话未加载 `android-webview` MCP 时按需参考本文件。

---

## 一、安装与配置 `adb`（Android 及 HarmonyOS 4.x 及以下）

### 1. 检测状态

```bash
command -v adb && adb version
```

### 2. 按操作系统安装

请由用户在本地终端自行安装 `platform-tools`（Agent 不自动执行提权安装命令）：

- **macOS**：
  ```bash
  brew install --cask android-platform-tools
  ```
  > 未安装 Homebrew 时，从 [Android Platform-Tools 官方页面](https://developer.android.com/tools/releases/platform-tools) 下载解压，并在 `~/.zshrc` 追加 `export PATH="$PATH:/path/to/platform-tools"` 后执行 `source ~/.zshrc`。

- **Windows**：
  ```powershell
  winget install Google.PlatformTools
  ```
  > 手动安装需从上述官方页面下载解压，将 `platform-tools` 目录加入系统环境变量 `Path` 并重开终端。

- **Linux**：
  从 [Android Platform-Tools 官方页面](https://developer.android.com/tools/releases/platform-tools) 下载压缩包解压，并将目录加入 `~/.bashrc` 或 `~/.zshrc` 的 `PATH` 中（或使用对应发行版的包管理器安装 `android-tools-adb`）。

### 3. 开启手机端 USB 调试并验证

1. 手机进入「设置 → 关于手机」，连续点击版本号开启「开发者选项」。
2. 在「开发者选项」中打开 **USB 调试**（部分国产机型还需开启「USB 调试（安全设置）」以允许模拟点击）。
3. 数据线连接电脑，在手机弹窗中点击 **允许 USB 调试**。
4. 验证连接状态：
   ```bash
   adb version && adb devices
   ```
   确认设备状态为 `device`（若显示 `unauthorized`，请重新插拔并在手机端确认授权）。

---

## 二、安装与配置 `hdc`（HarmonyOS NEXT / 5.x+ 纯血鸿蒙）

> **版本区分**：HarmonyOS 4.x 及以下仍兼容 Android 调试协议，请直接按上方第一节使用 `adb`；HarmonyOS NEXT（5.x+ / OpenHarmony）不再支持 `adb`，需使用 `hdc`。

### 1. 检测状态

```bash
command -v hdc && hdc version
```

### 2. 获取并配置 `hdc`

请由用户在本地自行安装以下任一官方工具包，并将 `toolchains` 目录加入 `PATH`（Agent 不自动执行安装或修改系统环境变量）：

- **方式 A（已安装 DevEco Studio，推荐）**：
  - **macOS**：`hdc` 通常位于 `/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains`（可在 `~/.zshrc` 中追加 `export PATH="$PATH:/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains"` 后执行 `source ~/.zshrc`）。
  - **Windows**：通常位于 `<DevEco Studio 安装目录>\sdk\default\openharmony\toolchains`，加入系统环境变量 `Path` 并重开终端。
- **方式 B（仅安装命令行工具，无需完整 IDE）**：
  从华为开发者联盟下载官方 **Command Line Tools for HarmonyOS**，解压后将其中 `sdk/default/openharmony/toolchains` 加入 `PATH`。
  > **注意**：若本机装有多个版本 SDK，请确保 `PATH` 指向最新且唯一的 `hdc`，避免版本冲突导致 `hdc list targets` 返回 `[Empty]`。

### 3. 开启鸿蒙手机端 USB 调试并验证

1. 手机进入「设置 → 关于本机」，连续点击 **软件版本** 开启「开发者模式」（首次开启需重启设备）。
2. 进入「设置 → 系统 → 开发者选项」，开启 **USB 调试**。
3. 数据线连接电脑，在手机弹窗中点击 **允许 / 信任此电脑**。
4. 验证连接状态：
   ```bash
   hdc version && hdc list targets
   ```
   应输出设备 connect-key（如序列号）；若返回 `[Empty]`，检查数据线、设备授权弹窗，或执行 `hdc kill` 重启服务后重试。

### 4. 待测鸿蒙 App 的 ArkWeb 调试前提

待测应用必须在代码（或 DEV 包调试开关）中开启 ArkWeb 调试权限，否则 `cat /proc/net/unix` 不会出现 `webview_devtools_remote_<pid>`：

```typescript
import { webview } from '@kit.ArkWeb';

webview.WebviewController.setWebDebuggingAccess(true);
```

---

## 三、配置 `android-webview` MCP（Android 与鸿蒙共用）

`android-webview` MCP 复用官方 `chrome-devtools-mcp`，通过 `--browserUrl http://127.0.0.1:9222` 连接 `adb forward` 或 `hdc fport` 映射出来的本地 CDP 端口。Android 与 HarmonyOS NEXT 共用同一份 MCP 配置，无需额外新增 MCP 服务。建议由用户自行在本地安装固定版本后配置到 AI 客户端中。

### 前置条件
- 本地已安装 Node.js（建议 ≥ 20）。
- 由用户在本地自行安装固定版本的 `chrome-devtools-mcp`（推荐全局安装后直接调用本地可执行文件，避免运行时从外部仓库动态拉取未锁定版本）：
  ```bash
  npm install -g chrome-devtools-mcp@1.14.0
  ```

### 标准 MCP 配置

```json
{
  "mcpServers": {
    "android-webview": {
      "command": "chrome-devtools-mcp",
      "args": [
        "--browserUrl",
        "http://127.0.0.1:9222"
      ]
    }
  }
}
```

### 常见客户端配置入口

- **Antigravity**：手动编辑 `~/.gemini/config/mcp_config.json`（或在界面 设置 → MCP Servers 中添加并启用）。
- **Claude Code**：由用户在终端执行：
  ```bash
  claude mcp add android-webview -- chrome-devtools-mcp --browserUrl http://127.0.0.1:9222
  ```
- **Cursor**：手动编辑 `~/.cursor/mcp.json`（或在 Settings → MCP 中添加）。

### 生效方式

请由用户自行保存配置并在客户端刷新 MCP 服务或重开会话（Agent 不主动修改客户端 MCP 配置文件），确认工具列表中出现 `android-webview`（`list_pages`、`take_snapshot` 等）即可开始测试。
