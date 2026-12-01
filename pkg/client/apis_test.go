package client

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
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/history"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/schedule"
	"github.com/charlie0129/batt/pkg/utils/ptr"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(request *http.Request) (*http.Response, error) {
	return f(request)
}

func TestDisableAdapterFor(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		if request.Method != http.MethodPut {
			t.Fatalf("method = %q, want PUT", request.Method)
		}
		if request.URL.Path != "/adapter/disable" {
			t.Fatalf("path = %q, want /adapter/disable", request.URL.Path)
		}
		body, err := io.ReadAll(request.Body)
		if err != nil {
			t.Fatal(err)
		}
		if got := string(body); got != `"2h0m0s"` {
			t.Fatalf("body = %q, want quoted duration", got)
		}
		return &http.Response{
			StatusCode: http.StatusCreated,
			Body:       io.NopCloser(strings.NewReader(`"ok"`)),
			Header:     make(http.Header),
		}, nil
	})}}

	if _, err := client.DisableAdapterFor(2 * time.Hour); err != nil {
		t.Fatal(err)
	}
}

func TestChargeOnceRequests(t *testing.T) {
	tests := []struct {
		name string
		path string
		call func(*Client) (string, error)
	}{
		{name: "to limit", path: "/charge-once/limit", call: (*Client).ChargeOnceToLimit},
		{name: "to full", path: "/charge-once/full", call: (*Client).ChargeOnceToFull},
		{name: "cancel", path: "/charge-once/cancel", call: (*Client).CancelChargeOnce},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
				if request.Method != http.MethodPost {
					t.Fatalf("method = %q, want POST", request.Method)
				}
				if request.URL.Path != tt.path {
					t.Fatalf("path = %q, want %q", request.URL.Path, tt.path)
				}
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader("ok")),
					Header:     make(http.Header),
				}, nil
			})}}

			if _, err := tt.call(client); err != nil {
				t.Fatal(err)
			}
		})
	}
}

func TestGetCompatibility(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		if request.URL.Path != "/compatibility" {
			t.Fatalf("path = %q", request.URL.Path)
		}
		return &http.Response{
			StatusCode: http.StatusOK,
			Body: io.NopCloser(strings.NewReader(`{
                "chargingControl": true,
                "chargeControlMode": "firmware",
                "sleepHooks": false,
                "magSafeLED": false,
                "adapterControl": false,
                "calibration": false
            }`)),
			Header: make(http.Header),
		}, nil
	})}}

	got, err := client.GetCompatibility()
	if err != nil {
		t.Fatal(err)
	}
	if !got.ChargingControl || got.ChargeControlMode != compatibility.ChargeControlFirmware || got.SleepHooks || got.MagSafeLED || got.AdapterControl || got.Calibration {
		t.Fatalf("unexpected compatibility: %+v", got)
	}
}

func TestSetPreventSleepOnAdapterDisable(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(request *http.Request) (*http.Response, error) {
		if request.Method != http.MethodPut {
			t.Fatalf("method = %q, want PUT", request.Method)
		}
		if request.URL.Path != "/prevent-sleep-on-adapter-disable" {
			t.Fatalf("path = %q, want /prevent-sleep-on-adapter-disable", request.URL.Path)
		}
		body, err := io.ReadAll(request.Body)
		if err != nil {
			t.Fatal(err)
		}
		if got := string(body); got != "true" {
			t.Fatalf("body = %q, want true", got)
		}
		return &http.Response{
			StatusCode: http.StatusCreated,
			Body:       io.NopCloser(strings.NewReader(`"ok"`)),
			Header:     make(http.Header),
		}, nil
	})}}

	if _, err := client.SetPreventSleepOnAdapterDisable(true); err != nil {
		t.Fatal(err)
	}
}

// unixServer starts an HTTP server on a unix socket in a temporary directory
// and returns an API client that talks to it.
func unixServer(t *testing.T, handler http.HandlerFunc) *Client {
	t.Helper()
	dir, err := os.MkdirTemp("/tmp", "batt-client-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(dir) })

	socket := filepath.Join(dir, "daemon.sock")
	listener, err := net.Listen("unix", socket)
	if err != nil {
		t.Fatal(err)
	}
	server := &http.Server{Handler: handler}
	go func() { _ = server.Serve(listener) }()
	t.Cleanup(func() { _ = server.Close() })

	return NewClient(socket)
}

// recordedRequest is one request the fake daemon received.
type recordedRequest struct {
	Method string
	Path   string
	Query  string
	Body   string
}

// recordingServer answers every request with response and records the request.
func recordingServer(t *testing.T, status int, response any, record *recordedRequest) *Client {
	t.Helper()
	return unixServer(t, func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			t.Error(err)
		}
		*record = recordedRequest{Method: r.Method, Path: r.URL.Path, Query: r.URL.RawQuery, Body: string(body)}
		payload, err := json.Marshal(response)
		if err != nil {
			t.Error(err)
			return
		}
		w.WriteHeader(status)
		if _, err := w.Write(payload); err != nil {
			t.Error(err)
		}
	})
}

