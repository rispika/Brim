# Auto Calibration

Brim includes a full-cycle battery calibration state machine orchestrated by `dev.brim.daemon` and controllable from the **Popover**, **Settings → Automation & Calibration → Calibration**, **Cron Schedules**, and the **`brim` CLI**.

---

## Calibration Flow

```
Idle → DischargeToThreshold → ChargeToFull → HoldAfterFull → DischargeAfterHold → RestoreAndFinish → Idle
```

1. **`DischargeToThreshold`**: Disables wall power (while keeping a `PreventUserIdleSystemSleep` assertion active) until the battery drains below the configured threshold (default **15%**, configurable from **5%–95%**). If the battery is already below the threshold, Brim skips straight to `ChargeToFull`.
2. **`ChargeToFull`**: Temporarily raises the upper charge limit to 100% and charges the battery to full.
3. **`HoldAfterFull`**: Holds the battery at 100% for the configured hold duration (default **120 minutes**, configurable from **10–1440 minutes**). Pausing extends the deadline by the paused duration so hold time only counts while active.
4. **`DischargeAfterHold`**: Stops charging and lets the battery discharge back down to the upper limit that was active before calibration started.
5. **`RestoreAndFinish`**: Restores your original charge limit, lower-limit delta, adapter state, and charging state, releases the sleep assertion, and returns to `Idle`.

---

## Controlling Calibration

### From `Brim.app`

- **Popover Quick Action Bar**: Click **Calibrate (`校准`)** to start with a confirmation summary, or click while running to view live phase progress, **Pause**, **Resume**, or **Cancel**.
- **Settings → Automation & Calibration → Calibration**:
  - Confirm the multi-hour cycle before starting. You can pause, resume or cancel it.
  - Configure **Discharge Threshold (%)** and **Hold Duration (minutes)**.
  - Choose a weekday and time, click **Fill Cron**, then **Save**. You can also enter a cron expression directly. The next run appears in local time. **Postpone 1 hour** must stay before the following run. **Skip next** advances one occurrence. **Disable schedule** clears the saved expression.
- Live phase updates stream directly from the daemon over SSE (`/event`), and completion/cancellation triggers a macOS notification if enabled.

### From the `brim` CLI

```bash
brim calibration start
brim calibration status
brim calibration pause
brim calibration resume
brim calibration cancel

# Adjust calibration parameters
brim calibration discharge-threshold 15
brim calibration hold-duration 120

# Schedule recurring calibration
brim schedule '0 10 1 * *'       # 10:00 on the 1st of every month
brim schedule show
brim schedule postpone 90m
brim schedule skip
brim schedule disable
```

---

## Configuration Schema (`/etc/brim.json`)

```json
{
  "limit": 80,
  "calibrationDischargeThreshold": 15,
  "calibrationHoldDurationMinutes": 120
}
```

- Values are clamped to `[5, 95]` (%) and `[10, 1440]` (minutes) and snapshotted when calibration starts.

---

## Persistence, Recovery & Safety

- **Adapter & Backend Check**: Calibration is only available when both adapter control and a supported charge-control backend are present (disabled in opt-in Adapter Mode since the daemon already owns the adapter for limiting).
- **Sleep Protection**: Holds `PreventUserIdleSystemSleep` for the entire session (including while paused) and releases it on completion, cancellation, or error. Keep the lid open unless Clamshell Discharge is explicitly enabled, as closing the lid forces sleep.
- **Scheduled Run Grace Period**: Before a scheduled run starts, the daemon checks that wall power is connected. If unplugged, it posts a reminder notification and waits ~5 minutes before skipping that run so future schedules stay unblocked.
- **Daemon Restart Recovery**: Calibration state and the original configuration snapshot are stored in `/Library/Application Support/Brim/batt.state.json`. If the daemon restarts mid-calibration, the session recovers safely in a paused state so you can **Resume** or **Cancel** cleanly.
- **No Silent Auto-Retry**: If an error occurs, calibration stops in an error state preserving your original settings snapshot until you **Cancel** to restore them.
