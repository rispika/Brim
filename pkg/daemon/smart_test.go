package daemon

import (
	"fmt"
	"path/filepath"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/powerinfo"
)

func TestProfilePriorityAndOverrides(t *testing.T) {
	f := newFixture(t, firmwareLegacy, withConfig(chargeOnceConf(75, 70)))
	s := &f.d.smart
	s.context = desktopContext{Screens: []string{"Studio Display"}, seen: 100}
	s.Profiles = []powerProfile{
		{Name: "WiFi", SSID: "home", Band: 5, Displays: -1, Enabled: true, Limit: 90},
		{Name: "Dock", Enabled: true, Displays: 1, DisplayName: "studio", MinWatts: 90, AdapterName: "dock", Limit: 80, Sailing: true, Band: 6},
		{Name: "Mobile", Band: 5, Enabled: true, Displays: -1, MaxWatts: 45, Limit: 85},
	}
	b := BatterySnapshot{ExternalConnected: true, AdapterName: "USB Dock", AdapterRatedWatts: 100}
	s.selectProfile(100, b, false)
	if u, l := f.d.limits(); u != 80 || l != 74 {
		t.Fatalf("missing SSID blocked dock: %d/%d", u, l)
	}
	s.context.SSID = "home"
	s.selectProfile(101, b, true)
	if s.active.Name != "Dock" {
		t.Fatal("top-up changed active profile")
	}
	s.selectProfile(102, b, false)
	if s.active.Name != "WiFi" {
		t.Fatal("priority")
	}
	s.Profiles[0].Enabled = false
	b.AdapterRatedWatts = 45
	s.selectProfile(103, b, false)
	if s.active.Name != "Mobile" {
		t.Fatal("portable adapter")
	}
	s.Pause = 500
	s.selectProfile(104, b, false)
	if u, _ := f.d.limits(); u != 75 {
		t.Fatal("base not restored")
	}
	b.AdapterRatedWatts = 100
	s.selectProfile(600, b, false)
	if s.active != nil {
		t.Fatal("stale desktop matched")
	}
}

func TestSmartAPIProfileRoundTrip(t *testing.T) {
	f := newFixture(t, firmwareLegacy, withConfig(chargeOnceConf(75, 70)), withCharge(70))
	path := filepath.Join(t.TempDir(), "smart.json")
	f.d.smart.init(path)
	f.mustServe("PUT", "/smart", `{"action":"settings","settings":{"profiles":[{"name":"Desk","enabled":true,"displays":-2,"limit":85,"band":5,"sailing":true}],"days":35,"drift":4}}`, 200)
	f.mustServe("PUT", "/smart", `{"action":"context","context":{"screens":["Studio"]}}`, 200)
	f.d.smartTick(time.Now())
	if u, l := f.d.limits(); u != 85 || l != 80 {
		t.Fatal(u, l)
	}
	f.mustServe("PUT", "/limit", "72", 201)
	if u, _ := f.d.limits(); u != 72 {
		t.Fatal("explicit override ignored")
	}
	var restored smartRuntime
	restored.init(path)
	if restored.Days != 35 || len(restored.Profiles) != 1 || restored.Pause <= time.Now().Unix() || restored.context.Screens != nil {
		t.Fatal("durable rules or transient context")
	}
	f.mustServe("PUT", "/smart", `{"action":"resume"}`, 200)
	if u, _ := f.d.limits(); u != 85 {
		t.Fatal("profile did not resume")
	}
	f.mustServe("PUT", "/lower-limit-delta", "4", 201)
	if u, l := f.d.limits(); u != 72 || l != 68 {
		t.Fatalf("manual band masked: %d/%d", u, l)
	}
	f.mustServe("PUT", "/smart", `{"action":"settings","settings":{"days":0}}`, 400)
}