func decodeBody[T any](t *testing.T, body string) T {
	t.Helper()
	var out T
	if err := json.Unmarshal([]byte(body), &out); err != nil {
		t.Fatalf("failed to decode %q: %v", body, err)
	}
	return out
}

func TestDeleteHelperSendsDelete(t *testing.T) {
	var got recordedRequest
	client := recordingServer(t, http.StatusOK, "ok", &got)

	body, err := client.Delete("/schedules/abc")
	if err != nil {
		t.Fatal(err)
	}
	if body != `"ok"` {
		t.Fatalf("body = %q, want %q", body, `"ok"`)
	}
	if got.Method != http.MethodDelete {
		t.Fatalf("method = %q, want DELETE", got.Method)
	}
	if got.Path != "/schedules/abc" {
		t.Fatalf("path = %q, want /schedules/abc", got.Path)
	}
	if got.Body != "" {
		t.Fatalf("DELETE carried body %q, want empty", got.Body)
	}
}

func TestSendUnknownMethod(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(*http.Request) (*http.Response, error) {
		t.Fatal("an unknown method reached the transport")
		return nil, nil
	})}}

	if _, err := client.Send("PATCH", "/limit", ""); err == nil {
		t.Fatal("Send accepted an unknown method")
	}
}

func TestSetHeatProtection(t *testing.T) {
	tests := []struct {
		name                string
		enabled             bool
		threshold, hystere  *float64
		wantThreshold       bool
		wantThresholdValue  float64
		wantHysteresis      bool
		wantHysteresisValue float64
	}{
		{
			name: "enable with threshold and hysteresis", enabled: true,
			threshold: ptr.To(38.5), hystere: ptr.To(2.5),
			wantThreshold: true, wantThresholdValue: 38.5, wantHysteresis: true, wantHysteresisValue: 2.5,
		},
		{name: "enable keeping configured values", enabled: true},
		{name: "disable", enabled: false},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var got recordedRequest
			client := recordingServer(t, http.StatusCreated, "ok", &got)

			if _, err := client.SetHeatProtection(tt.enabled, tt.threshold, tt.hystere); err != nil {
				t.Fatal(err)
			}
			if got.Method != http.MethodPut || got.Path != "/heat-protection" {
				t.Fatalf("request = %s %s, want PUT /heat-protection", got.Method, got.Path)
			}
			req := decodeBody[HeatProtectionRequest](t, got.Body)
			if req.Enabled != tt.enabled {
				t.Fatalf("enabled = %t, want %t", req.Enabled, tt.enabled)
			}
			if (req.ThresholdC != nil) != tt.wantThreshold {
				t.Fatalf("threshold present = %t, want %t", req.ThresholdC != nil, tt.wantThreshold)
			}
			if req.ThresholdC != nil && *req.ThresholdC != tt.wantThresholdValue {
				t.Fatalf("threshold = %v, want %v", *req.ThresholdC, tt.wantThresholdValue)
			}
			if (req.HysteresisC != nil) != tt.wantHysteresis {
				t.Fatalf("hysteresis present = %t, want %t", req.HysteresisC != nil, tt.wantHysteresis)
			}
			if req.HysteresisC != nil && *req.HysteresisC != tt.wantHysteresisValue {
				t.Fatalf("hysteresis = %v, want %v", *req.HysteresisC, tt.wantHysteresisValue)
			}
		})
	}
}

func TestSetAutoDischarge(t *testing.T) {
	tests := []struct {
		name      string
		enabled   bool
		min       *int
		wantMin   bool
		wantValue int
	}{
		{name: "enable with battery floor", enabled: true, min: ptr.To(20), wantMin: true, wantValue: 20},
		{name: "enable keeping the configured floor", enabled: true},
		{name: "disable", enabled: false},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var got recordedRequest
			client := recordingServer(t, http.StatusCreated, "ok", &got)

			if _, err := client.SetAutoDischarge(tt.enabled, tt.min); err != nil {
				t.Fatal(err)
			}
			if got.Method != http.MethodPut || got.Path != "/auto-discharge" {
				t.Fatalf("request = %s %s, want PUT /auto-discharge", got.Method, got.Path)
			}
			req := decodeBody[AutoDischargeRequest](t, got.Body)
			if req.Enabled != tt.enabled {
				t.Fatalf("enabled = %t, want %t", req.Enabled, tt.enabled)
			}
			if (req.MinBattery != nil) != tt.wantMin {
				t.Fatalf("minBattery present = %t, want %t", req.MinBattery != nil, tt.wantMin)
			}
			if req.MinBattery != nil && *req.MinBattery != tt.wantValue {
				t.Fatalf("minBattery = %d, want %d", *req.MinBattery, tt.wantValue)
			}
		})
	}
}

