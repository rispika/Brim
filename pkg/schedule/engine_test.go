package schedule

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// -----------------------------------------------------------------------------
// helpers
// -----------------------------------------------------------------------------

// fakeClock is a mutex protected, manually advanced clock.
type fakeClock struct {
	mu sync.Mutex
	t  time.Time
}

func newFakeClock(t time.Time) *fakeClock { return &fakeClock{t: t} }

func (c *fakeClock) Now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *fakeClock) Advance(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.t = c.t.Add(d)
}

func (c *fakeClock) Set(t time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.t = t
}

func intPtr(v int) *int    { return &v }
func boolPtr(v bool) *bool { return &v }

func storePath(t *testing.T) string {
	t.Helper()
	return filepath.Join(t.TempDir(), "schedules.json")
}

// mustEngine builds an engine with a fake clock and a no-op executor, using a
// temp store path.
func mustEngine(t *testing.T, clk *fakeClock, opts ...Option) *Engine {
	t.Helper()
	all := append([]Option{WithClock(clk.Now)}, opts...)
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error { return nil }, all...)
	if err != nil {
		t.Fatalf("NewEngine() error = %v", err)
	}
	return e
}

func mustUpsert(t *testing.T, e *Engine, r Rule) Rule {
	t.Helper()
	got, err := e.Upsert(r)
	if err != nil {
		t.Fatalf("Upsert(%+v) error = %v", r, err)
	}
	return got
}

// baseRule returns a valid rule that is disabled by default.
func baseRule() Rule {
	return Rule{
		ID:          "rule-1",
		Name:        "Nightly limit",
		Enabled:     false,
		Cron:        "30 22 * * *",
		Action:      ActionSetLimit,
		TargetLimit: intPtr(80),
	}
}

// waitFor polls cond until it is true or the timeout elapses, then fails.
func waitFor(t *testing.T, timeout time.Duration, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(2 * time.Millisecond)
	}
	t.Fatalf("timed out after %s waiting for %s", timeout, what)
}

// -----------------------------------------------------------------------------
// validation
// -----------------------------------------------------------------------------

func TestRuleValidate(t *testing.T) {
	tests := []struct {
		name    string
		mutate  func(*Rule)
		wantErr bool
		field   string // expected field named in the error, when wantErr
	}{
		{
			name:   "set_limit valid",
			mutate: func(*Rule) {},
		},
		{
			name:   "set_limit at lower bound",
			mutate: func(r *Rule) { r.TargetLimit = intPtr(MinTargetLimit) },
		},
		{
			name:   "set_limit at upper bound",
			mutate: func(r *Rule) { r.TargetLimit = intPtr(MaxTargetLimit) },
		},
		{
			name:    "set_limit below lower bound",
			mutate:  func(r *Rule) { r.TargetLimit = intPtr(MinTargetLimit - 1) },
			wantErr: true,
			field:   "targetLimit",
		},
		{
			name:    "set_limit above upper bound",
			mutate:  func(r *Rule) { r.TargetLimit = intPtr(MaxTargetLimit + 1) },
			wantErr: true,
			field:   "targetLimit",
		},
		{
			name:    "set_limit without target",
			mutate:  func(r *Rule) { r.TargetLimit = nil },
			wantErr: true,
			field:   "targetLimit",
		},
		{
			name: "top_up valid",
			mutate: func(r *Rule) {
				*r = Rule{ID: "t", Name: "top up", Cron: "0 9 * * *", Action: ActionTopUp}
			},
		},
		{
			name: "top_up rejects target limit",
			mutate: func(r *Rule) {
				*r = Rule{ID: "t", Name: "top up", Cron: "0 9 * * *", Action: ActionTopUp, TargetLimit: intPtr(80)}
			},
			wantErr: true,
			field:   "targetLimit",
		},
		{
			name: "discharge valid without params",
			mutate: func(r *Rule) {
				*r = Rule{ID: "d", Name: "drain", Cron: "0 9 * * *", Action: ActionDischarge}
			},
		},
		{
			name: "discharge valid with target and duration",
			mutate: func(r *Rule) {
				*r = Rule{
					ID: "d", Name: "drain", Cron: "0 9 * * *", Action: ActionDischarge,
					TargetLimit: intPtr(50), DurationMinutes: intPtr(30),
				}
			},
		},
		{
			name: "discharge rejects out of range target",
			mutate: func(r *Rule) {
				*r = Rule{ID: "d", Name: "drain", Cron: "0 9 * * *", Action: ActionDischarge, TargetLimit: intPtr(101)}
			},
			wantErr: true,
			field:   "targetLimit",
		},
		{
			name: "discharge rejects negative duration",
			mutate: func(r *Rule) {
				*r = Rule{ID: "d", Name: "drain", Cron: "0 9 * * *", Action: ActionDischarge, DurationMinutes: intPtr(-1)}
			},
			wantErr: true,
			field:   "durationMinutes",
		},
		{
			name: "discharge rejects zero duration",
			mutate: func(r *Rule) {
				*r = Rule{ID: "d", Name: "drain", Cron: "0 9 * * *", Action: ActionDischarge, DurationMinutes: intPtr(0)}
			},
			wantErr: true,
			field:   "durationMinutes",
		},
		{
			name: "discharge rejects absurd duration",
			mutate: func(r *Rule) {
				*r = Rule{ID: "d", Name: "drain", Cron: "0 9 * * *", Action: ActionDischarge, DurationMinutes: intPtr(MaxDurationMinutes + 1)}
			},
			wantErr: true,
			field:   "durationMinutes",
		},
		{
			name:    "duration rejected for non discharge",
			mutate:  func(r *Rule) { r.DurationMinutes = intPtr(15) },
			wantErr: true,
			field:   "durationMinutes",
		},
		{
			name: "restore_limit valid",
			mutate: func(r *Rule) {
				*r = Rule{ID: "r", Name: "restore", Cron: "0 9 * * *", Action: ActionRestoreLimit}
			},
		},
		{
			name: "calibrate valid",
			mutate: func(r *Rule) {
				*r = Rule{ID: "c", Name: "calibrate", Cron: "0 3 * * 0", Action: ActionCalibrate}
			},
		},
		{
			name: "low_power_mode valid",
			mutate: func(r *Rule) {
				*r = Rule{ID: "l", Name: "low power", Cron: "0 9 * * *", Action: ActionLowPowerMode, LowPowerEnabled: boolPtr(true)}
			},
		},
		{
			name: "low_power_mode without flag",
			mutate: func(r *Rule) {
				*r = Rule{ID: "l", Name: "low power", Cron: "0 9 * * *", Action: ActionLowPowerMode}
			},
			wantErr: true,
			field:   "lowPowerEnabled",
		},
		{
			name:    "low power flag rejected for other action",
			mutate:  func(r *Rule) { r.LowPowerEnabled = boolPtr(true) },
			wantErr: true,
			field:   "lowPowerEnabled",
		},
		{
			name:    "missing action",
			mutate:  func(r *Rule) { r.Action = "" },
			wantErr: true,
			field:   "action",
		},
		{
			name:    "unknown action",
			mutate:  func(r *Rule) { r.Action = "explode" },
			wantErr: true,
			field:   "action",
		},
		{
			name:    "missing name",
			mutate:  func(r *Rule) { r.Name = "" },
			wantErr: true,
			field:   "name",
		},
		{
			name:    "name with outer spaces",
			mutate:  func(r *Rule) { r.Name = " padded " },
			wantErr: true,
			field:   "name",
		},
		{
			name:    "name too long",
			mutate:  func(r *Rule) { r.Name = string(make([]byte, MaxNameLength+1)) },
			wantErr: true,
			field:   "name",
		},
		{
			name:    "missing cron",
			mutate:  func(r *Rule) { r.Cron = "" },
			wantErr: true,
			field:   "cron",
		},
		{
			name:    "invalid cron",
			mutate:  func(r *Rule) { r.Cron = "not a cron" },
			wantErr: true,
			field:   "cron",
		},
		{
			name:    "cron with out of range minute",
			mutate:  func(r *Rule) { r.Cron = "60 * * * *" },
			wantErr: true,
			field:   "cron",
		},
		{
			name:    "cron with second field rejected",
			mutate:  func(r *Rule) { r.Cron = "0 30 22 * * *" },
			wantErr: true,
			field:   "cron",
		},
		{
			name:    "cron descriptor rejected",
			mutate:  func(r *Rule) { r.Cron = "@daily" },
			wantErr: true,
			field:   "cron",
		},
		{
			name:    "cron with outer spaces",
			mutate:  func(r *Rule) { r.Cron = " 30 22 * * * " },
			wantErr: true,
			field:   "cron",
		},
		{
			name:   "empty id allowed on input",
			mutate: func(r *Rule) { r.ID = "" },
		},
		{
			name:   "id with dot dash underscore allowed",
			mutate: func(r *Rule) { r.ID = "night.limit_1-a" },
		},
		{
			name:    "id with slash rejected",
			mutate:  func(r *Rule) { r.ID = "a/b" },
			wantErr: true,
			field:   "id",
		},
		{
			name:    "id with space rejected",
			mutate:  func(r *Rule) { r.ID = "a b" },
			wantErr: true,
			field:   "id",
		},
		{
			name:    "id too long",
			mutate:  func(r *Rule) { r.ID = string(make([]byte, MaxIDLength)) },
			wantErr: true,
			field:   "id",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			r := baseRule()
			tc.mutate(&r)

			err := r.Validate()
			if tc.wantErr {
				if err == nil {
					t.Fatalf("Validate() = nil, want error")
				}
				if !errors.Is(err, ErrInvalidRule) {
					t.Fatalf("Validate() error = %v, want errors.Is(ErrInvalidRule)", err)
				}
				if tc.field != "" {
					if got := err.Error(); !strings.Contains(got, tc.field) {
						t.Fatalf("Validate() error = %q, want it to mention %q", got, tc.field)
					}
				}
				return
			}
			if err != nil {
				t.Fatalf("Validate() = %v, want nil", err)
			}
		})
	}
}

