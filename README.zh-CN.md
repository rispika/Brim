<p align="center"><img src="docs/assets/icon.png" width="96" height="96" alt="Brim 应用图标"></p>
<h1 align="center">Brim</h1>
<p align="center">为搭载 Apple 芯片的 MacBook 提供充电控制和电池监测。</p>
<p align="center"><a href="README.md">English</a> · 简体中文 · <a href="https://github.com/rispika/Brim/releases">下载</a> · <a href="docs/usage.md">使用指南（英文）</a> · <a href="VERSIONING.md">版本规范</a></p>

在 macOS 菜单栏设置充电上限，出门前临时补电，随时查看适配器、电池和 Mac 之间的功率流向。Brim 提供原生菜单栏应用、电池仪表盘、可分享的电池体检图卡，以及可用于脚本的命令行工具。

**100% 开源免费（GPL-2.0）。** 无订阅、无 Pro 锁、不追踪数据，全部功能直接开放：巡航模式、高温保护、自动放电、四阶段校准、电芯电压与 USB-C PD 深度体检、30 天历史，以及 Apple 快捷指令。

**适用于运行 macOS 14 或更高版本、搭载 Apple 芯片的 MacBook。** 应用支持英语和简体中文，并在 macOS 26 及以上版本使用原生 Liquid Glass 界面。

Brim 默认跟随 macOS 的首选语言。可在 **设置 → 通用 → 语言** 中选择 **跟随系统**、**English** 或 **简体中文**。

![Brim 菜单栏面板、仪表盘电池健康横幅、电芯电压均衡、USB-C PD 档位与电池体检分享卡](docs/assets/hero-zh-CN.png)

*菜单栏面板、电池分析仪表盘，以及一键生成的体检分享卡。*

## 智能护机

在**设置 → 自动化 → 定时任务**中添加情景。按列表顺序应用首个满足全部条件的情景。显示器和适配器名称支持忽略大小写的部分匹配，SSID 需完全一致。Brim 不申请定位权限。无法读取 SSID 时只跳过依赖 Wi-Fi 的规则。菜单栏应用停止发送上下文 90 秒后，守护进程仍可独立匹配适配器。手动设限会暂停当前情景 1 小时，单次充电期间则冻结情景切换。

运行 `brim ready-by 08:30 95` 预约下一个本地时间 08:30 前充至 95%。用 `brim ready-by` 查看倒计时，`brim ready-by cancel` 取消待启动预约，开始后用 `brim charge cancel` 停止。目标可选高于当前上限的 85%、90%、95% 或 100%。请保持电脑唤醒并连接电源。电池容量、实测充电功率或适配器功率及末段缓冲决定预计启动时间，高温保护和 macOS 原生策略依然生效。

菜单栏面板提示持续插电掉电和 PD 协商功率偏低。校准建议不会主动放电。仪表盘保留超过 30 天的 UTC 每日摘要。近 30 天收益按插电限充维持在 90% 以内的观测时长估算，跳过超过两分钟的采样间隔，无法直接测量未设限时会在高电量停留多久。

另见 [Raycast 扩展](integrations/raycast/) 和 [WidgetKit 签名说明](integrations/widget/)。

## 出行建议、外设电量和配置迁移

在**通用**设置开启日历建议后，打开菜单栏面板时会在本机匹配日程标题。macOS 要求授予完整日历访问权限才能读取日程。Brim 不写入或上传日程。关键词与扫描时长可调，默认扫描未来 24 小时。建议在出发前 30 分钟充满，时间较紧时改用日程开始时间。确认后才会安排单次充电，也可忽略本次日程。已有预约优先。

蓝牙外设监测默认关闭。开启后，面板和实时仪表盘显示 macOS 提供的电量，支持分别显示左右耳和充电盒。默认低于 20% 时提示。

在通用设置中导出配置，或在当前用户会话中运行以下命令。请先确保本机守护进程已启动。

```sh
brim config export --output brim.json
brim config import brim.json --dry-run
brim config import brim.json
```

