# Agent Skills

A curated collection of reusable [Agent Skills](https://agentskills.io/) for AI coding agents (Claude Code, Cursor, Antigravity, Codex, etc.).

面向 AI 编程助手的通用技能合集，遵循 [Agent Skills](https://agentskills.io/) 开放规范。

## Installation / 安装

Install all skills or a specific skill via [`skills`](https://skills.sh/):

```bash
# Install a specific skill / 安装单个技能
npx skills add jiezhiyong/skills --skill android-webview-testing

# Install globally / 全局安装
npx skills add jiezhiyong/skills --skill android-webview-testing -g
```

## Available Skills / 技能列表

| Skill | Description |
|---|---|
| [`android-webview-testing`](android-webview-testing/SKILL.md) | Automated testing & debugging workflow for Android & HarmonyOS (ArkWeb) real-device WebView / Hybrid H5 pages via `adb` / `hdc` CDP forwarding + `android-webview` (`chrome-devtools-mcp`) + native controls (`adb` / `uitest`). / 基于 Android 与鸿蒙（HarmonyOS NEXT ArkWeb）真机 `adb` / `hdc` CDP 端口转发 + `android-webview` MCP + 原生控件的双轨 Hybrid H5 自动化测试与抓包工作流。 |
| [`ios-webview-testing`](ios-webview-testing/SKILL.md) | Dual-track automated testing & debugging workflow for iOS real-device WKWebView / Hybrid H5 pages via `pymobiledevice3 webinspector cdp` + `ios-webview` (`chrome-devtools-mcp`) + WebDriverAgent native controls. / 基于 iOS 真机 `pymobiledevice3` CDP 桥接 + `ios-webview` MCP + WebDriverAgent 原生控件的双轨 Hybrid H5 自动化测试与抓包工作流。 |

## License

[MIT](LICENSE)
