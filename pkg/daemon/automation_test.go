package daemon

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/events"
	"github.com/charlie0129/batt/pkg/history"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/schedule"
	"github.com/charlie0129/batt/pkg/smc"
	"github.com/charlie0129/batt/pkg/utils/ptr"
)

func TestHeatProtectionHysteresisAndTopUp(t *testing.T) {
	f := newFixture(t, firmwareLegacy, withFileConfig())
	f.mustServe(http.MethodPost, "/charge-once/full", "", http.StatusCreated)
	ch := f.d.hub.Subscribe()
	t.Cleanup(func() { f.d.hub.Unsubscribe(ch) })

	setTemp := func(temp float64) {
		f.battery.mu.Lock()
		defer f.battery.mu.Unlock()
		f.battery.snapshot.TemperatureC = temp
	}
	assertEvent := func(active bool, temp float64) {
		t.Helper()
		ev, err := events.DecodeAs[events.HeatProtectionEvent](recvNamedEvent(t, ch, events.HeatProtectionChanged))
		if err != nil || ev.Active != active || ev.TemperatureC != temp || ev.ThresholdC != 35 || ev.Ts == 0 {
			t.Fatalf("heat event = %+v, %v", ev, err)
		}
		if reason := recvStateChanged(t, ch); reason != "heat_protection.updated" {
			t.Fatalf("heat state event = %q", reason)
		}
	}
	assertState := func(active bool, mode string) {
		t.Helper()
		state := f.d.telemetryState()
		if state.HeatProtectionActive != active || state.StatusMode != mode || f.smc.chargingEnabled(t) == active ||
			!f.smc.adapterEnabled(t) || f.file.ChargeOnceTarget() != 100 {
			t.Fatalf("unexpected heat/top-up state: %+v", state)
		}
	}

	setTemp(35)
	f.mustServe(http.MethodPut, "/heat-protection", `{"enabled":true}`, http.StatusCreated)
	assertEvent(true, 35)
	assertState(true, "heat_protection")
	setTemp(33)
	f.d.maintainLoopForced()
	assertState(true, "heat_protection")
	setTemp(0)
	f.d.maintainLoopForced()
	assertState(true, "heat_protection")
	setTemp(32)
	f.d.maintainLoopForced()
	assertEvent(false, 32)
	assertState(false, "top_up")
	setTemp(38)
	f.d.maintainLoopForced()
	assertEvent(true, 38)
	f.mustServe(http.MethodPut, "/heat-protection", `{"enabled":false}`, http.StatusCreated)
	assertEvent(false, 38)
	assertState(false, "top_up")
	if f.reloadFile().HeatProtectionEnabled() {
		t.Fatal("disabling protection was not persisted")
	}
}

func TestHeatProtectionReachesSSE(t *testing.T) {
	f := newFixture(t, firmwareLegacy)
	f.battery.snapshot.TemperatureC = 36

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	req := httptest.NewRequest(http.MethodGet, "/event", nil).WithContext(ctx)
	stream := &streamRecorder{header: http.Header{}}
	done := make(chan struct{})
	go func() {
		defer close(done)
		f.d.routes().ServeHTTP(stream, req)
	}()
	waitUntil := func(fragment string) {
		t.Helper()
		for !strings.Contains(stream.String(), fragment) {
			select {
			case <-ctx.Done():
				t.Fatalf("SSE stream did not send %q: %s", fragment, stream.String())
			case <-time.After(5 * time.Millisecond):
			}
		}
	}
	waitUntil(":ok")
	f.mustServe(http.MethodPut, "/heat-protection", `{"enabled":true}`, http.StatusCreated)
	waitUntil("event: heat_protection.changed\ndata: {\"active\":true,\"temperatureC\":36")
	cancel()
	<-done
}

func TestManagedHeatProtectionPreservesWallPower(t *testing.T) {
	f := newFixture(t, firmwareManaged)
	f.mustServe(http.MethodPost, "/charge-once/full", "", http.StatusCreated)
	f.battery.snapshot.TemperatureC = 40
	f.mustServe(http.MethodPut, "/heat-protection", `{"enabled":true}`, http.StatusCreated)
	limit, err := f.smc.GetFirmwareChargeLimit()
	if err != nil || !limit.Active || limit.Upper != 80 || !f.smc.adapterEnabled(t) {
		t.Fatalf("managed fallback failed to defer top-up with wall power connected: %+v %v", limit, err)
	}
}