// -----------------------------------------------------------------------------
// persistence
// -----------------------------------------------------------------------------

func TestLoadRulesMissingFileIsEmpty(t *testing.T) {
	rules, err := LoadRules(storePath(t))
	if err != nil {
		t.Fatalf("LoadRules() error = %v", err)
	}
	if rules == nil {
		t.Fatal("LoadRules() = nil, want non-nil empty slice")
	}
	if len(rules) != 0 {
		t.Fatalf("LoadRules() = %d rules, want 0", len(rules))
	}
}

func TestLoadRulesEmptyFileIsEmpty(t *testing.T) {
	path := storePath(t)
	if err := os.WriteFile(path, []byte("  \n\t"), 0o600); err != nil {
		t.Fatal(err)
	}
	rules, err := LoadRules(path)
	if err != nil {
		t.Fatalf("LoadRules() error = %v", err)
	}
	if len(rules) != 0 {
		t.Fatalf("LoadRules() = %d rules, want 0", len(rules))
	}
}

func TestLoadRulesBareArray(t *testing.T) {
	path := storePath(t)
	if err := os.WriteFile(path, []byte(`[{"id":"a","name":"A","cron":"0 1 * * *","action":"top_up"}]`), 0o600); err != nil {
		t.Fatal(err)
	}
	rules, err := LoadRules(path)
	if err != nil {
		t.Fatalf("LoadRules() error = %v", err)
	}
	if len(rules) != 1 || rules[0].ID != "a" || rules[0].Action != ActionTopUp {
		t.Fatalf("LoadRules() = %+v, want single top_up rule a", rules)
	}
}

