package daemon

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
)

// telemetryResponse is what /telemetry answers with when every block is
// requested. Every field is optional so a test can tell an absent block from
// an empty one.
type telemetryResponse struct {
	Power *struct {
		Battery struct {
			CycleCount int `json:"cycleCount"`
		} `json:"battery"`
	} `json:"power"`
	Calibration *calibration.Status `json:"calibration"`
	State       *TelemetryState     `json:"state"`
}

func decodeTelemetry(t *testing.T, f *fixture, query string) (telemetryResponse, *httptest.ResponseRecorder) {
	t.Helper()
	response := f.mustServe(http.MethodGet, "/telemetry"+query, "", http.StatusOK)
	var decoded telemetryResponse
	if err := json.Unmarshal(response.Body.Bytes(), &decoded); err != nil {
		t.Fatalf("/telemetry%s is not JSON: %v; body: %s", query, err, response.Body.String())
	}
	return decoded, response
}

func TestUnifiedTelemetryServesEveryBlock(t *testing.T) {
	f := newFixture(t, firmwareLegacy, withCharge(63), withCharging(false))
	f.battery.snapshot = BatterySnapshot{CycleCount: 42, Voltage: 12, Amperage: 1}

	decoded, raw := decodeTelemetry(t, f, "")

	if decoded.Power == nil || decoded.Power.Battery.CycleCount != 42 {
		t.Fatalf("power block = %+v", decoded.Power)
	}
	if decoded.Calibration == nil || decoded.Calibration.Phase != calibration.PhaseIdle {
		t.Fatalf("calibration block = %+v", decoded.Calibration)
	}

	state := decoded.State
	if state == nil {
		t.Fatal("state block is missing")
	}
	if state.CurrentCharge == nil || *state.CurrentCharge != 63 {
		t.Fatalf("currentCharge = %v, want 63", state.CurrentCharge)
	}
	if state.PluggedIn == nil || !*state.PluggedIn {
		t.Fatalf("pluggedIn = %v, want true", state.PluggedIn)
	}
	if state.Charging == nil || *state.Charging {
		t.Fatalf("charging = %v, want false", state.Charging)
	}
	if state.AdapterEnabled == nil || !*state.AdapterEnabled {
		t.Fatalf("adapterEnabled = %v, want true", state.AdapterEnabled)
	}
	if state.UpperLimit != 80 || state.LowerLimit != 78 {
		t.Fatalf("limits = %d/%d, want 80/78", state.UpperLimit, state.LowerLimit)
	}
	if state.ChargeControlMode != compatibility.ChargeControlLegacy {
		t.Fatalf("chargeControlMode = %q", state.ChargeControlMode)
	}
	if !state.Capabilities.ChargingControl || state.Capabilities.ChargeControlMode != compatibility.ChargeControlLegacy {
		t.Fatalf("capabilities = %+v", state.Capabilities)
	}
	if state.Config == nil {
		t.Fatal("config is missing from the state block")
	}
	if limit := state.Config.Limit; limit == nil || *limit != 80 {
		t.Fatalf("state config limit = %v, want 80", limit)
	}
	if state.Version == "" {
		t.Fatal("state version is empty")
	}
	if age := time.Since(state.UpdatedAt); age < 0 || age > time.Minute {
		t.Fatalf("updatedAt = %s, want a fresh timestamp", state.UpdatedAt)
	}
	if got := raw.Header().Get("X-Batt-Telemetry-Version"); got != "1" {
		t.Fatalf("telemetry version header = %q, want \"1\"", got)
	}
}

func TestUnifiedTelemetryHonorsEveryFlag(t *testing.T) {
	tests := []struct {
		name      string
		query     string
		wantPower bool
		wantCal   bool
		wantState bool
	}{
		{name: "defaults include everything", wantPower: true, wantCal: true, wantState: true},
		{name: "explicit flags", query: "?power=1&calibration=1&state=1", wantPower: true, wantCal: true, wantState: true},
		{name: "state off", query: "?state=0", wantPower: true, wantCal: true},
		{name: "power off", query: "?power=0", wantCal: true, wantState: true},
		{name: "calibration off", query: "?calibration=0", wantPower: true, wantState: true},
		{name: "everything off", query: "?power=0&calibration=0&state=0"},
		{name: "unknown flags are ignored", query: "?power=yes", wantPower: true, wantCal: true, wantState: true},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			f := newFixture(t, firmwareLegacy)
			decoded, _ := decodeTelemetry(t, f, tt.query)

			if got := decoded.Power != nil; got != tt.wantPower {
				t.Errorf("power present = %t, want %t", got, tt.wantPower)
			}
			if got := decoded.Calibration != nil; got != tt.wantCal {
				t.Errorf("calibration present = %t, want %t", got, tt.wantCal)
			}
			if got := decoded.State != nil; got != tt.wantState {
				t.Errorf("state present = %t, want %t", got, tt.wantState)
			}
		})
	}
}

func TestUnifiedTelemetryOmitsUnreadableLiveValues(t *testing.T) {
	// One unreadable SMC key must leave its field out, not fail the response.
	f := newFixture(t, firmwareLegacy)
	f.smc.fail("GetBatteryCharge", errors.New("smc read failed"))
	f.smc.fail("IsPluggedIn", errors.New("smc read failed"))
	f.battery.setErr(errors.New("iokit unavailable"))

	decoded, _ := decodeTelemetry(t, f, "")

	if decoded.Power != nil {
		t.Fatalf("unavailable power block must be left out: %+v", decoded.Power)
	}
	if decoded.State == nil {
		t.Fatal("the state block must survive an unreadable live value")
	}
	state := decoded.State
	if state.CurrentCharge != nil || state.PluggedIn != nil {
		t.Fatalf("unreadable live values were invented: %+v", state)
	}
	// Everything that comes from the config or capabilities is still there.
	if state.UpperLimit != 80 || state.LowerLimit != 78 || state.Config == nil || state.Version == "" {
		t.Fatalf("state block lost its config values: %+v", state)
	}
}

func TestUnifiedTelemetryInFirmwareAndNativeModes(t *testing.T) {
	// Firmware and native modes have no direct charging switch, so the charging
	// field is omitted rather than reported as false.
	tests := []struct {
		name string
		fw   firmware
		opts []fixtureOption
		mode compatibility.ChargeControlMode
	}{
		{name: "firmware", fw: firmwareManaged, mode: compatibility.ChargeControlFirmware},
		{name: "native", fw: firmwareGated, opts: []fixtureOption{withNative(sliderNative(80, 100))}, mode: compatibility.ChargeControlNative},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			f := newFixture(t, tt.fw, tt.opts...)
			decoded, _ := decodeTelemetry(t, f, "")
			if decoded.State == nil {
				t.Fatal("state block is missing")
			}
			if decoded.State.ChargeControlMode != tt.mode {
				t.Fatalf("chargeControlMode = %q, want %q", decoded.State.ChargeControlMode, tt.mode)
			}
			if decoded.State.Charging != nil {
				t.Fatalf("charging = %v, want it left out in %s mode", *decoded.State.Charging, tt.mode)
			}
			if decoded.State.CurrentCharge == nil || decoded.State.PluggedIn == nil {
				t.Fatalf("live values are missing: %+v", decoded.State)
			}
		})
	}
}
