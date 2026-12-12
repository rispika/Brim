# Installation Guide

Brim runs on **Apple Silicon MacBooks** with **macOS 14.0 (Sonoma) or later** (macOS 26+ enables native Liquid Glass styling).

---

## Recommended: Install `Brim.app`

`Brim.app` includes both the native menu bar app and the privileged `brim-daemon` helper inside the bundle (`Brim.app/Contents/Helpers/brim-daemon`).

### 1. Download or Install `Brim.app`

**Option A — Homebrew Cask (Recommended):**

```bash
brew tap rispika/brim https://github.com/rispika/Brim
brew install --cask rispika/brim/brim
```

**Option B — Prebuilt DMG from GitHub Releases:**

Download `Brim-v<version>.dmg` from [GitHub Releases](https://github.com/rispika/Brim/releases), open it, and drag `Brim.app` into `/Applications`.

**Option C — Build from Source** (see [Building & Testing](building.md) for full details):

```bash
TMPDIR=/tmp make app
cp -R bin/Brim.app /Applications/
```

Check the release notes for signing and notarization status. If Gatekeeper cannot verify a download, use a verified release or build from source.

### 2. Complete the 3-Step Onboarding Wizard

1. Open Brim and authorize installation of the bundled helper. The app connects to the daemon on the local socket.
2. Check for other charge limiters and review Optimized Battery Charging. In Legacy or Firmware mode, set the macOS charge limit to 100%.
3. Choose a starting charge limit and finish setup.

> **Important (Migrating from `batt` or Other Limiters)**:
> Do **not** run another charge-limiting daemon (such as legacy `cc.chlc.batt`, `homebrew.mxcl.batt`, or AlDente) alongside `dev.brim.daemon`. Two daemons will overwrite each other's charge limit every few seconds.
>
> To stop and remove a legacy `batt` daemon:
> ```bash
> sudo launchctl bootout system/cc.chlc.batt 2>/dev/null
> sudo rm -f /Library/LaunchDaemons/cc.chlc.batt.plist
> # If installed via Homebrew:
> sudo brew services stop batt 2>/dev/null
> ```

---

## Optional: Use the `brim` CLI in Terminal

The `Brim.app` bundle already contains the full CLI binary. You can symlink it into your `PATH` (or build `bin/brim` with `make build`):

```bash
sudo ln -sf /Applications/Brim.app/Contents/Helpers/brim-daemon /usr/local/bin/brim
```

Verify the connection:

```bash
brim status
```

### Standalone CLI-Only Install (Without `Brim.app`)

If you only want the headless daemon and CLI:

```bash
make build
sudo cp bin/brim /usr/local/bin/brim
sudo brim install --allow-non-root-access
brim status
```

The app installs with console access enabled. The socket uses mode 0660 for root and staff. Each request requires root or the current console user, including requests from Shortcuts and the CLI. Omitting `--allow-non-root-access` restricts `/var/run/brim.sock` to root, requiring `sudo brim ...` for CLI calls.

---

## Installed Files

| Path | Purpose |
| --- | --- |
| `/Applications/Brim.app` | Native Swift 6 menu bar app, Dashboard, and Settings Center |
| `/Library/PrivilegedHelperTools/dev.brim.daemon` | Root daemon binary |
| `/Library/LaunchDaemons/dev.brim.daemon.plist` | LaunchDaemon registration (`dev.brim.daemon`) |
| `/var/run/brim.sock` | Local Unix domain socket for HTTP JSON & SSE |
| `/etc/brim.json` | Persisted daemon configuration |
| `/Library/Application Support/Brim/` | Calibration and sleep state, schedules and history, migrated from /etc |
| `/tmp/brim.log` | Daemon stdout/stderr log (cleared automatically on reboot) |

---

## Uninstalling

### From `Brim.app` (Recommended)

Open **Settings → Diagnostics → Uninstall Daemon**. Brim cleanly stops `dev.brim.daemon` and restores macOS defaults for charging, wall adapter power, sleep settings, and MagSafe LED control. Select the cleanup option to delete daemon configuration, logs, current and legacy history, schedules, runtime state and your app preferences, then move `Brim.app` to the Trash.

### From Terminal

```bash
sudo brim uninstall
sudo rm -f /etc/brim.json /etc/batt.sleep.json /etc/batt.state.json /etc/schedules.json /tmp/brim.log
sudo rm -rf "/Library/Application Support/Brim" /etc/history
defaults delete dev.brim.app
sudo rm -rf /Applications/Brim.app /usr/local/bin/brim
```
