package daemon

import (
	"errors"
	"math"
	"reflect"
	"testing"

	"github.com/charlie0129/gosmc"
)

func TestFillMissingCapacities(t *testing.T) {
	// The BatteryData capacities of a MacBook Pro on macOS 27.2.
	macOS27 := batteryCapacities{Design: 6075, Max: 5752}

	tests := []struct {
		name string
		// top is what the top level of AppleSmartBattery reports.
		top smartBattery
		// read is what its BatteryData dictionary holds.
		read    batteryCapacities
		readErr error

		wantRead   bool
		wantDesign int
		wantMax    int
	}{
		{
			name:     "macOS 27 moved both capacities into BatteryData",
			read:     macOS27,
			wantRead: true, wantDesign: 6075, wantMax: 5752,
		},
		{
			name: "earlier macOS reports both at the top level",
			top:  smartBattery{DesignCapacity: 8694, MaxCapacity: 8573},
			read: macOS27,
			// BatteryData is not consulted, so nothing changes.
			wantDesign: 8694, wantMax: 8573,
		},
		{
			name:     "only a missing capacity is filled in",
			top:      smartBattery{DesignCapacity: 6000},
			read:     macOS27,
			wantRead: true, wantDesign: 6000, wantMax: 5752,
		},
		{
			name:     "BatteryData without the capacities",
			wantRead: true,
		},
		{
			name:     "BatteryData unavailable",
			read:     macOS27,
			readErr:  errors.New("AppleSmartBattery has no BatteryData dictionary"),
			wantRead: true,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			b := tt.top
			read := false
			fillMissingCapacities(&b, func() (batteryCapacities, error) {
				read = true
				return tt.read, tt.readErr
			})

			if read != tt.wantRead {
				t.Errorf("BatteryData read = %v, want %v", read, tt.wantRead)
			}
			if b.DesignCapacity != tt.wantDesign || b.MaxCapacity != tt.wantMax {
				t.Errorf("capacities = %d/%d mAh, want %d/%d mAh", b.MaxCapacity, b.DesignCapacity, tt.wantMax, tt.wantDesign)
			}
		})
	}
}

func TestSmartBatterySnapshot(t *testing.T) {
	// A MacBook Pro on macOS 27.2 on a 30 W adapter, discharging toward its
	// charge limit.
	got := smartBattery{
		Voltage:         12260,
		Amperage:        -284,
		CycleCount:      67,
		DesignCapacity:  6075,
		MaxCapacity:     5752,
		SystemVoltageIn: 20152,
		SystemCurrentIn: 30,
	}.snapshot()
	want := BatterySnapshot{
		Voltage:        12.26,
		Amperage:       -0.284,
		CycleCount:     67,
		DesignCapacity: 6075,
		MaxCapacity:    5752,
		InputVoltage:   20.152,
		InputAmperage:  0.03,
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("snapshot() = %+v, want %+v", got, want)
	}

	got = smartBattery{IsCharging: true, SystemVoltageIn: -1, SystemCurrentIn: -24}.snapshot()
	if !got.Charging || got.InputVoltage != 0 || got.InputAmperage != 0 {
		t.Fatalf("snapshot() = %+v, want charging with negative adapter readings ignored", got)
	}
}

// TestSmartBatterySnapshotDeepTelemetry converts the full AppleSmartBattery
// entry of a MacBook Pro on macOS 27.2 on a 65 W adapter.
func TestSmartBatterySnapshotDeepTelemetry(t *testing.T) {
	got := smartBattery{
		Voltage:               12659,
		Amperage:              -2050,
		CycleCount:            34,
		DesignCapacity:        8579,
		MaxCapacity:           8324,
		RawCurrentCapacity:    7583,
		NominalChargeCapacity: 8568,
		CurrentCapacity:       96,
		ExternalConnected:     true,
		Temperature:           30215, // centi-Kelvin
		TimeRemaining:         65535, // macOS has no estimate
		AvgTimeToEmpty:        500,
		AvgTimeToFull:         65535,
		SystemVoltageIn:       19960,
		SystemCurrentIn:       4,
		AdapterWatts:          65,
		AdapterVoltage:        20000,
		AdapterCurrent:        3250,
		AdapterName:           "pd charger",
	}.snapshot()

	want := BatterySnapshot{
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
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("snapshot() = %+v, want %+v", got, want)
	}
	// Two different health figures, and a raw charge below what macOS shows.
	if health, nominal := got.Health(), got.NominalHealth(); health != 97 || nominal != 100 {
		t.Fatalf("health = %d%% by max capacity, %d%% by nominal capacity; want 97%% and 100%%", health, nominal)
	}
	if p := got.RawChargePercent(); math.Abs(p-91.1) > 0.1 {
		t.Fatalf("RawChargePercent() = %v%%, want about 91.1%%", p)
	}
}

