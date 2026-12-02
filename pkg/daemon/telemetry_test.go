package daemon

import (
	"encoding/json"
	"errors"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/charlie0129/gosmc"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/powerinfo"
	"github.com/charlie0129/batt/pkg/smc"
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
	// Firmware and native modes report the charging state from the battery snapshot.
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
			if decoded.State.Charging == nil || !*decoded.State.Charging {
				t.Fatalf("charging = %v, want true from the snapshot in %s mode", decoded.State.Charging, tt.mode)
			}
			if decoded.State.CurrentCharge == nil || decoded.State.PluggedIn == nil {
				t.Fatalf("live values are missing: %+v", decoded.State)
			}
		})
	}
}

// fullSnapshot is what the AppleSmartBattery entry of a MacBook Pro on macOS
// 27.2 reports on a 65 W USB-C adapter, discharging toward its charge limit.
func fullSnapshot() BatterySnapshot {
	return BatterySnapshot{
		Voltage:               12.659,
		Amperage:              -2.05,
		CycleCount:            34,
		DesignCapacity:        8579,
		MaxCapacity:           8324,
		NominalChargeCapacity: 8568,
		RawCurrentCapacity:    7583,
		SystemChargePercent:   96,
		TemperatureC:          29,
		TimeRemainingMinutes:  500,
		ExternalConnected:     true,
		AdapterRatedWatts:     65,
		AdapterRatedVoltage:   20,
		AdapterRatedAmperage:  3.25,
		AdapterName:           "pd charger",
		InputVoltage:          19.96,
		InputAmperage:         0.004,
	}
}

func TestPowerTelemetryReportsDeepBatteryFields(t *testing.T) {
	f := newFixture(t, firmwareLegacy)
	f.battery.snapshot = fullSnapshot()

	telemetry, err := f.d.powerTelemetry()
	if err != nil {
		t.Fatal(err)
	}

	// The adapter block keeps what it always reported and gains the rating
	// and the adapter's own description.
	adapter := telemetry.Adapter
	if adapter.InputVoltage != 19.96 || adapter.InputAmperage != 0.004 {
		t.Errorf("adapter input = %.3f V %.3f A, want 19.96 V 0.004 A", adapter.InputVoltage, adapter.InputAmperage)
	}
	if adapter.RatedWatts != 65 || adapter.RatedVoltage != 20 || adapter.RatedAmperage != 3.25 {
		t.Errorf("adapter rating = %d W %.3f V %.3f A, want 65 W 20 V 3.25 A",
			adapter.RatedWatts, adapter.RatedVoltage, adapter.RatedAmperage)
	}
	if adapter.Name != "pd charger" || adapter.IsWireless || !adapter.ExternalConnected {
		t.Errorf("adapter details = %q, wireless %t, external %t; want %q, false, true",
			adapter.Name, adapter.IsWireless, adapter.ExternalConnected, "pd charger")
	}

	battery := telemetry.Battery
	if battery.CycleCount != 34 || battery.TemperatureC != 29 || battery.TimeRemainingMinutes != 500 {
		t.Errorf("battery = %d cycles, %.1f °C, %d min; want 34, 29, 500",
			battery.CycleCount, battery.TemperatureC, battery.TimeRemainingMinutes)
	}
	if battery.DesignCapacity != 8579 || battery.MaxCapacity != 8324 || battery.NominalChargeCapacity != 8568 {
		t.Errorf("battery capacities = %d/%d/%d mAh, want 8579/8324/8568",
			battery.DesignCapacity, battery.MaxCapacity, battery.NominalChargeCapacity)
	}
	if battery.RawCurrentCapacity != 7583 || battery.SystemChargePercent != 96 {
		t.Errorf("battery charge = %d mAh, %d%%; want 7583 mAh, 96%%",
			battery.RawCurrentCapacity, battery.SystemChargePercent)
	}
	if math.Abs(battery.RawChargePercent-91.1) > 0.1 {
		t.Errorf("raw charge = %.2f%%, want about 91.1%%", battery.RawChargePercent)
	}

	// Two health figures: macOS's nominal one and the raw-capacity one.
	calc := telemetry.Calculations
	if calc.HealthByMaxCapacity != 97 || calc.HealthByNominalCapacity != 100 {
		t.Errorf("health = %d%% by max capacity, %d%% by nominal capacity; want 97%% and 100%%",
			calc.HealthByMaxCapacity, calc.HealthByNominalCapacity)
	}
}

// tempSMC is the simulated firmware with battery temperature sensors on top,
// as a Mac whose SMC exposes TB0T has.
type tempSMC struct {
	*simSMC
	temps map[string]gosmc.Value
}

func (s tempSMC) Read(key string) (gosmc.Value, error) {
	if v, ok := s.temps[key]; ok {
		return v, nil
	}
	return s.simSMC.Read(key)
}

func TestPowerTelemetryFallsBackToTheSMCTemperature(t *testing.T) {
	// Newer macOS versions drop the Temperature property from the IORegistry,
	// but the SMC sensors still report it.
	f := newFixture(t, firmwareLegacy)
	f.battery.snapshot = func() BatterySnapshot {
		s := fullSnapshot()
		s.TemperatureC = 0
		return s
	}()
	temp, err := gosmc.NewValue(smc.BatteryTempKey0, gosmc.TypeFloat32, []byte{0x00, 0x00, 0xec, 0x41}) // 29.5
	if err != nil {
		t.Fatal(err)
	}
	f.d.smc = tempSMC{simSMC: f.smc, temps: map[string]gosmc.Value{smc.BatteryTempKey0: temp}}

	telemetry, err := f.d.powerTelemetry()
	if err != nil {
		t.Fatal(err)
	}
	if math.Abs(telemetry.Battery.TemperatureC-29.5) > 1e-6 {
		t.Fatalf("temperature = %v °C, want 29.5 °C from the SMC", telemetry.Battery.TemperatureC)
	}
}

