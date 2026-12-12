package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/charlie0129/batt/pkg/client"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/history"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/powerinfo"
	"github.com/charlie0129/batt/pkg/schedule"
	"github.com/charlie0129/batt/pkg/utils/ptr"
)

// fakeDaemon records the requests a command makes and answers from routes. A
// missing route is a test failure, so a command cannot quietly call something
// unexpected.
type fakeDaemon struct {
	t      *testing.T
	socket string
	// allowUnknown makes an unrouted request answer 404 quietly, for tests
	// that deliberately talk to a daemon without the new routes.
	allowUnknown bool
	mu           sync.Mutex
	routes       map[string]func(*http.Request) (int, any)
	calls        []recordedCall
}

type recordedCall struct {
	Method string
	Path   string
	Query  string
	Body   string
}

func newFakeDaemon(t *testing.T) *fakeDaemon {
	t.Helper()
	dir, err := os.MkdirTemp("/tmp", "batt-cli-")
	if err != nil {
		t.Fatal(err)
	}
	socket := filepath.Join(dir, "daemon.sock")
	listener, err := net.Listen("unix", socket)
	if err != nil {
		t.Fatal(err)
	}

	daemon := &fakeDaemon{t: t, socket: socket, routes: map[string]func(*http.Request) (int, any){}}
	// Every command performs the same setup requests: the compatibility probe
	// and the version check.
	daemon.routes["GET /compatibility"] = func(*http.Request) (int, any) { return http.StatusOK, compatibility.Permissive() }
	daemon.routes["GET /version"] = func(*http.Request) (int, any) { return http.StatusOK, "test" }
	server := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			t.Error(err)
		}
		daemon.mu.Lock()
		daemon.calls = append(daemon.calls, recordedCall{
			Method: r.Method,
			Path:   r.URL.Path,
			Query:  r.URL.RawQuery,
			Body:   string(body),
		})
		handler, ok := daemon.routes[r.Method+" "+r.URL.Path]
		allowUnknown := daemon.allowUnknown
		daemon.mu.Unlock()
		if !ok {
			if !allowUnknown {
				t.Errorf("unexpected request: %s %s", r.Method, r.URL.Path)
			}
			w.WriteHeader(http.StatusNotFound)
			return
		}
		status, response := handler(r)
		payload, err := json.Marshal(response)
		if err != nil {
			t.Error(err)
			return
		}
		w.WriteHeader(status)
		if _, err := w.Write(payload); err != nil {
			t.Error(err)
		}
	})}
	go func() { _ = server.Serve(listener) }()
	t.Cleanup(func() {
		_ = server.Close()
		_ = os.RemoveAll(dir)
	})

	previous := apiClient
	apiClient = client.NewClient(socket)
	t.Cleanup(func() { apiClient = previous })

	return daemon
}

// handle installs a route answer and returns the same status and value.
func (d *fakeDaemon) handle(method, path string, status int, response any) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.routes[method+" "+path] = func(*http.Request) (int, any) { return status, response }
}

// setupPaths are the requests every command makes before doing its own work.
var setupPaths = map[string]bool{
	"/compatibility": true,
	"/version":       true,
}

// businessCalls returns the requests a command made beyond the shared setup.
func (d *fakeDaemon) businessCalls() []recordedCall {
	d.mu.Lock()
	defer d.mu.Unlock()
	out := make([]recordedCall, 0, len(d.calls))
	for _, call := range d.calls {
		if !setupPaths[call.Path] {
			out = append(out, call)
		}
	}
	return out
}

// onlyCall returns the single request the fake received beyond the setup.
func (d *fakeDaemon) onlyCall() recordedCall {
	d.t.Helper()
	calls := d.businessCalls()
	if len(calls) != 1 {
		d.t.Fatalf("daemon received %d command requests, want 1: %+v", len(calls), calls)
	}
	return calls[0]
}

// mutations returns the requests that change daemon state.
func (d *fakeDaemon) mutations() []recordedCall {
	out := make([]recordedCall, 0, len(d.calls))
	for _, call := range d.businessCalls() {
		if call.Method != http.MethodGet {
			out = append(out, call)
		}
	}
	return out
}

// onlyMutation returns the single state-changing request the fake received.
func (d *fakeDaemon) onlyMutation() recordedCall {
	d.t.Helper()
	calls := d.mutations()
	if len(calls) != 1 {
		d.t.Fatalf("daemon received %d state-changing requests, want 1: %+v", len(calls), calls)
	}
	return calls[0]
}

// noBusinessCalls asserts that an invalid command never reached the daemon.
func (d *fakeDaemon) noBusinessCalls(t *testing.T) {
	t.Helper()
	if calls := d.businessCalls(); len(calls) != 0 {
		t.Fatalf("invalid input reached the daemon: %+v", calls)
	}
}

// runCommand executes the real CLI against the fake daemon and returns its
// combined output. Building the whole command tree keeps registration, the
// capability gate and the persistent flags covered.
func runCommand(t *testing.T, daemon *fakeDaemon, args ...string) (string, error) {
	t.Helper()
	cmd := NewCommand()
	var out strings.Builder
	cmd.SetOut(&out)
	cmd.SetErr(&out)
	cmd.SetArgs(append([]string{"--daemon-socket", daemon.socket}, args...))
	err := cmd.Execute()
	return out.String(), err
}

func decodeJSONBody[T any](t *testing.T, body string) T {
	t.Helper()
	var out T
	if err := json.Unmarshal([]byte(body), &out); err != nil {
		t.Fatalf("failed to decode %q: %v", body, err)
	}
	return out
}

func TestPhaseTwoCommandsAreRegisteredUnderAdvanced(t *testing.T) {
	root := NewCommand()
	for _, name := range []string{"heat-protection", "auto-discharge", "low-power", "history", "automation"} {
		cmd, _, err := root.Find([]string{name})
		if err != nil {
			t.Fatalf("find %s: %v", name, err)
		}
		if cmd.GroupID != gAdvanced {
			t.Errorf("%s group = %q, want %q", name, cmd.GroupID, gAdvanced)
		}
	}
}

