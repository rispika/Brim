package daemon

import (
	"encoding/json"
	"errors"
	"log/slog"
	"math"
	"net/http"
	"os"
	"strings"
	"time"
)

// Ordered first-match rules. A count of -1 ignores displays, -2 requires any external display.
type powerProfile struct {
	Name         string `json:"name"`
	Enabled      bool   `json:"enabled"`
	Displays     int    `json:"displays"`
	DisplayName  string `json:"displayName"`
	AdapterName  string `json:"adapterName"`
	SSID         string `json:"ssid"`
	MinWatts     int    `json:"minWatts"`
	MaxWatts     int    `json:"maxWatts"`
	Limit        int    `json:"limit"`
	Band         int    `json:"band"`
	Sailing      bool   `json:"sailing"`
	BatterySaver bool   `json:"batterySaver"`
}

type desktopContext struct {
	Screens []string
	SSID    string
	seen    int64
}

func (p powerProfile) matches(c desktopContext, b BatterySnapshot) bool {
	if !p.Enabled || (p.SSID != "" && p.SSID != c.SSID) {
		return false
	}
	if p.Displays != -1 || p.DisplayName != "" {
		if c.Screens == nil || (p.Displays >= 0 && p.Displays != len(c.Screens)) || (p.Displays == -2 && len(c.Screens) == 0) {
			return false
		}
		if p.DisplayName != "" {
			found := false
			for _, s := range c.Screens {
				if containsName(s, p.DisplayName) {
					found = true
					break
				}
			}
			if !found {
				return false
			}
		}
	}
	if p.MinWatts > 0 || p.MaxWatts > 0 || p.AdapterName != "" {
		if !b.ExternalConnected || !containsName(b.AdapterName, p.AdapterName) {
			return false
		}
		if p.MinWatts > 0 || p.MaxWatts > 0 {
			return b.AdapterRatedWatts > 0 && b.AdapterRatedWatts >= p.MinWatts && (p.MaxWatts == 0 || b.AdapterRatedWatts <= p.MaxWatts)
		}
	}
	return true
}

func containsName(s, part string) bool {
	return strings.Contains(strings.ToLower(s), strings.ToLower(part))
}

type readyPlan struct {
	Deadline int64 `json:"deadline"`
	Start    int64 `json:"start"`
	Target   int   `json:"target"`
}

func estimateCharge(b BatterySnapshot, level, target int) time.Duration {
	if level >= target {
		return 0
	}
	capacity := b.MaxCapacity
	if capacity <= 0 {
		capacity = b.DesignCapacity
	}
	if capacity <= 0 {
		capacity = 5500
	}
	voltage := b.Voltage
	if voltage < 8 {
		voltage = 12
	}
	watts := b.BatteryPower()
	if watts < 5 || level >= 80 {
		watts = 35
		if b.AdapterRatedWatts > 0 {
			watts = math.Max(5, math.Min(65, float64(b.AdapterRatedWatts)*0.8-8))
		}
	}
	wh := float64(capacity) * voltage / 1000 * float64(target-level) / 100
	// Allow setup time and a progressively slower constant-voltage tail.
	minutes := math.Ceil(wh*60/watts) + 5 + float64(max(0, target-max(80, level)))*1.5
	return time.Duration(minutes*60) * time.Second
}

type smartSettings struct {
	Profiles []powerProfile `json:"profiles"`
	Days     int            `json:"days"`
	Drift    int            `json:"drift"`
}
type smartDisk struct {
	smartSettings
	Plan                           *readyPlan
	First, LastFull, Snooze, Pause int64
}
type smartRuntime struct {
	smartDisk
	path                                            string
	context                                         desktopContext
	displayGraceUntil                               int64
	active                                          *powerProfile
	driftSince, deficitSince, bottleneckSince, last int64
	remind, bottleneck, deficit                     bool
	input, load                                     float64
	archive                                         healthArchive
}
type smartStatus struct {
	smartSettings
	Active       string     `json:"active"`
	Paused       bool       `json:"paused"`
	WiFiMissing  bool       `json:"wiFiMissing"`
	Remind       bool       `json:"remind"`
	Bottleneck   bool       `json:"bottleneck"`
	Deficit      bool       `json:"deficit"`
	Input        float64    `json:"input"`
	Load         float64    `json:"load"`
	Plan         *readyPlan `json:"plan"`
	LastFull     int64      `json:"lastFull"`
	SavedSeconds int64      `json:"savedSeconds"`
	HeatEvents   int64      `json:"heatEvents"`
}

