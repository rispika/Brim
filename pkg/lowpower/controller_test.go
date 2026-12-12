package lowpower

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
)

// Real `pmset -g custom` output from macOS 27 (powermode) and macOS 14
// (lowpowermode). The other settings around ours are kept: pmset prints them
// in the same block, and a parser that misreads a section boundary or a
// neighbouring line must fail here.
const (
	pmsetCustomMacOS27 = `Battery Power:
 Sleep On Power Button 1
 powermode            0
 standby              1
 powernap             1
 hibernatefile        /var/vm/sleepimage
 displaysleep         2
 lessbright           1
 sleep                1
AC Power:
 Sleep On Power Button 1
 powermode            0
 standby              1
 powernap             1
 hibernatefile        /var/vm/sleepimage
 displaysleep         10
 womp                 1
 sleep                1
`

	pmsetCustomMacOS14 = `Battery Power:
 Sleep On Power Button 1
 lowpowermode         0
 standby              1
 powernap             1
 hibernatefile        /var/vm/sleepimage
 displaysleep         2
 lessbright           1
AC Power:
 Sleep On Power Button 1
 lowpowermode         0
 standby              1
 hibernatefile        /var/vm/sleepimage
 displaysleep         10
 womp                 1
`

	pmsetCustomUnsupported = `Battery Power:
 Sleep On Power Button 1
 standby              1
 powernap             1
 hibernatefile        /var/vm/sleepimage
 displaysleep         2
AC Power:
 Sleep On Power Button 1
 standby              1
 hibernatefile        /var/vm/sleepimage
 displaysleep         10
 womp                 1
`

	// `pmset -g` on macOS 27: the settings in use on the current power source.
	pmsetCurrent = `System-wide power settings:
 SleepDisabled		0
Currently in use:
 standby              1
 Sleep On Power Button 1
 hibernatefile        /var/vm/sleepimage
 powernap             1
 networkoversleep     0
 disksleep            10
 sleep                1 (sleep prevented by caffeinate)
 hibernatemode        3
 ttyskeepawake        1
 displaysleep         10
 powermode            0
 womp                 1
`
)

// fakePMSet is a Runner that holds a simulated `pmset -g custom` and
// `pmset -g`, applies writes the way pmset does, and records every call.
type fakePMSet struct {
	mu sync.Mutex
	// sections holds the per-power-source settings, keyed by the section name
	// pmset prints, in output order.
	sections []fakeSection
	// current is the setting in use on the current power source, as `pmset -g`
	// reports it. It is empty for a machine with no setting.
	currentKey   string
	currentValue string
	// calls records the arguments of every call, in order.
	calls [][]string
	// failures maps an argument prefix to the error a matching call returns.
	failures map[string]error
}

type fakeSection struct {
	name     string
	settings []setting
}

// newFakePMSet builds fake pmset output from a single per-source value, the
// shape of the real thing.
func newFakePMSet(key, battery, ac string) *fakePMSet {
	f := &fakePMSet{failures: map[string]error{}}
	for _, source := range []struct {
		name, value string
	}{{"Battery Power", battery}, {"AC Power", ac}} {
		settings := []setting{{key: "Sleep On Power Button", value: "1"}}
		if key != "" {
			settings = append(settings, setting{key: key, value: source.value})
		}
		// A bare word and a path value around ours, as pmset prints.
		settings = append(settings, setting{key: "hibernatefile", value: "/var/vm/sleepimage"})
		f.sections = append(f.sections, fakeSection{name: source.name, settings: settings})
	}
	f.currentKey = key
	f.currentValue = ac
	return f
}

func (f *fakePMSet) Run(args ...string) ([]byte, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, args)
	if err := f.failures[strings.Join(args, " ")]; err != nil {
		return []byte("pmset: " + err.Error()), err
	}
	switch strings.Join(args, " ") {
	case "-g custom":
		return f.custom(), nil
	case "-g":
		if f.currentKey == "" {
			return []byte("Currently in use:\n standby              1\n"), nil
		}
		return []byte(fmt.Sprintf("Currently in use:\n %s %s\n", f.currentKey, f.currentValue)), nil
	}
	if len(args) == 3 {
		flag, key, value := args[0], args[1], args[2]
		// pmset applies -a to both power sources, -b and -c to one.
		for i := range f.sections {
			section := &f.sections[i]
			if !scopeMatches(flag, section.name) || !hasSetting(section.settings, key) {
				continue
			}
			setSetting(&section.settings, key, value)
			if section.name == "AC Power" {
				f.currentKey, f.currentValue = key, value
			}
		}
		// The power source in use is the one pmset -g reports; a well-formed
		// simulation keeps it in step with AC.
		return nil, nil
	}
	return nil, fmt.Errorf("unexpected pmset arguments %q", args)
}

func (f *fakePMSet) custom() []byte {
	var b strings.Builder
	for _, section := range f.sections {
		fmt.Fprintf(&b, "%s:\n", section.name)
		for _, s := range section.settings {
			fmt.Fprintf(&b, " %-20s %s\n", s.key, s.value)
		}
	}
	return []byte(b.String())
}