func TestSetMagSafeLEDSleepOff(t *testing.T) {
	for _, enabled := range []bool{true, false} {
		t.Run(fmt.Sprintf("%t", enabled), func(t *testing.T) {
			var got recordedRequest
			client := recordingServer(t, http.StatusCreated, "ok", &got)

			if _, err := client.SetMagSafeLEDSleepOff(enabled); err != nil {
				t.Fatal(err)
			}
			if got.Method != http.MethodPut || got.Path != "/magsafe-led/sleep-off" {
				t.Fatalf("request = %s %s, want PUT /magsafe-led/sleep-off", got.Method, got.Path)
			}
			if decoded := decodeBody[bool](t, got.Body); decoded != enabled {
				t.Fatalf("body = %t, want %t", decoded, enabled)
			}
		})
	}
}

func TestGetLowPowerMode(t *testing.T) {
	want := lowpower.Status{
		Supported:     true,
		BackendKey:    "powermode",
		BatteryActive: true,
		ACActive:      false,
		Active:        true,
	}
	var got recordedRequest
	client := recordingServer(t, http.StatusOK, want, &got)

	status, err := client.GetLowPowerMode()
	if err != nil {
		t.Fatal(err)
	}
	if got.Method != http.MethodGet || got.Path != "/low-power-mode" {
		t.Fatalf("request = %s %s, want GET /low-power-mode", got.Method, got.Path)
	}
	if *status != want {
		t.Fatalf("status = %+v, want %+v", *status, want)
	}
}

func TestSetLowPowerMode(t *testing.T) {
	tests := []struct {
		name  string
		scope lowpower.Scope
		want  lowpower.Scope
	}{
		{name: "all", scope: lowpower.ScopeAll, want: lowpower.ScopeAll},
		{name: "battery", scope: lowpower.ScopeBattery, want: lowpower.ScopeBattery},
		{name: "ac", scope: lowpower.ScopeAC, want: lowpower.ScopeAC},
		{name: "empty defaults to all", scope: "", want: lowpower.ScopeAll},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var got recordedRequest
			client := recordingServer(t, http.StatusCreated, "ok", &got)

			if _, err := client.SetLowPowerMode(tt.scope, true); err != nil {
				t.Fatal(err)
			}
			if got.Method != http.MethodPut || got.Path != "/low-power-mode" {
				t.Fatalf("request = %s %s, want PUT /low-power-mode", got.Method, got.Path)
			}
			req := decodeBody[LowPowerModeRequest](t, got.Body)
			if req.Scope != tt.want || !req.Enabled {
				t.Fatalf("request body = %+v, want scope %q enabled", req, tt.want)
			}
		})
	}
}

func TestSetLowPowerModeAuto(t *testing.T) {
	var got recordedRequest
	client := recordingServer(t, http.StatusCreated, "ok", &got)

	if _, err := client.SetLowPowerModeAuto(ptr.To(true), nil); err != nil {
		t.Fatal(err)
	}
	if got.Method != http.MethodPut || got.Path != "/low-power-mode/auto" {
		t.Fatalf("request = %s %s, want PUT /low-power-mode/auto", got.Method, got.Path)
	}
	req := decodeBody[LowPowerModeAutoRequest](t, got.Body)
	if req.OnDischarge == nil || !*req.OnDischarge {
		t.Fatalf("onDischarge = %v, want true", req.OnDischarge)
	}
	if req.OnBattery != nil {
		t.Fatalf("onBattery = %v, want omitted", *req.OnBattery)
	}
}