func TestAutomaticDischargeRestoresWallPower(t *testing.T) {
	for _, tt := range []struct {
		name   string
		finish func(*fixture)
	}{
		{"upper limit", func(f *fixture) {
			f.smc.setCharge(f.t, 80)
			f.d.loopOnce(time.Now())
		}},
		{"battery floor", func(f *fixture) {
			f.smc.setCharge(f.t, 15)
			f.d.loopOnce(time.Now())
		}},
		{"raised limit", func(f *fixture) {
			f.mustServe(http.MethodPut, "/limit", "85", http.StatusCreated)
		}},
		{"unavailable charge reading", func(f *fixture) {
			f.smc.fail("GetBatteryCharge", errors.New("battery sensor unavailable"))
			f.d.loopOnce(time.Now())
		}},
		{"disabled", func(f *fixture) {
			f.mustServe(http.MethodPut, "/auto-discharge", `{"enabled":false}`, http.StatusCreated)
		}},
		{"top-up", func(f *fixture) {
			f.mustServe(http.MethodPost, "/charge-once/full", "", http.StatusCreated)
		}},
		{"shutdown", func(f *fixture) {
			if err := f.d.shutdown(); err != nil {
				f.t.Fatal(err)
			}
		}},
	} {
		t.Run(tt.name, func(t *testing.T) {
			f := newFixture(t, firmwareLegacy, withCharge(90))
			f.conf.SetPreventSleepOnAdapterDisable(true)
			f.mustServe(http.MethodPut, "/auto-discharge", `{"enabled":true,"minBattery":15}`, http.StatusCreated)
			if f.smc.adapterEnabled(t) || !f.holdsSleep(sleepHoldAdapter) || f.d.telemetryState().StatusMode != "auto_discharging" {
				t.Fatal("automatic discharge did not cut wall power and take a sleep hold")
			}
			tt.finish(f)
			if !f.smc.adapterEnabled(t) || f.holdsSleep(sleepHoldAdapter) || f.d.autoDischargeActive {
				t.Fatal("automatic discharge did not restore wall power and release the sleep hold")
			}
		})
	}
}

func TestAutomaticDischargeDoesNotTakeOverManualOrCalibration(t *testing.T) {
	t.Run("manual handoff", func(t *testing.T) {
		f := newFixture(t, firmwareLegacy, withCharge(90))
		f.mustServe(http.MethodPut, "/auto-discharge", `{"enabled":true}`, http.StatusCreated)
		f.mustServe(http.MethodPut, "/adapter", "false", http.StatusCreated)
		f.smc.setCharge(t, 10)
		f.d.loopOnce(time.Now())
		if f.smc.adapterEnabled(t) || f.d.autoDischargeActive {
			t.Fatal("automatic discharge interfered with manual adapter control")
		}
	})
	t.Run("calibration handoff", func(t *testing.T) {
		f := newFixture(t, firmwareLegacy, withCharge(90))
		f.mustServe(http.MethodPut, "/auto-discharge", `{"enabled":true,"minBattery":25}`, http.StatusCreated)
		f.mustServe(http.MethodPost, "/calibration/start", "", http.StatusCreated)
		if !f.calibration().SnapshotAdapterOn || f.d.autoDischargeActive {
			t.Fatal("calibration inherited an automatic adapter cut")
		}
		f.smc.setCharge(t, 25)
		f.d.loopOnce(time.Now())
		if f.smc.adapterEnabled(t) || f.phase() != calibration.PhaseDischarge {
			t.Fatal("the automatic battery floor interrupted calibration discharge")
		}
	})
	t.Run("heat takes precedence", func(t *testing.T) {
		f := newFixture(t, firmwareLegacy, withCharge(90))
		f.battery.snapshot.TemperatureC = 37
		f.mustServe(http.MethodPut, "/heat-protection", `{"enabled":true}`, http.StatusCreated)
		f.mustServe(http.MethodPut, "/auto-discharge", `{"enabled":true}`, http.StatusCreated)
		if !f.smc.adapterEnabled(t) || f.smc.chargingEnabled(t) {
			t.Fatal("heat protection should pause charging while leaving wall power connected")
		}
	})
}

