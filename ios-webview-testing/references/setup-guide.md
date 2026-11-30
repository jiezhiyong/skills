# 环境安装与配置引导（iOS 真机双轨架构）

仅在检测到本机缺少依赖、真机未就绪或当前会话未加载 iOS 调试 MCP 时按需参考本文件。

> **执行边界**：本文件中的安装、系统设置与 MCP 配置步骤**均由用户在本地自行完成**。Agent 只负责检测并说明缺失项，不代为执行安装命令、提权命令（`sudo`）、设备安全设置变更，也不修改客户端 MCP 配置文件。

---

## 一、基础环境准备（macOS）

### 1. Xcode（仅原生轨道首次安装 WDA 时需要）

H5 轨道只依赖 `pymobiledevice3`，**不需要 Xcode**。只有首次签名安装 WebDriverAgent 时才需要完整 Xcode：

- 由用户从 App Store 安装 Xcode，打开一次并同意许可协议。
- 若 `xcode-select -p` 输出的是 `/Library/Developer/CommandLineTools`，由用户在 **Xcode → Settings → Locations → Command Line Tools** 下拉框中选择当前 Xcode 版本（图形界面操作，系统会自行弹出授权框）。

### 2. 安装 iOS 通信与调试基础工具

由用户安装**固定版本**的 `pymobiledevice3`（支持 iOS 17/18+ 无需 `sudo` 的 userspace 通道、设备管理、USB 端口转发与 WebInspector CDP 桥接；本技能基于 `11.65.0` 验证）：

```bash
uv tool install pymobiledevice3==11.65.0
```

验证 USB 连接：
```bash
pymobiledevice3 usbmux list
```

---

## 二、iPhone 真机端设置（iOS 16.4 / 17 / 18+）

1. **USB 连接并信任电脑**：用数据线将 iPhone 连接至 Mac，在手机弹窗中点击「信任」并输入锁屏密码。
2. **开启开发者模式**（由用户在手机上操作）：
   - 进入「设置 → 隐私与安全性 → 开发者模式」→ 打开，按提示重启手机并确认开启。
   - **找不到「开发者模式」菜单时**：iOS 16+ 默认隐藏该入口，需先用**支持数据传输的 USB 线**连接 Mac 并在手机端点击「信任」，然后由用户任选其一唤出菜单：
     - **命令行唤出**：用户在终端执行 `pymobiledevice3 amfi reveal-developer-mode`，仅让菜单显示出来，开关仍需在手机上手动打开；
     - **Xcode 唤出**：打开 Xcode → 菜单栏 `Window → Devices and Simulators`（`Shift + Cmd + 2`），选中目标设备即可自动显示该菜单。
   - Agent **不得**代为执行任何会修改设备安全设置的命令，开发者模式开关必须由用户在手机上手动确认。
3. **开启 UI 自动化**（供 WDA 使用）：
   - 进入「设置 → 开发者」→ 打开 **启用 UI 自动化（Enable UI Automation）**。
4. **开启网页检查器**（供 H5 轨道使用）：
   - iOS 18+：「设置 → App → Safari 浏览器 → 高级」→ 打开 **网页检查器（Web Inspector）**。
   - iOS 17 及更早：「设置 → Safari 浏览器 → 高级」→ 打开 **网页检查器（Web Inspector）**。