func TestScheduleCommandKeepsCalibrationBehavior(t *testing.T) {
	// "brim schedule" is the calibration schedule and must stay separate from
	// the new multi-rule automation command.
	daemon := newFakeDaemon(t)
	daemon.handle(http.MethodPut, "/schedule", http.StatusOK, map[string]any{"ok": true, "next_runs": []any{}})

	out, err := runCommand(t, daemon, "schedule", "show")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out, "Calibration schedule is not set.") {
		t.Fatalf("schedule show output = %q", out)
	}
	if got := daemon.onlyCall(); got.Method != http.MethodPut || got.Path != "/schedule" {
		t.Fatalf("request = %s %s, want PUT /schedule", got.Method, got.Path)
	}
}

func TestHeatProtectionCommands(t *testing.T) {
	tests := []struct {
		name       string
		args       []string
		wantBody   client.HeatProtectionRequest
		wantOutput string
	}{
		{
			name:     "enable with values",
			args:     []string{"heat-protection", "enable", "--threshold", "38", "--hysteresis", "4"},
			wantBody: client.HeatProtectionRequest{Enabled: true, ThresholdC: ptr.To(38.0), HysteresisC: ptr.To(4.0)},
		},
		{
			name:     "enable keeps configured values",
			args:     []string{"heat-protection", "enable"},
			wantBody: client.HeatProtectionRequest{Enabled: true},
		},
		{
			name:     "disable",
			args:     []string{"heat-protection", "disable"},
			wantBody: client.HeatProtectionRequest{Enabled: false},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			daemon.handle(http.MethodPut, "/heat-protection", http.StatusCreated, "ok")
			// The enable path reads the effective values after writing them.
			daemon.handle(http.MethodGet, "/config", http.StatusOK, map[string]any{
				"heatProtectionEnabled":     true,
				"heatProtectionThresholdC":  38.0,
				"heatProtectionHysteresisC": 4.0,
			})

			out, err := runCommand(t, daemon, tt.args...)
			if err != nil {
				t.Fatal(err)
			}
			call := daemon.onlyMutation()
			if call.Method != http.MethodPut || call.Path != "/heat-protection" {
				t.Fatalf("request = %s %s", call.Method, call.Path)
			}
			got := decodeJSONBody[client.HeatProtectionRequest](t, call.Body)
			if got.Enabled != tt.wantBody.Enabled {
				t.Fatalf("enabled = %t, want %t", got.Enabled, tt.wantBody.Enabled)
			}
			if (got.ThresholdC != nil) != (tt.wantBody.ThresholdC != nil) {
				t.Fatalf("threshold present = %t, want %t", got.ThresholdC != nil, tt.wantBody.ThresholdC != nil)
			}
			if got.ThresholdC != nil && *got.ThresholdC != *tt.wantBody.ThresholdC {
				t.Fatalf("threshold = %v, want %v", *got.ThresholdC, *tt.wantBody.ThresholdC)
			}
			if (got.HysteresisC != nil) != (tt.wantBody.HysteresisC != nil) {
				t.Fatalf("hysteresis present = %t, want %t", got.HysteresisC != nil, tt.wantBody.HysteresisC != nil)
			}
			if got.HysteresisC != nil && *got.HysteresisC != *tt.wantBody.HysteresisC {
				t.Fatalf("hysteresis = %v, want %v", *got.HysteresisC, *tt.wantBody.HysteresisC)
			}
			if tt.wantBody.ThresholdC != nil && !strings.Contains(out, "38.0 °C") {
				t.Fatalf("output does not name the threshold: %q", out)
			}
			if tt.wantBody.Enabled && !strings.Contains(out, "resumes at") {
				t.Fatalf("enable output does not explain resumption: %q", out)
			}
			if !tt.wantBody.Enabled && !strings.Contains(out, "Heat protection disabled.") {
				t.Fatalf("disable output = %q", out)
			}
		})
	}
}

func TestHeatProtectionRejectsOutOfRangeValues(t *testing.T) {
	tests := []struct{ name, arg, want string }{
		{name: "threshold too low", arg: "--threshold=20", want: "threshold must be between"},
		{name: "threshold too high", arg: "--threshold=60", want: "threshold must be between"},
		{name: "hysteresis too low", arg: "--hysteresis=0", want: "hysteresis must be between"},
		{name: "hysteresis too high", arg: "--hysteresis=20", want: "hysteresis must be between"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			_, err := runCommand(t, daemon, "heat-protection", "enable", tt.arg)
			if err == nil || !strings.Contains(err.Error(), tt.want) {
				t.Fatalf("error = %v, want %q", err, tt.want)
			}
			daemon.noBusinessCalls(t)
		})
	}
}

