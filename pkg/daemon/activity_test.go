package daemon

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/charlie0129/batt/pkg/lowpower"
)

func TestRecentEventsLimitAndOrdering(t *testing.T) {
	f := newFixture(t, firmwareLegacy)
	response := f.mustServe(http.MethodGet, "/events/recent", "", http.StatusOK)
	if got := strings.TrimSpace(response.Body.String()); got != "[]" {
		t.Fatalf("empty timeline = %q, want []", got)
	}
	for i := 0; i < activityCapacity+10; i++ {
		f.d.activity.record("system", fmt.Sprintf("Event %d", i), "")
	}
	for _, tc := range []struct {
		query string
		count int
	}{
		{"", 50},
		{"?limit=2", 2},
		{"?limit=200", 100},
	} {
		response := f.mustServe(http.MethodGet, "/events/recent"+tc.query, "", http.StatusOK)
		var events []ActivityEvent
		if err := json.Unmarshal(response.Body.Bytes(), &events); err != nil {
			t.Fatal(err)
		}
		if len(events) != tc.count {
			t.Fatalf("query %q returned %d events, want %d", tc.query, len(events), tc.count)
		}
		ids := make(map[string]bool)
		for i, event := range events {
			if want := fmt.Sprintf("Event %d", activityCapacity+9-i); event.Title != want {
				t.Fatalf("event %d = %q, want %q", i, event.Title, want)
			}
			if event.ID == "" || ids[event.ID] || event.Ts <= 0 {
				t.Fatalf("event identity or timestamp invalid: %+v", event)
			}
			ids[event.ID] = true
		}
	}
	f.mustServe(http.MethodGet, "/events/recent?limit=0", "", http.StatusBadRequest)
}

func TestRecentEventsRecordsOneTimeChargeLifecycle(t *testing.T) {
	f := newFixture(t, firmwareLegacy, withCharge(70))
	f.mustServe(http.MethodPut, "/limit", "75", http.StatusCreated)
	f.mustServe(http.MethodPost, "/charge-once/target", `{"target":88}`, http.StatusCreated)
	f.smc.setCharge(t, 88)
	if !f.d.completeChargeOnce() {
		t.Fatal("one-time charge did not complete at the custom target")
	}
	response := f.mustServe(http.MethodGet, "/events/recent", "", http.StatusOK)
	var events []ActivityEvent
	if err := json.Unmarshal(response.Body.Bytes(), &events); err != nil {
		t.Fatal(err)
	}
	if len(events) != 3 || events[0].Title != "One-time charge completed" ||
		events[1].Title != "One-time charge started" || events[2].Title != "Charge limit changed" {
		t.Fatalf("unexpected activity: %+v", events)
	}
}

type activityPMSet struct {
	lastWrite string
	backend   string
}

func (r *activityPMSet) Run(args ...string) ([]byte, error) {
	switch strings.Join(args, " ") {
	case "-g custom":
		return fmt.Appendf(nil, "Battery Power:\n%s 0\nAC Power:\n%s 0\n", r.backend, r.backend), nil
	case "-g":
		return fmt.Appendf(nil, "%s 0\n", r.backend), nil
	default:
		r.lastWrite = strings.Join(args, " ")
		return nil, nil
	}
}

func TestPowerModeRequest(t *testing.T) {
	f := newFixture(t, firmwareLegacy)
	runner := &activityPMSet{backend: "powermode"}
	f.d.lowPower = lowpower.NewWithRunner(runner)

	f.mustServe(http.MethodPut, "/low-power-mode", `{"mode":"high","scope":"ac"}`, http.StatusCreated)
	if runner.lastWrite != "-c powermode 2" {
		t.Fatalf("pmset write = %q, want -c powermode 2", runner.lastWrite)
	}
	f.mustServe(http.MethodPut, "/low-power-mode", `{"enabled":false}`, http.StatusCreated)
	if runner.lastWrite != "-a powermode 0" {
		t.Fatalf("legacy request wrote %q, want -a powermode 0", runner.lastWrite)
	}
	f.mustServe(http.MethodPut, "/low-power-mode", `{"mode":"high","enabled":true}`, http.StatusBadRequest)
	f.mustServe(http.MethodPut, "/low-power-mode", `{"mode":"unknown"}`, http.StatusBadRequest)

	runner = &activityPMSet{backend: "lowpowermode"}
	f.d.lowPower = lowpower.NewWithRunner(runner)
	f.mustServe(http.MethodPut, "/low-power-mode", `{"mode":"high"}`, http.StatusConflict)
	if runner.lastWrite != "" {
		t.Fatalf("high mode wrote %q on legacy backend", runner.lastWrite)
	}
}