// setValue changes a setting the way a user or macOS would, without recording
// a pmset call: both power sources and the state in use.
func (f *fakePMSet) setValue(key, value string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for i := range f.sections {
		setSetting(&f.sections[i].settings, key, value)
	}
	if f.currentKey == key {
		f.currentValue = value
	}
}

func scopeMatches(flag, section string) bool {
	switch flag {
	case "-a":
		return true
	case "-b":
		return section == "Battery Power"
	case "-c":
		return section == "AC Power"
	}
	return false
}

func hasSetting(settings []setting, key string) bool {
	for _, s := range settings {
		if s.key == key {
			return true
		}
	}
	return false
}

func setSetting(settings *[]setting, key, value string) {
	for i := range *settings {
		if (*settings)[i].key == key {
			(*settings)[i].value = value
		}
	}
}

// lastCall returns the last write this fake saw, or the empty string.
func (f *fakePMSet) lastWrite() string {
	f.mu.Lock()
	defer f.mu.Unlock()
	for i := len(f.calls) - 1; i >= 0; i-- {
		if len(f.calls[i]) == 3 {
			return strings.Join(f.calls[i], " ")
		}
	}
	return ""
}

func (f *fakePMSet) writeCount() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	n := 0
	for _, call := range f.calls {
		if len(call) == 3 {
			n++
		}
	}
	return n
}

func TestStatusParsesPowerMode(t *testing.T) {
	// Each per-source value macOS 27 can hold. powermode 1 is Low Power; 0 is
	// Automatic and 2 is High Power, neither of which is Low Power Mode.
	for _, tc := range []struct {
		name        string
		battery, ac string
		wantBattery bool
		wantAC      bool
	}{
		{name: "both automatic", battery: "0", ac: "0"},
		{name: "battery low power", battery: "1", ac: "0", wantBattery: true},
		{name: "ac low power", battery: "0", ac: "1", wantAC: true},
		{name: "both low power", battery: "1", ac: "1", wantBattery: true, wantAC: true},
		{name: "battery high power", battery: "2", ac: "0"},
		{name: "ac high power", battery: "0", ac: "2"},
		{name: "both high power", battery: "2", ac: "2"},
		{name: "battery low, ac high", battery: "1", ac: "2", wantBattery: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			fake := newFakePMSet(backendPowerMode, tc.battery, tc.ac)
			got, err := NewWithRunner(fake).Status()
			if err != nil {
				t.Fatalf("Status() error = %v", err)
			}
			modes := map[string]PowerMode{"0": ModeAutomatic, "1": ModeLow, "2": ModeHigh}
			want := Status{
				Supported:         true,
				BackendKey:        backendPowerMode,
				SupportsHighPower: true,
				CurrentMode:       modes[tc.ac],
				BatteryMode:       modes[tc.battery],
				ACMode:            modes[tc.ac],
				BatteryActive:     tc.wantBattery,
				ACActive:          tc.wantAC,
				// The fake is on AC power, so the state in effect is ACActive.
				Active: tc.wantAC,
			}
			if got != want {
				t.Fatalf("Status() = %+v, want %+v", got, want)
			}
		})
	}
}

func TestStatusParsesRealMacOS27Output(t *testing.T) {
	// The verbatim output recorded on macOS 27, which reports powermode 0 for
	// both sources and the setting again under "Currently in use".
	runner := staticRunner{custom: pmsetCustomMacOS27, current: pmsetCurrent}
	got, err := NewWithRunner(runner).Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	// powermode 0 is Automatic: supported, and nothing is active.
	want := Status{Supported: true, BackendKey: backendPowerMode, SupportsHighPower: true,
		CurrentMode: ModeAutomatic, BatteryMode: ModeAutomatic, ACMode: ModeAutomatic}
	if got != want {
		t.Fatalf("Status() = %+v, want %+v", got, want)
	}

	// With Low Power selected under "Currently in use", the same stored
	// settings report an active Low Power Mode.
	runner.current = strings.Replace(pmsetCurrent, "powermode            0", "powermode            1", 1)
	got, err = NewWithRunner(runner).Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	want.Active = true
	want.CurrentMode = ModeLow
	if got != want {
		t.Fatalf("Status() = %+v, want %+v", got, want)
	}
}

// staticRunner answers from fixed strings, for output that is awkward to
// simulate through writes.
type staticRunner struct {
	custom, current string
}

func (r staticRunner) Run(args ...string) ([]byte, error) {
	switch strings.Join(args, " ") {
	case "-g custom":
		return []byte(r.custom), nil
	case "-g":
		return []byte(r.current), nil
	}
	return nil, fmt.Errorf("unexpected pmset arguments %q", args)
}