func TestAutoDischargeCommands(t *testing.T) {
	tests := []struct {
		name     string
		args     []string
		wantBody client.AutoDischargeRequest
		wantOut  string
	}{
		{
			name:     "enable with floor",
			args:     []string{"auto-discharge", "enable", "--min-battery", "20"},
			wantBody: client.AutoDischargeRequest{Enabled: true, MinBattery: ptr.To(20)},
			wantOut:  "at or above 20%",
		},
		{
			name:     "enable keeps the configured floor",
			args:     []string{"auto-discharge", "enable"},
			wantBody: client.AutoDischargeRequest{Enabled: true},
			wantOut:  "at or above 30%",
		},
		{name: "disable", args: []string{"auto-discharge", "disable"}, wantBody: client.AutoDischargeRequest{Enabled: false}, wantOut: "Auto-discharge disabled."},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			daemon.handle(http.MethodPut, "/auto-discharge", http.StatusCreated, "ok")
			daemon.handle(http.MethodGet, "/config", http.StatusOK, map[string]any{"autoDischargeMinBattery": 30})

			out, err := runCommand(t, daemon, tt.args...)
			if err != nil {
				t.Fatal(err)
			}
			call := daemon.onlyMutation()
			if call.Method != http.MethodPut || call.Path != "/auto-discharge" {
				t.Fatalf("request = %s %s", call.Method, call.Path)
			}
			got := decodeJSONBody[client.AutoDischargeRequest](t, call.Body)
			if got.Enabled != tt.wantBody.Enabled {
				t.Fatalf("enabled = %t, want %t", got.Enabled, tt.wantBody.Enabled)
			}
			if (got.MinBattery != nil) != (tt.wantBody.MinBattery != nil) {
				t.Fatalf("minBattery present = %t, want %t", got.MinBattery != nil, tt.wantBody.MinBattery != nil)
			}
			if got.MinBattery != nil && *got.MinBattery != *tt.wantBody.MinBattery {
				t.Fatalf("minBattery = %d, want %d", *got.MinBattery, *tt.wantBody.MinBattery)
			}
			if !strings.Contains(out, tt.wantOut) {
				t.Fatalf("output = %q, want %q", out, tt.wantOut)
			}
		})
	}
}

func TestAutoDischargeRejectsOutOfRangeFloor(t *testing.T) {
	daemon := newFakeDaemon(t)
	_, err := runCommand(t, daemon, "auto-discharge", "enable", "--min-battery", "80")
	if err == nil || !strings.Contains(err.Error(), "min battery must be between") {
		t.Fatalf("error = %v", err)
	}
	daemon.noBusinessCalls(t)
}

func TestLowPowerCommands(t *testing.T) {
	t.Run("status", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodGet, "/low-power-mode", http.StatusOK, lowpower.Status{
			Supported: true, BackendKey: "powermode", BatteryActive: true, Active: true,
		})
		daemon.handle(http.MethodGet, "/config", http.StatusOK, map[string]any{
			"lowPowerModeOnDischarge": true,
			"lowPowerModeOnBattery":   false,
		})

		out, err := runCommand(t, daemon, "low-power", "status")
		if err != nil {
			t.Fatal(err)
		}
		for _, want := range []string{
			"Low Power Mode: on",
			"On battery: on",
			"On AC power: off",
			"Automatic on discharge: on",
			"Automatic on battery power: off",
		} {
			if !strings.Contains(out, want) {
				t.Errorf("status output missing %q:\n%s", want, out)
			}
		}
	})

	t.Run("status without support", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodGet, "/low-power-mode", http.StatusOK, lowpower.Status{})
		daemon.handle(http.MethodGet, "/config", http.StatusOK, map[string]any{})

		out, err := runCommand(t, daemon, "low-power", "status")
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(out, "not supported on this Mac") {
			t.Fatalf("output = %q", out)
		}
	})

	for _, tt := range []struct {
		name  string
		args  []string
		scope lowpower.Scope
		on    bool
	}{
		{name: "enable all by default", args: []string{"low-power", "enable"}, scope: lowpower.ScopeAll, on: true},
		{name: "enable battery only", args: []string{"low-power", "enable", "--scope", "battery"}, scope: lowpower.ScopeBattery, on: true},
		{name: "enable ac only", args: []string{"low-power", "enable", "--scope", "ac"}, scope: lowpower.ScopeAC, on: true},
		{name: "disable all", args: []string{"low-power", "disable"}, scope: lowpower.ScopeAll, on: false},
		{name: "disable battery only", args: []string{"low-power", "disable", "--scope", "battery"}, scope: lowpower.ScopeBattery, on: false},
	} {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			daemon.handle(http.MethodPut, "/low-power-mode", http.StatusCreated, "ok")

			out, err := runCommand(t, daemon, tt.args...)
			if err != nil {
				t.Fatal(err)
			}
			call := daemon.onlyCall()
			if call.Method != http.MethodPut || call.Path != "/low-power-mode" {
				t.Fatalf("request = %s %s", call.Method, call.Path)
			}
			body := decodeJSONBody[client.LowPowerModeRequest](t, call.Body)
			if body.Scope != tt.scope || body.Enabled != tt.on {
				t.Fatalf("body = %+v, want scope %q enabled %t", body, tt.scope, tt.on)
			}
			state := "disabled"
			if tt.on {
				state = "enabled"
			}
			if !strings.Contains(out, state+" for "+string(tt.scope)+" power") {
				t.Fatalf("output = %q, want state %q", out, state)
			}
		})
	}

	t.Run("invalid scope is rejected before the daemon", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		_, err := runCommand(t, daemon, "low-power", "enable", "--scope", "bogus")
		if err == nil || !strings.Contains(err.Error(), "choose all, battery or ac") {
			t.Fatalf("error = %v", err)
		}
		daemon.noBusinessCalls(t)
	})

	t.Run("auto sends only the flags given", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodPut, "/low-power-mode/auto", http.StatusCreated, "ok")
		daemon.handle(http.MethodGet, "/config", http.StatusOK, map[string]any{
			"lowPowerModeOnDischarge": true,
			"lowPowerModeOnBattery":   false,
		})

		out, err := runCommand(t, daemon, "low-power", "auto", "--on-discharge", "true")
		if err != nil {
			t.Fatal(err)
		}
		call := daemon.onlyMutation()
		body := decodeJSONBody[client.LowPowerModeAutoRequest](t, call.Body)
		if body.OnDischarge == nil || !*body.OnDischarge {
			t.Fatalf("onDischarge = %v, want true", body.OnDischarge)
		}
		if body.OnBattery != nil {
			t.Fatalf("onBattery = %v, want omitted", *body.OnBattery)
		}
		if !strings.Contains(out, "on discharge on, on battery power off") {
			t.Fatalf("output = %q", out)
		}
	})

	t.Run("battery threshold is a partial update", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodPut, "/low-power-mode/auto", http.StatusCreated, "ok")
		daemon.handle(http.MethodGet, "/config", http.StatusOK, map[string]any{"lowPowerModeBelowPercent": 30})
		if _, err := runCommand(t, daemon, "low-power", "auto", "--below-percent", "30"); err != nil {
			t.Fatal(err)
		}
		body := decodeJSONBody[client.LowPowerModeAutoRequest](t, daemon.onlyMutation().Body)
		if body.BelowPercent == nil || *body.BelowPercent != 30 || body.OnBattery != nil || body.OnDischarge != nil {
			t.Fatalf("bad partial update %+v", body)
		}
	})

	t.Run("auto without flags is an error", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		_, err := runCommand(t, daemon, "low-power", "auto")
		if err == nil || !strings.Contains(err.Error(), "nothing to change") {
			t.Fatalf("error = %v", err)
		}
		daemon.noBusinessCalls(t)
	})
}

