package daemon

import (
	"errors"
	"fmt"
	"net/http"
	"os"
	"strconv"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/history"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/schedule"
)

var (
	errDaemonStopping      = errors.New("daemon is shutting down")
	errLowPowerUnsupported = errors.New("this Mac does not support Low Power Mode")
)

func (d *Daemon) registerAutomationRoutes(mux *http.ServeMux) {
	mux.HandleFunc("PUT /heat-protection", d.setHeatProtection)
	mux.HandleFunc("PUT /auto-discharge", d.setAutoDischarge)
	mux.HandleFunc("PUT /magsafe-led/sleep-off", d.setMagSafeSleepOff)
	mux.HandleFunc("GET /low-power-mode", d.getLowPowerMode)
	mux.HandleFunc("PUT /low-power-mode", d.setLowPowerMode)
	mux.HandleFunc("PUT /low-power-mode/auto", d.setAutomaticLowPowerMode)
	mux.HandleFunc("GET /history", d.getHistory)
	mux.HandleFunc("GET /schedules", d.listScheduleRules)
	mux.HandleFunc("POST /schedules", d.upsertScheduleRule)
	mux.HandleFunc("PUT /schedules/{id}", d.upsertScheduleRule)
	mux.HandleFunc("DELETE /schedules/{id}", d.deleteScheduleRule)
	mux.HandleFunc("PUT /schedules/{id}/enabled", d.setScheduleRuleEnabled)
}

func (d *Daemon) setHeatProtection(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Enabled     *bool    `json:"enabled"`
		ThresholdC  *float64 `json:"thresholdC"`
		HysteresisC *float64 `json:"hysteresisC"`
	}
	if err := decodeJSON(r, &req); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	switch {
	case req.Enabled == nil:
		d.fail(w, http.StatusBadRequest, errors.New("enabled is required"))
		return
	case req.ThresholdC != nil && (*req.ThresholdC < config.MinHeatProtectionThresholdC || *req.ThresholdC > config.MaxHeatProtectionThresholdC):
		d.fail(w, http.StatusBadRequest, fmt.Errorf("thresholdC must be between %d and %d", config.MinHeatProtectionThresholdC, config.MaxHeatProtectionThresholdC))
		return
	case req.HysteresisC != nil && (*req.HysteresisC < config.MinHeatProtectionHysteresisC || *req.HysteresisC > config.MaxHeatProtectionHysteresisC):
		d.fail(w, http.StatusBadRequest, fmt.Errorf("hysteresisC must be between %d and %d", config.MinHeatProtectionHysteresisC, config.MaxHeatProtectionHysteresisC))
		return
	}
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	if d.chargeControlStopped {
		d.fail(w, http.StatusServiceUnavailable, errDaemonStopping)
		return
	}
	conf := d.conf
	previousEnabled, previousThreshold, previousHysteresis := conf.HeatProtectionEnabled(), conf.HeatProtectionThresholdC(), conf.HeatProtectionHysteresisC()
	conf.SetHeatProtectionEnabled(*req.Enabled)
	if req.ThresholdC != nil {
		conf.SetHeatProtectionThresholdC(*req.ThresholdC)
	}
	if req.HysteresisC != nil {
		conf.SetHeatProtectionHysteresisC(*req.HysteresisC)
	}
	if err := conf.Save(); err != nil {
		conf.SetHeatProtectionEnabled(previousEnabled)
		conf.SetHeatProtectionThresholdC(previousThreshold)
		conf.SetHeatProtectionHysteresisC(previousHysteresis)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	ok := d.maintainLoopForced()
	d.publishStateChanged("heat_protection.updated")
	if !ok && d.getCapabilities().ChargingControl {
		d.fail(w, http.StatusInternalServerError, errors.New("heat protection settings were saved, but maintenance failed"))
		return
	}
	writeJSON(w, http.StatusCreated, "ok")
}

func (d *Daemon) setAutoDischarge(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Enabled    *bool `json:"enabled"`
		MinBattery *int  `json:"minBattery"`
	}
	if err := decodeJSON(r, &req); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	if req.Enabled == nil {
		d.fail(w, http.StatusBadRequest, errors.New("enabled is required"))
		return
	}
	if req.MinBattery != nil && (*req.MinBattery < config.MinAutoDischargeMinBattery || *req.MinBattery > config.MaxAutoDischargeMinBattery) {
		d.fail(w, http.StatusBadRequest, fmt.Errorf("minBattery must be between %d and %d", config.MinAutoDischargeMinBattery, config.MaxAutoDischargeMinBattery))
		return
	}
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	if d.chargeControlStopped {
		d.fail(w, http.StatusServiceUnavailable, errDaemonStopping)
		return
	}
	if !d.requireCapability(w, compatibility.FeatureAdapterControl) {
		return
	}
	conf := d.conf
	previousEnabled, previousMin := conf.AutoDischarge(), conf.AutoDischargeMinBattery()
	conf.SetAutoDischarge(*req.Enabled)
	if req.MinBattery != nil {
		conf.SetAutoDischargeMinBattery(*req.MinBattery)
	}
	if err := conf.Save(); err != nil {
		conf.SetAutoDischarge(previousEnabled)
		conf.SetAutoDischargeMinBattery(previousMin)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	ok := d.maintainLoopForced()
	d.publishStateChanged("auto_discharge.updated")
	if !ok {
		d.fail(w, http.StatusInternalServerError, errors.New("automatic discharge settings were saved, but maintenance failed"))
		return
	}
	writeJSON(w, http.StatusCreated, "ok")
}

