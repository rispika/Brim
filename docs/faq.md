# Frequently Asked Questions

### Why isn't my Mac charging after I raised the charge limit (e.g., from 80% to 90%)?

Check these two common causes:

1. **Another charge-limiting daemon is running**: If you previously installed `batt` (`cc.chlc.batt` or `homebrew.mxcl.batt`) or another limiter like AlDente, it will fight `dev.brim.daemon` and silently reset your limit back to its old value every few seconds. Check with:
   ```bash
   sudo launchctl list | grep -iE 'batt|brim|aldente'
   ```
   Remove the old `batt` daemon if present:
   ```bash
   sudo launchctl bootout system/cc.chlc.batt 2>/dev/null
   sudo rm -f /Library/LaunchDaemons/cc.chlc.batt.plist
   ```
2. **macOS 27 Native mode propagation delay**: In Native mode, `PowerUIAgent` can take 1–2 minutes to register a new limit and resume charging. Meanwhile, Power Flow accurately reflects live hardware wattage (`Adapter → System`, `0.0 W` to Battery) until the SMC actually begins sending current to the battery.

---

### What are "Heat Protection" (`温控`) and "Auto Discharge" (`自动放电`)?

- **Heat Protection (`温控`)**: Pauses charging if battery temperature reaches your threshold (default **35 °C**) and resumes once it cools by the hysteresis margin (default **3 °C**, i.e., **32 °C**). Wall power stays connected so your Mac runs smoothly from the adapter while the battery cools.
- **Auto Discharge (`自动放电`)**: When your current charge is above your configured limit (for example, plugged in at 95% with an 80% limit), Brim automatically cuts wall power and runs on battery until charge drops to your limit — always stopping at the emergency minimum battery floor (default **15%**).

---

### How do I uninstall Brim?

**From `Brim.app` (Recommended)**:
Open **Settings → Diagnostics → Uninstall Daemon**. This stops `dev.brim.daemon` and restores macOS defaults for charging, wall power, sleep settings, and MagSafe LED control. Optionally check the box to remove `/etc/brim.json` and `/tmp/brim.log`, then delete `Brim.app` from `/Applications`.

**From Terminal**:
```bash
sudo brim uninstall
sudo rm -f /etc/brim.json /etc/batt.sleep.json /tmp/brim.log
sudo rm -rf /Applications/Brim.app /usr/local/bin/brim
```

---

### How do I upgrade Brim?

Rebuild or download the new `Brim.app`, copy it over `/Applications/Brim.app`, and relaunch it. If the bundled daemon version has changed, Brim prompts you to upgrade `dev.brim.daemon` from the popover or **Settings → General & Support → Diagnostics**. Your `/etc/brim.json` configuration is preserved.

---

### Can I quit `Brim.app` and still keep my charge limit active?

Yes. `Brim.app` is a lightweight client UI; all actual charging control, safety guards, history logging, and cron schedules run inside the background LaunchDaemon (`dev.brim.daemon`). Quitting `Brim.app` does not stop charge limiting. (Do not disable `dev.brim.daemon` in **System Settings → General → Login Items & Extensions → Allow in Background**.)

---

### Why is Brim Apple Silicon only?

On Intel MacBooks, a single SMC key (`BCLM`) directly sets a charge limit. Apple Silicon removed `BCLM` and requires a dedicated daemon coordinating SMC keys, firmware limit registers, `PowerUIAgent`, and sleep/adapter hooks across firmware revisions. Brim focuses exclusively on Apple Silicon to keep hardware support reliable and well-tested.

---

### Why does Brim require administrator (root) privileges?

Controlling battery charging, wall power cutoff, MagSafe LED state, and sleep assertions requires privileged SMC / IOKit / `powerd` access. Only the minimal Go daemon (`dev.brim.daemon`) runs as root; `Brim.app` itself runs as your regular unprivileged user and communicates with the daemon over `/var/run/brim.sock`.

---

### Why is Brim written in Go, C, and Swift 6?

- **Go + C (`dev.brim.daemon`)**: Small, race-tested root daemon with direct C/IOKit/SMC bindings (`gosmc`), HTTP/SSE server, cron scheduler, and zero-dependency NDJSON history storage.
- **Swift 6 / SwiftUI + AppKit (`Brim.app`)**: Authentic native macOS UI (~27 MB RAM, 0.0% idle CPU) with `Swift Charts`, `AppIntents` Shortcuts, `SMAppService`, and macOS 26+ Liquid Glass — no Electron or Chromium overhead.

---

### Why does my Mac stop charging when I close the lid?

*(Applies to Legacy SMC and Adapter modes; Firmware-managed and macOS 27 Native modes keep enforcing limits during sleep.)*

When you close the lid, macOS enters forced sleep and pauses user-space daemons. If charging remained active, the battery would overcharge to 100% while asleep. To prevent this, Brim disables charging right before sleep (`disable-charging-pre-sleep`) and re-enables it shortly after wake. If you deliberately want to charge to 100% in your bag with the lid closed, use **Top Up** or set the limit to **100%**.

---

### Why does my Mac sleep when I enable Discharge in Clamshell mode?

Cutting wall power makes macOS treat the Mac as unplugged, which exits Clamshell mode (lid closed + external display) and triggers sleep. To discharge while closed on an external monitor, enable **Prevent Sleep When Adapter Is Disabled** in **Settings → Protection & Sleep** (or `brim prevent-sleep-on-adapter-disable enable`). Remember to use timed discharge and never place a discharging Mac in a bag while this option is active.

---

### Where are daemon logs stored?

Logs are written to `/tmp/brim.log` and cleared automatically on reboot. You can also export a privacy-redacted diagnostics report directly from **Settings → Diagnostics**.
