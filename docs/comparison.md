# How Brim Compares

### vs. macOS Built-In Optimized Battery Charging

macOS's Optimized Battery Charging tries to guess your daily routine and temporarily pauses charging at 80% overnight. If your schedule is irregular — or if your MacBook stays plugged in at a desk most of the day — it often charges straight to 100% anyway.

Brim gives you **explicit, predictable control**:
- Choose any limit from **10%–100%** (including below macOS 27's built-in 80% slider floor).
- Add **Sailing Mode**, **Heat Protection**, **Auto Discharge**, **One-Time Top Up**, **Automated Calibration**, and **Cron Schedules**.
- Inspect real-time **3-Route Power Flow**, **per-cell voltage balance**, **USB-C PD profiles**, and **30-day telemetry charts**.

### vs. Paid & Electron-Based Battery Utilities

- **Free & Open Source (GPL-2.0)**: Full feature set — Sailing Mode, Heat Protection, Auto Discharge, Clamshell Discharge, Automated Calibration, Power Flow, `Swift Charts` Analytics Dashboard, Multi-Rule Cron Schedules, MagSafe LED, Low Power Mode automation, and Apple Shortcuts — with no paywalls, ads, or telemetry.
- **Native Swift 6 + Go Footprint**: No Electron or embedded browser (~27 MB physical RAM, 0.0% idle CPU, animations and energy sampling pause immediately when the popover is closed).
- **Modern Apple Silicon Backend Support**: Automatically adapts across Legacy SMC, Tahoe firmware limits, macOS 27 `PowerUIAgent` Native mode (plus experimental `no-drain`), and opt-in Adapter Mode, backed by full hardware-simulation unit tests.
- **CLI + GUI Parity**: Everything available in `Brim.app` is backed by the same `dev.brim.daemon` HTTP/SSE API and `brim` CLI, making it easy to script or run headlessly.