func (d *Daemon) setMagSafeSleepOff(w http.ResponseWriter, r *http.Request) {
	var enabled *bool
	if err := decodeJSON(r, &enabled); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	if enabled == nil {
		d.fail(w, http.StatusBadRequest, errors.New("expected a boolean"))
		return
	}
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	if d.chargeControlStopped {
		d.fail(w, http.StatusServiceUnavailable, errDaemonStopping)
		return
	}
	if !d.requireCapability(w, compatibility.FeatureMagSafeLED) {
		return
	}
	previous := d.conf.TurnOffMagSafeLEDOnSleep()
	d.conf.SetTurnOffMagSafeLEDOnSleep(*enabled)
	if err := d.conf.Save(); err != nil {
		d.conf.SetTurnOffMagSafeLEDOnSleep(previous)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	d.publishStateChanged(stateChangedMagSafeUpdated)
	writeJSON(w, http.StatusCreated, "ok")
}

func (d *Daemon) getLowPowerMode(w http.ResponseWriter, _ *http.Request) {
	if d.lowPower == nil {
		writeJSON(w, http.StatusOK, lowpower.Status{})
		return
	}
	status, err := d.lowPower.Status()
	if err != nil {
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, status)
}

func (d *Daemon) setLowPowerMode(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Scope   string  `json:"scope"`
		Enabled *bool   `json:"enabled"`
		Mode    *string `json:"mode"`
	}
	if err := decodeJSON(r, &req); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	if (req.Enabled == nil) == (req.Mode == nil) {
		d.fail(w, http.StatusBadRequest, errors.New("provide exactly one of enabled or mode"))
		return
	}
	if req.Scope == "" {
		req.Scope = string(lowpower.ScopeAll)
	}
	scope, err := lowpower.ParseScope(req.Scope)
	if err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	if req.Mode != nil {
		mode, parseErr := lowpower.ParsePowerMode(*req.Mode)
		if parseErr != nil {
			d.fail(w, http.StatusBadRequest, parseErr)
			return
		}
		err = d.applyPowerMode(scope, mode)
	} else {
		err = d.applyLowPowerMode(scope, *req.Enabled)
	}
	if err != nil {
		status := http.StatusInternalServerError
		switch {
		case errors.Is(err, errLowPowerUnsupported), errors.Is(err, lowpower.ErrHighPowerUnsupported):
			status = http.StatusConflict
		case errors.Is(err, errDaemonStopping):
			status = http.StatusServiceUnavailable
		}
		d.fail(w, status, err)
		return
	}
	writeJSON(w, http.StatusCreated, "ok")
}

func (d *Daemon) applyLowPowerMode(scope lowpower.Scope, enabled bool) error {
	mode := lowpower.ModeAutomatic
	if enabled {
		mode = lowpower.ModeLow
	}
	return d.applyPowerMode(scope, mode)
}

func (d *Daemon) applyPowerMode(scope lowpower.Scope, mode lowpower.PowerMode) error {
	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	if d.chargeControlStopped {
		return errDaemonStopping
	}
	if d.lowPower == nil {
		return errLowPowerUnsupported
	}
	status, err := d.lowPower.Status()
	if err != nil {
		return err
	}
	if !status.Supported {
		return errLowPowerUnsupported
	}
	if controller, ok := d.lowPower.(lowpower.PowerModeController); ok {
		err = controller.SetMode(scope, mode)
	} else if mode == lowpower.ModeHigh {
		return lowpower.ErrHighPowerUnsupported
	} else {
		err = d.lowPower.Set(scope, mode == lowpower.ModeLow)
	}
	if err != nil {
		return err
	}
	if scope != lowpower.ScopeAC && d.lowPowerTracker != nil {
		// An explicit write takes over the battery setting, even if it sets
		// the same value automation previously set.
		d.lowPowerTracker = lowpower.NewAutoTracker(d.lowPower, lowpower.ScopeBattery)
		desired, err := d.automaticLowPowerDesired()
		d.lowPowerManualOverride = desired || err != nil
	}
	d.activity.record("power_mode", "Power mode set", fmt.Sprintf("%s for %s power", mode, scope))
	d.publishStateChanged("low_power_mode.updated")
	return nil
}