func (s *smartRuntime) init(path string) {
	s.path = path
	defer s.archive.load(path + ".daily")
	s.Days, s.Drift = 30, 5
	s.First = time.Now().Unix()
	if _, err := os.Stat(path); os.IsNotExist(err) {
		if err := saveAtomic(path, s.smartDisk); err != nil {
			slog.Warn("initializing smart settings", "error", err)
		}
		return
	}
	if data, err := os.ReadFile(path); err == nil {
		var disk smartDisk
		if json.Unmarshal(data, &disk) == nil && disk.Days > 0 && disk.Drift > 0 {
			s.smartDisk = disk
		} else {
			slog.Warn("invalid smart power settings")
		}
	}

}

func saveAtomic(path string, v any) error {
	if path == "" {
		return nil
	}
	data, err := json.Marshal(v)
	if err != nil {
		return err
	}
	if err = os.WriteFile(path+".tmp", data, 0600); err != nil {
		return err
	}
	return os.Rename(path+".tmp", path)
}

func (s *smartRuntime) observe(now int64, b BatterySnapshot, manual bool) {
	if now-s.last > 90 || now < s.last {
		s.driftSince, s.deficitSince, s.bottleneckSince = 0, 0, 0
	}
	s.last = now
	if b.SystemChargePercent >= 100 && b.FullyCharged && now-s.LastFull >= 60 {
		s.LastFull = now
		if err := saveAtomic(s.path, s.smartDisk); err != nil {
			slog.Warn("saving full charge", "error", err)
		}
	}
	raw := b.RawChargePercent()
	drift := sustained(&s.driftSince, now, raw > 0 && math.Abs(raw-float64(b.SystemChargePercent)) > float64(s.Drift), 1800)
	s.remind = now >= s.Snooze && (now-max(s.First, s.LastFull) >= int64(s.Days)*86400 || drift)
	s.input, s.load = b.AdapterPower(), b.SystemPower()
	s.deficit = sustained(&s.deficitSince, now, !manual && b.ExternalConnected && s.input > 0 && s.load > s.input+1, 60)
	activeWatts, maxOfferedWatts := 0, 0
	for _, pd := range b.AdapterPDProfiles {
		watts := pd.Watts
		if watts <= 0 {
			watts = int(math.Round(pd.VoltageV * pd.MaxCurrentA))
		}
		maxOfferedWatts = max(maxOfferedWatts, watts)
		if pd.Active {
			activeWatts = watts
		}
	}
	capacity := max(b.AdapterRatedWatts, maxOfferedWatts)
	slow := b.SlowChargingReason != 0
	low := activeWatts > 0 && capacity >= 100 && activeWatts*10 <= 7*capacity
	demand := b.Charging || s.deficit || (activeWatts > 0 && s.load >= float64(activeWatts)*0.85) || slow
	s.bottleneck = sustained(&s.bottleneckSince, now, b.ExternalConnected && (low || slow) && demand, 60)
}
func sustained(since *int64, now int64, condition bool, seconds int64) bool {
	if !condition {
		*since = 0
		return false
	}
	if *since == 0 {
		*since = now
	}
	return now-*since >= seconds
}

func (s *smartRuntime) selectProfile(now int64, b BatterySnapshot, override bool) {
	if override {
		return
	}
	if s.active != nil && now < s.displayGraceUntil && now >= s.Pause {
		return
	}
	s.active = nil
	if now < s.Pause {
		return
	}
	if now-s.context.seen > 90 {
		s.context = desktopContext{}
	}
	for i := range s.Profiles {
		p := &s.Profiles[i]
		if p.matches(s.context, b) {
			s.active = p
			return
		}
	}
}

