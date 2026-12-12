package daemon

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"reflect"
	"sort"
	"strconv"
	"time"
	"unicode/utf8"

	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/schedule"
)

// An allowlist, independent of both on-disk schemas. Clients supply and apply
// notifications in their own user domain. They never belong to the root daemon.
type portableSettings struct {
	Version    int             `json:"version"`
	Upper      int             `json:"upperLimit"`
	Lower      int             `json:"lowerLimit"`
	NoDrain    bool            `json:"noDrain"`
	Heat       bool            `json:"heatProtectionEnabled"`
	Threshold  float64         `json:"heatProtectionThresholdC"`
	Hysteresis float64         `json:"heatProtectionHysteresisC"`
	Auto       bool            `json:"autoDischarge"`
	Floor      int             `json:"autoDischargeMinBattery"`
	Battery    bool            `json:"lowPowerModeOnBattery"`
	Discharge  bool            `json:"lowPowerModeOnDischarge"`
	Below      int             `json:"lowPowerModeBelowPercent"`
	Cron       string          `json:"cron"`
	Rules      []schedule.Rule `json:"rules"`
	smartSettings
	Notifications struct {
		Enabled     bool `json:"enabled"`
		TopUp       bool `json:"onTopUpComplete"`
		Heat        bool `json:"onHeatProtection"`
		Calibration bool `json:"onCalibration"`
		Schedule    bool `json:"onSchedule"`
		Disconnect  bool `json:"onDaemonDisconnect"`
	} `json:"notifications"`
}

func (d *Daemon) portable() portableSettings {
	c := d.conf
	b := portableSettings{Version: 1, Upper: c.UpperLimit(), Lower: c.LowerLimit(), NoDrain: c.NoDrain(),
		Heat: c.HeatProtectionEnabled(), Threshold: c.HeatProtectionThresholdC(), Hysteresis: c.HeatProtectionHysteresisC(),
		Auto: c.AutoDischarge(), Floor: c.AutoDischargeMinBattery(), Battery: c.LowPowerModeOnBattery(), Discharge: c.LowPowerModeOnDischarge(), Below: c.LowPowerModeBelowPercent(),
		Cron: c.Cron(), Rules: d.ruleScheduler.List(), smartSettings: d.smart.smartSettings}
	if !c.DisableUntil().IsZero() {
		b.Lower += c.PreDisableLimit() - b.Upper
		b.Upper = c.PreDisableLimit()
	}
	b.Profiles = append([]powerProfile{}, b.Profiles...)
	for i := range b.Profiles {
		p := &b.Profiles[i]
		if p.SSID != "" {
			p.SSID = ""
			p.Enabled = false
		}
	}
	for i := range b.Rules {
		r := &b.Rules[i]
		r.LastRunAt = nil
		r.LastError = ""
		r.NextRunAt = nil
	}
	return b
}

func fields(b portableSettings) map[string]any {
	data, _ := json.Marshal(b)
	var m map[string]any
	_ = json.Unmarshal(data, &m)
	return m
}

// Count object members before decoding so duplicate keys cannot silently win.
func uniqueKeys(dec *json.Decoder, depth int) bool {
	if depth > 8 {
		return false
	}
	tok, err := dec.Token()
	if err != nil {
		return false
	}
	if tok != json.Delim('{') && tok != json.Delim('[') {
		return true
	}
	seen := map[any]bool{}
	for dec.More() {
		if tok == json.Delim('{') {
			k, e := dec.Token()
			if e != nil || seen[k] {
				return false
			}
			seen[k] = true
		}
		if !uniqueKeys(dec, depth+1) {
			return false
		}
	}
	_, err = dec.Token()
	return err == nil
}

func (d *Daemon) validateBundle(data []byte, b *portableSettings) error {
	var raw map[string]any
	if !utf8.Valid(data) || !uniqueKeys(json.NewDecoder(bytes.NewReader(data)), 0) || json.Unmarshal(data, b) != nil || json.Unmarshal(data, &raw) != nil || !reflect.DeepEqual(raw, fields(*b)) || b.Version != 1 || b.Profiles == nil || b.Rules == nil {
		return errors.New("invalid or incomplete Brim v1 JSON")
	}
	caps := d.getCapabilities()
	if b.Lower < 10 || b.Lower > b.Upper || b.Upper > 100 || !caps.ChargingControl || !caps.SupportsLimit(b.Upper) || b.NoDrain && !caps.NativeExactTargets || b.Auto && !caps.AdapterControl {
		return errors.New("invalid or unsupported charge policy")
	}
	if b.Threshold < config.MinHeatProtectionThresholdC || b.Threshold > config.MaxHeatProtectionThresholdC || b.Hysteresis < config.MinHeatProtectionHysteresisC || b.Hysteresis > config.MaxHeatProtectionHysteresisC || b.Floor < config.MinAutoDischargeMinBattery || b.Floor > config.MaxAutoDischargeMinBattery || b.Below < 0 || b.Below > 100 {
		return errors.New("invalid protection thresholds")
	}
	return d.validateAutomation(b)
}

