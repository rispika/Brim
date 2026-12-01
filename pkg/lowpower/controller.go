package lowpower

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"time"
)

// The two pmset settings that hold Low Power Mode. A Mac has at most one.
const (
	backendPowerMode    = "powermode"
	backendLowPowerMode = "lowpowermode"
)

// backends is the detection order. macOS 15 and later answer for powermode,
// older releases only have lowpowermode.
var backends = []string{backendPowerMode, backendLowPowerMode}

// powermode is a three-state setting; lowpowermode is a plain switch that only
// uses the first two values. Turning Low Power Mode on writes Low Power and
// turning it off writes Automatic: High Power is read but never selected,
// because Brim must not override a user who chose it.
const (
	powerModeAutomatic = 0
	powerModeLow       = 1
	powerModeHigh      = 2
)

// scopeFlags maps a Scope to its pmset flag.
var scopeFlags = map[Scope]string{
	ScopeAll:     "-a",
	ScopeBattery: "-b",
	ScopeAC:      "-c",
}

// pmsetPath is the system pmset(8) binary.
const pmsetPath = "/usr/bin/pmset"

// maxOutput bounds the pmset output this package buffers. Real output is well
// under a kilobyte; the cap only keeps a misbehaving pmset from filling memory.
const maxOutput = 64 * 1024

// pmsetTimeout bounds one pmset invocation. Reading and writing settings is
// instant, so this only covers a wedged child.
const pmsetTimeout = 5 * time.Second

var (
	// errNoSetting reports a setting that pmset output does not contain.
	errNoSetting = errors.New("setting is missing from pmset output")
	// errNoBackend reports a Mac whose pmset has neither Low Power Mode
	// setting.
	errNoBackend = errors.New("pmset has no Low Power Mode setting")
)

// Runner runs pmset with the given arguments and returns its standard output.
// Tests use it to drive both macOS generations without touching the real
// system.
type Runner interface {
	Run(args ...string) ([]byte, error)
}

// commandRunner runs the real pmset(8).
type commandRunner struct{ path string }

func (r commandRunner) Run(args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), pmsetTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, r.path, args...)
	cmd.Env = append(os.Environ(), "LC_ALL=C")
	var stdout, stderr cappedBuilder
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	if err := cmd.Run(); err != nil {
		// pmset explains a refused change, such as a missing root privilege,
		// on stderr. Hand that to the caller instead of a bare exit status.
		if msg := strings.TrimSpace(stderr.String()); msg != "" {
			return []byte(stdout.String()), fmt.Errorf("%s %s: %w: %s", r.path, strings.Join(args, " "), err, msg)
		}
		return []byte(stdout.String()), fmt.Errorf("%s %s: %w", r.path, strings.Join(args, " "), err)
	}
	return []byte(stdout.String()), nil
}

// cappedBuilder accumulates at most maxOutput bytes and drops the rest. No
// caller here needs the tail of a huge output, and a failing child must not be
// able to fill memory or block on a pipe nobody drains.
type cappedBuilder struct {
	buf strings.Builder
}

func (c *cappedBuilder) Write(p []byte) (int, error) {
	origLen := len(p)
	if room := maxOutput - c.buf.Len(); room > 0 {
		if len(p) > room {
			p = p[:room]
		}
		c.buf.Write(p)
	}
	return origLen, nil
}

func (c *cappedBuilder) String() string { return c.buf.String() }

// Controller reads and changes macOS Low Power Mode through pmset. Create one
// with New.
type Controller struct {
	runner Runner
	// mu guards backend and serializes whole read-then-write sequences, so two
	// callers cannot interleave their reads and writes and each conclude they
	// own the resulting state.
	mu sync.Mutex
	// backend caches the detected setting. Which setting a Mac has cannot
	// change while it runs, so it is detected once.
	backend string
}

var _ LowPowerController = (*Controller)(nil)

// New returns a Controller that runs the real pmset.
func New() *Controller {
	return NewWithRunner(commandRunner{path: pmsetPath})
}

// NewWithRunner returns a Controller that runs pmset through runner.
func NewWithRunner(runner Runner) *Controller {
	return &Controller{runner: runner}
}