func TestStatusParsesLowPowerMode(t *testing.T) {
	// macOS 12 through 14: lowpowermode is on or off.
	for _, tc := range []struct {
		name        string
		battery, ac string
		want        Status
	}{
		{
			name: "off", battery: "0", ac: "0",
			want: Status{Supported: true, BackendKey: backendLowPowerMode, BatteryMode: ModeAutomatic, ACMode: ModeAutomatic, CurrentMode: ModeAutomatic},
		},
		{
			name: "battery on", battery: "1", ac: "0",
			want: Status{Supported: true, BackendKey: backendLowPowerMode, BatteryActive: true, BatteryMode: ModeLow, ACMode: ModeAutomatic, CurrentMode: ModeAutomatic},
		},
		{
			name: "ac on", battery: "0", ac: "1",
			want: Status{Supported: true, BackendKey: backendLowPowerMode, ACActive: true, Active: true, BatteryMode: ModeAutomatic, ACMode: ModeLow, CurrentMode: ModeLow},
		},
		{
			name: "both on", battery: "1", ac: "1",
			want: Status{Supported: true, BackendKey: backendLowPowerMode, BatteryActive: true, ACActive: true, Active: true, BatteryMode: ModeLow, ACMode: ModeLow, CurrentMode: ModeLow},
		},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got, err := NewWithRunner(newFakePMSet(backendLowPowerMode, tc.battery, tc.ac)).Status()
			if err != nil {
				t.Fatalf("Status() error = %v", err)
			}
			if got != tc.want {
				t.Fatalf("Status() = %+v, want %+v", got, tc.want)
			}
		})
	}
}

func TestStatusParsesRealMacOS14Output(t *testing.T) {
	runner := staticRunner{custom: pmsetCustomMacOS14, current: strings.Replace(pmsetCurrent, "powermode            0", "lowpowermode         1", 1)}
	got, err := NewWithRunner(runner).Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	want := Status{Supported: true, BackendKey: backendLowPowerMode, Active: true, BatteryMode: ModeAutomatic, ACMode: ModeAutomatic, CurrentMode: ModeLow}
	if got != want {
		t.Fatalf("Status() = %+v, want %+v", got, want)
	}
}

func TestStatusUnsupported(t *testing.T) {
	// A Mac whose pmset has neither setting does not support Low Power Mode.
	// That is a fact about the hardware, not a failure to report.
	got, err := NewWithRunner(newFakePMSet("", "0", "0")).Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	if got != (Status{}) {
		t.Fatalf("Status() = %+v, want Supported false and no other field", got)
	}
	if got.Supported {
		t.Fatal("Status().Supported = true for a Mac without Low Power Mode")
	}
}

func TestStatusUnsupportedRealOutput(t *testing.T) {
	got, err := NewWithRunner(staticRunner{custom: pmsetCustomUnsupported, current: pmsetCurrent}).Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	if got.Supported || got.BackendKey != "" || got.Active {
		t.Fatalf("Status() = %+v, want unsupported", got)
	}
}

func TestStatusFallsBackToStoredSettings(t *testing.T) {
	// A well-formed `pmset -g custom` but no usable `pmset -g`: the stored
	// per-source values still answer whether Low Power Mode is on.
	fake := newFakePMSet(backendPowerMode, "1", "0")
	fake.failures["-g"] = errors.New("could not read settings")
	got, err := NewWithRunner(fake).Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	if !got.BatteryActive || got.ACActive || !got.Active {
		t.Fatalf("Status() = %+v, want the battery setting as the active fallback", got)
	}
}

func TestStatusFallbackIsOrOfSources(t *testing.T) {
	fake := newFakePMSet(backendPowerMode, "0", "1")
	fake.failures["-g"] = errors.New("could not read settings")
	got, err := NewWithRunner(fake).Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	if !got.Active {
		t.Fatalf("Status() = %+v, want Active from the AC setting", got)
	}
}

func TestStatusErrors(t *testing.T) {
	for _, tc := range []struct {
		name   string
		runner Runner
	}{
		{"custom fails", failingRunner{args: "-g custom"}},
		{"custom unreadable", staticRunner{custom: "garbage\n"}},
		{"damaged value", staticRunner{custom: strings.Replace(pmsetCustomMacOS27, "powermode            0", "powermode            maybe", 1), current: pmsetCurrent}},
		{"out of range value", staticRunner{custom: strings.Replace(pmsetCustomMacOS27, "powermode            0", "powermode            7", 1), current: pmsetCurrent}},
		{"high power out of range", staticRunner{custom: strings.Replace(pmsetCustomMacOS14, "lowpowermode         0", "lowpowermode         2", 1), current: pmsetCurrent}},
		{"duplicate section", staticRunner{custom: pmsetCustomMacOS27 + "Battery Power:\n powermode 1\n", current: pmsetCurrent}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if _, err := NewWithRunner(tc.runner).Status(); err == nil {
				t.Fatal("Status() error = nil, want an error")
			}
		})
	}
}

// failingRunner fails the call whose arguments match args exactly.
type failingRunner struct{ args string }

func (r failingRunner) Run(args ...string) ([]byte, error) {
	if strings.Join(args, " ") == r.args {
		return nil, errors.New("pmset failed")
	}
	return []byte(pmsetCurrent), nil
}