func TestReadyByLifecycle(t *testing.T) {
	f := newFixture(t, firmwareLegacy, withConfig(chargeOnceConf(80, 75)), withCharge(70), withPluggedIn(true))
	path := filepath.Join(t.TempDir(), "smart.json")
	f.d.smart.init(path)
	b := BatterySnapshot{ExternalConnected: true, MaxCapacity: 5000, Voltage: 12, AdapterRatedWatts: 100, SystemChargePercent: 70}
	f.battery.snapshot = b
	fast := estimateCharge(b, 70, 95)
	b.AdapterRatedWatts = 20
	if fast >= estimateCharge(b, 70, 95) || fast <= 20*time.Minute || estimateCharge(b, 95, 95) != 0 {
		t.Fatal("power or taper")
	}
	b.DesignCapacity, b.MaxCapacity = 5000, 0
	if estimateCharge(b, 70, 100) <= estimateCharge(b, 70, 95) {
		t.Fatal("tail")
	}
	now := time.Now()
	body := fmt.Sprintf(`{"action":"ready","deadline":%d,"target":95}`, now.Unix()+600)
	f.mustServe("PUT", "/smart", body, 200)
	var restored smartRuntime
	restored.init(path)
	if restored.Plan == nil || restored.Plan.Start >= now.Unix() {
		t.Fatal("plan not persisted")
	}
	f.mustServe("PUT", "/smart", `{"action":"cancel"}`, 200)
	if f.d.smart.Plan != nil {
		t.Fatal("not cancelled")
	}
	f.mustServe("PUT", "/smart", body, 200)
	f.d.smartTick(now)
	if f.conf.ChargeOnceTarget() != 95 || f.d.smart.Plan != nil || f.conf.UpperLimit() != 80 {
		t.Fatalf("failed handoff: %d", f.conf.ChargeOnceTarget())
	}
}

func TestDriftAndPowerDoctor(t *testing.T) {
	var s smartRuntime
	path := filepath.Join(t.TempDir(), "smart.json")
	s.init(path)
	now := s.First
	b := BatterySnapshot{ExternalConnected: true, InputVoltage: 20, InputAmperage: 1, Voltage: 12, Amperage: -1.5, AdapterRatedWatts: 140, AdapterPDProfiles: []powerinfo.PDProfile{{Active: true, Watts: 60}}, SystemChargePercent: 80, MaxCapacity: 5000, RawCurrentCapacity: 3500}
	s.observe(now, b, false)
	if s.deficit || s.bottleneck || s.remind {
		t.Fatal("transient")
	}
	for i := int64(60); i <= 1800; i += 60 {
		s.observe(now+i, b, false)
	}
	if !s.deficit || !s.bottleneck || !s.remind || s.load != 38 || s.input != 20 {
		t.Fatal("sustained deficit/drift")
	}
	s.Snooze = now + 7*86400
	s.observe(now+1810, b, true)
	if s.remind || s.deficit {
		t.Fatal("snooze/manual discharge")
	}
	b.FullyCharged = true
	b.SystemChargePercent = 100
	b.RawCurrentCapacity = 5000
	s.observe(now+1900, b, false)
	var restored smartRuntime
	restored.init(path)
	if restored.LastFull != now+1900 {
		t.Fatal("full charge lost")
	}
	b.FullyCharged = false
	restored.observe(restored.LastFull+30*86400, b, false)
	if !restored.remind {
		t.Fatal("age")
	}
}

func TestAnnualArchiveAndInsights(t *testing.T) {
	var a healthArchive
	path := filepath.Join(t.TempDir(), "daily")
	a.load(path)
	b := BatterySnapshot{SystemChargePercent: 80, ExternalConnected: true, CycleCount: 123, MaxCapacity: 4500, DesignCapacity: 5000}
	state := TelemetryState{UpperLimit: 80, LowerLimit: 75, StatusMode: "holding", BatteryTemperatureC: 30}
	a.record(86400, b, state)
	state.BatteryTemperatureC = 40
	state.HeatProtectionActive = true
	b.SystemChargePercent = 95
	a.record(86460, b, state)
	a.record(86520, b, state)
	x := a.Days[0]
	if x.Health != 90 || x.Cycles != 123 || x.Capacity != 4500 || x.Peak != 40 || x.Mean < 36 || x.HighSeconds != 60 {
		t.Fatalf("%+v", x)
	}
	if saved, hits := a.insights(86520); saved != 60 || hits != 1 {
		t.Fatal(saved, hits)
	}
	a.record(400*86400, b, state)
	var restored healthArchive
	restored.load(path)
	if len(restored.Days) != 2 || restored.Days[1].HighSeconds != 0 {
		t.Fatal("retention or offline gap")
	}
	if saved, hits := restored.insights(400 * 86400); saved != 0 || hits != 0 {
		t.Fatal("window")
	}
}

func TestDepartureCannotOverwritePlan(t *testing.T) {
	f := newFixture(t, firmwareLegacy, withConfig(chargeOnceConf(80, 75)), withCharge(60))
	f.d.smart.init(filepath.Join(t.TempDir(), "smart.json"))
	deadline := time.Now().Add(2 * time.Hour).Unix()
	body := fmt.Sprintf(`{"action":"departure","deadline":%d,"target":100}`, deadline)
	f.mustServe("PUT", "/smart", body, 200)
	f.mustServe("PUT", "/smart", body, 409)
	if f.d.smart.Plan.Deadline != deadline || f.d.conf.UpperLimit() != 80 {
		t.Fatal("departure changed the configured limit or replaced a plan")
	}
}

