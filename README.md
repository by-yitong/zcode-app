<div align="center">

<img src="assets/images/app_icon.png" width="96" alt="ZCode App 图标">

# ZCode App

**把桌面上的 ZCode AI 编程助手装进口袋 —— 手机上随时看进度、发指令、审变更。**

[![Release](https://img.shields.io/github/v/release/by-yitong/zcode-app?label=最新版&color=3B82F6)](https://github.com/by-yitong/zcode-app/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/by-yitong/zcode-app/total?label=下载量&color=22C55E)](https://github.com/by-yitong/zcode-app/releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.44+-02569B?logo=flutter)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android)](#下载安装)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)

</div>

ZCode（[zcode.z.ai](https://zcode.z.ai)）是智谱 AI 的 AI 编程助手，跑在你的电脑上。本仓库是它的**非官方原生移动客户端**（Flutter）：App 本身不做 AI 推理，而是通过 ZCode 的 Relay 中继协议连到你**在线的桌面端**，把对话、工具调用、文件变更实时流式渲染到手机上。电脑在跑任务，你在外面也能盯着、插话、批权限。

---

## 下载安装

到 [Releases](https://github.com/by-yitong/zcode-app/releases/latest) 下载最新的 `app-arm64-v8a-release.apk`，装到 Android 手机上即可（arm64，绝大多数近几年的手机都是）。

> iPhone / iPad 用户可前往 [@huiyi9420 维护的 iOS 社区版 Releases](https://github.com/huiyi9420/zcode-app/releases) 查看安装说明、下载适合自己设备的包（`.tipa` 适用于兼容的 TrollStore 环境，`.ipa` 未签名需自行签名；不是 App Store / TestFlight 版本）。iOS 安装或使用问题请到[社区版仓库 Issues](https://github.com/huiyi9420/zcode-app/issues) 反馈。

## 使用方式

1. 电脑上打开 ZCode 桌面端并保持在线（任务实际在电脑上跑，手机只是遥控器）。
2. 打开 App，用 ZCode 账号登录。
3. 在设备列表里选你的电脑（离线的会置灰选不了）。
4. 进工作区 → 打开任务 → 对话。模式切换、模型选择、权限确认都在聊天页里。

## 功能

| 模块 | 能力 |
|------|------|
| 🔐 **账号登录** | ZCode 账号 OAuth 登录，设备列表选电脑，登录态持久化；鉴权过期明确提示重登 |
| 🗂️ **工作区 / 任务** | 项目树 + 任务列表实时同步，本地缓存离线可看 |
| 💬 **对话** | 流式回复、思考过程、工具调用折叠卡、计划面板、权限确认内嵌卡片 |
| 🎛️ **控制** | 模式热切换（变更前确认 / 自动）、`/` 命令面板、模型与质量档位选择 |
| 📝 **Markdown / 代码** | 完整 markdown 渲染 + 代码高亮，点文件链接直接预览源码 |
| 🔀 **文件变更** | 每轮「N 个文件已更改」点进子页面看清单 + diff |
| 📁 **文件 / Git** | 工作区文件树、Git 状态与 diff 查看 |
| 📊 **用量统计** | GLM Coding Plan 配额、用量趋势 |
| 🔔 **后台保活** | 前台服务保活 + 本地通知，任务完成/待确认时提醒 |
| 📶 **连接稳定性** | 重连退避抖动、心跳探活识别半开连接、网络恢复立即重连 |
| 🎨 **主题** | 浅色 / 深色 / 跟随系统 |

## 工作原理

```
手机 App ──HTTPS──► 账号服务 (OAuth 拿 JWT → 换短时 terminal token)
   │
   └──WSS──► Relay 中继 (wss://zcode.z.ai/api/v1/remote/ws2)
                │
                └──► 你的电脑上的 ZCode 桌面端 (真正跑 Agent 和文件系统)
```

- 登录后 `GET /api/v1/remote/device` 拉设备列表，`POST /api/v1/remote/token` 换短时 token，再连 ws2 发 `auth_init`，`auth_ack.pair_status == matched` 即配对成功。
- 业务走 Workspace Bridge 上的 RPC（二进制帧：tag + varint 自描述编码），会话用 V4 协议订阅快照 + 增量帧。
- 协议最初为逆向实测；官方 [zai-org/ZCode](https://github.com/zai-org/ZCode) 开源后已对照其源码核对。规格沉淀在 [`docs/v4-API协议规格.md`](docs/v4-API协议规格.md)，是本仓库协议实现的权威参考。

## 从源码构建

环境：Flutter 3.44+ / Dart 3.12+，Android 设备或模拟器。

```bash
flutter pub get
flutter run          # 调试运行 (包名 com.zcode.zcode_app.debug, 与正式版并存)
flutter analyze      # 静态分析
flutter test         # 全部测试
```

正式包走 GitHub Actions：push `v*` tag 自动打包 arm64 APK 并发布 Release，发布说明取 `docs/release-notes/<tag>.md`。

### 目录结构

```
lib/
├── core/
│   ├── relay/        # ★ Relay 协议: 连接生命周期 / RPC 编解码 / 事件类型
│   ├── network/      # 账号 API / 重连策略
│   └── storage/  notifications/  services/
├── data/             # 手写模型 + repositories (无 codegen)
├── features/         # auth / chat / files / git / search / settings
├── providers/        # Riverpod 手写 Provider (app + chat)
└── shared/           # 设计令牌 / 路由 / 通用组件
docs/                 # 协议规格与设计文档
tool/                 # 协议探针脚本 (含真实凭据的文件已被 gitignore, 严禁提交)
```

## 文档

| 文件 | 内容 |
|------|------|
| [`docs/v4-API协议规格.md`](docs/v4-API协议规格.md) | **权威协议规格**（账号登录 / ws2 / V4 会话） |
| [`docs/API协议规格.md`](docs/API协议规格.md) | 早期协议规格（与 v4 文档冲突时以 v4 为准） |
| [`docs/开发方案.md`](docs/开发方案.md) | 整体架构 / 技术选型 |
| [`docs/ui-style-guide.md`](docs/ui-style-guide.md) | UI 设计规范 |
| [`CLAUDE.md`](CLAUDE.md) | 给 AI 协作者的项目导览（含大量实测坑位） |

## 参与贡献

欢迎 PR 和 Issue。改协议相关代码前请先看 `docs/v4-API协议规格.md`；提 PR 时跑一遍 `flutter analyze` + `flutter test`。

感谢每一位贡献者，特别感谢 [@huiyi9420](https://github.com/huiyi9420) 的连接稳定性 PR（退避抖动 / 鉴权失败即停 / 网络恢复立即重连）。

## 许可与声明

[MIT License](./LICENSE)。

本项目为个人开发的非官方客户端，与智谱 AI 及 ZCode 官方无任何关联。ZCode、智谱 AI、GLM 等名称版权归相应所有方所有。协议实现为独立研究成果，使用时请遵守 ZCode 的服务条款；桌面端必须在线，App 才能工作。