省略 `--output` 可输出到标准输出。版本 1 的 JSON 配置包会替换其中列出的充电策略、按优先级排列的情景、Cron 规则和提醒，包括当前用户的通知偏好。应用前请预览变更字段并检查规则。导出的 Wi-Fi 情景已停用，SSID 已清空，请在本机补全后再启用。公开配置前请检查自定义名称。硬件标识、临时充电状态、历史、权限和日历数据不会导出。

在**诊断**设置可复制社区报告到 GitHub Issue，或保存 Markdown 与 JSON。报告包含机型、macOS 与 Darwin 版本、当前后端、能力探测结果和 USB-C PD 数据，不含日志和序列号。

## 安装

```bash
brew tap rispika/brim https://github.com/rispika/Brim
brew install --cask rispika/brim/brim
```

也可以从 [GitHub Releases](https://github.com/rispika/Brim/releases) 下载 DMG，将 **Brim.app** 拖到「应用程序」文件夹。首次打开时，按引导授权安装本地充电控制服务。完成后，点击菜单栏中的 Brim 图标，即可设置充电上限。

仅安装命令行工具、从 `batt` 迁移及完整卸载的步骤见[安装指南（英文）](docs/installation.md)。

## 主要功能

- **控制充电。** 在高精度双标尺滑块上把上限设在 10%–100%，或启用巡航模式，让电量维持在 75%–80% 等可见区间。需要出门时，可以临时充到 100% 或指定电量，达到目标后恢复原有上限。
- **管理温度和放电。** 电池超过设定温度时暂停充电，同时保持外接电源供电。插电时可以手动或自动放电，并设置最低电量保护。
- **查看功率流向。** 在菜单栏用 7 种图标样式之一查看适配器、电池和系统的实时功率。在仪表盘查看电量、功率、温度和电池健康趋势、电芯电压均衡和 USB-C PD 供电档位，并能一键生成二手验机用的体检图卡。
- **自动化日常操作。** 定时调整充电、放电或运行电池校准，使用 Apple 快捷指令执行常用操作，或通过 CLI 编写脚本。兼容设备还支持 macOS 电源模式和 MagSafe 指示灯控制。

菜单栏面板提供极简、护机标准、全能监控三套免费布局预设，设置窗口收拢为 6 栏，末栏是「开源与支持 Brim」。

Brim 会根据 Mac 硬件和 macOS 版本选择充电控制方式。支持的模式和硬件细节见[兼容性表（英文）](docs/compatibility.md)。

## 命令行

完成初始设置后，可以直接使用应用内附带的命令行工具。[安装指南（英文）](docs/installation.md#optional-use-the-brim-cli-in-terminal)也介绍了如何将 `brim` 加入 `PATH`。

CLI 默认跟随终端或 macOS 语言。可在命令前加 `BRIM_LANGUAGE=zh-CN` 或 `BRIM_LANGUAGE=en` 手动选择。两种语言使用相同的命令语法和 JSON 字段。

```bash
brim=/Applications/Brim.app/Contents/Helpers/brim-daemon
"$brim" status
"$brim" limit 80
"$brim" charge target 90
"$brim" history --range 24h
```

## 从源码构建

在搭载 Apple 芯片的 Mac 上准备 Go 1.24.5 或更高版本，以及包含 Swift 6 的 Xcode 工具链。

```bash
TMPDIR=/tmp make app
open bin/Brim.app

TMPDIR=/tmp make test
(cd app && TMPDIR=/tmp swift test)
```

只需构建守护进程和命令行工具时，可运行 `make build`，产物位于 `bin/brim`。应用使用 SwiftUI 和 AppKit，通过本地 Unix 套接字与 Go 编写的 LaunchDaemon 通信。更多构建目标和测试说明见[构建与测试（英文）](docs/building.md)。

## 项目文档

- [使用指南（英文）](docs/usage.md) · 菜单栏、仪表盘、设置和命令行
- [电池校准（英文）](docs/auto-calibration.md) · 校准阶段、控制方式和定时任务
- [功能对比（英文）](docs/comparison.md) · Brim、macOS 优化电池充电和其他工具
- [常见问题（英文）](docs/faq.md) · 睡眠行为、守护进程冲突与故障排查

## 许可证

[GPL-2.0](LICENSE)。Brim 基于 [batt](https://github.com/charlie0129/batt) 开发。