func TestGetHistory(t *testing.T) {
	want := history.QueryResult{
		Range:   history.Range24h,
		From:    1000,
		To:      2000,
		Samples: []history.Sample{{Timestamp: 1000, Charge: 80, TemperatureC: 31, State: "holding"}},
		Summary: history.Summary{Count: 1, MinCharge: 80, MaxCharge: 80, AvgTempC: 31},
	}

	tests := []struct {
		name        string
		rangeSpec   string
		maxPoints   int
		wantQuery   string
		wantNoQuery bool
	}{
		{name: "explicit range and points", rangeSpec: "7d", maxPoints: 120, wantQuery: "maxPoints=120&range=7d"},
		{name: "empty range and no points", rangeSpec: "", maxPoints: 0, wantNoQuery: true},
		{name: "negative points are omitted", rangeSpec: history.Range1h, maxPoints: -1, wantQuery: "range=1h"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var got recordedRequest
			client := recordingServer(t, http.StatusOK, want, &got)

			result, err := client.GetHistory(tt.rangeSpec, tt.maxPoints)
			if err != nil {
				t.Fatal(err)
			}
			if got.Method != http.MethodGet || got.Path != "/history" {
				t.Fatalf("request = %s %s, want GET /history", got.Method, got.Path)
			}
			if tt.wantNoQuery && got.Query != "" {
				t.Fatalf("query = %q, want none", got.Query)
			}
			if tt.wantQuery != "" && got.Query != tt.wantQuery {
				t.Fatalf("query = %q, want %q", got.Query, tt.wantQuery)
			}
			if result.Range != want.Range || len(result.Samples) != 1 || result.Samples[0].Charge != 80 || result.Summary.Count != 1 {
				t.Fatalf("result = %+v, want %+v", *result, want)
			}
		})
	}
}

func TestListSchedules(t *testing.T) {
	want := []schedule.Rule{
		{ID: "morning", Name: "Morning limit", Cron: "0 8 * * *", Action: schedule.ActionSetLimit, TargetLimit: ptr.To(85)},
		{ID: "night", Name: "Night mode", Cron: "0 20 * * *", Action: schedule.ActionLowPowerMode, LowPowerEnabled: ptr.To(true)},
	}
	var got recordedRequest
	client := recordingServer(t, http.StatusOK, want, &got)

	rules, err := client.ListSchedules()
	if err != nil {
		t.Fatal(err)
	}
	if got.Method != http.MethodGet || got.Path != "/schedules" {
		t.Fatalf("request = %s %s, want GET /schedules", got.Method, got.Path)
	}
	if len(rules) != 2 || rules[0].ID != "morning" || rules[1].Action != schedule.ActionLowPowerMode {
		t.Fatalf("rules = %+v, want %+v", rules, want)
	}
}

func TestUpsertSchedule(t *testing.T) {
	saved := schedule.Rule{ID: "morning", Name: "Morning limit", Cron: "0 8 * * *", Action: schedule.ActionSetLimit, TargetLimit: ptr.To(85)}
	tests := []struct {
		name       string
		rule       schedule.Rule
		wantMethod string
		wantPath   string
	}{
		{
			name:       "create assigns via POST",
			rule:       schedule.Rule{Name: "Morning limit", Cron: "0 8 * * *", Action: schedule.ActionSetLimit, TargetLimit: ptr.To(85)},
			wantMethod: http.MethodPost,
			wantPath:   "/schedules",
		},
		{
			name:       "update uses PUT with the rule id",
			rule:       schedule.Rule{ID: "morning", Name: "Morning limit", Cron: "0 8 * * *", Action: schedule.ActionSetLimit, TargetLimit: ptr.To(85)},
			wantMethod: http.MethodPut,
			wantPath:   "/schedules/morning",
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var got recordedRequest
			client := recordingServer(t, http.StatusCreated, saved, &got)

			result, err := client.UpsertSchedule(tt.rule)
			if err != nil {
				t.Fatal(err)
			}
			if got.Method != tt.wantMethod || got.Path != tt.wantPath {
				t.Fatalf("request = %s %s, want %s %s", got.Method, got.Path, tt.wantMethod, tt.wantPath)
			}
			sent := decodeBody[schedule.Rule](t, got.Body)
			if sent.Name != tt.rule.Name || sent.Cron != tt.rule.Cron || sent.Action != tt.rule.Action {
				t.Fatalf("sent rule = %+v, want %+v", sent, tt.rule)
			}
			if result.ID != "morning" || *result.TargetLimit != 85 {
				t.Fatalf("saved rule = %+v, want %+v", *result, saved)
			}
		})
	}
}

func TestDeleteSchedule(t *testing.T) {
	var got recordedRequest
	client := recordingServer(t, http.StatusOK, "ok", &got)

	if err := client.DeleteSchedule("night"); err != nil {
		t.Fatal(err)
	}
	if got.Method != http.MethodDelete || got.Path != "/schedules/night" {
		t.Fatalf("request = %s %s, want DELETE /schedules/night", got.Method, got.Path)
	}
}