func TestDecodeBatteryTemperature(t *testing.T) {
	tests := []struct {
		name string
		raw  int
		want float64
	}{
		{name: "centi-Kelvin", raw: 30215, want: 29},
		{name: "centi-Kelvin at freezing", raw: 27315, want: 0},
		{name: "centi-Kelvin at a battery's warmest", raw: 37315, want: 100},
		{name: "centi-Celsius", raw: 2950, want: 29.5},
		// The largest value below 10000 is still read as centi-Celsius.
		{name: "centi-Celsius at the boundary", raw: 9999, want: 99.99},
		{name: "absent property", raw: 0, want: 0},
		{name: "negative junk", raw: -30215, want: 0},
		{name: "absurdly hot", raw: 40015, want: 0},  // 127 °C
		{name: "absurdly cold", raw: 25315, want: 0}, // -20 °C
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := decodeBatteryTemperature(tt.raw); math.Abs(got-tt.want) > 1e-9 {
				t.Fatalf("decodeBatteryTemperature(%d) = %v °C, want %v °C", tt.raw, got, tt.want)
			}
		})
	}
}

func TestBatteryTimeRemainingMinutes(t *testing.T) {
	tests := []struct {
		name string
		b    smartBattery
		want int
	}{
		{
			// macOS on AC reports TimeRemaining as the time to full.
			name: "macOS estimate",
			b:    smartBattery{IsCharging: true, TimeRemaining: 95, AvgTimeToFull: 120},
			want: 95,
		},
		{
			name: "discharging estimate",
			b:    smartBattery{TimeRemaining: 312, AvgTimeToEmpty: 300},
			want: 312,
		},
		{
			// The 0xFFFF sentinel: fall back to the time to full while charging.
			name: "no estimate while charging",
			b:    smartBattery{IsCharging: true, TimeRemaining: 65535, AvgTimeToFull: 88, AvgTimeToEmpty: 500},
			want: 88,
		},
		{
			// The 0xFFFF sentinel: fall back to the time to empty on battery.
			name: "no estimate while discharging",
			b:    smartBattery{TimeRemaining: 65535, AvgTimeToEmpty: 500, AvgTimeToFull: 65535},
			want: 500,
		},
		{
			name: "no estimate at all",
			b:    smartBattery{IsCharging: true, TimeRemaining: 65535, AvgTimeToEmpty: 65535, AvgTimeToFull: 65535},
		},
		{
			name: "nothing reported",
			b:    smartBattery{},
		},
		{
			// 0xFFFF is not the only unknown: 0 and above 0xFFFF are too.
			name: "out of range estimate",
			b:    smartBattery{TimeRemaining: 70000, AvgTimeToEmpty: -1},
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := tt.b.timeRemainingMinutes(); got != tt.want {
				t.Fatalf("timeRemainingMinutes() = %d, want %d", got, tt.want)
			}
		})
	}
}

func TestFillMissingAdapterInput(t *testing.T) {
	// The SMC of a 16-inch M4 Pro MacBook Pro on macOS 15.7 on a 70 W adapter,
	// whose AppleSmartBattery has no PowerTelemetryData.
	values := map[string][]byte{
		"VD0R": {0xd6, 0xb3, 0xa0, 0x41}, // 20.0878 V
		"ID0R": {0xae, 0x59, 0xe6, 0x3f}, // 1.7996 A
	}
	read := func(key string) (gosmc.Value, error) {
		data, ok := values[key]
		if !ok {
			return gosmc.Value{}, errors.New("no such key")
		}
		return gosmc.NewValue(key, gosmc.DataType("flt "), data)
	}
	failing := func(string) (gosmc.Value, error) { return gosmc.Value{}, errors.New("SMC unavailable") }

	tests := []struct {
		name        string
		top         smartBattery
		read        func(string) (gosmc.Value, error)
		wantVoltage int
		wantCurrent int
	}{
		{
			name:        "PowerTelemetryData missing",
			read:        read,
			wantVoltage: 20088, wantCurrent: 1800,
		},
		{
			name:        "PowerTelemetryData present",
			top:         smartBattery{SystemVoltageIn: 20152, SystemCurrentIn: 30},
			read:        failing,
			wantVoltage: 20152, wantCurrent: 30,
		},
		{
			name: "SMC unavailable",
			read: failing,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			b := tt.top
			fillMissingAdapterInput(&b, tt.read)
			if b.SystemVoltageIn != tt.wantVoltage || b.SystemCurrentIn != tt.wantCurrent {
				t.Errorf("adapter input = %d mV %d mA, want %d mV %d mA",
					b.SystemVoltageIn, b.SystemCurrentIn, tt.wantVoltage, tt.wantCurrent)
			}
		})
	}
}

// TestDarwinBatteryInfoReportsCapacities reads the battery of the Mac running
// the test. It skips on Macs without one, such as CI runners.
func TestDarwinBatteryInfoReportsCapacities(t *testing.T) {
	if c, err := readBatteryDataCapacities(); err != nil || c.Design <= 0 {
		t.Skipf("no battery data on this Mac (design capacity %d mAh, error %v)", c.Design, err)
	}

	b, err := darwinBatteryInfo{}.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	if b.DesignCapacity <= 0 || b.MaxCapacity <= 0 || b.Health() <= 0 || b.Voltage <= 0 {
		t.Fatalf("design capacity %d mAh, full-charge capacity %d mAh, health %d%%, voltage %.3f V; want all positive",
			b.DesignCapacity, b.MaxCapacity, b.Health(), b.Voltage)
	}
	t.Logf("%+v, health %d%%", b, b.Health())
}
