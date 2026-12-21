# Agent Hub for iOS

自建 Agent Hub 服务器（Claude Code / Codex / DeepSeek 的 Web 控制台）的原生 SwiftUI 客户端，采用 iOS 26 Liquid Glass 设计，支持 iPhone 与 iPad。

## 功能

- 服务器地址 + 用户名 / 密码 / 二步验证登录，会话 Cookie 保存在钥匙串
- 项目 → 工作空间 → 会话三栏导航（iPhone 自动折叠为堆栈）
- 对话模式：SSE 实时流、Markdown、代码块复制、可折叠工具调用（Edit diff、Bash、Read、Grep/Glob、TodoWrite、思考过程）
- 发送 / 排队 / 中断，权限请求（允许、总是允许、拒绝、批准计划、AskUserQuestion），权限模式与模型切换
- 新建对话或终端、历史会话恢复与分叉、消息队列管理、图片附件
- tmux 终端（WKWebView 内嵌 xterm.js，附带按键栏）、Claude Desktop 页面（管理员）
- 前台运行时的忙碌 / 等待确认通知；中文为主，英文本地化

## 构建

需要 macOS + Xcode 27（iOS 27 SDK，部署目标 iOS 26.0）与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)：

```sh
brew install xcodegen
xcodegen generate
open AgentHub.xcodeproj
```

本地签名：新建 `Config/Local.xcconfig`（已忽略）写入 `DEVELOPMENT_TEAM = XXXXXXXXXX` 和 `AH_BUNDLE_ID = 你的.bundle.id`。

修改界面文字后运行 `python3 scripts/strings.py` 重新生成字符串目录（英文翻译在 `scripts/en.json`）。

## CI / 发布

| 工作流 | 触发 | 作用 |
| --- | --- | --- |
| `ios.yml` › Compile check | 每次 push / PR | 模拟器编译，无签名 |
| `ios.yml` › TestFlight | 推送 `v*` 标签或手动 | 自动签名归档并上传 TestFlight，构建号 = run number |
| `app-store-review.yml` | 手动 | fastlane deliver 上传元数据并提交审核 |

需要的 Secrets：`ASC_KEY_ID`、`ASC_ISSUER_ID`、`ASC_KEY_P8`（.p8 的 base64）、`APPLE_TEAM_ID`；提交审核另需 `REVIEW_FIRST_NAME`、`REVIEW_LAST_NAME`、`REVIEW_PHONE`、`REVIEW_EMAIL`、`REVIEW_DEMO_USER`、`REVIEW_DEMO_PASSWORD`、`REVIEW_SERVER_URL`。仓库变量：`BUNDLE_ID`（必填，App ID），可选 `BUILD_NUMBER_OFFSET`。

## 说明

- 只支持 HTTPS（无 ATS 例外）：服务器需要有效证书，建议用反向代理（Caddy / Nginx）加 Let's Encrypt。不带协议的地址默认补 `https://`。
- iOS 不允许后台常驻 SSE，通知只在 App 处于前台时送达；后台推送请使用服务器自带的 ntfy / Bark。
- 隐私说明见 [PRIVACY.md](PRIVACY.md)。
