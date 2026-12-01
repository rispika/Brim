# Brim

Native macOS battery charge limiter, power monitor, and automation utility for Apple Silicon MacBooks.

Brim combines a **Root Go Daemon** (`brim-daemon`, responsible for SMC / IOKit / macOS 27 `PowerUIAgent` hardware control, safety guards, scheduling, and history logging) with a **native Swift 6 / SwiftUI + AppKit Menu Bar App** (`Brim.app`, ~27 MB physical memory footprint, 0.0% idle CPU).

---

## Key Features

### Charge Control & Battery Longevity
- **Adaptive Charge Limit (10%–100%)**: Supports legacy SMC charge keys, Tahoe firmware limits, macOS 27 native `PowerUIAgent` charge limits, and AC Adapter cutoff mode — automatically detected per Mac via `GET /compatibility`.
- **Sailing Mode**: Define a lower hysteresis band (e.g., 75%–80%) to prevent constant micro-cycling, with **double-click on the slider** to top back up to your limit on demand.
- **Top Up**: One-click temporary charge to 100% that automatically restores your configured limit once reached.
- **Manual & Automatic Discharge**: Run on battery while plugged in, automatically discharge down to your lowered limit, and enforce an emergency minimum battery floor (default 15%) that always restores wall power.
- **Discharge in Clamshell Mode**: Optional sleep assertion hold so your MacBook can safely discharge while closed on an external display.
- **Heat Protection**: Hysteresis-based thermal protection (IOKit `AppleSmartBattery` temperature with automatic SMC `TB0T`/`TB1T`/`TB2T` sensor fallback on macOS 27) that pauses charging above your threshold (default 35 °C) and resumes once cooled.
- **Automated Calibration**: Full-cycle recalibration state machine (Discharge → Charge to 100% → Hold → Post-Hold → Restore) with pause, resume, cancel, and live phase progress.

### Power Telemetry, Dashboard & Monitoring
- **Live Power Flow Visualization**: Real-time 3-node topology (`Adapter → System ↔ Battery`) with directional wattage, PD adapter specs, and 0 W power delivery anomaly warning. All animations pause automatically when the popover is closed.
- **Hardware vs. macOS Charge %**: Click the percentage readout to toggle between macOS's displayed charge and raw hardware mAh percentage.
- **Apps Using Significant Energy**: On-demand `libproc` (`proc_pid_rusage`) sampler ranking top battery-draining GUI apps with one-click Quit (pauses & resets immediately when collapsed or closed).
- **Analytics Dashboard (`Swift Charts`)**: Interactive 1h / 6h / 24h / 7d / 30d history charts for Charge & Limit, Power Flow, Battery Temperature (with heat threshold line), and Battery Health, backed by a crash-safe, zero-dependency NDJSON time-series store (`pkg/history`).

### Automation & macOS Ecosystem
- **Multi-Rule Cron Schedules**: Visual weekday + time editor (or raw 5-field cron) automating `set_limit`, `top_up`, `discharge`, `restore_limit`, `calibrate`, and `low_power_mode`.
- **Low Power Mode Integration**: Compatible with both macOS 15+/27 `powermode` and legacy `lowpowermode`, with non-clobbering automatic activation during discharge or battery use.
- **MagSafe LED Control**: Sync with charging state, keep always off, or automatically turn off during sleep.
- **5 Retina Menu Bar Icon Styles**: Battery + %, Battery Only, Percentage Only, Progress Ring, and Live Power (W) — template-rendered for Light & Dark wallpapers.
- **Apple Shortcuts (`AppIntents`)**: 9 native Shortcuts actions (`Set Charge Limit`, `Top Up`, `Discharge`, `Sailing Range`, `MagSafe LED`, `Low Power Mode`, `Heat Protection`, `Get Battery Status`).
- **System Notifications, Global Hotkeys & Login Item**: Per-category `UNUserNotificationCenter` alerts, dependency-free Carbon global hotkeys, and `SMAppService` launch at login.
- **Guided Setup & Safe Uninstall**: 4-step Onboarding Wizard, redacted diagnostics report exporter, and a clean Uninstaller that restores macOS default charging, wall power, sleep settings, and MagSafe LED.
- **Bilingual UI**: Full English and Simplified Chinese (`简体中文`) support.

---

## Building from Source

Requirements: macOS 14.0+ (Apple Silicon), Go 1.24+, Xcode / Swift 6 toolchain.

```bash
# Build Go CLI + Swift 6 App and assemble bin/Brim.app
make app

# Build CLI/Daemon binary only (bin/brim)
make build

# Run full Go race test suite
TMPDIR=/tmp make test

# Run Swift 6 BrimCore test suite
cd app && TMPDIR=/tmp swift test
```

Open `bin/Brim.app` and follow the built-in 4-step Onboarding Wizard to install the privileged `dev.brim.daemon` LaunchDaemon.

---

## CLI Quick Reference

```bash
brim status                              # Live charge, temperature, adapter specs & protection status
brim limit 80                            # Set upper charge limit to 80%
brim lower-limit-delta 5                 # Enable 75%–80% Sailing Mode
brim charge full                         # One-time Top Up to 100%
brim heat-protection enable --threshold 35 --hysteresis 3
brim auto-discharge enable --min-battery 15
brim low-power status                    # Inspect macOS Low Power Mode state
brim history --range 24h                 # Query 24-hour telemetry history summary
brim automation list                     # Manage multi-rule Cron schedules
```

---

## Architecture

- **`cmd/batt` & `pkg/`**: Root LaunchDaemon (`dev.brim.daemon`) listening on `/var/run/brim.sock` (HTTP JSON + SSE `/event`), persisting config at `/etc/brim.json` and history/schedules alongside daemon state.
- **`app/Sources/BrimCore`**: Swift 6 strict-concurrency library — Unix Domain Socket HTTP/1.1 + chunked SSE client, observable `BrimStore`, `EnergySampler`, `AppPreferences`, `BrimL10n`, `DaemonInstaller`, and `DiagnosticsExporter`.
- **`app/Sources/Brim`**: Native AppKit + SwiftUI menu bar shell, custom popover views, `Swift Charts` Dashboard, 8-section Settings Center, Onboarding Wizard, `AppIntents`, and macOS native services.

---

## License

GPL-2.0 — based on and extended from [batt](https://github.com/charlie0129/batt).
