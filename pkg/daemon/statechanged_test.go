package daemon

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/events"
)

// mutationCase drives one mutation endpoint and names the state.changed reason
// it must announce.
type mutationCase struct {
	name    string
	fixture func(t *testing.T) *fixture
	method  string
	path    string
	body    string
	reason  string
}

// mutationCases covers every handler that changes persisted or live state.
func mutationCases() []mutationCase {
	return []mutationCase{
		{name: "limit", method: http.MethodPut, path: "/limit", body: "90", reason: stateChangedLimitUpdated},
		{name: "disable", method: http.MethodPut, path: "/disable", body: `"1h0m0s"`, reason: stateChangedDisableUpdated},
		{name: "lower limit delta", method: http.MethodPut, path: "/lower-limit-delta", body: "5", reason: stateChangedLowerLimitUpdated},
		{name: "prevent idle sleep", method: http.MethodPut, path: "/prevent-idle-sleep", body: "true", reason: stateChangedSleepConfig},
		{name: "disable charging pre sleep", method: http.MethodPut, path: "/disable-charging-pre-sleep", body: "true", reason: stateChangedSleepConfig},
		{name: "prevent system sleep", method: http.MethodPut, path: "/prevent-system-sleep", body: "true", reason: stateChangedSleepConfig},
		{
			name:   "prevent sleep on adapter disable",
			method: http.MethodPut, path: "/prevent-sleep-on-adapter-disable", body: "true",
			reason: stateChangedSleepConfig,
			fixture: func(t *testing.T) *fixture {
				return newFixture(t, firmwareLegacy, withCapabilities(compatibility.Capabilities{
					ChargingControl: true, ChargeControlMode: compatibility.ChargeControlLegacy,
					SleepHooks: true, AdapterControl: true,
				}))
			},
		},
		{name: "adapter", method: http.MethodPut, path: "/adapter", body: "false", reason: stateChangedAdapterUpdated},
		{name: "adapter disable", method: http.MethodPut, path: "/adapter/disable", body: `"1h0m0s"`, reason: stateChangedAdapterUpdated},
		{name: "magsafe led", method: http.MethodPut, path: "/magsafe-led", body: `"always-off"`, reason: stateChangedMagSafeUpdated},
		{name: "adapter mode", method: http.MethodPut, path: "/adapter-mode", body: "true", reason: stateChangedAdapterMode},
		{
			name:   "no-drain",
			method: http.MethodPut, path: "/no-drain", body: "true",
			reason:  stateChangedNoDrainUpdated,
			fixture: func(t *testing.T) *fixture { return newExactNativeFixture(t) },
		},
		{name: "charge once start", method: http.MethodPost, path: chargeOnceLimitPath, reason: stateChangedChargeOnceUpdated},
	}
}

func TestStateChangedIsPublishedByMutations(t *testing.T) {
	for _, tt := range mutationCases() {
		t.Run(tt.name, func(t *testing.T) {
			var f *fixture
			if tt.fixture != nil {
				f = tt.fixture(t)
			} else {
				f = newFixture(t, firmwareLegacy, withCharge(40), withCharging(false))
			}
			ch := f.d.hub.Subscribe()
			defer f.d.hub.Unsubscribe(ch)

			response := f.serve(tt.method, tt.path, tt.body)
			if response.Code != http.StatusCreated {
				t.Fatalf("%s %s = %d, want 201; body: %s", tt.method, tt.path, response.Code, response.Body.String())
			}
			if reason := recvStateChanged(t, ch); reason != tt.reason {
				t.Fatalf("state.changed reason = %q, want %q", reason, tt.reason)
			}
		})
	}
}

func TestStateChangedIsPublishedByChargeOnceCancel(t *testing.T) {
	conf := chargeOnceConf(70, 40)
	conf.SetChargeOnceTarget(70)
	f := newChargeOnceFixture(t, conf, 58, calibration.PhaseIdle)
	ch := f.d.hub.Subscribe()
	defer f.d.hub.Unsubscribe(ch)

	f.mustServe(http.MethodPost, chargeOnceCancelPath, "", http.StatusOK)
	if reason := recvStateChanged(t, ch); reason != stateChangedChargeOnceUpdated {
		t.Fatalf("state.changed reason = %q, want %q", reason, stateChangedChargeOnceUpdated)
	}
}

func TestStateChangedIsNotPublishedByRejectedMutations(t *testing.T) {
	// A rejected request changed nothing, so a client must not be told to
	// refresh.
	f := newFixture(t, firmwareLegacy)
	ch := f.d.hub.Subscribe()
	defer f.d.hub.Unsubscribe(ch)

	if response := f.put("/limit", "101"); response.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400", response.Code)
	}
	select {
	case ev := <-ch:
		t.Fatalf("a rejected mutation published %s: %+v", ev.Name, ev)
	case <-time.After(50 * time.Millisecond):
	}
}

func TestStateChangedReachesTheEventStream(t *testing.T) {
	// The end-to-end path: a PUT on one connection shows up as an SSE frame on
	// another, which is what a GUI actually relies on.
	f := newFixture(t, firmwareLegacy, withCharge(40), withCharging(false))

	ctx, cancel := context.WithCancel(context.Background())
	request := httptest.NewRequest(http.MethodGet, "/event", nil).WithContext(ctx)
	stream := &streamRecorder{header: http.Header{}}
	done := make(chan struct{})
	go func() {
		f.d.routes().ServeHTTP(stream, request)
		close(done)
	}()

	// The subscription is taken when the handler starts, so keep mutating until
	// the frame shows up rather than racing the goroutine's first line.
	deadline := time.Now().Add(2 * time.Second)
	for !strings.Contains(stream.String(), "event: "+events.StateChanged) {
		if time.Now().After(deadline) {
			break
		}
		if response := f.put("/limit", "90"); response.Code != http.StatusCreated {
			t.Fatalf("PUT /limit = %d; body: %s", response.Code, response.Body.String())
		}
		time.Sleep(10 * time.Millisecond)
	}

	cancel()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("the stream did not end with the request")
	}

	body := stream.String()
	if !strings.Contains(body, "event: "+events.StateChanged+"\ndata: {") {
		t.Fatalf("state.changed was not streamed: %q", body)
	}
	if !strings.Contains(body, `"reason":"`+stateChangedLimitUpdated+`"`) {
		t.Fatalf("streamed frame does not name the reason: %q", body)
	}
}
