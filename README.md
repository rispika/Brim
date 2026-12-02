<p align="center">
  <img src="docs/assets/icon.png" width="128" height="128" alt="Brim App Icon" />
</p>

<h1 align="center">Brim</h1>

<p align="center">
  Native macOS battery charge limiter, power monitor, and automation utility for Apple Silicon MacBooks.
</p>

Brim pairs a **privileged Go LaunchDaemon** (`dev.brim.daemon`, handling SMC / IOKit / macOS 27 `PowerUIAgent` control, thermal & floor safety guards, cron schedules, and NDJSON history logging) with a **native Swift 6 / SwiftUI + AppKit Menu Bar App** (`Brim.app`, ~27 MB physical memory footprint, 0.0% idle CPU).

On **macOS 26+**, Brim renders with native frosted Liquid Glass (`.regular` Gaussian blur, concentric corner geometry, interactive glass controls, floating Dashboard toolbar, and floating Settings sidebar), with a clean translucent fallback on **macOS 14–15**.

---

## Key Features

### Charge Control & Battery Protection
- **Adaptive Charge Limit (10%–100%)**: Automatically detects the best hardware backend per Mac via `GET /compatibility` — Legacy SMC keys, Tahoe firmware limits (`bfF0`/`bfD0`/`bfE0`), macOS 27 native `PowerUIAgent` limits (with optional `no-drain` policy), or opt-in AC Adapter cutoff mode.
- **Sailing Mode**: Set a lower hysteresis band (e.g., 75%–80%) to reduce micro-cycling, and double-click the slider to top back up to the upper limit on demand.
- **Top Up & Target Charge**: One-click temporary charge to 100% (or a custom target %) that automatically restores your configured limit once reached.
- **Manual & Automatic Discharge**: Run on battery while plugged in (timed or indefinite), or enable **Auto Discharge** to drain automatically whenever charge exceeds your limit — always guarded by a configurable minimum battery floor (default 15%).
- **Discharge in Clamshell Mode**: Optional `SleepDisabled` hold with durable snapshot recovery so your MacBook can discharge safely with the lid closed on an external display.
- **Heat Protection**: Hysteresis-based thermal guard (IOKit `AppleSmartBattery` temperature with SMC `TB0T`/`TB1T`/`TB2T` fallback on macOS 27) that pauses charging above a threshold (default 35 °C) and resumes once cooled, keeping wall power connected.
- **Automated Calibration**: Full-cycle recalibration state machine (`Discharge → Charge to 100% → Hold → Post-Hold → Restore`) with pause, resume, cancel, configurable thresholds/hold duration, and cron scheduling.

### Popover, Power Flow & Hardware Forensics
- **Compact & Full Popover Modes**: Toggle between a high-density Compact Popover (hero readout, limit slider, presets, Top Up / Discharge / Calibrate bar, and live Power Flow) and the Full Popover with quick `Heat Protection` / `Auto Discharge` toggles, macOS Power Mode selector (`Low Power / Automatic / High Power`), significant-energy apps, and collapsible hardware diagnostics.
- **3-Route Live Power Flow**: Real-time topology (`Adapter → System`, `Adapter → Battery`, `Battery → System`) showing directional wattage, USB-C PD wattage rating, and 0 W adapter anomaly warnings. Animations pause automatically when closed.
- **Hardware vs. macOS Charge %**: Click the percentage readout to switch between macOS's smoothed percentage and raw hardware mAh percentage.
- **Deep IOKit Hardware Forensics**: Inspect per-cell voltages and cell imbalance (`ΔmV`), internal resistance (`mΩ`), negotiated USB-C PD profiles, adapter efficiency loss, lifetime min/max temperature & voltage, and nominal vs. design capacity.
- **Apps Using Significant Energy**: On-demand `libproc` (`proc_pid_rusage`) sampler ranking top battery-draining GUI apps with one-click Quit (pauses and resets immediately when collapsed or closed).

### Analytics Dashboard (`Swift Charts`)
- **Live (2 s) + Historical Views**: Switch smoothly across `Live`, `1h`, `6h`, `24h`, `7d`, and `30d` without toolbar jitter or layout shifts.
- **4-Chart 2×2 Grid**: Charge & Limit, Power Flow History, Battery Temperature (with heat threshold reference line), and Battery Health & Capacity Trend — backed by a crash-safe, zero-dependency NDJSON store (`pkg/history`, 30-day retention).
- **Power Budget & Forensics Cards**: Live adapter headroom bar alongside Cell Balance, USB-C PD Profiles, and Battery Lifetime statistics.