5. **待测 App 要求**：
   - **代码开关 `webView.isInspectable = YES`（iOS 16.4+ 核心条件）**：客户端需在创建 `WKWebView` 时显式设置 `webView.inspectable = YES`（Swift 为 `webView.isInspectable = true`），且**不能仅包裹在 `#ifdef DEBUG` 宏内**（企业/测试包常以 Release 配置编译，会导致代码被裁掉）。实测在 iOS 16.4+ 下，只要已开启 `isInspectable = YES`，企业签名包即使 `get-task-allow = false` 也能直接调试，**签名不是决定因素**。
     - **先检查 App 内置调试开关**：不少测试/DEV 包虽已编译 `setInspectable:`，但默认关闭，需先在 App 内的 **Debug Tools / 开发者设置** 中手动打开「WebView 调试开关」并重新打开 H5 页面。
     - **如何确认 `webView.isInspectable` 是否已开启**：
       1. **静态扫描 `.ipa`（有安装包时最快）**：解压后扫描主二进制及 `Frameworks` 是否编译进了 ObjC selector `setInspectable:`（搜不到即未开启或被编译宏裁掉）：
          ```bash
          WORK_DIR=$(mktemp -d)
          unzip -q YourApp.ipa -d "$WORK_DIR"
          APP_DIR=$(echo "$WORK_DIR"/Payload/*.app)
          codesign -d --entitlements :- "$APP_DIR" 2>/dev/null | grep -A1 "get-task-allow"
          strings "$APP_DIR"/* "$APP_DIR"/Frameworks/*.framework/* 2>/dev/null | grep -i "setInspectable:"
          rm -rf "$WORK_DIR"
          ```
       2. **运行时排除法（最权威）**：手机「网页检查器」已开、App 内调试开关已开、Safari 普通网页可见，唯独该 App 内嵌 H5 不可见时，即可断定代码层 `isInspectable` 为 `NO`。
       3. **客户端代码确认**：让客户端检查 `WKWebView` 基类是否已开启 `inspectable = YES` 且在测试/DEV 环境生效。
     - **TestFlight 包**：iOS 16.4+ 同样可调试（`isInspectable` 与签名解耦），但 TestFlight 由苹果直接下发到手机，**拿不到 `.ipa`**，且主二进制经 FairPlay 加密，**无法静态扫描**。只能向客户端开发确认两点：① App 内是否有 WebView 调试开关；② `WKWebView` 基类是否设置了 `inspectable = YES` 且未仅限 `#ifdef DEBUG`；或直接真机实测。
   - **以上都满足但仍不可见时（少数旧系统或特殊包）**，可选 3 种解法：
     1. **申请 Development 签名测试包（最标准）**：将真机 UDID 加入公司开发者后台测试设备列表，由客户端打出 Development 签名包（`get-task-allow = true`）。
     2. **本地重签 `.ipa`（仅限本公司自有且已获授权的测试包）**：由用户使用公司 Apple Development 证书 + Xcode 将 `.ipa` 重签为 `get-task-allow = true` 后安装（修改 Bundle ID 可与原包共存；Universal Links 等绑定原包名的能力会失效）。**不得用于重签第三方或未授权的 App。**
     3. **改用 iOS 模拟器包（`.app`）**：在 Mac iOS Simulator 中运行，无真机签名限制。

---

## 三、H5 轨道配置（`pymobiledevice3` CDP 桥接 + `ios-webview` MCP）

`pymobiledevice3 webinspector cdp` 可直接将 iOS WebKit Inspector 桥接为标准 Chrome DevTools Protocol (CDP) 服务（脚本固定绑定 `http://127.0.0.1:9223`，仅本机可访问；避开 `android-webview` 占用的 `9222` 端口），因此可直接复用官方 `chrome-devtools-mcp`。

### 前置条件
- 本地已安装 Node.js（建议 ≥ 20）与 `pymobiledevice3`。
- 由用户在本地自行安装固定版本的 `chrome-devtools-mcp`（推荐全局安装后直接调用本地可执行文件，避免运行时从外部仓库动态拉取未锁定版本）：
  ```bash
  npm install -g chrome-devtools-mcp@<version>
  ```

### 标准 MCP 配置

```json
{
  "mcpServers": {
    "ios-webview": {
      "command": "chrome-devtools-mcp",
      "args": [
        "--browserUrl",
        "http://127.0.0.1:9223"
      ]
    }
  }
}
```

### 常见客户端配置入口

- **Antigravity**：由用户手动编辑 `~/.gemini/config/mcp_config.json`（或在界面 设置 → MCP Servers 中添加并启用）。
- **Claude Code**：由用户在终端执行：
  ```bash
  claude mcp add ios-webview -- chrome-devtools-mcp --browserUrl http://127.0.0.1:9223
  ```
- **Cursor**：由用户手动编辑 `~/.cursor/mcp.json`（或在 Settings → MCP 中添加）。

### 生效方式

请由用户自行保存配置并在客户端刷新 MCP 服务或重开会话（Agent 不主动修改客户端 MCP 配置文件），确认工具列表中出现 `ios-webview`（`list_pages`、`evaluate_script`、`list_network_requests` 等）即可开始测试。若后续重启过 `9223` CDP 桥接且 `list_pages` 返回空或报旧连接缓存错误，在客户端刷新一次 `ios-webview` MCP 即可恢复。

### 单客户端独占与 Web 检查器（备用）

- **单客户端独占机制**：iOS `webinspectord` 同一时间只允许 **1 个调试端 attach 到同一个页面**（仅启动 `9223` 服务列出页面清单时不会加锁；真正执行 MCP 操作或打开检查器窗口连入该页面后才会锁定）。
  - 当 `ios-webview` MCP 正在占用某页面时，Mac Safari「开发」菜单中的该页面会**变灰不可点击**；反之，若 Mac Safari 已打开该页面的检查器窗口，MCP 也会无法接管（典型报错 `Page.getFrameTree` 无响应）。
  - **切回 Mac Safari 手动调试或清除残留会话**：执行 `bash <skill-dir>/scripts/setup_ios_webview.sh --stop` 停止 `9223` 桥接即可立即释放占用（PID 文件丢失时脚本也会按端口兜底清理残留桥接进程）。