// Status reports the Low Power Mode state pmset holds. A Mac without Low Power
// Mode reports Supported false and no error.
func (c *Controller) Status() (Status, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	parsed, err := c.powerSettings()
	if err != nil {
		return Status{}, err
	}
	if !parsed.supported() {
		return Status{Supported: false}, nil
	}
	status := Status{
		Supported:     true,
		BackendKey:    parsed.key,
		BatteryActive: parsed.battery,
		ACActive:      parsed.ac,
	}
	// `pmset -g` reports the settings in use on the current power source. A
	// failure to read them must not turn a "Low Power Mode is on" answer into
	// "off", so fall back to the stored per-source values.
	if active, err := c.activeState(parsed.key); err == nil {
		status.Active = active
	} else {
		slog.Debug("falling back to the stored Low Power Mode settings", "error", err)
		status.Active = status.BatteryActive || status.ACActive
	}
	return status, nil
}

// Set turns Low Power Mode on or off for one scope. On macOS 15 and later,
// enabling selects Low Power and disabling selects Automatic; High Power is
// never selected.
func (c *Controller) Set(scope Scope, enabled bool) error {
	flag, ok := scopeFlags[scope]
	if !ok {
		return fmt.Errorf("%w: %q", ErrInvalidScope, scope)
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	key, err := c.backendKey()
	if err != nil {
		return err
	}
	value := strconv.Itoa(powerModeAutomatic)
	if enabled {
		value = strconv.Itoa(powerModeLow)
	}
	args := []string{flag, key, value}
	command := "pmset " + strings.Join(args, " ")
	output, err := c.runner.Run(args...)
	if err != nil {
		// pmset explains a refused change, such as a missing root privilege.
		// Keep that explanation, and name the command so the message is
		// actionable even when the Runner does not report the arguments.
		if msg := strings.TrimSpace(string(output)); msg != "" && !strings.Contains(err.Error(), msg) {
			err = fmt.Errorf("%w: %s", err, msg)
		}
		return fmt.Errorf("set Low Power Mode %s for %s power (%s): %w", enableWord(enabled), scope, command, err)
	}
	slog.Debug("set Low Power Mode", "scope", scope, "enabled", enabled, "backend", key)
	return nil
}

// powerSettings is the Low Power Mode state `pmset -g custom` reports for the
// two power sources.
type powerSettings struct {
	key               string
	battery, ac       bool
	hasBattery, hasAC bool
}

func (p powerSettings) supported() bool { return p.key != "" }

// powerSettings reads and parses `pmset -g custom` and caches which backend
// setting this Mac uses. It returns a zero powerSettings for a Mac without Low
// Power Mode; the cache is only trusted for the backend name, never for the
// values, which change at any time.
func (c *Controller) powerSettings() (powerSettings, error) {
	output, err := c.runner.Run("-g", "custom")
	if err != nil {
		return powerSettings{}, fmt.Errorf("read Low Power Mode: %w", err)
	}
	parsed, err := parsePowerSettings(output)
	if err != nil {
		return powerSettings{}, err
	}
	if parsed.supported() {
		c.backend = parsed.key
	} else {
		// pmset answered without either setting; do not keep a stale backend
		// from an earlier call.
		c.backend = ""
	}
	return parsed, nil
}

// backendKey reports which pmset setting this Mac uses, detecting it once.
// Unlike the Low Power Mode values, the setting's name cannot change while the
// Mac runs, so a cached answer is safe and saves a pmset call per write.
func (c *Controller) backendKey() (string, error) {
	if c.backend != "" {
		return c.backend, nil
	}
	settings, err := c.powerSettings()
	if err != nil {
		return "", err
	}
	if !settings.supported() {
		return "", errNoBackend
	}
	return settings.key, nil
}

// activeState reads the setting in effect right now from `pmset -g`.
func (c *Controller) activeState(key string) (bool, error) {
	output, err := c.runner.Run("-g")
	if err != nil {
		return false, fmt.Errorf("read the current power settings: %w", err)
	}
	value, ok := findSetting(parseSettings(output), key)
	if !ok {
		return false, fmt.Errorf("%w: %s in the current power settings", errNoSetting, key)
	}
	return settingActive(key, value)
}

// parsePowerSettings reads `pmset -g custom` output and reports the Low Power
// Mode state of both power sources. A Mac whose output has neither backend
// setting reports a zero powerSettings, not an error.
func parsePowerSettings(output []byte) (powerSettings, error) {
	sections, err := parseSections(output)
	if err != nil {
		return powerSettings{}, err
	}
	battery, ac := sections["Battery Power"], sections["AC Power"]
	for _, key := range backends {
		batteryActive, hasBattery, err := sectionActive(battery, key)
		if err != nil {
			return powerSettings{}, err
		}
		acActive, hasAC, err := sectionActive(ac, key)
		if err != nil {
			return powerSettings{}, err
		}
		if hasBattery || hasAC {
			return powerSettings{key: key, battery: batteryActive, ac: acActive, hasBattery: hasBattery, hasAC: hasAC}, nil
		}
	}
	return powerSettings{}, nil
}

// sectionActive reports the Low Power Mode state one power-source section
// holds, or has=false when the section does not mention key. A value pmset
// should never print is an error, not a missing setting: reporting damage as
// absence would claim the Mac has no Low Power Mode when it does.
func sectionActive(section []setting, key string) (active, has bool, err error) {
	value, ok := findSetting(section, key)
	if !ok {
		return false, false, nil
	}
	active, err = settingActive(key, value)
	if err != nil {
		return false, false, err
	}
	return active, true, nil
}

// parseSections splits `pmset -g custom` output into its per-power-source
// blocks, keyed by section name without the colon. Values are kept verbatim;
// only a malformed structure is an error here.
func parseSections(output []byte) (map[string][]setting, error) {
	if len(output) > maxOutput {
		return nil, fmt.Errorf("unrecognized pmset power settings: %d bytes", len(output))
	}
	sections := map[string][]setting{}
	name := ""
	for _, line := range strings.Split(string(output), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		if section, ok := strings.CutSuffix(line, ":"); ok {
			name = section
			if _, duplicate := sections[name]; duplicate {
				return nil, fmt.Errorf("unrecognized pmset power settings: duplicate %q section", name)
			}
			sections[name] = []setting{}
			continue
		}
		if name == "" {
			return nil, fmt.Errorf("unrecognized pmset power settings: %q outside a section", line)
		}
		sections[name] = append(sections[name], parseLine(line))
	}
	return sections, nil
}

// parseSettings reads the flat `pmset -g` settings list. pmset headers such as
// "Currently in use:" are skipped; a bare word is a boolean setting that is on.
func parseSettings(output []byte) []setting {
	var settings []setting
	for _, line := range strings.Split(string(output), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasSuffix(line, ":") {
			continue
		}
		settings = append(settings, parseLine(line))
	}
	return settings
}

// parseLine splits one `key value` pmset line. pmset separates the two with
// spaces or tabs and may append a remark after the value, as in
// `sleep 1 (sleep prevented by coreaudiod)`. It prints a boolean setting that
// is on as a bare word.
func parseLine(line string) setting {
	fields := strings.Fields(line)
	if len(fields) < 2 {
		return setting{key: line, value: strconv.Itoa(powerModeLow)}
	}
	return setting{key: fields[0], value: fields[1]}
}

type setting struct {
	key, value string
}

// findSetting returns the value of key. The last match wins, as pmset prints
// each setting once.
func findSetting(settings []setting, key string) (string, bool) {
	value, found := "", false
	for _, s := range settings {
		if s.key == key {
			value, found = s.value, true
		}
	}
	return value, found
}

// settingActive reports whether a pmset value means Low Power Mode is on.
// powermode's High Power (2) is not Low Power Mode.
func settingActive(key, value string) (bool, error) {
	n, err := strconv.Atoi(strings.TrimSpace(value))
	if err != nil {
		return false, unrecognizedValue(key, value)
	}
	switch key {
	case backendPowerMode:
		if n >= powerModeAutomatic && n <= powerModeHigh {
			return n == powerModeLow, nil
		}
	case backendLowPowerMode:
		if n == powerModeAutomatic || n == powerModeLow {
			return n == powerModeLow, nil
		}
	}
	return false, unrecognizedValue(key, value)
}

func unrecognizedValue(key, value string) error {
	return fmt.Errorf("unrecognized %s value %q in pmset output", key, value)
}

func enableWord(enabled bool) string {
	if enabled {
		return "on"
	}
	return "off"
}

// Action is what an AutoTracker did to Low Power Mode in one Sync.
type Action string

const (
	// ActionNone means the tracker left Low Power Mode alone.
	ActionNone Action = "none"
	// ActionEnabled means Brim turned Low Power Mode on.
	ActionEnabled Action = "enabled"
	// ActionRestored means Brim turned back off the Low Power Mode it had
	// turned on.
	ActionRestored Action = "restored"
)

// AutoTracker runs Low Power Mode automatically, for example while the battery
// discharges, without fighting the user: it records that Brim was the one that
// turned Low Power Mode on, and only ever turns it back off if that record
// still matches the state it finds. A Low Power Mode the user turned on
// themselves is never turned off.
type AutoTracker struct {
	controller LowPowerController
	scope      Scope

	// mu guards owned and serializes read-then-write sequences.
	mu sync.Mutex
	// owned is set while a Low Power Mode Brim turned on is still in effect.
	owned bool
}

// NewAutoTracker returns an AutoTracker that drives controller for scope.
func NewAutoTracker(controller LowPowerController, scope Scope) *AutoTracker {
	return &AutoTracker{controller: controller, scope: scope}
}

// Sync brings Low Power Mode in line with a discharge.
//
// While discharging it turns Low Power Mode on if it is off, and records that
// Brim did it. When the discharge ends it turns Low Power Mode back off only if
// Brim turned it on, it is still on, and nothing changed it in between; a Low
// Power Mode the user chose is left on. If the state Brim set changes while the
// discharge continues, the user or macOS took over, so Brim drops its record
// and leaves the setting alone for the rest of the discharge.
func (t *AutoTracker) Sync(discharging bool) (Action, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	status, err := t.controller.Status()
	if err != nil {
		return ActionNone, err
	}
	if !status.Supported {
		// A Mac without Low Power Mode is not a failure: there is simply
		// nothing to automate.
		return ActionNone, nil
	}
	return t.sync(status, discharging)
}

// Owned reports whether a Low Power Mode change Brim made is still in effect.
func (t *AutoTracker) Owned() bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.owned
}

