# Usage Guide

> **Recommended macOS Setting**: Turn off **System Settings → Battery → Battery Health (`i`) → Optimized Battery Charging** so macOS does not conflict with Brim's charge limit. When using direct SMC or firmware control, also disable macOS's built-in charge limit slider. In macOS 27 Native mode, Brim manages the native charge limit directly.

---

## Menu Bar Popover (`Brim.app`)

Click the Brim icon in your menu bar to open the popover:

- **Header Controls**:
  - **Compact / Full Toggle**: Switches between Compact Mode (hero readout, limit slider, presets, quick action bar, and live Power Flow) and Full Mode (adds protection toggles, Power Mode, significant-energy apps, and collapsible hardware diagnostics).
  - **Analytics Dashboard**: Opens the full-window `Swift Charts` telemetry dashboard.
  - **Settings**: Opens the 8-section Settings Center.
  - **Pin**: Keeps the popover floating above other windows while you inspect live power draw.
- **Hero & Charge Limit Card**:
  - **Percentage Readout**: Click the percentage (`macOS` / `Hardware`) to toggle between macOS's displayed charge and raw hardware mAh charge.
  - **Status Line**: Displays battery temperature, battery health %, estimated time remaining, and the active backend (`Native`, `Firmware`, `Legacy`, or `Adapter`).
  - **Limit Slider & Presets (`60% / 80% / 90% / 100%`)**: Drag or pick a preset from 10% to 100%. Double-click the slider in Sailing Mode to top up to your upper limit immediately.
- **Quick Action Bar**:
  - **Top Up (`充满`)**: Temporarily charge to 100% (or pick a custom one-time target % from the menu) and automatically restore your charge limit once finished.
  - **Discharge (`放电`)**: Cut wall power so the Mac runs from battery even while plugged in (supports timed presets like 1h / 2h / 4h / 8h or indefinite, guarded by the minimum battery floor).
  - **Calibrate (`校准`)**: Start, pause, resume, or cancel a full battery calibration cycle.
- **Protection Quick Strip** (Full Mode):
  - **Heat Protection (`温控`)**: One-click toggle for thermal charge pausing (default 35 °C threshold, 3 °C cooling hysteresis).
  - **Auto Discharge (`自动放电`)**: One-click toggle that automatically runs on battery whenever charge is above your configured limit (stopping at the limit or the emergency minimum floor, default 15%).
- **3-Route Power Flow**:
  - Visualizes `Adapter → System`, `Adapter → Battery`, and `Battery → System` wattage in real time, along with USB-C PD wattage rating and a 0 W power-delivery warning when an adapter provides no current.
- **Power Mode**: Switch macOS between `Low Power`, `Automatic`, and `High Power` directly from the popover.
- **Apps Using Significant Energy**: Expand to rank top battery-draining GUI apps via `libproc` (`proc_pid_rusage`) with one-click Quit. Sampling stops immediately when collapsed or closed.
- **Battery & Power Diagnostics**: Expand for 13 real-time hardware metrics including per-cell voltages, cell imbalance (`ΔmV`), internal resistance (`mΩ`), adapter efficiency loss, voltage/amperage, cycle count, and design vs. nominal capacity.

---

## Analytics Dashboard

Open the Dashboard from the popover header or menu bar right-click menu:

- **Time Ranges**: `Live` (2-second real-time sampling), `1h`, `6h`, `24h`, `7d`, and `30d`.
- **Summary Strip**: Battery Health (with nominal vs. design mAh), Cycle Count & Temperature, Current Charge (macOS & hardware %), and System Power breakdown.
- **Power Budget Bar**: Live adapter utilization vs. remaining USB-C PD headroom.
- **2×2 Telemetry Charts**:
  1. **Charge & Limit**: macOS %, hardware %, and configured limit line.
  2. **Power Flow History**: Adapter input, system draw, and battery charge/discharge wattage.
  3. **Battery Temperature**: Temperature trend with the Heat Protection threshold line.
  4. **Health & Capacity Trend**: Long-term battery health and full-charge capacity (shows a placeholder in `Live` mode since health trends are historical).
- **Hardware Forensics**: Per-cell voltage balance, negotiated USB-C PD power profiles, and lifetime min/max temperature & voltage extremes.

---

## Settings Center

Brim's Settings window is organized into 8 sections:

1. **General**: Language (`System`, `English`, `简体中文`), temperature unit (`°C` / `°F`), Launch at Login (`SMAppService`).
2. **Charging**: Upper charge limit, Sailing Mode lower-limit delta, macOS 27 `no-drain` policy, opt-in Adapter Mode, and MagSafe LED control.
3. **Protection & Sleep**: Heat Protection threshold & hysteresis, Auto Discharge & minimum battery floor, Clamshell Discharge (`prevent-sleep-on-adapter-disable`), Low Power Mode automation, and legacy sleep hooks.
4. **Schedule**: Multi-rule Cron schedule editor (visual weekday/time picker or raw 5-field cron) for `set_limit`, `top_up`, `discharge`, `restore_limit`, `calibrate`, and `low_power_mode`.
5. **Calibration**: Start/pause/resume/cancel calibration, adjust discharge threshold (5%–95%) and 100% hold duration (10–1440 min), and configure a recurring calibration cron schedule.
6. **Appearance & Notifications**: Dock icon / menu bar icon visibility, 5 menu bar icon styles, Compact Popover mode, widget visibility & ordering, and per-category macOS notifications.
7. **Shortcuts & Hotkeys**: Global keyboard shortcuts and Apple Shortcuts (`AppIntents`) reference.
8. **Diagnostics**: Daemon status, hardware compatibility matrix, redacted diagnostics export, Onboarding Wizard launcher, and clean Daemon Uninstaller.

