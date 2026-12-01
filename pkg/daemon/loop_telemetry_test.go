package daemon

import (
	"errors"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/events"
)

// drainStateChanged returns the reasons of every state.changed event waiting
// on ch, leaving other events behind.
func drainStateChanged(t *testing.T, ch chan events.Event) []string {
	t.Helper()
	var reasons []string
	for {
		select {
		case ev := <-ch:
			if ev.Name != events.StateChanged {
				continue
			}
			payload, err := events.DecodeAs[events.StateChangedEvent](ev)
			if err != nil {
				t.Fatal(err)
			}
			if payload.Ts == 0 {
				t.Fatalf("state.changed event has no timestamp: %+v", payload)
			}
			reasons = append(reasons, payload.Reason)
		default:
			return reasons
		}
	}
}

// pass runs one maintenance pass and returns how many times the pass read the
// battery charge, which is one read per pass.
func pass(t *testing.T, f *fixture) int {
	t.Helper()
	before := f.smc.callCount("GetBatteryCharge")
	if !f.d.maintainLoopForced() {
		t.Fatal("maintenance pass failed")
	}
	return f.smc.callCount("GetBatteryCharge") - before
}

// settleLiveTelemetry runs the first pass, which only takes the baseline, and
// fails if it announced anything.
func settleLiveTelemetry(t *testing.T, f *fixture, ch chan events.Event) {
	t.Helper()
	pass(t, f)
	if reasons := drainStateChanged(t, ch); len(reasons) != 0 {
		t.Fatalf("the baseline pass published %v, want nothing", reasons)
	}
}

func TestMaintainLoopPublishesTelemetryOnlyWhenALiveValueChanges(t *testing.T) {
	tests := []struct {
		name   string
		fw     firmware
		opts   []fixtureOption
		change func(t *testing.T, f *fixture)
	}{
		{
			name: "battery charge",
			fw:   firmwareLegacy,
			change: func(t *testing.T, f *fixture) {
				f.smc.setCharge(t, 49)
			},
		},
		{
			name: "plugged in",
			fw:   firmwareLegacy,
			change: func(t *testing.T, f *fixture) {
				f.smc.setPluggedIn(t, false)
			},
		},
		{
			// Charging starts because the battery fell below the lower limit.
			// The daemon's own action is a live state change all the same.
			name: "charging",
			fw:   firmwareLegacy,
			change: func(t *testing.T, f *fixture) {
				f.smc.setCharge(t, 49)
				f.smc.setCharging(t, false)
			},
		},
		{
			name: "adapter enabled",
			fw:   firmwareLegacy,
			change: func(t *testing.T, f *fixture) {
				f.smc.setAdapter(t, false)
			},
		},
		{
			name: "firmware charge limit",
			fw:   firmwareManaged,
			change: func(t *testing.T, f *fixture) {
				f.smc.setCharge(t, 49)
			},
		},
		{
			name: "native charge limit",
			fw:   firmwareGated,
			opts: []fixtureOption{withNative(sliderNative(80, 100))},
			change: func(t *testing.T, f *fixture) {
				f.smc.setCharge(t, 49)
			},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			f := newFixture(t, tt.fw, tt.opts...)
			f.mem.SetUpperLimit(80)
			f.mem.SetLowerLimit(55)
			ch := f.d.hub.Subscribe()
			defer f.d.hub.Unsubscribe(ch)

			settleLiveTelemetry(t, f, ch)

			// An unchanged pass must stay silent: this is the 10s tick that
			// used to wake every client.
			pass(t, f)
			if reasons := drainStateChanged(t, ch); len(reasons) != 0 {
				t.Fatalf("an unchanged pass published %v, want nothing", reasons)
			}

			tt.change(t, f)
			pass(t, f)
			if reasons := drainStateChanged(t, ch); len(reasons) != 1 || reasons[0] != stateChangedTelemetryUpdated {
				t.Fatalf("the changed pass published %v, want one %s event", reasons, stateChangedTelemetryUpdated)
			}
		})
	}
}