func TestHistoryCommand(t *testing.T) {
	result := history.QueryResult{
		Range: history.Range24h,
		From:  1_700_000_000,
		To:    1_700_086_400,
		Samples: []history.Sample{
			{Timestamp: 1_700_000_000, Charge: 80, TemperatureC: 30},
			{Timestamp: 1_700_086_400, Charge: 62, TemperatureC: 34},
		},
		Summary: history.Summary{
			Count: 1440, MinCharge: 62, MaxCharge: 80,
			AvgTempC: 31.5, MaxTempC: 34, AvgSystemPower: 9.25, MaxACPower: 96,
			LatestHealth: 92, LatestCycles: 210,
		},
	}

	for _, tt := range []struct {
		name      string
		args      []string
		wantQuery string
	}{
		{name: "defaults", args: []string{"history"}, wantQuery: "maxPoints=360&range=24h"},
		{name: "explicit range and points", args: []string{"history", "--range", "7d", "--max-points", "90"}, wantQuery: "maxPoints=90&range=7d"},
		{name: "range is normalised", args: []string{"history", "--range", "1H"}, wantQuery: "maxPoints=360&range=1h"},
		{name: "unsigned windows are accepted", args: []string{"history", "--range", "12h"}, wantQuery: "maxPoints=360&range=12h"},
	} {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			daemon.handle(http.MethodGet, "/history", http.StatusOK, result)

			out, err := runCommand(t, daemon, tt.args...)
			if err != nil {
				t.Fatal(err)
			}
			call := daemon.onlyCall()
			if call.Path != "/history" || call.Query != tt.wantQuery {
				t.Fatalf("request = %s?%s, want /history?%s", call.Path, call.Query, tt.wantQuery)
			}
			for _, want := range []string{
				"Battery history (24h)",
				"Samples: 1440 over 24h",
				"Charge: 62% to 80%",
				"Temperature: avg 31.5 °C, max 34.0 °C",
				"System power: avg 9.2 W",
				"Adapter power: max 96.0 W",
				"Battery health: 92%",
				"Cycle count: 210",
				"Points returned: 2",
			} {
				if !strings.Contains(out, want) {
					t.Errorf("output missing %q:\n%s", want, out)
				}
			}
			if strings.Contains(out, `"samples"`) {
				t.Fatalf("summary leaked raw JSON:\n%s", out)
			}
		})
	}

	t.Run("json output", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodGet, "/history", http.StatusOK, result)

		out, err := runCommand(t, daemon, "history", "--json")
		if err != nil {
			t.Fatal(err)
		}
		var parsed history.QueryResult
		if err := json.Unmarshal([]byte(out), &parsed); err != nil {
			t.Fatalf("output is not JSON: %v\n%s", err, out)
		}
		if parsed.Range != result.Range || len(parsed.Samples) != 2 || parsed.Summary.Count != 1440 {
			t.Fatalf("parsed = %+v", parsed)
		}
	})

	t.Run("empty window", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodGet, "/history", http.StatusOK, history.QueryResult{Range: history.Range1h, From: 10, To: 20})

		out, err := runCommand(t, daemon, "history", "--range", "1h")
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(out, "No samples recorded in this window.") {
			t.Fatalf("output = %q", out)
		}
	})

	for _, tt := range []struct {
		name string
		args []string
		want string
	}{
		{name: "unsupported range", args: []string{"history", "--range", "2y"}, want: "unsupported range"},
		{name: "zero points", args: []string{"history", "--max-points", "0"}, want: "max points must be a positive integer"},
		{name: "negative points", args: []string{"history", "--max-points", "-5"}, want: "max points must be a positive integer"},
	} {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			_, err := runCommand(t, daemon, tt.args...)
			if err == nil || !strings.Contains(err.Error(), tt.want) {
				t.Fatalf("error = %v, want %q", err, tt.want)
			}
			daemon.noBusinessCalls(t)
		})
	}
}