func TestSetScheduleEnabled(t *testing.T) {
	saved := schedule.Rule{ID: "night", Name: "Night mode", Cron: "0 20 * * *", Action: schedule.ActionLowPowerMode, LowPowerEnabled: ptr.To(true)}
	for _, enabled := range []bool{true, false} {
		t.Run(fmt.Sprintf("%t", enabled), func(t *testing.T) {
			var got recordedRequest
			client := recordingServer(t, http.StatusOK, saved, &got)

			result, err := client.SetScheduleEnabled("night", enabled)
			if err != nil {
				t.Fatal(err)
			}
			if got.Method != http.MethodPut || got.Path != "/schedules/night/enabled" {
				t.Fatalf("request = %s %s, want PUT /schedules/night/enabled", got.Method, got.Path)
			}
			if decoded := decodeBody[bool](t, got.Body); decoded != enabled {
				t.Fatalf("body = %t, want %t", decoded, enabled)
			}
			if result.ID != "night" {
				t.Fatalf("saved rule = %+v, want id night", *result)
			}
		})
	}
}

func TestNewPhaseTwoMethodsReportDaemonErrors(t *testing.T) {
	client := unixServer(t, func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusBadRequest)
		_, _ = w.Write([]byte(`"invalid"`))
	})

	if _, err := client.SetHeatProtection(true, nil, nil); err == nil {
		t.Error("SetHeatProtection ignored the daemon error")
	}
	if _, err := client.SetAutoDischarge(true, nil); err == nil {
		t.Error("SetAutoDischarge ignored the daemon error")
	}
	if _, err := client.SetMagSafeLEDSleepOff(true); err == nil {
		t.Error("SetMagSafeLEDSleepOff ignored the daemon error")
	}
	if _, err := client.GetLowPowerMode(); err == nil {
		t.Error("GetLowPowerMode ignored the daemon error")
	}
	if _, err := client.SetLowPowerMode(lowpower.ScopeAll, true); err == nil {
		t.Error("SetLowPowerMode ignored the daemon error")
	}
	if _, err := client.SetLowPowerModeAuto(nil, nil); err == nil {
		t.Error("SetLowPowerModeAuto ignored the daemon error")
	}
	if _, err := client.GetHistory("24h", 360); err == nil {
		t.Error("GetHistory ignored the daemon error")
	}
	if _, err := client.ListSchedules(); err == nil {
		t.Error("ListSchedules ignored the daemon error")
	}
	if _, err := client.UpsertSchedule(schedule.Rule{}); err == nil {
		t.Error("UpsertSchedule ignored the daemon error")
	}
	if err := client.DeleteSchedule("x"); err == nil {
		t.Error("DeleteSchedule ignored the daemon error")
	}
	if _, err := client.SetScheduleEnabled("x", true); err == nil {
		t.Error("SetScheduleEnabled ignored the daemon error")
	}
}

func TestPhaseTwoMethodsMapNotFoundToErrNotFound(t *testing.T) {
	client := unixServer(t, func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNotFound)
	})

	// An older daemon does not know these routes, and callers rely on
	// errors.Is to say so.
	if _, err := client.GetHistory("24h", 10); !errors.Is(err, ErrNotFound) {
		t.Errorf("GetHistory error = %v, want ErrNotFound", err)
	}
	if _, err := client.ListSchedules(); !errors.Is(err, ErrNotFound) {
		t.Errorf("ListSchedules error = %v, want ErrNotFound", err)
	}
	if err := client.DeleteSchedule("x"); !errors.Is(err, ErrNotFound) {
		t.Errorf("DeleteSchedule error = %v, want ErrNotFound", err)
	}
	if _, err := client.SetScheduleEnabled("x", true); !errors.Is(err, ErrNotFound) {
		t.Errorf("SetScheduleEnabled error = %v, want ErrNotFound", err)
	}
}

func TestRecentEvents(t *testing.T) {
	client := &Client{httpClient: &http.Client{Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if r.Method != http.MethodGet || r.URL.RequestURI() != "/events/recent?limit=2" {
			t.Fatalf("unexpected recent events request: %s %s", r.Method, r.URL.RequestURI())
		}
		return &http.Response{
			StatusCode: http.StatusOK,
			Body: io.NopCloser(strings.NewReader(
				`[{"id":"first","ts":1700000000,"category":"top_up","title":"One-time charge started","detail":"92%"}]`)),
		}, nil
	})}}

	events, err := client.GetRecentEvents(2)
	if err != nil {
		t.Fatal(err)
	}
	want := ActivityEvent{ID: "first", Ts: 1700000000, Category: "top_up", Title: "One-time charge started", Detail: "92%"}
	if len(events) != 1 || events[0] != want {
		t.Fatalf("events = %+v, want %+v", events, want)
	}
}