---

## CLI Reference (`brim`)

Every daemon capability is also exposed via the `brim` CLI (if `/var/run/brim.sock` is restricted to root, prefix commands with `sudo`):

### Charge Limit & Sailing Mode

```bash
brim limit 80                    # Set upper charge limit to 80% (10–99 enables limit; 100 disables)
brim disable                     # Disable charge limit (same as `brim limit 100`)
brim disable --for 1d            # Temporarily disable limit for 1 day (30m, 2h, 1d, 1w)
brim lower-limit-delta 5         # Enable Sailing Mode (e.g., 75%–80% hysteresis band)
```

> In **Native mode** (macOS 27), only the upper limit is used; `lower-limit-delta` applies to Legacy, Firmware-managed, and Adapter modes.

### One-Time Charge (Top Up & Target)

```bash
brim charge now                  # Start charging immediately up to your upper limit
brim charge full                 # Top up to 100% once, then restore your configured limit
brim charge target 90            # Charge once to 90%, then restore your configured limit
brim charge cancel               # Cancel an active one-time charge
```

One-time charges persist across daemon restarts and reboots. They cannot run simultaneously with a disabled power adapter.

### Power Adapter (Force Discharge)

```bash
brim adapter disable             # Cut wall power and run on battery while plugged in
brim adapter disable --for 2h    # Run on battery for 2 hours, then automatically restore wall power
brim adapter enable              # Restore wall power immediately
brim adapter status              # Check whether wall power is enabled
```

### Heat Protection & Auto Discharge

```bash
brim heat-protection enable --threshold 35 --hysteresis 3   # Pause charging at 35 °C, resume at 32 °C
brim heat-protection disable
brim auto-discharge enable --min-battery 15                 # Auto-drain above limit; never below 15%
brim auto-discharge disable
```

### Low Power Mode

```bash
brim low-power status            # Inspect current macOS power mode & auto rules
brim low-power mode low          # Set power mode: low | automatic | high
brim low-power enable            # Enable Low Power Mode
brim low-power disable           # Disable Low Power Mode
brim low-power auto              # Configure automatic Low Power Mode during discharge/battery use
```

### Status & Telemetry History

```bash
brim status                      # Human-readable battery, adapter, protection & compatibility status
brim status --json               # Machine-readable JSON telemetry
brim history --range 24h         # Summary of recorded samples (1h, 6h, 24h, 7d, 30d, or custom e.g. 12h)
brim history --range 7d --json   # Full sample array + aggregates as JSON
```

### Multi-Rule Automation & Calibration Schedules

```bash
brim automation list             # List all multi-rule cron schedules
brim automation add ...          # Create a cron rule (`brim help automation add` for flags)
brim automation delete <id>      # Delete a rule

brim calibration start           # Start automated battery calibration
brim calibration pause           # Pause calibration (retains sleep assertion)
brim calibration resume          # Resume calibration
brim calibration cancel          # Cancel and immediately restore original settings
brim calibration status          # Show current calibration phase & remaining hold time
brim calibration discharge-threshold 15
brim calibration hold-duration 120

brim schedule '0 10 1 * *'       # Run calibration on the 1st of every month at 10:00
brim schedule show               # Show next scheduled calibration runs
brim schedule postpone 90m       # Postpone only the next run by 90 minutes
brim schedule skip               # Skip only the next run
brim schedule disable            # Remove calibration schedule
```

---

## Advanced & Hardware-Specific Options

### No-Drain Above Native Limit (macOS 27, Experimental)

On macOS 27 Native mode, macOS normally drains the battery down toward the limit when plugged in above it. To hold your current charge on wall power instead:

```bash
brim no-drain enable
brim no-drain disable
```

> **Note**: Toggling `no-drain` updates `powerd`'s charge policy and requires a `powerd` restart. Brim waits until other applications release sleep assertions (e.g., `caffeinate`) before restarting `powerd`, keeping the standard native limit active in the meantime.

### Prevent Sleep When Adapter Is Disabled (Clamshell Discharge)

Cutting wall power while the lid is closed on an external display normally puts macOS to sleep. Enabling Clamshell Discharge temporarily sets macOS `SleepDisabled` while the adapter is cut:

```bash
brim prevent-sleep-on-adapter-disable enable
brim prevent-sleep-on-adapter-disable disable
```

> **Safety Warning**: While the adapter is disabled with this option active, your Mac will **not** sleep even with the lid closed. Never put a discharging Mac in a bag; prefer timed discharge (`--for 2h`). Brim saves the previous sleep state to `/etc/batt.sleep.json` and restores it automatically as soon as wall power returns or the daemon stops. If your Mac ever fails to sleep after an abnormal crash, run `sudo pmset -a disablesleep 0`.

### Legacy Sleep Hooks (Firmware `< 20xxx` & Adapter Mode)

On older firmware where limits are not enforced during sleep:

```bash
brim prevent-idle-sleep enable|disable
brim disable-charging-pre-sleep enable|disable
brim prevent-system-sleep enable|disable
```

### MagSafe LED Control

```bash
brim magsafe-led enable          # Green when not charging, orange when charging
brim magsafe-led always-off      # Keep MagSafe LED off
brim magsafe-led disable         # Restore macOS default LED behavior
```

### Logs

Daemon logs are written to `/tmp/brim.log` (automatically cleared on reboot). You can also export a redacted diagnostics bundle directly from **Settings → Diagnostics**.