// Policies overlay the saved manual settings. Never persist a matched limit to the base config.
func (d *Daemon) profile() *powerProfile {
	p := d.smart.active
	if p == nil || !d.conf.DisableUntil().IsZero() || d.calibrationOwnsChargeLimit() || !d.validProfile(*p) {
		return nil
	}
	return p
}
func (d *Daemon) limits() (int, int) {
	if p := d.profile(); p != nil {
		band := 0
		if d.isManagedChargeControl() {
			band = 1
		}
		if p.Sailing {
			band = p.Band
		}
		return p.Limit, p.Limit - band
	}
	return d.conf.UpperLimit(), d.conf.LowerLimit()
}

// An explicit limit must take effect immediately even at a matched desk.
// Caller owns transitionMu. A failed secondary save still honors this session's override.
func (d *Daemon) pauseProfileForLimit() {
	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	if d.smart.active == nil {
		return
	}
	d.smart.Pause = time.Now().Add(time.Hour).Unix()
	d.smart.active = nil
	if err := saveAtomic(d.smart.path, d.smart.smartDisk); err != nil {
		slog.Warn("saving profile pause", "error", err)
	}
}

func (d *Daemon) smartStatus(now int64) *smartStatus {
	s := &d.smart
	if s.path == "" {
		return nil
	}
	v := &smartStatus{smartSettings: s.smartSettings, Paused: now < s.Pause || (s.active != nil && d.conf.ChargeOnceTarget() != 0) || d.calibrationOwnsChargeLimit(), Remind: s.remind && now >= s.Snooze, LastFull: s.LastFull, Plan: s.Plan, Input: s.input, Load: s.load, Deficit: s.deficit, Bottleneck: s.bottleneck}
	if p := d.profile(); p != nil {
		v.Active = p.Name
	}
	for _, p := range s.Profiles {
		if p.Enabled && p.SSID != "" && s.context.SSID == "" {
			v.WiFiMissing = true
		}
	}
	v.SavedSeconds, v.HeatEvents = s.archive.insights(now)
	return v
}

func (d *Daemon) smartTick(now time.Time) {
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	if d.smart.path == "" || d.chargeControlStopped {
		return
	}
	d.loopMu.Lock()
	s := &d.smart
	b, err := d.battery.Snapshot()
	if err != nil {
		d.loopMu.Unlock()
		return
	}
	ts := now.Unix()
	old, pending := s.active, s.Plan
	oldReminder, oldDeficit, oldPD := s.remind, s.deficit, s.bottleneck
	s.observe(ts, b, d.manualDischargeActive || d.autoDischargeActive || d.calibrationOwnsChargeLimit())
	s.selectProfile(ts, b, d.conf.ChargeOnceTarget() != 0 || d.calibrationOwnsChargeLimit())
	plan := s.Plan
	due := false
	if plan != nil && (ts >= plan.Deadline || d.chargeOnceReachedTarget(plan.Target, b.SystemChargePercent)) {
		s.clearPlan()
	} else if plan != nil {
		start := time.Unix(plan.Deadline, 0).Add(-estimateCharge(b, b.SystemChargePercent, plan.Target)).Unix()
		s.Plan = &readyPlan{Deadline: plan.Deadline, Start: start, Target: plan.Target}
		due = ts >= start && b.ExternalConnected
	}
	d.loopMu.Unlock()
	if old != s.active || oldReminder != s.remind || oldDeficit != s.deficit || oldPD != s.bottleneck || (pending != nil && (s.Plan == nil || pending.Start != s.Plan.Start)) {
		d.publishStateChanged(stateChangedTelemetryUpdated)
	}
	if due {
		if _, _, err := d.applyChargeOnceLocked(plan.Target == 100, &plan.Target, true); err == nil {
			d.loopMu.Lock()
			s.clearPlan()
			d.loopMu.Unlock()
			d.publishStateChanged(stateChangedTelemetryUpdated)
		}
	}
}
func (s *smartRuntime) clearPlan() {
	s.Plan = nil
	if err := saveAtomic(s.path, s.smartDisk); err != nil {
		slog.Warn("saving Ready By", "error", err)
	}
}

type smartRequest struct {
	Action   string
	Settings smartSettings
	Context  desktopContext
	Deadline int64
	Target   int
}