func TestSaveLoadRoundTrip(t *testing.T) {
	path := storePath(t)
	ranAt := time.Date(2026, time.January, 2, 3, 4, 5, 0, time.UTC)
	nextAt := ranAt.Add(time.Hour)

	want := []Rule{
		{
			ID: "a", Name: "Set limit", Enabled: true, Cron: "0 22 * * *",
			Action: ActionSetLimit, TargetLimit: intPtr(60),
			LastRunAt: &ranAt, LastError: "boom", NextRunAt: &nextAt,
		},
		{
			ID: "b", Name: "Drain", Enabled: false, Cron: "*/15 * * * *",
			Action: ActionDischarge, TargetLimit: intPtr(20), DurationMinutes: intPtr(45),
		},
		{
			ID: "c", Name: "Low power", Enabled: true, Cron: "0 8 * * 1-5",
			Action: ActionLowPowerMode, LowPowerEnabled: boolPtr(false),
		},
	}

	if err := SaveRules(path, want); err != nil {
		t.Fatalf("SaveRules() error = %v", err)
	}

	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := info.Mode().Perm(); got != storeFileMode {
		t.Fatalf("file mode = %o, want %o", got, storeFileMode)
	}

	got, err := LoadRules(path)
	if err != nil {
		t.Fatalf("LoadRules() error = %v", err)
	}
	if len(got) != len(want) {
		t.Fatalf("LoadRules() = %d rules, want %d", len(got), len(want))
	}
	for i := range want {
		// NextRunAt is derived state and must never round-trip.
		expected := want[i].clone()
		expected.NextRunAt = nil
		if !reflect.DeepEqual(got[i], expected) {
			t.Fatalf("rule %d = %+v, want %+v", i, got[i], expected)
		}
	}

	// The on-disk shape is versioned.
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var env Envelope
	if err := json.Unmarshal(raw, &env); err != nil {
		t.Fatalf("on-disk payload is not an Envelope: %v", err)
	}
	if env.Version != StoreVersion {
		t.Fatalf("envelope version = %d, want %d", env.Version, StoreVersion)
	}
	if len(env.Rules) != len(want) {
		t.Fatalf("envelope rules = %d, want %d", len(env.Rules), len(want))
	}
}

func TestSaveRulesIsAtomicAndLeavesNoTempFiles(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "schedules.json")

	for i := 0; i < 5; i++ {
		rules := []Rule{{
			ID: fmt.Sprintf("r%d", i), Name: "R", Cron: "0 0 * * *", Action: ActionTopUp,
		}}
		if err := SaveRules(path, rules); err != nil {
			t.Fatalf("SaveRules() iteration %d error = %v", i, err)
		}

		// Only the final file may exist: no leftover temp files.
		entries, err := os.ReadDir(dir)
		if err != nil {
			t.Fatal(err)
		}
		if len(entries) != 1 || entries[0].Name() != "schedules.json" {
			names := make([]string, 0, len(entries))
			for _, e := range entries {
				names = append(names, e.Name())
			}
			t.Fatalf("iteration %d: dir entries = %v, want only schedules.json", i, names)
		}

		got, err := LoadRules(path)
		if err != nil {
			t.Fatalf("iteration %d: LoadRules() error = %v", i, err)
		}
		if len(got) != 1 || got[0].ID != fmt.Sprintf("r%d", i) {
			t.Fatalf("iteration %d: LoadRules() = %+v", i, got)
		}
	}
}

func TestSaveRulesCreatesStateDir(t *testing.T) {
	path := filepath.Join(t.TempDir(), "nested", "state", "schedules.json")
	if err := SaveRules(path, []Rule{}); err != nil {
		t.Fatalf("SaveRules() error = %v", err)
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatalf("stat %s: %v", path, err)
	}
}

func TestLoadRulesCorruptFile(t *testing.T) {
	path := storePath(t)
	if err := os.WriteFile(path, []byte("{not json"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := LoadRules(path); err == nil {
		t.Fatal("LoadRules() = nil error, want parse error")
	}
}

// -----------------------------------------------------------------------------
// CRUD
// -----------------------------------------------------------------------------

func TestNewEngineValidatesArguments(t *testing.T) {
	if _, err := NewEngine("", func(context.Context, Rule) error { return nil }); err == nil {
		t.Fatal("NewEngine(\"\") = nil error, want error")
	}
	if _, err := NewEngine(storePath(t), nil); err == nil {
		t.Fatal("NewEngine(nil executor) = nil error, want error")
	}
}

func TestNewEngineLoadsExistingRules(t *testing.T) {
	path := storePath(t)
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))

	rules := []Rule{
		{ID: "a", Name: "Alpha", Enabled: true, Cron: "0 18 * * *", Action: ActionTopUp},
		{ID: "b", Name: "Beta", Enabled: false, Cron: "0 19 * * *", Action: ActionTopUp},
	}
	if err := SaveRules(path, rules); err != nil {
		t.Fatal(err)
	}

	e, err := NewEngine(path, func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatalf("NewEngine() error = %v", err)
	}

	got := e.List()
	if len(got) != 2 {
		t.Fatalf("List() = %d rules, want 2", len(got))
	}
	// Sorted by name: Alpha, Beta.
	if got[0].ID != "a" || got[1].ID != "b" {
		t.Fatalf("List() order = %s, %s; want a, b", got[0].ID, got[1].ID)
	}
	if got[0].NextRunAt == nil {
		t.Fatal("enabled rule has nil NextRunAt")
	}
	if want := time.Date(2026, time.March, 1, 18, 0, 0, 0, time.UTC); !got[0].NextRunAt.Equal(want) {
		t.Fatalf("NextRunAt = %s, want %s", got[0].NextRunAt, want)
	}
	if got[1].NextRunAt != nil {
		t.Fatalf("disabled rule NextRunAt = %s, want nil", got[1].NextRunAt)
	}
}

func TestUpsertGeneratesUniqueIDs(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e := mustEngine(t, clk, WithClock(clk.Now))

	first := mustUpsert(t, e, Rule{Name: "Nightly Limit!", Cron: "0 22 * * *", Action: ActionTopUp})
	if first.ID != "nightly-limit" {
		t.Fatalf("generated ID = %q, want %q", first.ID, "nightly-limit")
	}
	second := mustUpsert(t, e, Rule{Name: "Nightly Limit!", Cron: "0 22 * * *", Action: ActionTopUp})
	if second.ID != "nightly-limit-2" {
		t.Fatalf("generated ID = %q, want %q", second.ID, "nightly-limit-2")
	}
	third := mustUpsert(t, e, Rule{Name: "!!!", Cron: "0 22 * * *", Action: ActionTopUp})
	if third.ID != "rule" {
		t.Fatalf("generated ID = %q, want %q", third.ID, "rule")
	}
	fourth := mustUpsert(t, e, Rule{Name: "!!!", Cron: "0 22 * * *", Action: ActionTopUp})
	if fourth.ID != "rule-2" {
		t.Fatalf("generated ID = %q, want %q", fourth.ID, "rule-2")
	}

	seen := map[string]bool{}
	for _, r := range e.List() {
		if seen[r.ID] {
			t.Fatalf("duplicate ID %q", r.ID)
		}
		seen[r.ID] = true
		if err := r.Validate(); err != nil {
			t.Fatalf("generated rule %+v is invalid: %v", r, err)
		}
	}
}