func TestSetArguments(t *testing.T) {
	// Every scope on both macOS generations, and both states. The exact pmset
	// command line matters: -a/-b/-c select the power sources, and powermode
	// writes 1 for Low Power and 0 for Automatic, never 2 for High Power.
	for _, tc := range []struct {
		backend string
		scope   Scope
		enabled bool
		want    string
	}{
		{backendPowerMode, ScopeAll, true, "-a powermode 1"},
		{backendPowerMode, ScopeAll, false, "-a powermode 0"},
		{backendPowerMode, ScopeBattery, true, "-b powermode 1"},
		{backendPowerMode, ScopeBattery, false, "-b powermode 0"},
		{backendPowerMode, ScopeAC, true, "-c powermode 1"},
		{backendPowerMode, ScopeAC, false, "-c powermode 0"},
		{backendLowPowerMode, ScopeAll, true, "-a lowpowermode 1"},
		{backendLowPowerMode, ScopeAll, false, "-a lowpowermode 0"},
		{backendLowPowerMode, ScopeBattery, true, "-b lowpowermode 1"},
		{backendLowPowerMode, ScopeBattery, false, "-b lowpowermode 0"},
		{backendLowPowerMode, ScopeAC, true, "-c lowpowermode 1"},
		{backendLowPowerMode, ScopeAC, false, "-c lowpowermode 0"},
	} {
		t.Run(fmt.Sprintf("%s/%s/%t", tc.backend, tc.scope, tc.enabled), func(t *testing.T) {
			fake := newFakePMSet(tc.backend, "0", "0")
			if err := NewWithRunner(fake).Set(tc.scope, tc.enabled); err != nil {
				t.Fatalf("Set(%q, %t) error = %v", tc.scope, tc.enabled, err)
			}
			if got := fake.lastWrite(); got != tc.want {
				t.Fatalf("pmset called with %q, want %q", got, tc.want)
			}
		})
	}
}

func TestSetModeHigh(t *testing.T) {
	fake := newFakePMSet(backendPowerMode, "1", "0")
	controller := NewWithRunner(fake)
	if err := controller.SetMode(ScopeAC, ModeHigh); err != nil {
		t.Fatal(err)
	}
	if got := fake.lastWrite(); got != "-c powermode 2" {
		t.Fatalf("pmset called with %q, want -c powermode 2", got)
	}
	status, err := controller.Status()
	if err != nil || status.BatteryMode != ModeLow || status.CurrentMode != ModeHigh || status.Active {
		t.Fatalf("status after selecting High Power on AC = %+v, err = %v", status, err)
	}

	legacy := newFakePMSet(backendLowPowerMode, "0", "0")
	if err := NewWithRunner(legacy).SetMode(ScopeAll, ModeHigh); !errors.Is(err, ErrHighPowerUnsupported) {
		t.Fatalf("legacy SetMode(high) returned %v", err)
	}
	if write := legacy.lastWrite(); write != "" {
		t.Fatalf("legacy SetMode(high) wrote %q", write)
	}
}

func TestSetAppliesScope(t *testing.T) {
	// The write must land on the selected power sources only: -b leaves the AC
	// setting alone, -c leaves the battery setting alone, -a does both.
	for _, tc := range []struct {
		scope               Scope
		wantBattery, wantAC bool
	}{
		{ScopeAll, true, true},
		{ScopeBattery, true, false},
		{ScopeAC, false, true},
	} {
		t.Run(string(tc.scope), func(t *testing.T) {
			fake := newFakePMSet(backendPowerMode, "0", "0")
			if err := NewWithRunner(fake).Set(tc.scope, true); err != nil {
				t.Fatalf("Set() error = %v", err)
			}
			settings, err := parsePowerSettings(fake.custom())
			if err != nil {
				t.Fatalf("parsePowerSettings() error = %v", err)
			}
			if battery, ac := settings.battery == ModeLow, settings.ac == ModeLow; battery != tc.wantBattery || ac != tc.wantAC {
				t.Fatalf("battery=%t ac=%t, want battery=%t ac=%t", battery, ac, tc.wantBattery, tc.wantAC)
			}
		})
	}
}

func TestSetInvalidScope(t *testing.T) {
	for _, scope := range []Scope{"", "both", "AC", "battery "} {
		t.Run(fmt.Sprintf("%q", scope), func(t *testing.T) {
			fake := newFakePMSet(backendPowerMode, "0", "0")
			err := NewWithRunner(fake).Set(scope, true)
			if !errors.Is(err, ErrInvalidScope) {
				t.Fatalf("Set(%q, true) error = %v, want ErrInvalidScope", scope, err)
			}
			if fake.writeCount() != 0 {
				t.Fatal("Set with an invalid scope still ran pmset")
			}
		})
	}
}

