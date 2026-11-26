# 环境安装与配置引导（`adb` & `android-webview` MCP）

仅在检测到本机未安装 `adb` 或当前会话未加载 `android-webview` MCP 时按需参考本文件。

---

## 一、安装与配置 `adb`

### 1. 检测状态

```bash
command -v adb && adb version
```

### 2. 按操作系统安装

征得用户同意后，Agent 可直接执行对应包管理器命令协助安装：

- **macOS**：
  ```bash
  brew install --cask android-platform-tools
  ```
  > 未安装 Homebrew 时，从 [Android Platform-Tools 官方页面](https://developer.android.com/tools/releases/platform-tools) 下载解压，并在 `~/.zshrc` 追加 `export PATH="$PATH:/path/to/platform-tools"` 后执行 `source ~/.zshrc`。

- **Windows**：
  ```powershell
  winget install Google.PlatformTools
  # 或使用 Chocolatey: choco install adb
  ```
  > 手动安装需将解压后的 `platform-tools` 目录加入系统环境变量 `Path` 并重开终端。

- **Linux (Ubuntu / Debian)**：
  ```bash
  sudo apt update && sudo apt install -y android-tools-adb
  ```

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

## 二、配置 `android-webview` MCP

`android-webview` MCP 复用 `chrome-devtools-mcp@latest`，通过 `--browserUrl http://127.0.0.1:9222` 连接 `adb forward` 映射出来的本地 CDP 端口。

### 前置条件
- 本地已安装 Node.js（建议 ≥ 20，确保 `npx` 可用）。

### 标准 MCP 配置

```json
{
  "mcpServers": {
    "android-webview": {
      "command": "npx",
      "args": [
        "-y",
        "chrome-devtools-mcp@latest",
        "--browserUrl",
        "http://127.0.0.1:9222"
      ]
    }
  }
}
```

### 常见客户端配置入口

- **Antigravity**：编辑 `~/.gemini/config/mcp_config.json`（或在界面 设置 → MCP Servers 中添加并启用）。
- **Claude Code**：执行命令一键添加：
  ```bash
  claude mcp add android-webview -- npx -y chrome-devtools-mcp@latest --browserUrl http://127.0.0.1:9222
  ```
- **Cursor**：编辑 `~/.cursor/mcp.json`（或在 Settings → MCP 中添加）。

### 生效方式

保存配置后，在客户端刷新 MCP 服务或重开会话，确认工具列表中出现 `android-webview`（`list_pages`、`take_snapshot` 等）即可开始测试。若用户同意，Agent 可在确认配置文件路径后直接协助写入。