func TestUpsertGeneratesLongNameIDSafely(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e := mustEngine(t, clk, WithClock(clk.Now))

	// Within the name limit, but long enough that the derived id must be cut.
	longName := ""
	for len(longName) < MaxNameLength-10 {
		longName += "ab"
	}
	got := mustUpsert(t, e, Rule{Name: longName, Cron: "0 22 * * *", Action: ActionTopUp})
	if len(got.ID) > MaxIDLength {
		t.Fatalf("generated ID length = %d, want <= %d", len(got.ID), MaxIDLength)
	}
	if err := got.Validate(); err != nil {
		t.Fatalf("generated rule is invalid: %v", err)
	}
}

func TestUpsertRejectsInvalidRule(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e := mustEngine(t, clk, WithClock(clk.Now))

	bad := Rule{ID: "x", Name: "Bad", Cron: "nonsense", Action: ActionTopUp}
	if _, err := e.Upsert(bad); !errors.Is(err, ErrInvalidRule) {
		t.Fatalf("Upsert(invalid) error = %v, want ErrInvalidRule", err)
	}
	if len(e.List()) != 0 {
		t.Fatal("invalid rule was stored")
	}
	if _, err := os.Stat(e.StorePath()); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("store file should not exist after rejected upsert, stat err = %v", err)
	}
}

func TestUpsertReplacesAndKeepsBookkeeping(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e := mustEngine(t, clk, WithClock(clk.Now))

	lastRun := time.Date(2026, time.February, 28, 22, 0, 0, 0, time.UTC)
	orig := Rule{
		ID: "keep", Name: "Keep", Enabled: true, Cron: "0 22 * * *",
		Action: ActionTopUp, LastRunAt: &lastRun, LastError: "previous failure",
	}
	mustUpsert(t, e, orig)

	// Update the name only; bookkeeping must survive the edit.
	updated := mustUpsert(t, e, Rule{
		ID: "keep", Name: "Keep renamed", Enabled: true, Cron: "0 23 * * *",
		Action: ActionTopUp,
	})
	if updated.Name != "Keep renamed" || updated.Cron != "0 23 * * *" {
		t.Fatalf("Upsert() = %+v, want the new name and cron", updated)
	}
	if updated.LastRunAt == nil || !updated.LastRunAt.Equal(lastRun) {
		t.Fatalf("LastRunAt = %v, want %s", updated.LastRunAt, lastRun)
	}
	if updated.LastError != "previous failure" {
		t.Fatalf("LastError = %q, want %q", updated.LastError, "previous failure")
	}

	stored, ok := e.Get("keep")
	if !ok {
		t.Fatal("Get(keep) = false")
	}
	if stored.LastRunAt == nil || !stored.LastRunAt.Equal(lastRun) {
		t.Fatalf("stored LastRunAt = %v, want %s", stored.LastRunAt, lastRun)
	}
	if len(e.List()) != 1 {
		t.Fatalf("List() = %d rules, want 1 (upsert must not duplicate)", len(e.List()))
	}
}

func TestUpsertPersistsImmediately(t *testing.T) {
	path := storePath(t)
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e, err := NewEngine(path, func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}

	mustUpsert(t, e, baseRule())

	loaded, err := LoadRules(path)
	if err != nil {
		t.Fatal(err)
	}
	if len(loaded) != 1 || loaded[0].ID != "rule-1" {
		t.Fatalf("LoadRules() = %+v, want the persisted rule", loaded)
	}

	// A fresh engine sees the same rule.
	restarted, err := NewEngine(path, func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := restarted.Get("rule-1"); !ok {
		t.Fatal("restarted engine lost the rule")
	}
}

func TestUpsertRollsBackWhenPersistFails(t *testing.T) {
	root := t.TempDir()
	stateDir := filepath.Join(root, "state")
	path := filepath.Join(stateDir, "schedules.json")

	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e, err := NewEngine(path, func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, baseRule())

	// Break persistence: replace the state directory with a regular file so
	// MkdirAll/CreateTemp fail for every later write.
	if err := os.RemoveAll(stateDir); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(stateDir, []byte("not a dir"), 0o600); err != nil {
		t.Fatal(err)
	}

	added := Rule{ID: "rule-2", Name: "Second", Cron: "0 1 * * *", Action: ActionTopUp}
	if _, err := e.Upsert(added); err == nil {
		t.Fatal("Upsert() = nil error, want persist error")
	}
	if _, ok := e.Get("rule-2"); ok {
		t.Fatal("failed Upsert left the new rule in memory")
	}

	if _, err := e.SetEnabled("rule-1", true); err == nil {
		t.Fatal("SetEnabled() = nil error, want persist error")
	}
	if got, _ := e.Get("rule-1"); got.Enabled {
		t.Fatal("failed SetEnabled left the rule enabled in memory")
	}

	if err := e.Delete("rule-1"); err == nil {
		t.Fatal("Delete() = nil error, want persist error")
	}
	if _, ok := e.Get("rule-1"); !ok {
		t.Fatal("failed Delete removed the rule from memory")
	}
}

func TestGet(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e := mustEngine(t, clk, WithClock(clk.Now))

	if _, ok := e.Get("nope"); ok {
		t.Fatal("Get(nope) = true, want false")
	}
	enabled := baseRule()
	enabled.Enabled = true
	mustUpsert(t, e, enabled)

	got, ok := e.Get("rule-1")
	if !ok {
		t.Fatal("Get(rule-1) = false")
	}
	if got.NextRunAt == nil {
		t.Fatal("NextRunAt = nil for enabled rule")
	}

	// Mutating the returned copy must not affect the engine.
	*got.TargetLimit = 99
	got.Name = "hacked"
	again, _ := e.Get("rule-1")
	if *again.TargetLimit != 80 || again.Name != "Nightly limit" {
		t.Fatalf("engine state was mutated through Get(): %+v", again)
	}
}

func TestListSortedStably(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e := mustEngine(t, clk, WithClock(clk.Now))

	// Same name, different IDs: tie-break by ID. Different names sort by name.
	mustUpsert(t, e, Rule{ID: "zzz", Name: "Same", Cron: "0 1 * * *", Action: ActionTopUp})
	mustUpsert(t, e, Rule{ID: "aaa", Name: "Same", Cron: "0 2 * * *", Action: ActionTopUp})
	mustUpsert(t, e, Rule{ID: "mmm", Name: "Alpha", Cron: "0 3 * * *", Action: ActionTopUp})

	got := e.List()
	ids := make([]string, 0, len(got))
	for _, r := range got {
		ids = append(ids, r.ID)
	}
	want := []string{"mmm", "aaa", "zzz"}
	if !reflect.DeepEqual(ids, want) {
		t.Fatalf("List() ids = %v, want %v", ids, want)
	}
}

func TestSetEnabled(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}

	mustUpsert(t, e, baseRule()) // disabled

	on, err := e.SetEnabled("rule-1", true)
	if err != nil {
		t.Fatalf("SetEnabled(true) error = %v", err)
	}
	if !on.Enabled {
		t.Fatal("SetEnabled(true) left rule disabled")
	}
	if on.NextRunAt == nil {
		t.Fatal("enabled rule has nil NextRunAt")
	}
	if persisted, ok := mustReload(t, e.StorePath())["rule-1"]; !ok || !persisted.Enabled {
		t.Fatalf("persisted rule = %+v, want enabled", persisted)
	}

	off, err := e.SetEnabled("rule-1", false)
	if err != nil {
		t.Fatalf("SetEnabled(false) error = %v", err)
	}
	if off.Enabled {
		t.Fatal("SetEnabled(false) left rule enabled")
	}
	if off.NextRunAt != nil {
		t.Fatalf("disabled rule NextRunAt = %s, want nil", off.NextRunAt)
	}

	if _, err := e.SetEnabled("missing", true); !errors.Is(err, ErrNotFound) {
		t.Fatalf("SetEnabled(missing) error = %v, want ErrNotFound", err)
	}
}