- **Web 检查器（备用：`http://127.0.0.1:9223/`）**：`pymobiledevice3 webinspector cdp` 内置了基于 Chrome DevTools 前端的本地 Web 检查器。因经过纯 Python 通道与 CDP↔WebKit 实时协议翻译，其图形界面流畅度远不如 Mac Safari 原生检查器，仅作为自动化期间临时查看的**备用方案**；日常人工调试建议停掉桥接后使用 Mac Safari，自动化操作走 `ios-webview` MCP。

---

## 四、原生轨道配置（WebDriverAgent 签名与启动，按需）

仅在需要自动化操作 App 原生导航栏、系统弹窗、拉起 App 或整机全屏截图时配置；纯 H5 内部调试可跳过。

### 1. 拉取 WebDriverAgent 工程（由用户执行，固定版本）

```bash
mkdir -p ~/.ios-webview-testing
git clone --depth 1 --branch v16.15.3 https://github.com/appium/WebDriverAgent.git ~/.ios-webview-testing/WebDriverAgent
open ~/.ios-webview-testing/WebDriverAgent/WebDriverAgent.xcodeproj
```

> 本技能基于 WDA `v16.15.3` 验证；如需升级，请先查看 appium/WebDriverAgent 的 Release 说明后再替换 tag。

### 2. 在 Xcode 中配置签名并安装到真机

1. **登录 Apple ID**：`Xcode → Settings (Cmd + ,) → Accounts` → 添加 Apple ID（免费 Personal Team 签名有效期 7 天；公司开发者账号 1 年）。
2. **配置两个 Target 的 iOS 签名**（`macOS` 区域保持默认无需填写）：
   - 左侧点击工程根节点 `WebDriverAgent`，依次选中 **`WebDriverAgentLib`** 与 **`WebDriverAgentRunner`** → 切到 **`Signing & Capabilities`**。
   - 勾选 **`Automatically manage signing`**，**`Team`** 选择你的账号。
   - 修改 **`iOS → Bundle Identifier`** 为全局唯一值（默认 `com.facebook.*` 会冲突），例如：
     - `com.yourname.WebDriverAgentLib`
     - `com.yourname.WebDriverAgentRunner`
   - **注意（Xcode 界面刷新问题）**：修改完每个 Target 后务必按 **`Cmd + S`** 保存；若切到 `WebDriverAgentRunner` 时右侧面板未刷新，可先切到 `Build Settings` 再切回 `Signing & Capabilities` 强制刷新，确认已生成 `Xcode Managed Profile` 和 `Apple Development` 证书。
3. **选择运行目标并启动**：
   - Xcode 顶部栏左侧 Scheme 切换为 **`WebDriverAgentRunner`**（不要停留在 `IntegrationApp`），右侧设备选择目标 iPhone。
   - 按 **`Cmd + U`**（或菜单 `Product → Test`）编译安装并启动。
4. **首次信任证书**：若提示 `Untrusted Developer`，在 iPhone 上进入 **`设置 → 通用 → VPN与设备管理`** 信任你的开发者账号，再回 Xcode 按一次 **`Cmd + U`**。
5. **确认启动成功**：Xcode 底部控制台出现 `ServerURLHere->http://...:8100<-ServerURLHere` 即表示安装成功，之后可关闭 Xcode。

### 3. 日常启动与证书续签（无需每次打开 Xcode）

首次用 Xcode 签名安装一次后，日常使用**无需再打开 Xcode**，直接通过一条命令拉起已安装的 WDA，并建立仅监听本机的 `127.0.0.1:8100` 端口转发（底层调用无需 `sudo` 的 `pymobiledevice3 developer dvt xcuitest <*.WebDriverAgentRunner.xctrunner>`）：

```bash
bash <skill-dir>/scripts/wda_helper.sh start
bash <skill-dir>/scripts/wda_helper.sh status
```

| 阶段 | 操作方式 | 说明 |
| :--- | :--- | :--- |
| **首次安装** | Xcode 打开工程 → 配置签名 → `Cmd + U` | 只需做一次，把 `WebDriverAgentRunner` 装到手机并信任证书 |
| **日常使用（有效期内）** | 关闭 Xcode，执行 `wda_helper.sh start` | 自动发现手机上的 `*.WebDriverAgentRunner.xctrunner` 并后台启动 + 转发 `8100` |
| **证书过期续签** | 回 Xcode 按一次 `Cmd + U` | 个人免费 Apple ID（Personal Team）有效期 **7 天**；公司/付费开发者账号 **1 年** |

*(若已在 Xcode 中手动运行着 WDA，可只执行 `bash <skill-dir>/scripts/wda_helper.sh forward` 建立转发。看到 `[OK] WDA Ready` 以及当前前台 App、屏幕尺寸，即表示原生轨道已就绪。运行时 PID/日志文件统一存放在 `~/.ios-webview-testing/run/`。)*