func TestAutomationList(t *testing.T) {
	rules := []schedule.Rule{
		{ID: "morning", Name: "Morning limit", Enabled: true, Cron: "0 8 * * *", Action: schedule.ActionSetLimit, TargetLimit: ptr.To(85)},
		{ID: "night", Name: "Night mode", Cron: "0 20 * * *", Action: schedule.ActionLowPowerMode, LowPowerEnabled: ptr.To(true)},
	}

	t.Run("human output", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodGet, "/schedules", http.StatusOK, rules)

		out, err := runCommand(t, daemon, "automation", "list")
		if err != nil {
			t.Fatal(err)
		}
		if call := daemon.onlyCall(); call.Method != http.MethodGet || call.Path != "/schedules" {
			t.Fatalf("request = %s %s", call.Method, call.Path)
		}
		for _, want := range []string{
			"Automation rules (2)",
			"morning", "Morning limit", "enabled",
			"cron:   0 8 * * *",
			"action: set_limit, limit 85%",
			"night", "Night mode", "disabled",
			"action: low_power_mode, low power on",
		} {
			if !strings.Contains(out, want) {
				t.Errorf("output missing %q:\n%s", want, out)
			}
		}
	})

	t.Run("empty", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodGet, "/schedules", http.StatusOK, []schedule.Rule{})

		out, err := runCommand(t, daemon, "automation", "list")
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(out, "No automation rules configured.") {
			t.Fatalf("output = %q", out)
		}
	})

	t.Run("json", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodGet, "/schedules", http.StatusOK, rules)

		out, err := runCommand(t, daemon, "automation", "list", "--json")
		if err != nil {
			t.Fatal(err)
		}
		var parsed []schedule.Rule
		if err := json.Unmarshal([]byte(out), &parsed); err != nil {
			t.Fatalf("output is not JSON: %v\n%s", err, out)
		}
		if len(parsed) != 2 || parsed[0].ID != "morning" {
			t.Fatalf("parsed = %+v", parsed)
		}
	})

	t.Run("json for no rules is an empty array", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodGet, "/schedules", http.StatusOK, []schedule.Rule{})

		out, err := runCommand(t, daemon, "automation", "list", "--json")
		if err != nil {
			t.Fatal(err)
		}
		if strings.TrimSpace(out) != "[]" {
			t.Fatalf("output = %q, want []", out)
		}
	})
}

func TestAutomationAdd(t *testing.T) {
	saved := schedule.Rule{ID: "morning", Name: "Morning limit", Enabled: true, Cron: "0 8 * * *", Action: schedule.ActionSetLimit, TargetLimit: ptr.To(85)}

	for _, tt := range []struct {
		name     string
		args     []string
		wantRule schedule.Rule
	}{
		{
			name: "set limit",
			args: []string{"automation", "add", "--name", "Morning limit", "--cron", "0 8 * * *", "--action", "set_limit", "--limit", "85"},
			wantRule: schedule.Rule{Name: "Morning limit", Enabled: true, Cron: "0 8 * * *",
				Action: schedule.ActionSetLimit, TargetLimit: ptr.To(85)},
		},
		{
			name: "discharge with target and duration",
			args: []string{"automation", "add", "--name", "Weekend drain", "--cron", "0 9 * * 6", "--action", "discharge", "--limit", "40", "--duration", "120"},
			wantRule: schedule.Rule{Name: "Weekend drain", Enabled: true, Cron: "0 9 * * 6",
				Action: schedule.ActionDischarge, TargetLimit: ptr.To(40), DurationMinutes: ptr.To(120)},
		},
		{
			name: "low power mode",
			args: []string{"automation", "add", "--name", "Night mode", "--cron", "0 20 * * *", "--action", "low_power_mode", "--low-power", "true"},
			wantRule: schedule.Rule{Name: "Night mode", Enabled: true, Cron: "0 20 * * *",
				Action: schedule.ActionLowPowerMode, LowPowerEnabled: ptr.To(true)},
		},
		{
			name:     "created disabled",
			args:     []string{"automation", "add", "--name", "Top up", "--cron", "30 7 * * *", "--action", "top_up", "--disabled"},
			wantRule: schedule.Rule{Name: "Top up", Cron: "30 7 * * *", Action: schedule.ActionTopUp},
		},
	} {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			daemon.handle(http.MethodPost, "/schedules", http.StatusCreated, saved)

			out, err := runCommand(t, daemon, tt.args...)
			if err != nil {
				t.Fatal(err)
			}
			call := daemon.onlyCall()
			if call.Method != http.MethodPost || call.Path != "/schedules" {
				t.Fatalf("request = %s %s", call.Method, call.Path)
			}
			got := decodeJSONBody[schedule.Rule](t, call.Body)
			if got.Name != tt.wantRule.Name || got.Cron != tt.wantRule.Cron || got.Action != tt.wantRule.Action || got.Enabled != tt.wantRule.Enabled {
				t.Fatalf("rule = %+v, want %+v", got, tt.wantRule)
			}
			if (got.TargetLimit == nil) != (tt.wantRule.TargetLimit == nil) ||
				(got.TargetLimit != nil && *got.TargetLimit != *tt.wantRule.TargetLimit) {
				t.Fatalf("targetLimit = %v, want %v", got.TargetLimit, tt.wantRule.TargetLimit)
			}
			if (got.DurationMinutes == nil) != (tt.wantRule.DurationMinutes == nil) ||
				(got.DurationMinutes != nil && *got.DurationMinutes != *tt.wantRule.DurationMinutes) {
				t.Fatalf("durationMinutes = %v, want %v", got.DurationMinutes, tt.wantRule.DurationMinutes)
			}
			if (got.LowPowerEnabled == nil) != (tt.wantRule.LowPowerEnabled == nil) ||
				(got.LowPowerEnabled != nil && *got.LowPowerEnabled != *tt.wantRule.LowPowerEnabled) {
				t.Fatalf("lowPowerEnabled = %v, want %v", got.LowPowerEnabled, tt.wantRule.LowPowerEnabled)
			}
			if !strings.Contains(out, "Created automation rule morning") {
				t.Fatalf("output = %q", out)
			}
		})
	}
}