func (d *Daemon) validProfile(p powerProfile) bool {
	return strings.TrimSpace(p.Name) != "" && p.Limit >= 11 && p.Limit <= 100 && d.getCapabilities().SupportsLimit(p.Limit) &&
		p.Displays >= -2 && p.MinWatts >= 0 && p.MaxWatts >= 0 && (p.MaxWatts == 0 || p.MaxWatts >= p.MinWatts) &&
		p.Band >= 1 && p.Band <= p.Limit-10
}

func (d *Daemon) validateSmartSettings(cfg smartSettings) error {
	if cfg.Days < 1 || cfg.Days > 365 || cfg.Drift < 1 || cfg.Drift > 30 || len(cfg.Profiles) > 64 {
		return errors.New("invalid reminder settings or profile count")
	}
	for _, p := range cfg.Profiles {
		if !d.validProfile(p) {
			return errors.New("invalid profile or unsupported limit")
		}
	}
	return nil
}

// Called with loopMu held after committing a manual profile change.
func (d *Daemon) refreshProfile(now int64) {
	s := &d.smart
	s.displayGraceUntil = 0
	s.active = nil
	if b, err := d.battery.Snapshot(); err == nil {
		s.selectProfile(now, b, d.conf.ChargeOnceTarget() != 0 || d.calibrationOwnsChargeLimit())
	}
}

func (d *Daemon) updateSmart(w http.ResponseWriter, r *http.Request) {
	var req smartRequest
	r.Body = http.MaxBytesReader(w, r.Body, 65536)
	if err := decodeJSON(r, &req); err != nil {
		d.fail(w, 400, err)
		return
	}
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	d.loopMu.Lock()
	apply := false
	defer func() {
		d.loopMu.Unlock()
		// Forced maintenance also synchronizes automatic Low Power Mode.
		if apply {
			d.maintainLoopForced()
		}
	}()
	if d.chargeControlStopped {
		d.fail(w, 503, errDaemonStopping)
		return
	}
	s := &d.smart
	now := time.Now().Unix()
	next := s.smartDisk
	switch req.Action {
	case "context":
		s.context = req.Context
		s.context.seen = now
		writeJSON(w, 200, "OK")
		return
	case "settings":
		cfg := req.Settings
		if err := d.validateSmartSettings(cfg); err != nil {
			d.fail(w, 400, err)
			return
		}
		next.smartSettings = cfg
	case "pause":
		next.Pause = now + 3600
	case "resume":
		next.Pause = 0
	case "snooze":
		next.Snooze = now + 7*86400
	case "cancel":
		next.Plan = nil
	case "departure", "ready":
		if (req.Action == "departure" && next.Plan != nil) || d.conf.ChargeOnceTarget() != 0 || d.calibrationOwnsChargeLimit() || !d.conf.DisableUntil().IsZero() {
			d.fail(w, 409, errors.New("finish or cancel the active top-up, calibration, pause or charging plan first"))
			return
		}

		limit, _ := d.limits()
		if req.Target <= limit || req.Deadline <= now || req.Deadline > now+7*86400 || req.Target < 85 || req.Target > 100 || req.Target%5 != 0 || !d.getCapabilities().SupportsLimit(req.Target) || !d.getCapabilities().ChargingControl {
			d.fail(w, 400, errors.New("choose a supported target and a time within seven days"))
			return
		}
		b, err := d.battery.Snapshot()
		if err != nil {
			d.fail(w, 503, err)
			return
		}
		next.Plan = &readyPlan{Deadline: req.Deadline, Target: req.Target, Start: req.Deadline - int64(estimateCharge(b, b.SystemChargePercent, req.Target)/time.Second)}
	default:
		d.fail(w, 400, errors.New("unknown smart power action"))
		return
	}
	if err := saveAtomic(s.path, next); err != nil {
		d.fail(w, 500, err)
		return
	}
	s.smartDisk = next
	apply = req.Action == "settings" || req.Action == "pause" || req.Action == "resume"
	if apply {
		d.refreshProfile(now)
	}
	d.publishStateChanged(stateChangedTelemetryUpdated)
	writeJSON(w, 200, "OK")
}