func TestMagSafeSleepOffRestoresOnWake(t *testing.T) {
	for _, tt := range []struct {
		name    string
		fw      firmware
		opts    []fixtureOption
		control config.ControlMagSafeMode
		want    smc.MagSafeLedState
	}{
		{"legacy", firmwareLegacy, nil, config.ControlMagSafeModeEnabled, smc.LEDOrange},
		{"firmware", firmwareManaged, nil, config.ControlMagSafeModeEnabled, smc.LEDOrange},
		{"native", firmwareGated.withMagSafe(true), []fixtureOption{withNative(sliderNative(80, 100))}, config.ControlMagSafeModeDisabled, smc.LEDSystem},
	} {
		t.Run(tt.name, func(t *testing.T) {
			f := newFixture(t, tt.fw, tt.opts...)
			f.conf.SetControlMagSafeLED(tt.control)
			f.conf.SetDisableChargingPreSleep(false)
			f.mustServe(http.MethodPut, "/magsafe-led/sleep-off", "true", http.StatusCreated)
			f.d.systemWillSleep()
			f.d.maintainLoopForced()
			if got := f.smc.led(t); got != smc.LEDOff {
				t.Fatalf("LED during sleep = %v", got)
			}
			f.d.systemHasPoweredOn()
			if got := f.smc.led(t); got != tt.want {
				t.Fatalf("LED after wake = %v, want %v", got, tt.want)
			}
		})
	}
}

type simulatedLowPower struct {
	mu          sync.Mutex
	battery, ac bool
}

func (s *simulatedLowPower) Status() (lowpower.Status, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return lowpower.Status{Supported: true, BackendKey: "powermode", Active: s.battery, BatteryActive: s.battery, ACActive: s.ac}, nil
}

func (s *simulatedLowPower) Set(scope lowpower.Scope, enabled bool) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if scope == lowpower.ScopeAll || scope == lowpower.ScopeAC {
		s.ac = enabled
	}
	if scope == lowpower.ScopeAll || scope == lowpower.ScopeBattery {
		s.battery = enabled
	}
	return nil
}

func startAutomationFixture(t *testing.T, opts ...fixtureOption) *fixture {
	t.Helper()
	f := newFixture(t, firmwareLegacy, opts...)
	f.d.lowPower = &simulatedLowPower{}
	if err := f.d.start(f.dir); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(f.d.scheduler.Stop)
	return f
}

func getLowPowerForTest(t *testing.T, f *fixture) lowpower.Status {
	t.Helper()
	response := f.mustServe(http.MethodGet, "/low-power-mode", "", http.StatusOK)
	var status lowpower.Status
	if err := json.Unmarshal(response.Body.Bytes(), &status); err != nil {
		t.Fatal(err)
	}
	return status
}

func TestLowPowerAPIAndAutomaticOwnership(t *testing.T) {
	f := startAutomationFixture(t, withCharge(90))
	f.mustServe(http.MethodPut, "/low-power-mode", `{"enabled":true,"scope":"ac"}`, http.StatusCreated)
	f.mustServe(http.MethodPut, "/low-power-mode/auto", `{"onDischarge":true,"onBattery":true}`, http.StatusCreated)
	f.mustServe(http.MethodPut, "/auto-discharge", `{"enabled":true}`, http.StatusCreated)
	if status := getLowPowerForTest(t, f); !status.Supported || !status.BatteryActive || !status.ACActive {
		t.Fatalf("automatic discharge did not activate battery Low Power Mode: %+v", status)
	}
	f.smc.setCharge(t, 80)
	f.d.loopOnce(time.Now())
	if status := getLowPowerForTest(t, f); status.BatteryActive || !status.ACActive {
		t.Fatalf("automatic discharge changed the manual AC setting: %+v", status)
	}

	f.smc.setPluggedIn(t, false)
	f.d.loopOnce(time.Now())
	if state := f.d.telemetryState(); state.LowPowerMode == nil || !state.LowPowerMode.BatteryActive {
		t.Fatal("unplugging did not activate battery Low Power Mode in telemetry")
	}

	// An explicit write takes ownership even if it leaves the setting on.
	f.mustServe(http.MethodPut, "/low-power-mode", `{"enabled":true}`, http.StatusCreated)
	f.smc.setPluggedIn(t, true)
	f.d.loopOnce(time.Now())
	if err := f.d.shutdown(); err != nil {
		t.Fatal(err)
	}
	if status := getLowPowerForTest(t, f); !status.BatteryActive || !status.ACActive {
		t.Fatalf("manual Low Power Mode was released: %+v", status)
	}
}