func TestDelete(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}

	mustUpsert(t, e, baseRule())
	if err := e.Delete("rule-1"); err != nil {
		t.Fatalf("Delete() error = %v", err)
	}
	if _, ok := e.Get("rule-1"); ok {
		t.Fatal("Delete() left the rule in memory")
	}
	if got := mustReload(t, e.StorePath()); len(got) != 0 {
		t.Fatalf("persisted rules after delete = %+v, want none", got)
	}

	if err := e.Delete("rule-1"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("second Delete() error = %v, want ErrNotFound", err)
	}
	if err := e.Delete("nope"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("Delete(nope) error = %v, want ErrNotFound", err)
	}
}

func mustReload(t *testing.T, path string) map[string]Rule {
	t.Helper()
	rules, err := LoadRules(path)
	if err != nil {
		t.Fatalf("LoadRules(%s) error = %v", path, err)
	}
	out := make(map[string]Rule, len(rules))
	for _, r := range rules {
		out[r.ID] = r
	}
	return out
}

// -----------------------------------------------------------------------------
// execution
// -----------------------------------------------------------------------------

type eventRecorder struct {
	mu     sync.Mutex
	events []recordedEvent
}

type recordedEvent struct {
	typ  string
	rule Rule
	err  error
}

func (r *eventRecorder) hook(typ string, rule Rule, err error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.events = append(r.events, recordedEvent{typ: typ, rule: rule, err: err})
}

func (r *eventRecorder) snapshot() []recordedEvent {
	r.mu.Lock()
	defer r.mu.Unlock()
	out := make([]recordedEvent, len(r.events))
	copy(out, r.events)
	return out
}

func (r *eventRecorder) count(typ string) int {
	n := 0
	for _, ev := range r.snapshot() {
		if ev.typ == typ {
			n++
		}
	}
	return n
}

func TestEngineExecutesRuleOnSchedule(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var (
		calls   atomic.Int32
		mu      sync.Mutex
		gotRule Rule
	)
	exec := func(_ context.Context, rule Rule) error {
		mu.Lock()
		gotRule = rule
		mu.Unlock()
		calls.Add(1)
		return nil
	}
	rec := &eventRecorder{}

	e, err := NewEngine(storePath(t), exec, WithClock(clk.Now), WithOnEvent(rec.hook))
	if err != nil {
		t.Fatal(err)
	}

	rule := mustUpsert(t, e, Rule{
		ID: "every-minute", Name: "Every minute", Enabled: true,
		Cron: "* * * * *", Action: ActionSetLimit, TargetLimit: intPtr(70),
	})
	if rule.NextRunAt == nil {
		t.Fatal("NextRunAt = nil for enabled rule")
	}
	wantNext := start.Add(time.Minute)
	if !rule.NextRunAt.Equal(wantNext) {
		t.Fatalf("NextRunAt = %s, want %s", rule.NextRunAt, wantNext)
	}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	// Nothing fires before the schedule comes due.
	time.Sleep(50 * time.Millisecond)
	if n := calls.Load(); n != 0 {
		t.Fatalf("executor ran %d times before the rule was due", n)
	}

	// Move past the scheduled minute and let the engine notice.
	clk.Advance(time.Minute + time.Second)
	e.HandleWakeUp()

	waitFor(t, 5*time.Second, "rule execution", func() bool { return calls.Load() == 1 })

	waitFor(t, 5*time.Second, "triggered event", func() bool { return rec.count(EventTriggered) == 1 })

	mu.Lock()
	got := gotRule
	mu.Unlock()
	if got.ID != "every-minute" {
		t.Fatalf("executor received rule %q, want %q", got.ID, "every-minute")
	}
	if got.TargetLimit == nil || *got.TargetLimit != 70 {
		t.Fatalf("executor received TargetLimit = %v, want 70", got.TargetLimit)
	}

	// LastRunAt is recorded and persisted.
	waitFor(t, 5*time.Second, "LastRunAt recorded", func() bool {
		r, ok := e.Get("every-minute")
		return ok && r.LastRunAt != nil
	})
	stored, _ := e.Get("every-minute")
	if stored.LastError != "" {
		t.Fatalf("LastError = %q, want empty", stored.LastError)
	}
	persisted := mustReload(t, e.StorePath())["every-minute"]
	if persisted.LastRunAt == nil {
		t.Fatal("LastRunAt was not persisted")
	}
	// NextRunAt is derived state and must never reach the file.
	raw, err := os.ReadFile(e.StorePath())
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "nextRunAt") {
		t.Fatalf("persisted store contains derived nextRunAt: %s", raw)
	}
	// The next occurrence has been scheduled past the run.
	if stored.NextRunAt == nil || !stored.NextRunAt.After(wantNext) {
		t.Fatalf("NextRunAt = %v, want after %s", stored.NextRunAt, wantNext)
	}

	// The triggered event carries the updated bookkeeping.
	var triggered recordedEvent
	for _, ev := range rec.snapshot() {
		if ev.typ == EventTriggered {
			triggered = ev
		}
	}
	if triggered.err != nil {
		t.Fatalf("EventTriggered err = %v, want nil", triggered.err)
	}
	if triggered.rule.LastRunAt == nil {
		t.Fatal("EventTriggered rule has nil LastRunAt")
	}
}

