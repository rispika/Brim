# Building & Testing

## Prerequisites

- **macOS 14.0+** on **Apple Silicon** (`darwin/arm64`)
- **Xcode** with **Swift 6** for `make app` and `make dmg`, including the App Intents metadata tools
- **Go 1.24.5+** ([go.dev/doc/install](https://go.dev/doc/install))
- Optional: `create-dmg` (only needed for `make dmg`) and `golangci-lint` (for `make lint`)

---

## Build Targets

Run commands from the repository root:

```bash
# Build both Go daemon/CLI and Swift 6 release app, and assemble bin/Brim.app
TMPDIR=/tmp make app

# Build only the Go daemon/CLI binary (bin/brim)
make build

# Build only the Swift 6 menu bar app (app/.build/release/Brim)
make swift-app

# Assemble a distributable DMG (bin/Brim-<version>.dmg)
TMPDIR=/tmp make dmg
```

Validate the assembled app bundle plist after building:

```bash
plutil -lint bin/Brim.app/Contents/Info.plist
```

`make version` prints the source version used by the CLI, daemon, app bundle,
and package names. Pass `VERSION=vX.Y.Z` to override it for a build.

Restart a running instance after rebuilding:

```bash
killall Brim 2>/dev/null; open bin/Brim.app
```

### Regenerating the App Icon

Brim's precision-dial app icon is generated programmatically by [`hack/gen_icon.swift`](../hack/gen_icon.swift), which writes the bundle icon plus the three documented variants (Default, Dark, Tinted):

```bash
swift hack/gen_icon.swift hack/boilerplates/Brim.app/Contents/Resources/AppIcon.icns docs/assets/icon.png 1024
swift hack/gen_icon.swift --variant dark   /tmp/Brim-dark.icns   docs/assets/icon-dark.png 1024
swift hack/gen_icon.swift --variant tinted /tmp/Brim-tinted.icns docs/assets/icon-tinted.png 1024
```

---

## Running Tests

Always set `TMPDIR=/tmp` on macOS when running Go or Swift test suites so temporary Unix domain sockets stay within the 104-byte `sun_path` limit.

### Go Tests (with Race Detector)

```bash
TMPDIR=/tmp make test
# Equivalent to: TMPDIR=/tmp go test -race ./...
```

Go tests require **no hardware access or root privileges** and run cleanly in CI. The daemon test suite in `pkg/daemon` drives the real daemon against a simulated Mac so every Apple Silicon firmware variant can be verified deterministically:

- `pkg/daemon/testenv_test.go` defines firmware profiles (`firmwareLegacy`, `firmwareTahoe`, `firmwareManaged`, `firmwareGated`, `firmwareGatedNoAdapter`) by the SMC keys they expose.
- `newFixture(t, firmware, options...)` instantiates a full `Daemon` wired to in-memory fakes for SMC (`gosmc`), `PowerUIAgent`, `SleepDisabled`, power assertions, sleep notifications, and IOKit battery telemetry.
- Tests exercise real HTTP/SSE endpoints (`f.put("/limit", "80")`, `f.d.loopOnce(now)`, `f.d.systemWillSleep()`) and assert hardware states (`f.smc.chargingEnabled(t)`, `f.smc.firmwareLimit(t)`, `f.sleep.disabled()`).
- `pkg/daemon/simulation_test.go` simulates multi-hour battery charge/discharge curves across firmwares.

### Swift 6 Tests (`BrimCoreTests`)

```bash
cd app && TMPDIR=/tmp swift test
```

Covers the Swift 6 strict-concurrency `BrimCore` library (60 tests across 8 suites):

- `DaemonClientTests` & `Phase2DaemonClientTests`: Unix domain socket HTTP/1.1 framing, chunked SSE streaming, cancellation, telemetry decoding, history queries, and Phase 2 mutations.
- `BrimStoreTests` & `Phase2BrimStoreTests`: Debounced limit writes, SSE event refreshes, reconnect handling, and Phase 2 actions.
- `EnergyMonitorTests`: Per-PID CPU/energy delta calculation, exit pruning, and tie-breaking.
- `AppPreferencesTests`: Persistence, defaults, localization (`en` / `zh-Hans`), and unit formatting.
- `DaemonInstallerTests`: Helper installation/uninstallation command construction, privilege error mapping, and shell escaping.
- `DiagnosticsExporterTests`: Log capping, path/username redaction, and JSON round-tripping.

### Linting

```bash
make lint
```
