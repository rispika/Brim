<p align="center"><img src="docs/assets/icon.png" width="96" height="96" alt="Brim 应用图标"></p>
<h1 align="center">Brim</h1>
<p align="center">为搭载 Apple 芯片的 MacBook 提供充电控制和电池监测。</p>
<p align="center"><a href="README.md">English</a> · 简体中文 · <a href="https://github.com/rispika/Brim/releases">下载</a> · <a href="docs/usage.md">使用指南（英文）</a></p>

在 macOS 菜单栏设置充电上限，出门前临时补电，随时查看适配器、电池和 Mac 之间的功率流向。Brim 提供原生菜单栏应用、电池仪表盘、可分享的电池体检图卡，以及可用于脚本的命令行工具。

**100% 开源免费（GPL-2.0）。** 无订阅、无 Pro 锁、不追踪数据，全部功能直接开放：巡航模式、高温保护、自动放电、四阶段校准、电芯电压与 USB-C PD 深度体检、30 天历史，以及 Apple 快捷指令。

**适用于运行 macOS 14 或更高版本、搭载 Apple 芯片的 MacBook。** 应用支持英语和简体中文，并在 macOS 26 及以上版本使用原生 Liquid Glass 界面。

Brim 默认跟随 macOS 的首选语言。可在 **设置 → 通用 → 语言** 中选择 **跟随系统**、**English** 或 **简体中文**。

![Brim 菜单栏面板、仪表盘电池健康横幅、电芯电压均衡、USB-C PD 档位与电池体检分享卡](docs/assets/hero-zh-CN.png)

*菜单栏面板、电池分析仪表盘，以及一键生成的体检分享卡。*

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