func TestPDDoctorDemand(t *testing.T) {
	var s smartRuntime
	b := BatterySnapshot{ExternalConnected: true, AdapterRatedWatts: 140, AdapterPDProfiles: []powerinfo.PDProfile{{Active: true, VoltageV: 20, MaxCurrentA: 3}, {Watts: 140}}}
	for _, ts := range []int64{100, 160, 220} {
		s.observe(ts, b, false)
		if s.bottleneck {
			t.Fatal("idle adapter")
		}
	}
	b.AdapterRatedWatts = 60
	b.Charging = true
	for _, ts := range []int64{230, 289, 400, 390, 449} {
		s.observe(ts, b, false)
		if s.bottleneck {
			t.Fatal("transient demand", ts)
		}
	}
	s.observe(450, b, false)
	if !s.bottleneck {
		t.Fatal("missed sustained 3A contract")
	}
	b.Charging = false
	s.observe(451, b, false)
	if s.bottleneck {
		t.Fatal("demand ended")
	}
	b.SlowChargingReason = 1
	b.AdapterPDProfiles = nil
	s.observe(452, b, false)
	s.observe(512, b, false)
	if !s.bottleneck {
		t.Fatal("slow charging reason")
	}
}

func TestReadyByReachedAndConflict(t *testing.T) {
	f := newFixture(t, firmwareManaged, withConfig(chargeOnceConf(80, 75)), withCharge(94), withPluggedIn(true))
	f.battery.snapshot = BatterySnapshot{ExternalConnected: true, SystemChargePercent: 94}
	f.d.smart.init(filepath.Join(t.TempDir(), "smart.json"))
	now := time.Now()
	body := fmt.Sprintf(`{"action":"ready","deadline":%d,"target":95}`, now.Unix()+60)
	f.conf.SetChargeOnceTarget(100)
	f.mustServe("PUT", "/smart", body, 409)
	f.conf.SetChargeOnceTarget(0)
	f.conf.SetDisableTimer(now.Add(time.Hour), 80)
	f.mustServe("PUT", "/smart", body, 409)
	f.conf.ClearDisableTimer()
	f.mustServe("PUT", "/smart", body, 200)
	f.d.smartTick(now)
	if f.d.smart.Plan != nil || f.conf.ChargeOnceTarget() != 0 {
		t.Fatal("firmware target already reached")
	}
}

func TestWakeRefreshesDisplayContext(t *testing.T) {
	f := newFixture(t, firmwareLegacy)
	s := &f.d.smart
	s.Profiles = []powerProfile{{Name: "Desk", Enabled: true, Displays: 1, Limit: 80, Band: 5}}
	s.active = &s.Profiles[0]
	s.context = desktopContext{Screens: []string{"Display"}, seen: time.Now().Unix() - 600}
	f.d.systemHasPoweredOn()
	now := time.Now().Unix()
	if now-s.context.seen > 1 {
		t.Fatal("context expired on wake")
	}
	s.context.Screens = []string{}
	s.selectProfile(now, BatterySnapshot{}, false)
	if s.active == nil {
		t.Fatal("lost profile during screen enumeration")
	}
	s.selectProfile(now+10, BatterySnapshot{}, false)
	if s.active != nil {
		t.Fatal("display grace never expired")
	}
}

func TestProfileActionsApplyFirmwareImmediately(t *testing.T) {
	f := newFixture(t, firmwareManaged, withConfig(calibrationConf(75, 70)), withFirmwareLimit(true, 70, 75))
	f.d.smart.init(filepath.Join(t.TempDir(), "smart.json"))
	f.mustServe("PUT", "/smart", `{"action":"settings","settings":{"profiles":[{"name":"Desk","enabled":true,"displays":-1,"limit":85,"band":5,"sailing":true}],"days":35,"drift":4}}`, 200)
	if state := f.smc.firmwareLimit(t); state.Upper != 85 {
		t.Fatalf("settings: %+v", state)
	}
	f.mustServe("PUT", "/smart", `{"action":"pause"}`, 200)
	if state := f.smc.firmwareLimit(t); state.Upper != 75 {
		t.Fatalf("pause: %+v", state)
	}
	f.mustServe("PUT", "/smart", `{"action":"resume"}`, 200)
	if state := f.smc.firmwareLimit(t); state.Upper != 85 {
		t.Fatalf("resume: %+v", state)
	}
}