// Release turns Low Power Mode back off if, and only if, Brim turned it on. It
// is the shutdown counterpart of Sync, so a daemon that exits mid-discharge
// does not leave the Mac in Low Power Mode for good.
func (t *AutoTracker) Release() (Action, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if !t.owned {
		return ActionNone, nil
	}
	status, err := t.controller.Status()
	if err != nil {
		return ActionNone, err
	}
	if !status.Supported {
		t.owned = false
		return ActionNone, nil
	}
	return t.sync(status, false)
}

// sync is Sync for an already-read status. t.mu must be held.
func (t *AutoTracker) sync(status Status, discharging bool) (Action, error) {
	active := status.activeFor(t.scope)
	if !discharging {
		if !t.owned {
			// Brim never turned it on. Whether it is on is the user's choice.
			return ActionNone, nil
		}
		if !active {
			// Brim's change is already gone; nothing to restore.
			t.owned = false
			return ActionNone, nil
		}
		if err := t.controller.Set(t.scope, false); err != nil {
			return ActionNone, err
		}
		t.owned = false
		return ActionRestored, nil
	}
	if active {
		// Low Power Mode is already on. Keep the record if it is Brim's
		// change; otherwise it is the user's and restore will not touch it.
		return ActionNone, nil
	}
	if t.owned {
		// Brim turned it on and it is off now: someone else changed it, so
		// respect that and stop tracking it for this discharge.
		t.owned = false
		return ActionNone, nil
	}
	if err := t.controller.Set(t.scope, true); err != nil {
		return ActionNone, err
	}
	t.owned = true
	return ActionEnabled, nil
}