func TestSetUnsupported(t *testing.T) {
	fake := newFakePMSet("", "0", "0")
	err := NewWithRunner(fake).Set(ScopeAll, true)
	if !errors.Is(err, errNoBackend) {
		t.Fatalf("Set() error = %v, want errNoBackend", err)
	}
	if fake.writeCount() != 0 {
		t.Fatal("Set on an unsupported Mac still ran pmset")
	}
}

func TestSetReportsPMSetOutput(t *testing.T) {
	// pmset refuses a write without root and says why. The message must
	// survive into the error so the user knows what to fix.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	fake.failures["-a powermode 1"] = errors.New("not privileged to set powermode")
	err := NewWithRunner(fake).Set(ScopeAll, true)
	if err == nil {
		t.Fatal("Set() error = nil, want the pmset failure")
	}
	for _, want := range []string{"not privileged to set powermode", "-a powermode 1", "on for all power"} {
		if !strings.Contains(err.Error(), want) {
			t.Fatalf("Set() error = %q, want it to contain %q", err, want)
		}
	}
}

func TestSetDetectsBackendOnce(t *testing.T) {
	// Which backend a Mac has cannot change while it runs, so detecting it
	// again on every write is a wasted pmset call.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	c := NewWithRunner(fake)
	for i := 0; i < 3; i++ {
		if err := c.Set(ScopeAll, true); err != nil {
			t.Fatalf("Set() error = %v", err)
		}
	}
	if n := len(fake.calls); n != 4 {
		t.Fatalf("pmset called %d times, want one detection plus three writes: %q", n, fake.calls)
	}
}

func TestControllerConcurrentUse(t *testing.T) {
	// The daemon and CLI share one controller across goroutines; the race
	// detector must stay quiet and every write must still be exact.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	c := NewWithRunner(fake)
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			if err := c.Set(ScopeAll, i%2 == 0); err != nil {
				t.Errorf("Set() error = %v", err)
			}
			if _, err := c.Status(); err != nil {
				t.Errorf("Status() error = %v", err)
			}
		}(i)
	}
	wg.Wait()
}

func TestParseScope(t *testing.T) {
	for _, tc := range []struct {
		in   string
		want Scope
		ok   bool
	}{
		{"all", ScopeAll, true},
		{"battery", ScopeBattery, true},
		{"ac", ScopeAC, true},
		{" AC ", ScopeAC, true},
		{"Battery", ScopeBattery, true},
		{"", "", false},
		{"both", "", false},
	} {
		got, err := ParseScope(tc.in)
		if (err == nil) != tc.ok || got != tc.want {
			t.Fatalf("ParseScope(%q) = %q, %v", tc.in, got, err)
		}
		if err != nil && !errors.Is(err, ErrInvalidScope) {
			t.Fatalf("ParseScope(%q) error = %v, want ErrInvalidScope", tc.in, err)
		}
	}
}

func TestAutoTrackerEnablesOnDischarge(t *testing.T) {
	for _, backend := range backends {
		t.Run(backend, func(t *testing.T) {
			fake := newFakePMSet(backend, "0", "0")
			tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
			action, err := tracker.Sync(true)
			if err != nil {
				t.Fatalf("Sync(true) error = %v", err)
			}
			if action != ActionEnabled || !tracker.Owned() {
				t.Fatalf("Sync(true) = %q, owned=%t, want %q and owned", action, tracker.Owned(), ActionEnabled)
			}
			if want := "-a " + backend + " 1"; fake.lastWrite() != want {
				t.Fatalf("pmset called with %q, want %q", fake.lastWrite(), want)
			}
		})
	}
}

func TestAutoTrackerRestoresOnlyWhatItEnabled(t *testing.T) {
	// Brim turned Low Power Mode on during a discharge, so the end of the
	// discharge turns it back off.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	if action, err := tracker.Sync(true); err != nil || action != ActionEnabled {
		t.Fatalf("Sync(true) = %q, %v", action, err)
	}
	action, err := tracker.Sync(false)
	if err != nil {
		t.Fatalf("Sync(false) error = %v", err)
	}
	if action != ActionRestored || tracker.Owned() {
		t.Fatalf("Sync(false) = %q, owned=%t, want %q and released", action, tracker.Owned(), ActionRestored)
	}
	if want := "-a powermode 0"; fake.lastWrite() != want {
		t.Fatalf("pmset called with %q, want %q", fake.lastWrite(), want)
	}
}

func TestAutoTrackerDoesNotClobberUserLowPowerMode(t *testing.T) {
	// The user turned Low Power Mode on themselves. A discharge ends and must
	// leave it on: Brim never turned it on, so it is not Brim's to undo.
	for _, backend := range backends {
		t.Run(backend, func(t *testing.T) {
			fake := newFakePMSet(backend, "1", "1")
			tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
			action, err := tracker.Sync(false)
			if err != nil {
				t.Fatalf("Sync(false) error = %v", err)
			}
			if action != ActionNone || tracker.Owned() {
				t.Fatalf("Sync(false) = %q, owned=%t, want no action", action, tracker.Owned())
			}
			if fake.writeCount() != 0 {
				t.Fatalf("pmset was asked to change a user setting: %q", fake.calls)
			}
		})
	}
}