func TestEngineRecordsExecutorError(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	execErr := errors.New("battery said no")
	var calls atomic.Int32
	var failing atomic.Bool
	failing.Store(true)
	exec := func(context.Context, Rule) error {
		calls.Add(1)
		if failing.Load() {
			return execErr
		}
		return nil
	}
	rec := &eventRecorder{}

	e, err := NewEngine(storePath(t), exec, WithClock(clk.Now), WithOnEvent(rec.hook))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "boom", Name: "Boom", Enabled: true, Cron: "* * * * *", Action: ActionCalibrate,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	clk.Advance(time.Minute + time.Second)
	e.HandleWakeUp()

	waitFor(t, 5*time.Second, "executor error recorded", func() bool {
		r, ok := e.Get("boom")
		return ok && r.LastError != ""
	})

	stored, _ := e.Get("boom")
	if stored.LastError != execErr.Error() {
		t.Fatalf("LastError = %q, want %q", stored.LastError, execErr.Error())
	}
	if mustReload(t, e.StorePath())["boom"].LastError != execErr.Error() {
		t.Fatal("LastError was not persisted")
	}

	waitFor(t, 5*time.Second, "error event", func() bool { return rec.count(EventError) == 1 })
	if rec.count(EventTriggered) != 0 {
		t.Fatal("EventTriggered emitted for a failed run")
	}
	for _, ev := range rec.snapshot() {
		if ev.typ == EventError {
			if !errors.Is(ev.err, execErr) {
				t.Fatalf("EventError err = %v, want %v", ev.err, execErr)
			}
			if ev.rule.ID != "boom" {
				t.Fatalf("EventError rule ID = %q, want boom", ev.rule.ID)
			}
		}
	}

	// A successful run afterwards clears the error.
	failing.Store(false)
	clk.Advance(time.Minute)
	e.HandleWakeUp()
	waitFor(t, 5*time.Second, "LastError cleared", func() bool {
		r, ok := e.Get("boom")
		return ok && r.LastError == "" && calls.Load() >= 2
	})
}

func TestDisabledRuleDoesNotFire(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var calls atomic.Int32
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		calls.Add(1)
		return nil
	}, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}

	mustUpsert(t, e, Rule{
		ID: "off", Name: "Off", Enabled: false, Cron: "* * * * *", Action: ActionTopUp,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	clk.Advance(3 * time.Minute)
	e.HandleWakeUp()
	time.Sleep(80 * time.Millisecond)

	if n := calls.Load(); n != 0 {
		t.Fatalf("disabled rule fired %d times", n)
	}
}

func TestEnableAfterStartSchedulesRun(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var calls atomic.Int32
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		calls.Add(1)
		return nil
	}, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "later", Name: "Later", Enabled: false, Cron: "* * * * *", Action: ActionTopUp,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	if _, err := e.SetEnabled("later", true); err != nil {
		t.Fatal(err)
	}
	clk.Advance(time.Minute + time.Second)
	e.HandleWakeUp()

	waitFor(t, 5*time.Second, "run after enabling", func() bool { return calls.Load() == 1 })
}

// TestInflightRunIsNotStartedTwice makes sure a slow action cannot be
// concurrently re-entered for a later occurrence of the same rule.
func TestInflightRunIsNotStartedTwice(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	release := make(chan struct{})
	var calls atomic.Int32
	exec := func(context.Context, Rule) error {
		if calls.Add(1) == 1 {
			<-release // block the first run only
		}
		return nil
	}
	rec := &eventRecorder{}

	e, err := NewEngine(storePath(t), exec, WithClock(clk.Now), WithOnEvent(rec.hook))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "slow", Name: "Slow", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	clk.Advance(time.Minute + time.Second)
	e.HandleWakeUp()
	waitFor(t, 5*time.Second, "first run started", func() bool { return calls.Load() == 1 })

	// Another occurrence comes due while the first is still running.
	clk.Advance(time.Minute)
	e.HandleWakeUp()
	waitFor(t, 5*time.Second, "skipped event", func() bool { return rec.count(EventSkipped) == 1 })

	if n := calls.Load(); n != 1 {
		t.Fatalf("executor ran %d times while the first run was in flight, want 1", n)
	}

	close(release)
	waitFor(t, 5*time.Second, "first run finished", func() bool { return rec.count(EventTriggered) == 1 })
}

func TestEngineRecoversExecutorPanic(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	rec := &eventRecorder{}
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		panic("kaboom")
	}, WithClock(clk.Now), WithOnEvent(rec.hook))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "panics", Name: "Panics", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	clk.Advance(time.Minute + time.Second)
	e.HandleWakeUp()

	waitFor(t, 5*time.Second, "panic recorded as error", func() bool { return rec.count(EventError) == 1 })

	stored, _ := e.Get("panics")
	if !strings.Contains(stored.LastError, "kaboom") {
		t.Fatalf("LastError = %q, want it to mention the panic", stored.LastError)
	}

	// The engine must still be usable afterwards.
	if _, err := e.SetEnabled("panics", false); err != nil {
		t.Fatalf("engine unusable after executor panic: %v", err)
	}
}

func TestEngineRecoversEventHookPanic(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var calls atomic.Int32
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		calls.Add(1)
		return nil
	}, WithClock(clk.Now), WithOnEvent(func(string, Rule, error) { panic("hook exploded") }))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "hook", Name: "Hook", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	clk.Advance(time.Minute + time.Second)
	e.HandleWakeUp()

	waitFor(t, 5*time.Second, "rule executed", func() bool { return calls.Load() == 1 })

	// The bookkeeping still landed: the panic did not abort the run path.
	waitFor(t, 5*time.Second, "LastRunAt recorded", func() bool {
		r, ok := e.Get("hook")
		return ok && r.LastRunAt != nil
	})
}