func (d *Daemon) validateAutomation(b *portableSettings) error {
	if err := d.validateSmartSettings(b.smartSettings); err != nil {
		return err
	}
	for _, p := range b.Profiles {
		if p.SSID != "" {
			return errors.New("invalid profile or private Wi-Fi condition")
		}
	}
	if b.Cron != "" {
		if plan, err := d.scheduler.parser.Parse(b.Cron); err != nil || plan.Next(time.Now()).IsZero() || !d.getCapabilities().Calibration {
			return errors.New("invalid or unsupported calibration schedule")
		}
	}
	seen := map[string]bool{}
	for _, r := range b.Rules {
		if seen[r.ID] || r.ID == "" || r.Validate() != nil || r.LastRunAt != nil || r.NextRunAt != nil || r.LastError != "" {
			return schedule.ErrInvalidRule
		}
		seen[r.ID] = true
	}
	return nil
}

func (b *portableSettings) set(c config.Config) {
	c.SetLowerLimit(c.UpperLimit() - 1)
	c.SetUpperLimit(b.Upper)
	c.SetLowerLimit(b.Lower)
	c.SetNoDrain(b.NoDrain)
	c.SetHeatProtectionEnabled(b.Heat)
	c.SetHeatProtectionThresholdC(b.Threshold)
	c.SetHeatProtectionHysteresisC(b.Hysteresis)
	c.SetAutoDischarge(b.Auto)
	c.SetAutoDischargeMinBattery(b.Floor)
	c.SetLowPowerModeOnBattery(b.Battery)
	c.SetLowPowerModeOnDischarge(b.Discharge)
	c.SetLowPowerModeBelowPercent(b.Below)
	c.SetCron(b.Cron)
}

func (d *Daemon) commitBundle(old, next portableSettings) error {
	s := &d.smart
	disk := s.smartDisk
	disk.smartSettings = next.smartSettings
	if err := saveAtomic(s.path, disk); err != nil {
		return err
	}
	next.set(d.conf)
	err := d.conf.Save()
	scheduled := err == nil && old.Cron != next.Cron && next.Cron != ""
	if scheduled {
		err = d.scheduler.Schedule(next.Cron)
	}
	if err == nil && !reflect.DeepEqual(old.Rules, next.Rules) {
		err = d.ruleScheduler.Replace(next.Rules)
		if err != nil && scheduled {
			if old.Cron == "" {
				d.scheduler.Disable()
			} else {
				err = errors.Join(err, d.scheduler.Schedule(old.Cron))
			}
		}
	}
	if err != nil {
		old.set(d.conf)
		return errors.Join(err, d.conf.Save(), saveAtomic(s.path, s.smartDisk))
	}
	s.smartDisk = disk
	s.active = nil
	if battery, readErr := d.battery.Snapshot(); readErr == nil {
		s.selectProfile(time.Now().Unix(), battery, false)
	}
	if old.Cron != next.Cron {
		if next.Cron == "" {
			d.scheduler.Disable()
		} else {
			d.scheduler.Start()
		}
	}
	if old.Battery != next.Battery || old.Discharge != next.Discharge || old.Below != next.Below {
		d.lowPowerManualOverride = false
		return d.syncLowPowerMode()
	}
	return nil
}

func (d *Daemon) bundle(w http.ResponseWriter, r *http.Request) {
	var data []byte
	if r.Method == http.MethodPut {
		var err error
		data, err = io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
		if err != nil {
			d.fail(w, 400, err)
			return
		}
	}
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	if d.chargeControlStopped || d.ruleScheduler == nil || d.smart.path == "" {
		d.fail(w, 503, errors.New("configuration unavailable"))
		return
	}
	d.loopMu.Lock()
	old := d.portable()
	d.loopMu.Unlock()
	if r.Method == http.MethodGet {
		writeJSON(w, 200, old)
		return
	}
	var next portableSettings
	if err := d.validateBundle(data, &next); err != nil {
		d.fail(w, 400, err)
		return
	}
	changed := []string{}
	before := fields(old)
	if len(d.smart.Profiles) > 0 {
		raw := old
		raw.Profiles = d.smart.Profiles
		before = fields(raw)
	}
	for k, v := range fields(next) {
		if k != "notifications" && !reflect.DeepEqual(before[k], v) {
			changed = append(changed, k)
		}
	}
	sort.Strings(changed)
	dry, parseErr := strconv.ParseBool(r.URL.Query().Get("dryRun"))
	if parseErr != nil {
		d.fail(w, 400, errors.New("dryRun must be specified"))
		return
	}
	conflict := len(changed) > 0 && (d.calibrationOwnsChargeLimit() || !d.conf.DisableUntil().IsZero() || d.conf.ChargeOnceTarget() != 0 || d.smart.Plan != nil)
	if !dry && len(changed) > 0 {
		if conflict {
			d.fail(w, 409, errors.New("finish temporary charging actions first"))
			return
		}
		d.loopMu.Lock()
		err := d.commitBundle(old, next)
		d.loopMu.Unlock()
		if err != nil {
			d.fail(w, 500, err)
			return
		}
		d.maintainLoopForced()
		d.publishStateChanged(stateChangedTelemetryUpdated)
	}
	writeJSON(w, 200, map[string]any{"valid": !conflict, "temporaryActionConflict": conflict, "dryRun": dry, "changed": changed, "notifications": next.Notifications})
}