func TestAutoTrackerKeepsUserSettingThroughDischarge(t *testing.T) {
	// The whole cycle on a Mac where the user already wanted Low Power Mode:
	// the discharge adds nothing and the end of it takes nothing away.
	fake := newFakePMSet(backendPowerMode, "1", "1")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	for _, discharging := range []bool{true, true, false} {
		action, err := tracker.Sync(discharging)
		if err != nil {
			t.Fatalf("Sync(%t) error = %v", discharging, err)
		}
		if action != ActionNone {
			t.Fatalf("Sync(%t) = %q, want no action", discharging, action)
		}
	}
	if fake.writeCount() != 0 {
		t.Fatalf("pmset was asked to change a user setting: %q", fake.calls)
	}
}

func TestAutoTrackerReleasesWhenUserChangedIt(t *testing.T) {
	// Brim turned Low Power Mode on, then the user turned it off mid-discharge.
	// The end of the discharge must not turn it back on, and Brim must forget
	// that it ever owned the setting.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	if _, err := tracker.Sync(true); err != nil {
		t.Fatalf("Sync(true) error = %v", err)
	}
	fake.setValue(backendPowerMode, "0")
	action, err := tracker.Sync(true)
	if err != nil {
		t.Fatalf("Sync(true) error = %v", err)
	}
	if action != ActionNone || tracker.Owned() {
		t.Fatalf("Sync(true) = %q, owned=%t, want the user's change respected", action, tracker.Owned())
	}
	// Later a new discharge is Brim's again.
	if action, err := tracker.Sync(true); err != nil || action != ActionEnabled {
		t.Fatalf("Sync(true) = %q, %v, want %q", action, err, ActionEnabled)
	}
}

func TestAutoTrackerReleaseOnShutdown(t *testing.T) {
	// A daemon that exits mid-discharge releases what it turned on.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	if _, err := tracker.Sync(true); err != nil {
		t.Fatalf("Sync(true) error = %v", err)
	}
	action, err := tracker.Release()
	if err != nil {
		t.Fatalf("Release() error = %v", err)
	}
	if action != ActionRestored || tracker.Owned() {
		t.Fatalf("Release() = %q, owned=%t, want %q and released", action, tracker.Owned(), ActionRestored)
	}
	// Releasing twice, or without ever owning it, changes nothing.
	if action, err := tracker.Release(); err != nil || action != ActionNone {
		t.Fatalf("second Release() = %q, %v, want no action", action, err)
	}
	if fake.writeCount() != 2 {
		t.Fatalf("pmset writes = %d, want the enable and the release: %q", fake.writeCount(), fake.calls)
	}
}

func TestAutoTrackerReleaseDoesNotClobberUser(t *testing.T) {
	fake := newFakePMSet(backendPowerMode, "1", "1")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	action, err := tracker.Release()
	if err != nil {
		t.Fatalf("Release() error = %v", err)
	}
	if action != ActionNone || fake.writeCount() != 0 {
		t.Fatalf("Release() = %q with %d writes, want a user setting left alone", action, fake.writeCount())
	}
}

func TestAutoTrackerScope(t *testing.T) {
	// Battery scope leaves AC alone, and the tracker reads and restores the
	// battery setting, not the state in effect on AC.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeBattery)
	if action, err := tracker.Sync(true); err != nil || action != ActionEnabled {
		t.Fatalf("Sync(true) = %q, %v", action, err)
	}
	if want := "-b powermode 1"; fake.lastWrite() != want {
		t.Fatalf("pmset called with %q, want %q", fake.lastWrite(), want)
	}
	if action, err := tracker.Sync(false); err != nil || action != ActionRestored {
		t.Fatalf("Sync(false) = %q, %v", action, err)
	}
	if want := "-b powermode 0"; fake.lastWrite() != want {
		t.Fatalf("pmset called with %q, want %q", fake.lastWrite(), want)
	}
}

func TestAutoTrackerSkipsAlreadyOnACScope(t *testing.T) {
	// On AC scope, a Low Power Mode the user set for AC only is theirs; a
	// discharge must neither claim it nor turn it off afterwards.
	fake := newFakePMSet(backendPowerMode, "0", "1")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAC)
	if action, err := tracker.Sync(true); err != nil || action != ActionNone {
		t.Fatalf("Sync(true) = %q, %v, want no action", action, err)
	}
	if action, err := tracker.Sync(false); err != nil || action != ActionNone {
		t.Fatalf("Sync(false) = %q, %v, want no action", action, err)
	}
	if fake.writeCount() != 0 {
		t.Fatalf("pmset writes = %d, want none: %q", fake.writeCount(), fake.calls)
	}
}