func TestNewEngineHandlesBadCronInStore(t *testing.T) {
	path := storePath(t)
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))

	// A hand-edited file with an unusable cron expression must not break the
	// engine: the rule loads but gets no next run.
	if err := SaveRules(path, []Rule{
		{ID: "bad", Name: "Bad", Enabled: true, Cron: "nonsense", Action: ActionTopUp},
		{ID: "good", Name: "Good", Enabled: true, Cron: "0 18 * * *", Action: ActionTopUp},
	}); err != nil {
		t.Fatal(err)
	}

	e, err := NewEngine(path, func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}

	byID := map[string]Rule{}
	for _, r := range e.List() {
		byID[r.ID] = r
	}
	if len(byID) != 2 {
		t.Fatalf("List() = %d rules, want 2", len(byID))
	}
	if byID["bad"].NextRunAt != nil {
		t.Fatalf("bad rule NextRunAt = %s, want nil", byID["bad"].NextRunAt)
	}
	if byID["good"].NextRunAt == nil {
		t.Fatal("good rule has nil NextRunAt")
	}

	// Handling a wake-up or running the loop must not panic on the bad rule.
	e.HandleWakeUp()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	e.Stop()
}

func TestNewEngineDropsRuleWithoutID(t *testing.T) {
	path := storePath(t)
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))

	raw := `{"version":1,"rules":[{"id":"","name":"No ID","cron":"0 1 * * *","action":"top_up"}]}`
	if err := os.WriteFile(path, []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}

	e, err := NewEngine(path, func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatalf("NewEngine() error = %v", err)
	}
	if got := e.List(); len(got) != 0 {
		t.Fatalf("List() = %+v, want no rules", got)
	}
}

func TestSaveRulesPropagatesWriteErrors(t *testing.T) {
	dir := t.TempDir()
	// A file where a directory is expected makes both MkdirAll and CreateTemp
	// fail, exercising the error path of SaveRules/writeFileAtomic.
	blocker := filepath.Join(dir, "blocker")
	if err := os.WriteFile(blocker, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := SaveRules(filepath.Join(blocker, "schedules.json"), []Rule{}); err == nil {
		t.Fatal("SaveRules() = nil error, want error")
	}
}

// -----------------------------------------------------------------------------
// wake-up / missed runs
// -----------------------------------------------------------------------------

func TestHandleWakeUpSkipsStaleRuns(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var calls atomic.Int32
	rec := &eventRecorder{}
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		calls.Add(1)
		return nil
	}, WithClock(clk.Now), WithOnEvent(rec.hook), WithStaleRunThreshold(time.Minute))
	if err != nil {
		t.Fatal(err)
	}

	// Fires every minute; the machine then sleeps for a day.
	rule := mustUpsert(t, e, Rule{
		ID: "hourly", Name: "Every minute", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})
	firstNext := *rule.NextRunAt

	// Simulate the sleep without ever starting the engine: only the clock moves.
	clk.Set(start.Add(24 * time.Hour))
	e.HandleWakeUp()

	got, _ := e.Get("hourly")
	if got.NextRunAt == nil {
		t.Fatal("NextRunAt = nil after wake up")
	}
	if !got.NextRunAt.After(clk.Now()) {
		t.Fatalf("NextRunAt = %s, want a future time after %s", got.NextRunAt, clk.Now())
	}
	if got.NextRunAt.Before(firstNext) {
		t.Fatalf("NextRunAt went backwards: %s < %s", got.NextRunAt, firstNext)
	}

	// Now start the engine: the backlog must not be replayed.
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	time.Sleep(80 * time.Millisecond)
	if n := calls.Load(); n != 0 {
		t.Fatalf("stale run was executed %d times, want 0", n)
	}
	if n := rec.count(EventSkipped); n != 1 {
		t.Fatalf("EventSkipped count = %d, want 1", n)
	}
	if n := rec.count(EventTriggered); n != 0 {
		t.Fatalf("EventTriggered count = %d, want 0", n)
	}
}

func TestHandleWakeUpKeepsRecentMissedRun(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var calls atomic.Int32
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		calls.Add(1)
		return nil
	}, WithClock(clk.Now), WithStaleRunThreshold(2*time.Minute))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "fresh", Name: "Fresh", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})

	// Missing the run by a few seconds is within the grace window: run it.
	clk.Advance(time.Minute + 10*time.Second)
	e.HandleWakeUp()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	waitFor(t, 5*time.Second, "recently missed run executed", func() bool { return calls.Load() == 1 })
}

func TestHandleWakeUpDoesNotDisturbFutureRuns(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	e, err := NewEngine(storePath(t), func(context.Context, Rule) error { return nil }, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}
	rule := mustUpsert(t, e, Rule{
		ID: "future", Name: "Future", Enabled: true, Cron: "0 18 * * *", Action: ActionTopUp,
	})
	want := *rule.NextRunAt

	// Advance a little but stay before the run; wake up twice.
	clk.Advance(30 * time.Minute)
	e.HandleWakeUp()
	e.HandleWakeUp()

	got, _ := e.Get("future")
	if got.NextRunAt == nil || !got.NextRunAt.Equal(want) {
		t.Fatalf("NextRunAt = %v, want unchanged %s", got.NextRunAt, want)
	}
}

func TestHandleWakeUpOnEmptyEngineIsSafe(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e := mustEngine(t, clk, WithClock(clk.Now))
	e.HandleWakeUp() // must not panic or block
}

func TestStopIsIdempotentAndWaitsForRuns(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	started := make(chan struct{})
	finished := make(chan struct{})
	exec := func(ctx context.Context, _ Rule) error {
		close(started)
		<-finished
		return nil
	}

	e, err := NewEngine(storePath(t), exec, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "run", Name: "Run", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})

	// Stop before Start must be a no-op.
	e.Stop()

	e.Start(context.Background())
	clk.Advance(time.Minute + time.Second)
	e.HandleWakeUp()

	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("executor never started")
	}

	stopped := make(chan struct{})
	go func() {
		e.Stop()
		e.Stop() // idempotent
		close(stopped)
	}()

	// Stop blocks until the in-flight run returns.
	select {
	case <-stopped:
		t.Fatal("Stop() returned while a run was in flight")
	case <-time.After(50 * time.Millisecond):
	}

	close(finished)
	select {
	case <-stopped:
	case <-time.After(5 * time.Second):
		t.Fatal("Stop() did not return after the run finished")
	}

	// Restarting after Stop works.
	e.Start(context.Background())
	e.Stop()
}

