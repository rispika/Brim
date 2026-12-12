# Compatibility Matrix

Brim targets **Apple Silicon MacBooks** running **macOS 14.0 (Sonoma) or later**.

Charge control depends on your **system firmware version**, not only your macOS version. Check your firmware version with:

```bash
system_profiler SPHardwareDataType | grep -i firmware
```

| Firmware Version | First macOS Release | `Brim.app` (GUI) | `brim` (CLI/Daemon) | Charge-Control Backend |
| --- | --- | --- | --- | --- |
| `101xx.x.x` | macOS 14 Sonoma | ✅ | ✅ | Legacy SMC (`CH0B`/`CH0C`/`CHTE`) |
| `118xx.x.x` | macOS 15 Sequoia | ✅ | ✅ | Legacy SMC |
| `138xx.x.x` / `18xxx.x.x` | macOS 26 Tahoe | ✅ | ✅ | Legacy SMC / Tahoe keys |
| `20356.0.0.0.15` – `20457.0.77.0.2` | macOS 27 Beta 1–3 | ✅ | ✅ | Firmware-managed (`bfF0`/`bfD0`/`bfE0`) |
| `20457.0.125.0.2`+ | macOS 27 Beta 4+ / macOS 27.x | ✅ | ✅ | Native (`PowerUIAgent`) or opt-in Adapter Mode (`macOS 15.8` keeps firmware-managed) |

> **macOS UI Styling**:
> - **macOS 26+ / 27**: Full native frosted Liquid Glass (`NSGlassEffectView(style: .regular)`, `.glassEffect(.regular)`, floating Dashboard toolbar, floating Settings sidebar).
> - **macOS 14–15**: Clean translucent `NSVisualEffectView` fallback with identical functionality.

At startup, `dev.brim.daemon` probes available SMC keys and `PowerUIAgent` at runtime and reports exact capabilities over `GET /compatibility`. You can inspect your Mac's detected backend in the popover status line, in **Settings → Diagnostics**, or via `brim status`.

---

## Backend Modes Explained

### 1. Legacy SMC Mode (Firmware `< 20xxx`)
Direct SMC charging control (`CH0B`/`CH0C`/`CHTE`). Supports upper & lower limits (Sailing Mode), Top Up, Force Discharge, Heat Protection, Auto Calibration, and legacy sleep hooks (`prevent-idle-sleep`, `disable-charging-pre-sleep`, `prevent-system-sleep`).

### 2. Firmware-Managed Mode (`20xxx` Firmware with Open `bfF0`)
On firmware exposing `bfF0`, Brim writes the upper and lower limits to `bfD0` and `bfE0`, enables `bfF0`, and periodically verifies them. Apple firmware enforces the range even while asleep, so legacy pre-sleep/post-wake hooks are unnecessary and automatically disabled.

- If current charge is above the upper limit, firmware may run on battery even while plugged in until charge falls to the limit.
- MagSafe LED follows the actual charging state reported by macOS.

### 3. macOS 27 Native Mode (`20457.0.125.0.2`+ Gated SMC Keys)
Starting with macOS 27 Beta 4, Apple gated direct SMC charge-control keys (`CH0B`/`CH0C`/`CHTE` and `bfF0`/`bfD0`/`bfE0`) behind a private entitlement (`com.apple.private.iokit.soc-limit`), causing them to return `kIOReturnNotPrivileged` even for root.

Brim automatically switches to macOS's native `PowerUIAgent` backend:
- Supports any upper target from **10%–99%** (bypassing System Settings' 80% floor); **100%** releases the limit.
- Retains the limit across sleep without sleep hooks.
- Uses a single upper target (`lower-limit-delta` is ignored in Native mode).
- `brim limit` waits briefly for macOS to register the target (`pmset -g battlimit`). While actively charging, registration may take 1–2 minutes; Brim reports any pending limit in the UI and `brim status`.
- If the battery is above the limit, macOS may drain toward the target while plugged in. To hold the current charge on wall power instead, enable the experimental **`no-drain`** policy (`brim no-drain enable` or **Settings → Charge Control → No-Drain Policy**).
- macOS may occasionally issue a temporary full-charge override for battery health maintenance; Brim detects and surfaces this state.

### 4. Opt-In Adapter Mode
On Macs with gated SMC charge keys, the wall-adapter SMC key remains accessible. Enabling Adapter Mode (`brim adapter-mode enable` or **Settings → Charging**) runs a ThinkPad-style hysteresis loop by toggling wall power instead of charging:
- Supports upper & lower limits (10%–100%) and Sailing Mode.
- When the upper limit is reached, Brim cuts wall power until charge drops to the lower limit, then reconnects wall power.
- Manual Force Discharge and Auto Calibration are disabled while Adapter Mode owns the adapter.
- In Clamshell mode (lid closed on an external display), enable **Prevent Sleep When Adapter Is Disabled** to keep the Mac awake while wall power is cut.

---

## Thermal Sensor Compatibility

Brim reads battery temperature from IOKit `AppleSmartBattery`. On macOS 27 builds where IOKit reports `0` or omits battery temperature, `dev.brim.daemon` automatically falls back to SMC battery thermal sensors (`TB0T`, `TB1T`, `TB2T`) so Heat Protection and Dashboard charts continue working accurately.

---

## Reporting Incompatibilities

If something behaves unexpectedly on your Mac, export a redacted report from **Settings → Diagnostics** (or include your MacBook model, firmware version, macOS version, `brim status` output, and `/tmp/brim.log`).
