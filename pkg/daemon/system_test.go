package daemon

import (
	"math"
	"testing"
)

func TestBatterySnapshotPower(t *testing.T) {
	tests := []struct {
		name                          string
		snapshot                      BatterySnapshot
		wantAdapter, wantBattery, sys float64
	}{
		{
			name:     "charging",
			snapshot: BatterySnapshot{Voltage: 12, Amperage: 2, InputVoltage: 20, InputAmperage: 3},
			// 60 W from the adapter, 24 W of it into the battery.
			wantAdapter: 60, wantBattery: 24, sys: 36,
		},
		{
			name:     "on battery",
			snapshot: BatterySnapshot{Voltage: 12, Amperage: -1.5},
			// Everything the Mac uses comes out of the battery.
			wantBattery: -18, sys: 18,
		},
		{
			name:     "on AC while macOS drains the battery to its limit",
			snapshot: BatterySnapshot{Voltage: 12.26, Amperage: -0.284, InputVoltage: 20.152, InputAmperage: 0.03},
			// The adapter and the battery both supply the Mac.
			wantAdapter: 0.60456, wantBattery: -3.48184, sys: 4.0864,
		},
		{
			name:     "adapter readings lag behind the battery",
			snapshot: BatterySnapshot{Voltage: 12, Amperage: 2, InputVoltage: 20, InputAmperage: 1},
			// The battery appears to take more than the adapter supplies.
			wantAdapter: 20, wantBattery: 24, sys: 0,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			s := tt.snapshot
			for _, c := range []struct {
				name      string
				got, want float64
			}{
				{"AdapterPower", s.AdapterPower(), tt.wantAdapter},
				{"BatteryPower", s.BatteryPower(), tt.wantBattery},
				{"SystemPower", s.SystemPower(), tt.sys},
			} {
				if math.Abs(c.got-c.want) > 1e-9 {
					t.Errorf("%s() = %v W, want %v W", c.name, c.got, c.want)
				}
			}
		})
	}
}

func TestBatterySnapshotHealth(t *testing.T) {
	tests := []struct {
		design, max int
		want        int
	}{
		{design: 6075, max: 5752, want: 95},
		{design: 8694, max: 8573, want: 99},
		{design: 6000, max: 5500, want: 92},
		{design: 5000, max: 5100, want: 102},
		{design: 0, max: 5752, want: 0},
	}
	for _, tt := range tests {
		s := BatterySnapshot{DesignCapacity: tt.design, MaxCapacity: tt.max}
		if got := s.Health(); got != tt.want {
			t.Errorf("Health() with %d of %d mAh = %d%%, want %d%%", tt.max, tt.design, got, tt.want)
		}
	}
}

func TestBatterySnapshotNominalHealth(t *testing.T) {
	tests := []struct {
		name            string
		design, nominal int
		want            int
	}{
		// A MacBook Pro on macOS 27.2: 8568 of 8579 mAh nominal, which is
		// 100%, while its max-capacity health is 97%.
		{name: "nominal capacity above the design capacity", design: 8579, nominal: 8568, want: 100},
		{name: "aged battery", design: 6000, nominal: 5500, want: 92},
		{name: "rounds to nearest", design: 6000, nominal: 5549, want: 92},
		{name: "no nominal capacity", design: 6000, want: 0},
		{name: "no design capacity", nominal: 5500, want: 0},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			s := BatterySnapshot{DesignCapacity: tt.design, NominalChargeCapacity: tt.nominal}
			if got := s.NominalHealth(); got != tt.want {
				t.Fatalf("NominalHealth() with %d of %d mAh = %d%%, want %d%%", tt.nominal, tt.design, got, tt.want)
			}
		})
	}
}

func TestBatterySnapshotRawChargePercent(t *testing.T) {
	tests := []struct {
		name     string
		raw, max int
		want     float64
	}{
		// 7583 of 8324 mAh is 91.1%, which macOS shows as 96%.
		{name: "raw capacities", raw: 7583, max: 8324, want: 7583.0 / 8324 * 100},
		{name: "full", raw: 8324, max: 8324, want: 100},
		// A stale full-charge capacity must not report more than full.
		{name: "clamped to 100", raw: 8400, max: 8324, want: 100},
		{name: "no raw capacity", max: 8324, want: 0},
		{name: "no full-charge capacity", raw: 7583, want: 0},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			s := BatterySnapshot{RawCurrentCapacity: tt.raw, MaxCapacity: tt.max}
			if got := s.RawChargePercent(); math.Abs(got-tt.want) > 1e-9 {
				t.Fatalf("RawChargePercent() with %d of %d mAh = %v%% of %v%%, want %v%%", tt.raw, tt.max, got, tt.want, tt.want)
			}
		})
	}
}