func TestMaintainLoopDoesNotSpamTelemetryWhileQuiet(t *testing.T) {
	// Many consecutive passes with nothing happening mean many opportunities
	// to mispublish. Not one event may come out of them.
	f := newFixture(t, firmwareLegacy, withCharge(70), withCharging(false))
	f.mem.SetUpperLimit(80)
	f.mem.SetLowerLimit(60)
	ch := f.d.hub.Subscribe()
	defer f.d.hub.Unsubscribe(ch)

	settleLiveTelemetry(t, f, ch)
	for i := 0; i < 20; i++ {
		pass(t, f)
	}
	if reasons := drainStateChanged(t, ch); len(reasons) != 0 {
		t.Fatalf("%d quiet passes published %v, want nothing", 20, reasons)
	}
}

func TestMaintainLoopPublishesOncePerChangedPass(t *testing.T) {
	// Two values change in one pass, which is one event: a client refreshes
	// once, not once per field.
	f := newFixture(t, firmwareLegacy, withCharge(70), withCharging(false))
	f.mem.SetUpperLimit(80)
	f.mem.SetLowerLimit(60)
	ch := f.d.hub.Subscribe()
	defer f.d.hub.Unsubscribe(ch)

	settleLiveTelemetry(t, f, ch)

	f.smc.setCharge(t, 65)
	f.smc.setPluggedIn(t, false)
	pass(t, f)
	if reasons := drainStateChanged(t, ch); len(reasons) != 1 {
		t.Fatalf("the pass published %v, want exactly one event", reasons)
	}
}

func TestMaintainLoopTracksEachLiveChangeOnce(t *testing.T) {
	// A value that moves twice produces two events, and a value that moves
	// back to where it was is a change again.
	f := newFixture(t, firmwareLegacy, withCharge(70), withCharging(false))
	f.mem.SetUpperLimit(80)
	f.mem.SetLowerLimit(60)
	ch := f.d.hub.Subscribe()
	defer f.d.hub.Unsubscribe(ch)

	settleLiveTelemetry(t, f, ch)

	for i, charge := range []int{71, 72, 70} {
		f.smc.setCharge(t, charge)
		pass(t, f)
		reasons := drainStateChanged(t, ch)
		if len(reasons) != 1 || reasons[0] != stateChangedTelemetryUpdated {
			t.Fatalf("charge change %d published %v, want one event", i, reasons)
		}
	}
}

func TestMaintainLoopIgnoresLiveValuesItCannotRead(t *testing.T) {
	// An unreadable key is unknown, not a change: retrying it every pass must
	// not turn a broken sensor into an event storm. Once the key can be read,
	// the fresh value is a change.
	f := newFixture(t, firmwareLegacy, withCharge(70), withCharging(false))
	f.mem.SetUpperLimit(80)
	f.mem.SetLowerLimit(60)
	ch := f.d.hub.Subscribe()
	defer f.d.hub.Unsubscribe(ch)

	settleLiveTelemetry(t, f, ch)

	// A read failure makes the pass itself fail; only the events matter here.
	f.smc.fail("GetBatteryCharge", errors.New("smc read failed"))
	for i := 0; i < 5; i++ {
		f.d.maintainLoopInner(true)
	}
	if reasons := drainStateChanged(t, ch); len(reasons) != 0 {
		t.Fatalf("repeated unreadable reads published %v, want nothing", reasons)
	}

	f.smc.fail("GetBatteryCharge", nil)
	f.smc.setCharge(t, 69)
	pass(t, f)
	if reasons := drainStateChanged(t, ch); len(reasons) != 1 || reasons[0] != stateChangedTelemetryUpdated {
		t.Fatalf("a readable value after a broken sensor published %v, want one event", reasons)
	}
}

func TestMaintainLoopTelemetryIsRaceFree(t *testing.T) {
	// The fanout is concurrent by design; run real passes while a subscriber
	// is being added and removed.
	f := newFixture(t, firmwareLegacy, withCharge(70), withCharging(false))
	f.mem.SetUpperLimit(80)
	f.mem.SetLowerLimit(60)

	done := make(chan struct{})
	go func() {
		for i := 0; i < 30; i++ {
			ch := f.d.hub.Subscribe()
			f.d.hub.Unsubscribe(ch)
		}
		close(done)
	}()

	for i := 0; i < 30; i++ {
		f.smc.setCharge(t, 60+(i%5))
		f.d.maintainLoopInner(true)
	}
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the subscriber churn did not finish")
	}
}