func TestAutoTrackerUnsupported(t *testing.T) {
	fake := newFakePMSet("", "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	for _, discharging := range []bool{true, false} {
		action, err := tracker.Sync(discharging)
		if err != nil {
			t.Fatalf("Sync(%t) error = %v", discharging, err)
		}
		if action != ActionNone || tracker.Owned() {
			t.Fatalf("Sync(%t) = %q on a Mac without Low Power Mode", discharging, action)
		}
	}
	if action, err := tracker.Release(); err != nil || action != ActionNone {
		t.Fatalf("Release() = %q, %v", action, err)
	}
	if fake.writeCount() != 0 {
		t.Fatalf("pmset writes = %d, want none", fake.writeCount())
	}
}

func TestAutoTrackerReportsErrors(t *testing.T) {
	fake := newFakePMSet(backendPowerMode, "0", "0")
	fake.failures["-g custom"] = errors.New("pmset is unavailable")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	if _, err := tracker.Sync(true); err == nil {
		t.Fatal("Sync(true) error = nil, want the pmset failure")
	}
	if tracker.Owned() {
		t.Fatal("a failed Sync claimed ownership")
	}
}

func TestAutoTrackerFailedSetIsNotOwned(t *testing.T) {
	// A write pmset refused did not turn anything on, so the end of the
	// discharge must not try to turn it off.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	fake.failures["-a powermode 1"] = errors.New("not privileged")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	if _, err := tracker.Sync(true); err == nil {
		t.Fatal("Sync(true) error = nil, want the pmset failure")
	}
	if tracker.Owned() {
		t.Fatal("a refused write was recorded as Brim's change")
	}
	if action, err := tracker.Sync(false); err != nil || action != ActionNone {
		t.Fatalf("Sync(false) = %q, %v, want no action", action, err)
	}
}

func TestAutoTrackerConcurrentUse(t *testing.T) {
	fake := newFakePMSet(backendPowerMode, "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			if _, err := tracker.Sync(i%2 == 0); err != nil {
				t.Errorf("Sync() error = %v", err)
			}
			tracker.Owned()
		}(i)
	}
	wg.Wait()
}

func TestStatusJSON(t *testing.T) {
	// The daemon exposes this over HTTP and SSE; the field names are a wire
	// contract the menu bar app reads.
	got, err := jsonValue(Status{Supported: true, BackendKey: backendPowerMode, BatteryActive: true,
		SupportsHighPower: true, CurrentMode: ModeHigh, BatteryMode: ModeLow, ACMode: ModeHigh})
	if err != nil {
		t.Fatalf("marshal Status: %v", err)
	}
	want := map[string]any{
		"supported":         true,
		"backendKey":        "powermode",
		"supportsHighPower": true,
		"currentMode":       "high",
		"batteryMode":       "low",
		"acMode":            "high",
		"batteryActive":     true,
		"acActive":          false,
		"active":            false,
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("Status JSON = %v, want %v", got, want)
	}
	// An unsupported Mac omits the backend rather than sending an empty one.
	got, err = jsonValue(Status{})
	if err != nil {
		t.Fatalf("marshal Status: %v", err)
	}
	if _, present := got["backendKey"]; present {
		t.Fatalf("Status JSON = %v, want no backendKey", got)
	}
}

func TestStatusCurrentSettingMissing(t *testing.T) {
	// `pmset -g custom` has the setting but `pmset -g` does not report it in
	// use. That is not "Low Power Mode is off": fall back to the stored values.
	fake := newFakePMSet(backendPowerMode, "0", "1")
	fake.currentKey = ""
	got, err := NewWithRunner(fake).Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	if !got.ACActive || !got.Active {
		t.Fatalf("Status() = %+v, want the AC setting as the active fallback", got)
	}
}

func TestStatusOnOffSetting(t *testing.T) {
	// pmset prints a boolean setting that is on as its bare name. In the
	// settings list a backend setting is always numeric, but a bare word must
	// not be mistaken for a value.
	settings := parseSettings([]byte("Currently in use:\n powermode\n"))
	value, ok := findSetting(settings, backendPowerMode)
	if !ok {
		t.Fatal("findSetting() did not find a bare backend setting")
	}
	if mode, err := settingMode(backendPowerMode, value); err != nil || mode != ModeLow {
		t.Fatalf("bare powermode mode=%s, err=%v, want low", mode, err)
	}
}

func TestAutoTrackerRestoreFailureKeepsOwnership(t *testing.T) {
	// A restore pmset refused did not turn Low Power Mode off, so Brim still
	// owns it and must try again rather than forget the Mac is in it.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	if _, err := tracker.Sync(true); err != nil {
		t.Fatalf("Sync(true) error = %v", err)
	}
	fake.failures["-a powermode 0"] = errors.New("not privileged")
	if _, err := tracker.Sync(false); err == nil {
		t.Fatal("Sync(false) error = nil, want the refused restore")
	}
	if !tracker.Owned() {
		t.Fatal("a refused restore dropped ownership")
	}
	delete(fake.failures, "-a powermode 0")
	if action, err := tracker.Sync(false); err != nil || action != ActionRestored {
		t.Fatalf("retried Sync(false) = %q, %v, want %q", action, err, ActionRestored)
	}
}