### Automation & macOS Integration
- **Multi-Rule Cron Schedules**: Visual weekday/time editor or 5-field cron rules for `set_limit`, `top_up`, `discharge`, `restore_limit`, `calibrate`, and `low_power_mode`.
- **Low Power Mode Control**: Supports both macOS 15+/27 `powermode` (`low` / `automatic` / `high`) and legacy `lowpowermode`, with non-clobbering automatic activation during discharge or battery use.
- **MagSafe LED Control**: Mirror actual charging state, keep always off, or turn off during sleep.
- **5 Retina Menu Bar Icon Styles**: Battery + %, Battery Only, Percentage Only, Progress Ring, and Live Power (W) — template-rendered for crisp Light & Dark menu bars.
- **Apple Shortcuts (`AppIntents`)**: 9 native actions (`Set Charge Limit`, `Top Up`, `Cancel Top Up`, `Discharge`, `Sailing Range`, `MagSafe LED`, `Low Power Mode`, `Heat Protection`, `Get Battery Status`).
- **Notifications, Global Hotkeys & Login Item**: Per-category `UNUserNotificationCenter` alerts, dependency-free Carbon global hotkeys, and `SMAppService` launch at login.
- **8-Section Settings Center, Guided Setup & Clean Uninstall**: 4-step Onboarding Wizard, redacted diagnostics report exporter, bilingual UI (English / `简体中文`), and an Uninstaller that restores macOS default charging, adapter, sleep, and MagSafe LED state.

---

## Installation

### Homebrew Cask (Recommended)

```bash
brew tap rispika/brim https://github.com/rispika/Brim
brew install --cask rispika/brim/brim
```

### Direct Download (DMG / CLI Tarball)

Download `Brim-v1.0.0.dmg` (or `brim-v1.0.0-darwin-arm64.tar.gz` for CLI-only) from [GitHub Releases](https://github.com/rispika/Brim/releases). Drag `Brim.app` to `/Applications`, clear quarantine if macOS Gatekeeper warns (`sudo xattr -r -d com.apple.quarantine /Applications/Brim.app`), and complete the 4-step Onboarding Wizard.

---

## Building from Source

Requirements: **macOS 14.0+ (Apple Silicon)**, **Go 1.24.5+**, and **Xcode / Swift 6** toolchain.

```bash
# Build Go daemon/CLI + Swift 6 app and assemble bin/Brim.app
TMPDIR=/tmp make app

# Build CLI/Daemon binary only (bin/brim)
make build

# Run Go race test suite
TMPDIR=/tmp make test

# Run Swift 6 BrimCore test suite (60 tests)
cd app && TMPDIR=/tmp swift test
```

Launch `bin/Brim.app` (or copy it to `/Applications`) and complete the 4-step Onboarding Wizard to install `dev.brim.daemon`.

> **Tip**: Setting `TMPDIR=/tmp` avoids macOS's 104-byte Unix domain socket path limit when running tests from long temporary directories.

---

## CLI Quick Reference

The daemon binary also acts as the `brim` CLI (bundled at `Brim.app/Contents/Helpers/brim-daemon` or built as `bin/brim`):

```bash
brim status                                        # Charge, temperature, adapter specs & protection state
brim limit 80                                      # Set upper charge limit to 80%
brim lower-limit-delta 5                           # Enable 75%–80% Sailing Mode
brim charge full                                   # One-time Top Up to 100%
brim charge target 90                              # One-time charge to 90%
brim adapter disable --for 2h                      # Run on battery for 2 hours while plugged in
brim heat-protection enable --threshold 35 --hysteresis 3
brim auto-discharge enable --min-battery 15
brim low-power mode low                            # Switch between low / automatic / high
brim history --range 24h                           # Query 24-hour telemetry summary (--json supported)
brim automation list                               # Manage multi-rule Cron schedules
brim calibration start                             # Run automated battery calibration
```

---

## Architecture

- **`cmd/batt` & `pkg/`**: Root LaunchDaemon (`dev.brim.daemon`) listening on `/var/run/brim.sock` (HTTP JSON + SSE `/event`), storing config at `/etc/brim.json`, sleep-hold recovery state at `/etc/batt.sleep.json`, logs at `/tmp/brim.log`, and 30-day telemetry history in NDJSON files (`pkg/history`).
- **`app/Sources/BrimCore`**: Swift 6 strict-concurrency library — Unix Domain Socket HTTP/1.1 + chunked SSE client (`DaemonClient`), observable `BrimStore`, `EnergySampler`, `AppPreferences`, `BrimL10n`, `DaemonInstaller`, and `DiagnosticsExporter`.
- **`app/Sources/Brim`**: Native AppKit + SwiftUI menu bar shell, `NSPanel` popover (`MenuBarController`), `Swift Charts` Analytics Dashboard, 8-section Settings Center, Onboarding Wizard, `AppIntents`, and macOS native services.

---

## Documentation

- [Installation Guide](docs/installation.md) — Installing `Brim.app`, daemon setup, migrating from `batt`, and clean uninstall
- [Usage Guide](docs/usage.md) — Complete walkthrough of the Popover, Dashboard, Settings Center, and `brim` CLI
- [Compatibility Matrix](docs/compatibility.md) — Apple Silicon firmware modes, macOS 27 `PowerUIAgent` / `no-drain`, and adapter mode
- [Auto Calibration](docs/auto-calibration.md) — Calibration state machine, safety guarantees, GUI & CLI controls
- [Building & Testing](docs/building.md) — Build targets, icon generation, Go hardware-simulation tests, and Swift 6 tests
- [Comparison](docs/comparison.md) — How Brim compares to macOS Optimized Charging and other tools
- [FAQ](docs/faq.md) — Common questions, sleep behavior, daemon conflicts, and troubleshooting

---

## License

GPL-2.0 — based on and extended from [batt](https://github.com/charlie0129/batt).