func TestLowPowerAutomationReleasesOwnedSettingOnShutdown(t *testing.T) {
	f := startAutomationFixture(t, withPluggedIn(false))
	f.mustServe(http.MethodPut, "/low-power-mode/auto", `{"onBattery":true}`, http.StatusCreated)
	if !getLowPowerForTest(t, f).BatteryActive {
		t.Fatal("automation did not enable Low Power Mode")
	}
	if err := f.d.shutdown(); err != nil {
		t.Fatal(err)
	}
	if getLowPowerForTest(t, f).BatteryActive {
		t.Fatal("shutdown left automation-owned Low Power Mode enabled")
	}
}

func TestHistorySamplingAndQuery(t *testing.T) {
	f := startAutomationFixture(t)
	b := fullSnapshot()
	f.battery.snapshot = b
	now := time.Now().Add(-2 * time.Minute).Truncate(time.Second)
	f.d.loopOnce(now)
	f.d.loopOnce(now.Add(59 * time.Second))
	f.smc.setCharge(t, 52)
	f.d.loopOnce(now.Add(time.Minute))

	response := f.mustServe(http.MethodGet, "/history", "", http.StatusOK)
	var result history.QueryResult
	if err := json.Unmarshal(response.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	if result.Range != history.Range24h || len(result.Samples) != 2 || result.Summary.Count != 2 {
		t.Fatalf("history cadence or range failed: %+v", result)
	}
	want := history.Sample{Timestamp: now.Unix(), Charge: 50, RawCharge: b.RawChargePercent(), TemperatureC: 29,
		ACPower: b.AdapterPower(), BatteryPower: b.BatteryPower(), SystemPower: b.SystemPower(),
		Health: b.Health(), CycleCount: b.CycleCount, UpperLimit: 80, State: "sailing"}
	if result.Samples[0] != want || result.Samples[1].Charge != 52 {
		t.Fatalf("history samples = %+v, first sample wanted %+v", result.Samples, want)
	}
	response = f.mustServe(http.MethodGet, "/history?range=1h&maxPoints=1", "", http.StatusOK)
	if err := json.Unmarshal(response.Body.Bytes(), &result); err != nil || result.Range != history.Range1h || len(result.Samples) != 1 || result.Summary.Count != 2 {
		t.Fatalf("history downsampling failed: %+v %v", result, err)
	}
	f.mustServe(http.MethodGet, "/history?range=garbage", "", http.StatusBadRequest)
	f.mustServe(http.MethodGet, "/history?maxPoints=0", "", http.StatusBadRequest)
}

func TestScheduleRuleHTTPCRUD(t *testing.T) {
	f := startAutomationFixture(t)
	if got := f.mustServe(http.MethodGet, "/schedules", "", http.StatusOK).Body.String(); got != "[]" {
		t.Fatalf("empty schedules = %s", got)
	}
	ch := f.d.hub.Subscribe()
	t.Cleanup(func() { f.d.hub.Unsubscribe(ch) })
	created := f.mustServe(http.MethodPost, "/schedules", `{"name":"Morning limit","enabled":true,"cron":"0 8 * * *","action":"set_limit","targetLimit":85}`, http.StatusCreated)
	var rule schedule.Rule
	if err := json.Unmarshal(created.Body.Bytes(), &rule); err != nil || rule.ID == "" || rule.NextRunAt == nil {
		t.Fatalf("created schedule = %+v, %v", rule, err)
	}
	if reason := recvStateChanged(t, ch); reason != "schedule.updated" {
		t.Fatalf("schedule state event = %q", reason)
	}
	f.mustServe(http.MethodPost, "/schedules", `{"id":"evening","name":"Night mode","cron":"0 20 * * *","action":"low_power_mode","lowPowerEnabled":true}`, http.StatusCreated)
	path := "/schedules/" + rule.ID
	f.mustServe(http.MethodPut, path, `{"name":"Charge before travel","enabled":true,"cron":"0 6 * * *","action":"top_up"}`, http.StatusOK)
	f.mustServe(http.MethodPut, path+"/enabled", "false", http.StatusOK)
	rules, err := schedule.LoadRules(filepath.Join(f.dir, "schedules.json"))
	if err != nil || len(rules) != 2 {
		t.Fatalf("stored schedules = %+v, %v", rules, err)
	}
	saved, ok := f.d.ruleScheduler.Get(rule.ID)
	if !ok || saved.Enabled || saved.Action != schedule.ActionTopUp || saved.NextRunAt != nil {
		t.Fatalf("edited schedule = %+v", saved)
	}
	f.mustServe(http.MethodDelete, path, "", http.StatusOK)
	f.mustServe(http.MethodDelete, path, "", http.StatusNotFound)
	f.mustServe(http.MethodPut, path+"/enabled", "true", http.StatusNotFound)
	f.mustServe(http.MethodPost, "/schedules", `{"name":"Bad rule","cron":"bogus","action":"top_up"}`, http.StatusBadRequest)
}

func TestScheduleEngineWakeRunsDaemonActions(t *testing.T) {
	f := startAutomationFixture(t)
	var now atomic.Int64
	start := time.Now().Truncate(time.Minute)
	now.Store(start.Unix())
	engine, err := schedule.NewEngine(filepath.Join(f.dir, "wake-rules.json"), f.d.executeScheduleRule,
		schedule.WithClock(func() time.Time { return time.Unix(now.Load(), 0) }),
		schedule.WithOnEvent(f.d.handleScheduleEngineEvent))
	if err != nil {
		t.Fatal(err)
	}
	f.d.ruleScheduler = engine
	for _, rule := range []schedule.Rule{
		{Name: "Morning limit", Enabled: true, Cron: "* * * * *", Action: schedule.ActionSetLimit, TargetLimit: ptr.To(85)},
		{Name: "Morning power", Enabled: true, Cron: "* * * * *", Action: schedule.ActionLowPowerMode, LowPowerEnabled: ptr.To(true)},
	} {
		if _, err := engine.Upsert(rule); err != nil {
			t.Fatal(err)
		}
	}
	eventsCh := f.d.hub.Subscribe()
	t.Cleanup(func() { f.d.hub.Unsubscribe(eventsCh) })
	engine.Start(context.Background())
	t.Cleanup(engine.Stop)
	now.Store(start.Add(time.Minute).Unix())
	f.d.systemHasPoweredOn()
	seen := map[schedule.ActionType]bool{}
	for range 2 {
		ev, err := events.DecodeAs[events.ScheduleEventPayload](recvNamedEvent(t, eventsCh, events.ScheduleEvent))
		if err != nil || ev.Type != schedule.EventTriggered || ev.RuleID == "" || ev.RuleName == "" || ev.Error != "" || ev.Ts == 0 {
			t.Fatalf("scheduler event = %+v, %v", ev, err)
		}
		seen[schedule.ActionType(ev.Action)] = true
	}
	if !seen[schedule.ActionSetLimit] || !seen[schedule.ActionLowPowerMode] ||
		f.conf.UpperLimit() != 85 || !getLowPowerForTest(t, f).BatteryActive {
		t.Fatalf("rules did not apply: %v, limit %d", seen, f.conf.UpperLimit())
	}
	f.d.loopDelay.Wait()
}

func TestScheduleExecutorTopUpDischargeRestoreAndCalibrate(t *testing.T) {
	f := startAutomationFixture(t, withCharge(60), withFileConfig())
	run := func(rule schedule.Rule) {
		t.Helper()
		rule.Name, rule.Cron = "Rule", "0 8 * * *"
		if err := f.d.executeScheduleRule(context.Background(), rule); err != nil {
			t.Fatal(err)
		}
	}
	run(schedule.Rule{Action: schedule.ActionTopUp})
	if f.conf.ChargeOnceTarget() != 100 || !f.smc.chargingEnabled(t) {
		t.Fatal("scheduled top-up did not begin")
	}
	run(schedule.Rule{Action: schedule.ActionRestoreLimit})
	if f.conf.ChargeOnceTarget() != 0 || f.conf.UpperLimit() != 80 {
		t.Fatal("scheduled restore did not cancel top-up")
	}
	run(schedule.Rule{Action: schedule.ActionDischarge, DurationMinutes: ptr.To(30), TargetLimit: ptr.To(55)})
	if f.smc.adapterEnabled(t) || f.conf.AdapterDisableUntil().IsZero() {
		t.Fatal("scheduled timed discharge did not cut wall power")
	}
	reloaded := f.reloadFile()
	if target := reloaded.AdapterDisableTarget(); target == nil || *target != 55 {
		t.Fatal("scheduled discharge target was not persisted")
	}
	f.d.conf, f.conf = reloaded, reloaded
	f.smc.setCharge(t, 55)
	f.d.loopOnce(time.Now())
	if !f.smc.adapterEnabled(t) || !f.conf.AdapterDisableUntil().IsZero() {
		t.Fatal("scheduled discharge did not stop at its target")
	}
	run(schedule.Rule{Action: schedule.ActionDischarge})
	f.mustServe(http.MethodPut, "/disable", `"1h"`, http.StatusCreated)
	run(schedule.Rule{Action: schedule.ActionRestoreLimit})
	if !f.smc.adapterEnabled(t) || f.conf.UpperLimit() != 80 || !f.conf.DisableUntil().IsZero() {
		t.Fatal("scheduled restore did not restore wall power and pre-disable limit")
	}
	run(schedule.Rule{Action: schedule.ActionCalibrate})
	if f.phase() != calibration.PhaseDischarge {
		t.Fatal("scheduled calibration did not start")
	}
}

func TestAutomationEndpointsRejectInvalidSettings(t *testing.T) {
	f := startAutomationFixture(t)
	f.mustServe(http.MethodPut, "/heat-protection", `{"enabled":true,"thresholdC":24}`, http.StatusBadRequest)
	f.mustServe(http.MethodPut, "/heat-protection", `{"enabled":true,"hysteresisC":11}`, http.StatusBadRequest)
	f.mustServe(http.MethodPut, "/auto-discharge", `{"enabled":true,"minBattery":51}`, http.StatusBadRequest)
	f.mustServe(http.MethodPut, "/low-power-mode", `{"enabled":true,"scope":"other"}`, http.StatusBadRequest)
	unsupported := newFixture(t, firmwareGatedNoAdapter)
	unsupported.mustServe(http.MethodPut, "/auto-discharge", `{"enabled":true}`, http.StatusConflict)
	unsupported.mustServe(http.MethodPut, "/magsafe-led/sleep-off", "true", http.StatusConflict)
	unsupported.mustServe(http.MethodPut, "/low-power-mode", `{"enabled":true}`, http.StatusConflict)
	if status := getLowPowerForTest(t, unsupported); status.Supported {
		t.Fatalf("nil controller reported Low Power Mode support: %+v", status)
	}
}

func TestBatteryThresholdRestoresOnChargeAndAC(t *testing.T) {
	f := startAutomationFixture(t, withCharge(20), withPluggedIn(false))
	f.mustServe(http.MethodPut, "/low-power-mode/auto", "{\"belowPercent\":101}", http.StatusBadRequest)
	f.mustServe(http.MethodPut, "/low-power-mode/auto", "{\"onBattery\":true,\"belowPercent\":20}", http.StatusCreated)
	for _, step := range []struct {
		percent    int
		ac, active bool
	}{{20, false, false}, {19, false, true}, {21, false, false}, {15, false, true}, {15, true, false}} {
		f.smc.setCharge(t, step.percent)
		f.smc.setPluggedIn(t, step.ac)
		f.d.loopOnce(time.Now())
		if got := getLowPowerForTest(t, f).BatteryActive; got != step.active {
			t.Fatalf("step %+v active=%v", step, got)
		}
	}
}
