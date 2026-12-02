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

Download `Brim-v1.0.0.dmg` from [GitHub Releases](https://github.com/rispika/Brim/releases), open it, and drag `Brim.app` into `/Applications`.

**Option C — Build from Source** (see [Building & Testing](building.md) for full details):

```bash
TMPDIR=/tmp make app
cp -R bin/Brim.app /Applications/
```

If macOS Gatekeeper warns on a downloaded unsigned build, clear the quarantine attribute before opening:

```bash
sudo xattr -r -d com.apple.quarantine /Applications/Brim.app
```

### 2. Complete the 4-Step Onboarding Wizard

Open `/Applications/Brim.app`. On first launch, Brim walks you through:

1. **Welcome & Requirements** — Verifies Apple Silicon hardware and macOS compatibility.
2. **Install Privileged Daemon** — Installs `dev.brim.daemon` to `/Library/PrivilegedHelperTools/dev.brim.daemon` and registers `/Library/LaunchDaemons/dev.brim.daemon.plist` via macOS administrator authorization.
3. **Recommended macOS Settings** — Reminds you to turn off **System Settings → Battery → Battery Health (`i`) → Optimized Battery Charging** so macOS does not fight your configured charge limit.
4. **Ready** — Connects to `/var/run/brim.sock` and opens the menu bar popover.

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

Omitting `--allow-non-root-access` restricts `/var/run/brim.sock` to root, requiring `sudo brim ...` for CLI calls.

---

## Installed Files

| Path | Purpose |
| --- | --- |
| `/Applications/Brim.app` | Native Swift 6 menu bar app, Dashboard, and Settings Center |
| `/Library/PrivilegedHelperTools/dev.brim.daemon` | Root daemon binary |
| `/Library/LaunchDaemons/dev.brim.daemon.plist` | LaunchDaemon registration (`dev.brim.daemon`) |
| `/var/run/brim.sock` | Local Unix domain socket for HTTP JSON & SSE |
| `/etc/brim.json` | Persisted daemon configuration |
| `/etc/batt.sleep.json` | Durable sleep-hold snapshot (used during clamshell discharge) |
| `/tmp/brim.log` | Daemon stdout/stderr log (cleared automatically on reboot) |

---

## Uninstalling

### From `Brim.app` (Recommended)

Open **Settings → Diagnostics → Uninstall Daemon**. Brim cleanly stops `dev.brim.daemon` and restores macOS defaults for charging, wall adapter power, sleep settings, and MagSafe LED control. Optionally check the toggle to also remove `/etc/brim.json` and `/tmp/brim.log`, then move `Brim.app` to the Trash.

### From Terminal

```bash
sudo brim uninstall
sudo rm -f /etc/brim.json /etc/batt.sleep.json /tmp/brim.log
sudo rm -rf /Applications/Brim.app /usr/local/bin/brim
```