func TestAutomationAddRejectsBadFlags(t *testing.T) {
	for _, tt := range []struct {
		name string
		args []string
		want string
	}{
		{name: "missing name", args: []string{"automation", "add", "--cron", "0 8 * * *", "--action", "top_up"}, want: "--name is required"},
		{name: "missing cron", args: []string{"automation", "add", "--name", "x", "--action", "top_up"}, want: "--cron is required"},
		{name: "missing action", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *"}, want: "unknown action"},
		{name: "unknown action", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "explode"}, want: "unknown action"},
		{name: "set_limit needs a limit", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "set_limit"}, want: "--limit is required"},
		{name: "limit out of range", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "set_limit", "--limit", "5"}, want: "--limit must be between"},
		{name: "limit on top_up", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "top_up", "--limit", "80"}, want: "--limit is not supported"},
		{name: "duration on top_up", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "top_up", "--duration", "10"}, want: "--duration is not supported"},
		{name: "duration out of range", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "discharge", "--duration", "0"}, want: "--duration must be between"},
		{name: "low-power on top_up", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "top_up", "--low-power", "true"}, want: "--low-power is not supported"},
		{name: "low_power_mode needs the state", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "low_power_mode"}, want: "--low-power is required"},
		{name: "low-power value must be a boolean", args: []string{"automation", "add", "--name", "x", "--cron", "0 8 * * *", "--action", "low_power_mode", "--low-power", "yes"}, want: "--low-power needs true or false"},
		{name: "invalid cron", args: []string{"automation", "add", "--name", "x", "--cron", "bogus", "--action", "top_up"}, want: "must be a valid 5-field cron expression"},
	} {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			_, err := runCommand(t, daemon, tt.args...)
			if err == nil || !strings.Contains(err.Error(), tt.want) {
				t.Fatalf("error = %v, want %q", err, tt.want)
			}
			daemon.noBusinessCalls(t)
		})
	}
}

func TestAutomationEnableDisableDelete(t *testing.T) {
	for _, tt := range []struct {
		name    string
		args    []string
		enabled bool
		want    string
	}{
		{name: "enable", args: []string{"automation", "enable", "night"}, enabled: true, want: "is now enabled"},
		{name: "disable", args: []string{"automation", "disable", "night"}, enabled: false, want: "is now disabled"},
	} {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			daemon.handle(http.MethodPut, "/schedules/night/enabled", http.StatusOK,
				schedule.Rule{ID: "night", Name: "Night mode", Enabled: tt.enabled, Cron: "0 20 * * *", Action: schedule.ActionTopUp})

			out, err := runCommand(t, daemon, tt.args...)
			if err != nil {
				t.Fatal(err)
			}
			call := daemon.onlyCall()
			if call.Method != http.MethodPut || call.Path != "/schedules/night/enabled" {
				t.Fatalf("request = %s %s", call.Method, call.Path)
			}
			if got := decodeJSONBody[bool](t, call.Body); got != tt.enabled {
				t.Fatalf("body = %t, want %t", got, tt.enabled)
			}
			if !strings.Contains(out, tt.want) {
				t.Fatalf("output = %q, want %q", out, tt.want)
			}
		})
	}

	t.Run("delete", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		daemon.handle(http.MethodDelete, "/schedules/night", http.StatusOK, "ok")

		out, err := runCommand(t, daemon, "automation", "delete", "night")
		if err != nil {
			t.Fatal(err)
		}
		call := daemon.onlyCall()
		if call.Method != http.MethodDelete || call.Path != "/schedules/night" {
			t.Fatalf("request = %s %s", call.Method, call.Path)
		}
		if !strings.Contains(out, "Deleted automation rule night.") {
			t.Fatalf("output = %q", out)
		}
	})

	t.Run("missing id", func(t *testing.T) {
		daemon := newFakeDaemon(t)
		if _, err := runCommand(t, daemon, "automation", "delete"); err == nil {
			t.Fatal("delete accepted a missing id")
		}
		if _, err := runCommand(t, daemon, "automation", "enable"); err == nil {
			t.Fatal("enable accepted a missing id")
		}
	})
}

// statusDaemonOptions configures the fake daemon for a full status run.
type statusDaemonOptions struct {
	capabilities compatibility.Capabilities
	config       map[string]any
	telemetry    powerinfo.PowerTelemetry
}

func newStatusDaemon(t *testing.T, opts statusDaemonOptions) *fakeDaemon {
	t.Helper()
	daemon := newFakeDaemon(t)
	daemon.handle(http.MethodGet, "/compatibility", http.StatusOK, opts.capabilities)
	daemon.handle(http.MethodGet, "/plugged-in", http.StatusOK, true)
	daemon.handle(http.MethodGet, "/current-charge", http.StatusOK, 70)
	daemon.handle(http.MethodGet, "/charging", http.StatusOK, false)
	daemon.handle(http.MethodGet, "/adapter", http.StatusOK, true)
	daemon.handle(http.MethodGet, "/no-drain", http.StatusOK, client.NoDrainStatus{})
	daemon.handle(http.MethodGet, "/battery-info", http.StatusOK, &powerinfo.Battery{
		State: powerinfo.Charging, DesignCapacity: 5000, MaxCapacity: 4800,
		ChargeRate: 10000, DesignVoltage: 12,
	})
	daemon.handle(http.MethodGet, "/config", http.StatusOK, opts.config)
	daemon.handle(http.MethodGet, "/telemetry", http.StatusOK, map[string]any{"power": opts.telemetry})
	return daemon
}

// phaseTwoTelemetry is a snapshot with the deep Phase 2 readings present.
func phaseTwoTelemetry() powerinfo.PowerTelemetry {
	var telemetry powerinfo.PowerTelemetry
	telemetry.Adapter.RatedWatts = 96
	telemetry.Adapter.RatedVoltage = 20
	telemetry.Battery.TemperatureC = 33.5
	telemetry.Battery.CycleCount = 214
	return telemetry
}