func (d *Daemon) setAutomaticLowPowerMode(w http.ResponseWriter, r *http.Request) {
	var req struct {
		OnDischarge  *bool `json:"onDischarge"`
		OnBattery    *bool `json:"onBattery"`
		BelowPercent *int  `json:"belowPercent"`
	}
	if err := decodeJSON(r, &req); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	if d.chargeControlStopped {
		d.fail(w, http.StatusServiceUnavailable, errDaemonStopping)
		return
	}
	conf := d.conf
	previousThreshold := conf.LowPowerModeBelowPercent()
	if req.BelowPercent != nil {
		if *req.BelowPercent < 0 || *req.BelowPercent > 100 {
			d.fail(w, http.StatusBadRequest, errors.New("belowPercent must be between 0 and 100"))
			return
		}
		conf.SetLowPowerModeBelowPercent(*req.BelowPercent)
	}
	previousDischarge, previousBattery := conf.LowPowerModeOnDischarge(), conf.LowPowerModeOnBattery()
	if req.OnDischarge != nil {
		conf.SetLowPowerModeOnDischarge(*req.OnDischarge)
	}
	if req.OnBattery != nil {
		conf.SetLowPowerModeOnBattery(*req.OnBattery)
	}
	if err := conf.Save(); err != nil {
		conf.SetLowPowerModeBelowPercent(previousThreshold)
		conf.SetLowPowerModeOnDischarge(previousDischarge)
		conf.SetLowPowerModeOnBattery(previousBattery)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	d.lowPowerManualOverride = false
	err := d.syncLowPowerMode()
	d.publishStateChanged("low_power_mode.updated")
	if err != nil {
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusCreated, "ok")
}

func (d *Daemon) getHistory(w http.ResponseWriter, r *http.Request) {
	if d.historyStore == nil {
		d.fail(w, http.StatusServiceUnavailable, errors.New("battery history is unavailable"))
		return
	}
	query := r.URL.Query()
	rangeSpec := query.Get("range")
	if rangeSpec == "" {
		rangeSpec = history.Range24h
	}
	maxPoints := history.DefaultMaxPoints
	if raw := query.Get("maxPoints"); raw != "" {
		var err error
		maxPoints, err = strconv.Atoi(raw)
		if err != nil || maxPoints <= 0 {
			d.fail(w, http.StatusBadRequest, errors.New("maxPoints must be a positive integer"))
			return
		}
	}
	result, err := d.historyStore.QueryRange(rangeSpec, maxPoints)
	if err != nil {
		status := http.StatusBadRequest
		var pathErr *os.PathError
		if errors.As(err, &pathErr) {
			status = http.StatusInternalServerError
		}
		d.fail(w, status, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (d *Daemon) listScheduleRules(w http.ResponseWriter, _ *http.Request) {
	if !d.requireRuleScheduler(w) {
		return
	}
	rules := d.ruleScheduler.List()
	if rules == nil {
		rules = []schedule.Rule{}
	}
	writeJSON(w, http.StatusOK, rules)
}

func (d *Daemon) upsertScheduleRule(w http.ResponseWriter, r *http.Request) {
	if !d.requireRuleScheduler(w) {
		return
	}
	var rule schedule.Rule
	if err := decodeJSON(r, &rule); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	status := http.StatusCreated
	if id := r.PathValue("id"); id != "" {
		if rule.ID != "" && rule.ID != id {
			d.fail(w, http.StatusBadRequest, errors.New("schedule ID must match the request path"))
			return
		}
		rule.ID = id
		status = http.StatusOK
	}
	// Execution bookkeeping belongs to the engine.
	rule.LastRunAt, rule.LastError = nil, ""
	saved, err := d.ruleScheduler.Upsert(rule)
	if err != nil {
		d.failScheduleRule(w, err)
		return
	}
	d.publishStateChanged("schedule.updated")
	writeJSON(w, status, saved)
}

func (d *Daemon) deleteScheduleRule(w http.ResponseWriter, r *http.Request) {
	if !d.requireRuleScheduler(w) {
		return
	}
	if err := d.ruleScheduler.Delete(r.PathValue("id")); err != nil {
		d.failScheduleRule(w, err)
		return
	}
	d.publishStateChanged("schedule.updated")
	writeJSON(w, http.StatusOK, "ok")
}

func (d *Daemon) setScheduleRuleEnabled(w http.ResponseWriter, r *http.Request) {
	if !d.requireRuleScheduler(w) {
		return
	}
	var enabled *bool
	if err := decodeJSON(r, &enabled); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	if enabled == nil {
		d.fail(w, http.StatusBadRequest, errors.New("expected a boolean"))
		return
	}
	saved, err := d.ruleScheduler.SetEnabled(r.PathValue("id"), *enabled)
	if err != nil {
		d.failScheduleRule(w, err)
		return
	}
	d.publishStateChanged("schedule.updated")
	writeJSON(w, http.StatusOK, saved)
}

func (d *Daemon) requireRuleScheduler(w http.ResponseWriter) bool {
	if d.ruleScheduler == nil {
		d.fail(w, http.StatusServiceUnavailable, errors.New("automation schedules are unavailable"))
		return false
	}
	return true
}

func (d *Daemon) failScheduleRule(w http.ResponseWriter, err error) {
	status := http.StatusInternalServerError
	switch {
	case errors.Is(err, schedule.ErrNotFound):
		status = http.StatusNotFound
	case errors.Is(err, schedule.ErrInvalidRule):
		status = http.StatusBadRequest
	}
	d.fail(w, status, err)
}
