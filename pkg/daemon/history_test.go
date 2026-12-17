package daemon

import (
	"testing"

	"github.com/charlie0129/batt/pkg/compatibility"
)

func TestNativeStatusDischargeThreshold(t *testing.T) {
	f := newExactNativeFixture(t)
	state := TelemetryState{UpperLimit: 80, Capabilities: f.caps(), ChargeControlMode: compatibility.ChargeControlNative}
	b := BatterySnapshot{ExternalConnected: true, Voltage: 16}
	for _, tc := range []struct {
		amps float64
		want string
	}{
		{0, "holding"},
		{-0.09, "holding"},
		{-0.124, "holding"},
		{-0.125, "sailing"}, // Exactly -2 W.
		{-2, "sailing"},
		{-0.09, "holding"},
	} {
		b.Amperage = tc.amps
		if got := f.d.statusMode(state, b, true); got != tc.want {
			t.Errorf("%g W: got %s, want %s", b.BatteryPower(), got, tc.want)
		}
	}
	state.ChargeControlMode = compatibility.ChargeControlAdapter
	if got := f.d.statusMode(state, b, true); got != "sailing" {
		t.Errorf("adapter mode: got %s, want sailing", got)
	}
}