func TestPowerTelemetryWithoutAnyTemperature(t *testing.T) {
	// No IORegistry property and no SMC sensor: the field is simply absent.
	f := newFixture(t, firmwareLegacy)
	f.battery.snapshot = func() BatterySnapshot {
		s := fullSnapshot()
		s.TemperatureC = 0
		return s
	}()

	telemetry, err := f.d.powerTelemetry()
	if err != nil {
		t.Fatal(err)
	}
	if telemetry.Battery.TemperatureC != 0 {
		t.Fatalf("temperature = %v °C, want 0", telemetry.Battery.TemperatureC)
	}
	if body := rawPower(t, f); strings.Contains(body, `"TemperatureC"`) {
		t.Fatalf("an unknown temperature must be left out of the JSON: %s", body)
	}
}

// rawPower returns the power block of the unified telemetry response.
func rawPower(t *testing.T, f *fixture) string {
	t.Helper()
	var resp struct {
		Power json.RawMessage `json:"power"`
	}
	response := f.mustServe(http.MethodGet, "/telemetry", "", http.StatusOK)
	if err := json.Unmarshal(response.Body.Bytes(), &resp); err != nil {
		t.Fatalf("/telemetry is not JSON: %v; body: %s", err, response.Body.String())
	}
	return string(resp.Power)
}

func TestPowerTelemetryJSONKeepsTheOldKeys(t *testing.T) {
	// A GUI written against the first version of the endpoint must keep
	// working, so the old keys stay and the new ones are optional.
	f := newFixture(t, firmwareLegacy)
	f.battery.snapshot = fullSnapshot()

	var decoded powerinfo.PowerTelemetry
	if err := json.Unmarshal([]byte(rawPower(t, f)), &decoded); err != nil {
		t.Fatal(err)
	}
	if decoded.Battery.CycleCount != 34 || decoded.Adapter.InputVoltage != 19.96 {
		t.Fatalf("round trip lost the original fields: %+v", decoded)
	}
	if decoded.Battery.TemperatureC != 29 || decoded.Calculations.HealthByNominalCapacity != 100 {
		t.Fatalf("round trip lost the new fields: %+v", decoded)
	}

	// An older snapshot's zeros are omitted rather than reported as readings.
	f.battery.snapshot = BatterySnapshot{Voltage: 12, Amperage: 1, InputVoltage: 20, InputAmperage: 3}
	body := rawPower(t, f)
	for _, key := range []string{"TemperatureC", "TimeRemainingMinutes", "NominalChargeCapacity", "RatedWatts", "HealthByNominalCapacity", "CellVoltagesMV", "PDProfiles", "DeviceName"} {
		if strings.Contains(body, `"`+key+`"`) {
			t.Errorf("unknown %s must be omitted from %s", key, body)
		}
	}
}

func TestPowerTelemetryReportsExtendedHardwareForensics(t *testing.T) {
	f := newFixture(t, firmwareLegacy)
	s := fullSnapshot()
	s.InputVoltage = 20
	s.InputAmperage = 0.5 // 10 W
	s.DesignCycleCount = 1000
	s.DeviceName = "bq40z651"
	s.Manufacturer = "ATL"
	s.CellVoltagesMV = []int{4096, 4095, 4098}
	s.InternalResistanceMOhm = 39
	s.HasEfficiencyLoss = true
	s.EfficiencyLossW = 0.06
	s.AdapterActivePDIndex = 4
	s.AdapterPDProfiles = []powerinfo.PDProfile{
		{VoltageV: 5, MaxCurrentA: 3, Watts: 15},
		{VoltageV: 20, MaxCurrentA: 3.25, Watts: 65, Active: true},
	}
	s.LifetimeOperatingMinutes = 18353
	s.HasLifetimeTemp = true
	s.LifetimeMinTempC = 7
	s.LifetimeAvgTempC = 22.8
	s.LifetimeMaxTempC = 41
	f.battery.snapshot = s

	telemetry, err := f.d.powerTelemetry()
	if err != nil {
		t.Fatal(err)
	}
	if telemetry.Battery.DesignCycleCount != 1000 || telemetry.Battery.CellCount != 3 || telemetry.Battery.CellImbalanceMV != 3 {
		t.Fatalf("unexpected cell/cycle forensics: %+v", telemetry.Battery)
	}
	if telemetry.Battery.DeviceName != "bq40z651" || telemetry.Battery.Manufacturer != "ATL" || telemetry.Battery.InternalResistanceMOhm != 39 {
		t.Fatalf("unexpected battery hardware identity: %+v", telemetry.Battery)
	}
	if telemetry.Adapter.ActivePDIndex != 5 || len(telemetry.Adapter.PDProfiles) != 2 {
		t.Fatalf("unexpected adapter PD profiles: %+v", telemetry.Adapter)
	}
	if telemetry.Calculations.AdapterEfficiencyPercent < 99.0 || telemetry.Calculations.WearPercent < 2.5 || telemetry.Calculations.CycleUsagePercent != 3.4 {
		t.Fatalf("unexpected calculations: %+v", telemetry.Calculations)
	}
	if got := parseBatteryManufacturer([]byte{0x00, 0x03, 'A', 'T', 'L', 0x00}); got != "ATL" {
		t.Fatalf("parseBatteryManufacturer = %q, want ATL", got)
	}
}