func TestStatusShowsTemperatureAdapterRatingAndProtection(t *testing.T) {
	tests := []struct {
		name       string
		capability compatibility.Capabilities
		config     map[string]any
		want       []string
		absent     []string
	}{
		{
			name: "everything reported and enabled",
			capability: compatibility.Capabilities{
				ChargingControl: true, ChargeControlMode: compatibility.ChargeControlFirmware, AdapterControl: true,
			},
			config: map[string]any{
				"limit":                     80,
				"heatProtectionEnabled":     true,
				"heatProtectionThresholdC":  35.0,
				"heatProtectionHysteresisC": 3.0,
				"autoDischarge":             true,
				"autoDischargeMinBattery":   18,
			},
			want: []string{
				"Temperature: 33.5 °C",
				"Adapter rated power: 96 W",
				"Heat protection: enabled (pauses at 35.0 °C, resumes at 32.0 °C)",
				"Auto-discharge: enabled (battery floor 18%)",
			},
		},
		{
			name: "protection configured but off",
			capability: compatibility.Capabilities{
				ChargingControl: true, ChargeControlMode: compatibility.ChargeControlFirmware, AdapterControl: true,
			},
			config: map[string]any{"limit": 80, "heatProtectionEnabled": false, "autoDischarge": false},
			want: []string{
				"Heat protection: disabled",
				"Auto-discharge: disabled",
			},
		},
		{
			name: "unsupported hardware hides the settings",
			capability: compatibility.Capabilities{
				ChargingControl: false, ChargeControlMode: compatibility.ChargeControlUnsupported, AdapterControl: false,
			},
			config: map[string]any{"limit": 100},
			absent: []string{
				"Heat protection:",
				"Auto-discharge:",
			},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newStatusDaemon(t, statusDaemonOptions{
				capabilities: tt.capability,
				config:       tt.config,
				telemetry:    phaseTwoTelemetry(),
			})

			out, err := runCommand(t, daemon, "status")
			if err != nil {
				t.Fatal(err)
			}
			for _, want := range tt.want {
				if !strings.Contains(out, want) {
					t.Errorf("status output missing %q:\n%s", want, out)
				}
			}
			for _, absent := range tt.absent {
				if strings.Contains(out, absent) {
					t.Errorf("status output should not contain %q:\n%s", absent, out)
				}
			}
		})
	}
}

func TestStatusJSONIncludesPhaseTwoFields(t *testing.T) {
	daemon := newStatusDaemon(t, statusDaemonOptions{
		capabilities: compatibility.Capabilities{
			ChargingControl: true, ChargeControlMode: compatibility.ChargeControlFirmware, AdapterControl: true,
		},
		config: map[string]any{
			"limit":                     80,
			"heatProtectionEnabled":     true,
			"heatProtectionThresholdC":  36.5,
			"heatProtectionHysteresisC": 2.5,
			"autoDischarge":             true,
			"autoDischargeMinBattery":   22,
		},
		telemetry: phaseTwoTelemetry(),
	})

	out, err := runCommand(t, daemon, "status", "--json")
	if err != nil {
		t.Fatal(err)
	}
	var parsed struct {
		Battery struct {
			TemperatureC      float64 `json:"temperatureC"`
			AdapterRatedWatts int     `json:"adapterRatedWatts"`
		} `json:"battery"`
		Configuration struct {
			HeatProtection *struct {
				Enabled     bool    `json:"enabled"`
				ThresholdC  float64 `json:"thresholdC"`
				HysteresisC float64 `json:"hysteresisC"`
			} `json:"heatProtection"`
			AutoDischarge *struct {
				Enabled    bool `json:"enabled"`
				MinBattery int  `json:"minBattery"`
			} `json:"autoDischarge"`
		} `json:"configuration"`
	}
	if err := json.Unmarshal([]byte(out), &parsed); err != nil {
		t.Fatalf("output is not JSON: %v\n%s", err, out)
	}
	if parsed.Battery.TemperatureC != 33.5 || parsed.Battery.AdapterRatedWatts != 96 {
		t.Fatalf("battery = %+v, want 33.5 °C and 96 W", parsed.Battery)
	}
	if parsed.Configuration.HeatProtection == nil {
		t.Fatal("configuration.heatProtection is missing")
	}
	heat := parsed.Configuration.HeatProtection
	if !heat.Enabled || heat.ThresholdC != 36.5 || heat.HysteresisC != 2.5 {
		t.Fatalf("heatProtection = %+v", *heat)
	}
	if parsed.Configuration.AutoDischarge == nil {
		t.Fatal("configuration.autoDischarge is missing")
	}
	auto := parsed.Configuration.AutoDischarge
	if !auto.Enabled || auto.MinBattery != 22 {
		t.Fatalf("autoDischarge = %+v", *auto)
	}
}

func TestStatusJSONOmitsUnsupportedProtection(t *testing.T) {
	daemon := newStatusDaemon(t, statusDaemonOptions{
		capabilities: compatibility.Capabilities{
			ChargingControl: false, ChargeControlMode: compatibility.ChargeControlUnsupported,
		},
		config:    map[string]any{"limit": 100},
		telemetry: powerinfo.PowerTelemetry{},
	})

	out, err := runCommand(t, daemon, "status", "--json")
	if err != nil {
		t.Fatal(err)
	}
	for _, absent := range []string{`"heatProtection"`, `"autoDischarge"`, `"temperatureC"`, `"adapterRatedWatts"`} {
		if strings.Contains(out, absent) {
			t.Errorf("JSON should omit %s when unavailable:\n%s", absent, out)
		}
	}
}

func TestParseBoolFlag(t *testing.T) {
	for _, tt := range []struct {
		value   string
		want    bool
		wantErr bool
	}{
		{value: "true", want: true},
		{value: "TRUE", want: true},
		{value: "1", want: true},
		{value: "false", want: false},
		{value: "0", want: false},
		{value: "yes", wantErr: true},
		{value: "", wantErr: true},
	} {
		t.Run(tt.value, func(t *testing.T) {
			got, err := parseBoolFlag("--flag", tt.value)
			if (err != nil) != tt.wantErr {
				t.Fatalf("parseBoolFlag(%q) error = %v, wantErr %t", tt.value, err, tt.wantErr)
			}
			if err == nil && got != tt.want {
				t.Fatalf("parseBoolFlag(%q) = %t, want %t", tt.value, got, tt.want)
			}
			if err != nil && !strings.Contains(err.Error(), "--flag needs true or false") {
				t.Fatalf("error = %v, want a flag-specific message", err)
			}
		})
	}
}