func TestStartIsIdempotent(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var calls atomic.Int32
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		calls.Add(1)
		return nil
	}, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "once", Name: "Once", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	e.Start(ctx) // must not spawn a second loop
	e.Start(ctx)
	defer e.Stop()

	clk.Advance(time.Minute + time.Second)
	e.HandleWakeUp()

	waitFor(t, 5*time.Second, "single execution", func() bool { return calls.Load() == 1 })
	time.Sleep(60 * time.Millisecond)
	if n := calls.Load(); n != 1 {
		t.Fatalf("extra loops dispatched the rule: calls = %d, want 1", n)
	}
}

func TestStartContextCancellationStopsEngine(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var calls atomic.Int32
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		calls.Add(1)
		return nil
	}, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "ctx", Name: "Ctx", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})

	ctx, cancel := context.WithCancel(context.Background())
	e.Start(ctx)
	cancel()
	e.Stop() // must not hang

	// The engine can be restarted after its context was cancelled.
	clk.Advance(time.Minute + time.Second)
	e.Start(context.Background())
	defer e.Stop()
	e.HandleWakeUp()

	waitFor(t, 5*time.Second, "run after restart", func() bool { return calls.Load() == 1 })
}

// -----------------------------------------------------------------------------
// concurrency
// -----------------------------------------------------------------------------

func TestConcurrentAccess(t *testing.T) {
	start := time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC)
	clk := newFakeClock(start)

	var execCount atomic.Int32
	e, err := NewEngine(storePath(t), func(context.Context, Rule) error {
		execCount.Add(1)
		return nil
	}, WithClock(clk.Now))
	if err != nil {
		t.Fatal(err)
	}
	mustUpsert(t, e, Rule{
		ID: "keep", Name: "Keep", Enabled: true, Cron: "* * * * *", Action: ActionTopUp,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	e.Start(ctx)
	defer e.Stop()

	const (
		workers = 6
		iters   = 20
	)

	var wg sync.WaitGroup
	wg.Add(workers + 1)

	for w := 0; w < workers; w++ {
		go func(w int) {
			defer wg.Done()
			for i := 0; i < iters; i++ {
				id := fmt.Sprintf("w%d-%d", w, i)

				if _, err := e.Upsert(Rule{
					ID: id, Name: "Worker " + id, Enabled: i%2 == 0,
					Cron: "* * * * *", Action: ActionTopUp,
				}); err != nil {
					t.Errorf("Upsert(%s) error = %v", id, err)
					return
				}
				if _, ok := e.Get(id); !ok {
					t.Errorf("Get(%s) = false after upsert", id)
					return
				}
				if _, err := e.SetEnabled(id, i%2 == 1); err != nil {
					t.Errorf("SetEnabled(%s) error = %v", id, err)
					return
				}
				_ = e.List()
				e.HandleWakeUp()
				if err := e.Delete(id); err != nil {
					t.Errorf("Delete(%s) error = %v", id, err)
					return
				}
			}
		}(w)
	}

	// Meanwhile the clock keeps moving so rules fire during the churn.
	go func() {
		defer wg.Done()
		for i := 0; i < iters; i++ {
			clk.Advance(5 * time.Second)
			e.HandleWakeUp()
			time.Sleep(time.Millisecond)
		}
	}()

	wg.Wait()

	// The engine is still consistent and the store is still readable.
	if _, ok := e.Get("keep"); !ok {
		t.Fatal("existing rule was lost during concurrent access")
	}
	if _, err := LoadRules(e.StorePath()); err != nil {
		t.Fatalf("store is unreadable after concurrent access: %v", err)
	}
}

func TestConcurrentListAndUpsertDoesNotRacePointers(t *testing.T) {
	clk := newFakeClock(time.Date(2026, time.March, 1, 12, 0, 0, 0, time.UTC))
	e := mustEngine(t, clk, WithClock(clk.Now))

	var wg sync.WaitGroup
	wg.Add(2)

	go func() {
		defer wg.Done()
		for i := 0; i < 100; i++ {
			if _, err := e.Upsert(Rule{
				ID: "shared", Name: "Shared", Enabled: true, Cron: "* * * * *",
				Action: ActionSetLimit, TargetLimit: intPtr(50 + i%50),
			}); err != nil {
				t.Errorf("Upsert() error = %v", err)
				return
			}
		}
	}()

	go func() {
		defer wg.Done()
		for i := 0; i < 200; i++ {
			for _, r := range e.List() {
				// Touch every pointer field: the race detector must stay quiet.
				if r.TargetLimit != nil {
					_ = *r.TargetLimit
				}
				if r.NextRunAt != nil {
					_ = r.NextRunAt.UTC()
				}
			}
		}
	}()

	wg.Wait()
}

// -----------------------------------------------------------------------------
// misc
// -----------------------------------------------------------------------------

func TestSlugify(t *testing.T) {
	tests := map[string]string{
		"Nightly Limit":      "nightly-limit",
		"  spaced   out  ":   "spaced-out",
		"UPPER_case-1.2":     "upper-case-1-2",
		"!!!":                "",
		"a":                  "a",
		"2026-03-01 nightly": "2026-03-01-nightly",
	}
	for in, want := range tests {
		if got := slugify(in); got != want {
			t.Errorf("slugify(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestRuleNormalizedAndClone(t *testing.T) {
	r := Rule{ID: " a ", Name: " b ", Cron: " 0 1 * * * "}
	n := r.Normalized()
	if n.ID != "a" || n.Name != "b" || n.Cron != "0 1 * * *" {
		t.Fatalf("Normalized() = %+v", n)
	}

	limit := 80
	c := Rule{TargetLimit: &limit}.clone()
	*c.TargetLimit = 10
	if limit != 80 {
		t.Fatal("clone() aliases the original pointer")
	}
}