func TestAutoTrackerReleaseReportsErrors(t *testing.T) {
	fake := newFakePMSet(backendPowerMode, "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	if _, err := tracker.Sync(true); err != nil {
		t.Fatalf("Sync(true) error = %v", err)
	}
	fake.failures["-g custom"] = errors.New("pmset is unavailable")
	if _, err := tracker.Release(); err == nil {
		t.Fatal("Release() error = nil, want the pmset failure")
	}
	if !tracker.Owned() {
		t.Fatal("a failed Release dropped ownership")
	}
}

func TestAutoTrackerReleaseUnsupported(t *testing.T) {
	// A tracker that owns a change but now finds a Mac without Low Power Mode
	// has nothing to restore.
	fake := newFakePMSet(backendPowerMode, "0", "0")
	tracker := NewAutoTracker(NewWithRunner(fake), ScopeAll)
	if _, err := tracker.Sync(true); err != nil {
		t.Fatalf("Sync(true) error = %v", err)
	}
	tracker.controller = NewWithRunner(newFakePMSet("", "0", "0"))
	if action, err := tracker.Release(); err != nil || action != ActionNone {
		t.Fatalf("Release() = %q, %v, want no action", action, err)
	}
	if tracker.Owned() {
		t.Fatal("Release() kept ownership on a Mac without Low Power Mode")
	}
}

func TestNewUsesRealPMSet(t *testing.T) {
	// The default Runner talks to the real pmset. This asserts the wiring only:
	// it changes no setting, and a Mac without Low Power Mode skips.
	if _, err := os.Stat(pmsetPath); err != nil {
		t.Skipf("no pmset on this machine: %v", err)
	}
	got, err := New().Status()
	if err != nil {
		t.Fatalf("Status() error = %v", err)
	}
	if !got.Supported {
		t.Skip("this Mac reports no Low Power Mode")
	}
	if got.BackendKey != backendPowerMode && got.BackendKey != backendLowPowerMode {
		t.Fatalf("Status().BackendKey = %q, want a known pmset setting", got.BackendKey)
	}
}

func TestCommandRunnerReportsStderr(t *testing.T) {
	// pmset explains a refused change on stderr. The message must reach the
	// user, not be replaced by an exit status.
	runner := commandRunner{path: fakeProgram(t, "echo 'pmset: not privileged to set powermode' >&2; exit 1")}
	_, err := runner.Run("-a", "powermode", "1")
	if err == nil {
		t.Fatal("Run() error = nil, want the failure")
	}
	for _, want := range []string{"not privileged to set powermode", "-a powermode 1"} {
		if !strings.Contains(err.Error(), want) {
			t.Fatalf("Run() error = %q, want it to contain %q", err, want)
		}
	}
}

func TestCommandRunnerReturnsStdout(t *testing.T) {
	runner := commandRunner{path: fakeProgram(t, "echo 'powermode 1'")}
	output, err := runner.Run("-g")
	if err != nil {
		t.Fatalf("Run() error = %v", err)
	}
	if got := strings.TrimSpace(string(output)); got != "powermode 1" {
		t.Fatalf("Run() output = %q, want %q", got, "powermode 1")
	}
}

func TestCommandRunnerCapsOutput(t *testing.T) {
	// A runaway child must not be able to fill memory, and must not block on a
	// pipe nobody drains.
	runner := commandRunner{path: fakeProgram(t, `head -c 200000 /dev/zero | tr '\0' 'x'`)}
	output, err := runner.Run("-g")
	if err != nil {
		t.Fatalf("Run() error = %v", err)
	}
	if len(output) != maxOutput {
		t.Fatalf("Run() returned %d bytes, want the %d-byte cap", len(output), maxOutput)
	}
}

func TestCommandRunnerMissingBinary(t *testing.T) {
	_, err := commandRunner{path: filepath.Join(t.TempDir(), "missing")}.Run("-g")
	if err == nil {
		t.Fatal("Run() error = nil, want the exec failure")
	}
}

// fakeProgram writes a shell script for the Runner tests and returns its path.
func fakeProgram(t *testing.T, body string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "pmset")
	if err := os.WriteFile(path, []byte("#!/bin/sh\n"+body+"\n"), 0o755); err != nil {
		t.Fatalf("write fake program: %v", err)
	}
	return path
}

// jsonValue marshals v and reads it back as a generic object, the way a client
// decodes it.
func jsonValue(v any) (map[string]any, error) {
	b, err := json.Marshal(v)
	if err != nil {
		return nil, err
	}
	var decoded map[string]any
	if err := json.Unmarshal(b, &decoded); err != nil {
		return nil, err
	}
	return decoded, nil
}

func TestBelowThreshold(t *testing.T) {
	if !BelowThreshold(19, 20) || BelowThreshold(20, 20) || BelowThreshold(-1, 20) || BelowThreshold(0, 0) || BelowThreshold(99, 101) {
		t.Fatal("invalid battery threshold boundary")
	}
}