func TestNewCommandHelpMentionsPhaseTwoFlags(t *testing.T) {
	for _, tt := range []struct {
		name  string
		args  []string
		wants []string
	}{
		{
			name:  "heat protection enable",
			args:  []string{"heat-protection", "enable", "--help"},
			wants: []string{"--threshold", "--hysteresis"},
		},
		{
			name:  "auto discharge enable",
			args:  []string{"auto-discharge", "enable", "--help"},
			wants: []string{"--min-battery"},
		},
		{
			name:  "low power enable",
			args:  []string{"low-power", "enable", "--help"},
			wants: []string{"--scope"},
		},
		{
			name:  "low power auto",
			args:  []string{"low-power", "auto", "--help"},
			wants: []string{"--on-discharge", "--on-battery"},
		},
		{
			name:  "history",
			args:  []string{"history", "--help"},
			wants: []string{"--range", "--max-points", "--json"},
		},
		{
			name:  "automation add",
			args:  []string{"automation", "add", "--help"},
			wants: []string{"--name", "--cron", "--action", "--limit", "--duration", "--low-power"},
		},
	} {
		t.Run(tt.name, func(t *testing.T) {
			cmd := NewCommand()
			var out strings.Builder
			cmd.SetOut(&out)
			cmd.SetErr(&out)
			cmd.SetArgs(tt.args)
			if err := cmd.Execute(); err != nil {
				t.Fatalf("help failed: %v", err)
			}
			for _, want := range tt.wants {
				if !strings.Contains(out.String(), want) {
					t.Errorf("help output missing %q:\n%s", want, &out)
				}
			}
		})
	}
}

func TestExplainUnsupported(t *testing.T) {
	if err := explainUnsupported(nil, "feature"); err != nil {
		t.Fatalf("explainUnsupported(nil) = %v, want nil", err)
	}
	if err := explainUnsupported(fmt.Errorf("wrap: %w", client.ErrNotFound), "battery history"); err == nil ||
		!strings.Contains(err.Error(), "battery history is not available") {
		t.Fatalf("404 error = %v, want an update hint", err)
	}
	other := errors.New("boom")
	if err := explainUnsupported(other, "feature"); !errors.Is(err, other) {
		t.Fatalf("explainUnsupported() = %v, want the original error", err)
	}
}

func TestPhaseTwoCommandsExplainAnOlderDaemon(t *testing.T) {
	// Every new route is absent from an older daemon, which answers 404.
	tests := []struct {
		name string
		args []string
		want string
	}{
		{name: "history", args: []string{"history"}, want: "battery history is not available"},
		{name: "low-power status", args: []string{"low-power", "status"}, want: "Low Power Mode control is not available"},
		{name: "low-power enable", args: []string{"low-power", "enable"}, want: "Low Power Mode control is not available"},
		{name: "automation list", args: []string{"automation", "list"}, want: "automation schedule support is not available"},
		{name: "automation delete", args: []string{"automation", "delete", "night"}, want: "automation schedule support is not available"},
		{name: "heat protection", args: []string{"heat-protection", "enable"}, want: "heat protection is not available"},
		{name: "auto discharge", args: []string{"auto-discharge", "disable"}, want: "auto-discharge is not available"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			daemon := newFakeDaemon(t)
			daemon.allowUnknown = true
			_, err := runCommand(t, daemon, tt.args...)
			if err == nil || !strings.Contains(err.Error(), tt.want) {
				t.Fatalf("error = %v, want %q", err, tt.want)
			}
			if !strings.Contains(err.Error(), "update the daemon") {
				t.Fatalf("error %v does not suggest updating the daemon", err)
			}
		})
	}
}

func TestAutomationRulesListKeepsDistinctActions(t *testing.T) {
	// A discharge rule with both a target and a duration must describe both,
	// and a rule that never ran must not claim a last run.
	rules := []schedule.Rule{
		{
			ID: "drain", Name: "Weekend drain", Enabled: true, Cron: "0 9 * * 6",
			Action: schedule.ActionDischarge, TargetLimit: ptr.To(40), DurationMinutes: ptr.To(120),
		},
		{ID: "bad", Name: "Broken rule", Cron: "0 9 * * *", Action: schedule.ActionTopUp, LastError: "adapter unavailable"},
	}
	cmd := NewAutomationCommand()
	var out strings.Builder
	cmd.SetOut(&out)

	printAutomationRules(cmd, rules)

	if !strings.Contains(out.String(), "action: discharge, limit 40%, for at most 120 minutes") {
		t.Fatalf("discharge description missing:\n%s", &out)
	}
	if !strings.Contains(out.String(), "error:  adapter unavailable") {
		t.Fatalf("last error missing:\n%s", &out)
	}
	if strings.Contains(out.String(), "last:") {
		t.Fatalf("a rule that never ran lists a last run:\n%s", &out)
	}
}

func TestPowerModeCommand(t *testing.T) {
	daemon := newFakeDaemon(t)
	daemon.handle(http.MethodPut, "/low-power-mode", http.StatusCreated, "ok")

	if _, err := runCommand(t, daemon, "low-power", "mode", "high", "--scope", "ac"); err != nil {
		t.Fatal(err)
	}
	call := daemon.onlyCall()
	body := decodeJSONBody[map[string]string](t, call.Body)
	if call.Method != http.MethodPut || call.Path != "/low-power-mode" || len(body) != 2 ||
		body["scope"] != "ac" || body["mode"] != "high" {
		t.Fatalf("unexpected power mode request: %+v", call)
	}
}
