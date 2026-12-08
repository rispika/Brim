<p align="center"><img src="docs/assets/icon.png" width="96" height="96" alt="Brim app icon"></p>
<h1 align="center">Brim</h1>
<p align="center">Charge control and battery monitoring for Apple Silicon MacBooks.</p>
<p align="center">English · <a href="README.zh-CN.md">简体中文</a> · <a href="https://github.com/rispika/Brim/releases">Download</a> · <a href="docs/usage.md">User guide</a></p>

Set a charge limit from the macOS menu bar, top up before you unplug, and see how power moves between the adapter, battery, and Mac. Brim includes a native menu bar app, a battery dashboard, report cards you can share, and a CLI for scripting.

**100% free and open source (GPL-2.0).** No subscription, no Pro tier, no telemetry: every feature is unlocked — Sailing Mode, heat protection, auto discharge, four-phase calibration, cell-voltage and USB-C PD diagnostics, 30-day history, and Apple Shortcuts.

**Requires an Apple Silicon MacBook with macOS 14 or later.** The app supports English and Simplified Chinese and uses native Liquid Glass on macOS 26 and later.

Brim follows your preferred macOS language by default. Choose **System**, **English**, or **简体中文** in **Settings → General → Language**.

![Brim menu bar popover, dashboard health banner, cell balance lab, USB-C PD ladder, and a battery report card](docs/assets/hero.png)

*Menu bar popover, battery analytics dashboard, and a one-click report card. [简体中文截图](docs/assets/hero-zh-CN.png)*

## Install

```bash
brew tap rispika/brim https://github.com/rispika/Brim
brew install --cask rispika/brim/brim
```

You can also download the DMG from [GitHub Releases](https://github.com/rispika/Brim/releases) and drag **Brim.app** into **Applications**. Open Brim and follow the setup wizard to authorize its local charging daemon. Then click the Brim menu bar icon to set your first charge limit.

For CLI-only setup, migration from `batt`, and clean uninstall, see the [installation guide](docs/installation.md).

## What you can do

- **Control charging.** Set a 10–100% charge limit on a precision dual-scale slider, or use Sailing Mode to keep the battery inside a visible lane such as 75–80%. Top up to 100% or a custom target once, then return to your usual limit.
- **Manage heat and discharge.** Pause charging above a temperature threshold while keeping wall power connected. Discharge on demand or automatically while plugged in, with a configurable minimum battery level.
- **See where power goes.** Check adapter, battery, and system wattage from the menu bar in one of seven icon styles. Open the dashboard for charge, power, temperature, and battery health trends, cell voltage balance, USB-C Power Delivery profiles, and a one-click report card for used-Mac listings.
- **Automate routines.** Schedule charging, discharge, and battery calibration. Use Apple Shortcuts for everyday actions or the CLI for scripts. Brim also supports macOS power modes and MagSafe indicator control on compatible hardware.

The menu bar popover has three free layout presets — Minimalist, Standard, and Power User — and the Settings window is organized into six tabs, ending with an **Open Source & Support Brim** page.

The charge-control backend depends on your Mac and macOS version. See the [compatibility matrix](docs/compatibility.md) for supported modes and hardware details.

## CLI

After setup, use the CLI bundled with the app. The [installation guide](docs/installation.md#optional-use-the-brim-cli-in-terminal) also shows how to make it available as `brim` on your `PATH`.

The CLI follows your terminal or macOS language. To choose explicitly, prefix a command with `BRIM_LANGUAGE=en` or `BRIM_LANGUAGE=zh-CN`. JSON keys and command syntax are the same in both languages.

```bash
brim=/Applications/Brim.app/Contents/Helpers/brim-daemon
"$brim" status
"$brim" limit 80
"$brim" charge target 90
"$brim" history --range 24h
```

## Build from source

Use Go 1.24.5+ and an Xcode toolchain with Swift 6 on an Apple Silicon Mac.

```bash
TMPDIR=/tmp make app
open bin/Brim.app

TMPDIR=/tmp make test
(cd app && TMPDIR=/tmp swift test)
```

Run `make build` to build just the daemon and CLI at `bin/brim`. The SwiftUI and AppKit app talks to the Go LaunchDaemon over a local Unix socket. See [Building & Testing](docs/building.md) for build targets and test details.

## Documentation

- [User guide](docs/usage.md) · Menu bar, dashboard, settings, and CLI
- [Battery calibration](docs/auto-calibration.md) · Calibration stages, controls, and scheduling
- [Comparison](docs/comparison.md) · Brim, macOS Optimized Battery Charging, and other tools
- [FAQ](docs/faq.md) · Sleep behavior, daemon conflicts, and troubleshooting

## License

[GPL-2.0](LICENSE). Brim builds on [batt](https://github.com/charlie0129/batt).
