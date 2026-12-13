package daemon

import (
	"errors"
	"fmt"
	"io"
	"log/slog"
	"math"
	"net/http"
	"time"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/powerinfo"
	"github.com/charlie0129/batt/pkg/powerui"
	"github.com/charlie0129/batt/pkg/smc"
	"github.com/charlie0129/batt/pkg/version"
)

func (d *Daemon) getConfig(w http.ResponseWriter, r *http.Request) {
	fc, err := config.NewRawFileConfigFromConfig(d.conf)
	if err != nil {
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, fc)
}

func (d *Daemon) getLimit(w http.ResponseWriter, r *http.Request) {
	d.loopMu.Lock()
	upper, _ := d.limits()
	d.loopMu.Unlock()
	writeJSON(w, http.StatusOK, upper)
}

func (d *Daemon) setLimit(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureChargingControl) {
		return
	}
	var l int
	if err := decodeJSON(r, &l); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	message, status, err := d.applyLimit(l)
	if err != nil {
		d.fail(w, status, err)
		return
	}
	writeJSON(w, status, message)
}

func (d *Daemon) applyLimit(l int) (string, int, error) {
	if l < 10 || l > 100 {
		err := fmt.Errorf("limit must be between 10 and 100, got %d", l)
		return "", http.StatusBadRequest, err
	}
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	if d.chargeControlStopped {
		return "", http.StatusServiceUnavailable, errDaemonStopping
	}
	caps := d.getCapabilities()
	if !caps.Supports(compatibility.FeatureChargingControl) {
		return "", http.StatusConflict, unsupportedFeature(compatibility.FeatureChargingControl)
	}
	if !caps.SupportsLimit(l) {
		err := fmt.Errorf("this Mac only offers charge limits of %s, got %d", compatibility.FormatLimits(caps.SupportedLimits), l)
		return "", http.StatusBadRequest, err
	}

	if d.calibrationOwnsChargeLimit() {
		err := ErrCalibrationControlsChargeLimit
		return "", http.StatusBadRequest, err
	}

	conf := d.conf
	previousLimit, previousLower := conf.UpperLimit(), conf.LowerLimit()
	delta := previousLimit - previousLower
	if caps.ChargeControlMode != compatibility.ChargeControlNative && l-delta < 11 {
		err := fmt.Errorf("upper limit must be greater than lower limit + 10, got %d", l-delta)
		return "", http.StatusBadRequest, err
	}
	// Native control ignores the saved delta, but the shared config still
	// requires a nonnegative lower limit when changing the upper limit.
	if caps.ChargeControlMode == compatibility.ChargeControlNative && l < delta {
		conf.SetLowerLimit(previousLimit - (l - 1))
	}
	previousUntil, previousPreLimit := conf.DisableUntil(), conf.PreDisableLimit()
	conf.SetUpperLimit(l)
	// An explicit limit change overrides any pending scheduled re-enabling.
	conf.ClearDisableTimer()
	superseded := d.supersedeChargeOnce()
	if err := conf.Save(); err != nil {
		conf.SetUpperLimit(previousLimit)
		if conf.LowerLimit() != previousLower {
			conf.SetLowerLimit(previousLower)
		}
		if previousUntil.IsZero() {
			conf.ClearDisableTimer()
		} else {
			conf.SetDisableTimer(previousUntil, previousPreLimit)
		}
		if superseded != 0 {
			conf.SetChargeOnceTarget(superseded)
		}
		slog.Error("saveConfig failed", "error", err)
		return "", http.StatusInternalServerError, err
	}
	d.pauseProfileForLimit()
	d.reportSupersededChargeOnce(superseded, fmt.Sprintf("charge limit set to %d%%", l))
	if l != previousLimit {
		d.activity.record("limit", "Charge limit changed", fmt.Sprintf("%d%% to %d%%", previousLimit, l))
	}

	slog.Info(fmt.Sprintf("set charging limit to %d", l))

	var msg string
	charge, err := d.smc.GetBatteryCharge()
	switch {
	case caps.ChargeControlMode == compatibility.ChargeControlNative:
		msg = fmt.Sprintf("set charging limit to %d%%", l)
		if err == nil {
			msg += fmt.Sprintf(", current charge: %d%%", charge)
		}
		msg += ". macOS resumes charging once the battery drops about 5% below the limit."
		if err == nil && charge > l {
			msg += " Current charge is above the limit; macOS may use battery power to discharge toward the target."
		}
	case err != nil:
		msg = fmt.Sprintf("set upper/lower charging limit to %d%%/%d%%", conf.UpperLimit(), conf.LowerLimit())
	default:
		msg = fmt.Sprintf("set upper/lower charging limit to %d%%/%d%%, current charge: %d%%", conf.UpperLimit(), conf.LowerLimit(), charge)
		if charge > conf.UpperLimit() {
			switch {
			case d.isManagedChargeControl():
				msg += ". Current charge is above the limit; macOS may use battery power until it falls within the configured range."
			case caps.ChargeControlMode == compatibility.ChargeControlAdapter:
				msg += ". Current charge is above the limit, so batt will cut wall power and run from the battery until it drops to the lower limit."
			default:
				msg += ". Current charge is above the limit, so your computer will use power from the wall only. Battery charge will remain the same."
			}
		}
	}

	if l >= 100 {
		msg = "set charging limit to 100%. batt will not control charging anymore."
	}

	// Immediate single maintain loop, to avoid waiting for the next loop
	if applied := d.maintainLoopForced(); !applied && caps.NativeExactTargets {
		err := fmt.Errorf("limit %d%% was saved, but applying it failed; inspect the daemon log and battery status", l)
		return "", http.StatusInternalServerError, err
	}
	if notice := d.pendingNativeLimitNotice(l); notice != "" {
		msg += " " + notice
	}

	d.publishStateChanged(stateChangedLimitUpdated)
	return msg, http.StatusCreated, nil
}

// resolveDisableLimit returns the limit to restore once a temporary disable
// elapses. A pending timer is rescheduled with the limit it already saved. It
// reports false when batt is disabled with no limit left to restore.
func resolveDisableLimit(conf config.Config) (int, bool) {
	if limit := conf.UpperLimit(); limit < 100 {
		return limit, true
	}

	if conf.DisableUntil().IsZero() {
		return 0, false
	}

	limit := conf.PreDisableLimit()
	if limit < 10 || limit > 100 {
		return 0, false
	}

	return limit, true
}

func (d *Daemon) setDisableFor(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureChargingControl) {
		return
	}
	var raw string
	if err := decodeJSON(r, &raw); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	dur, err := time.ParseDuration(raw)
	if err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	if dur <= 0 {
		err := fmt.Errorf("duration must be positive, got %s", dur)
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()

	if d.calibrationOwnsChargeLimit() {
		err := ErrCalibrationControlsChargeLimit
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	conf := d.conf
	prevLimit, ok := resolveDisableLimit(conf)
	if !ok {
		err := fmt.Errorf("batt is already disabled and no previous charge limit is recorded, nothing to restore. Set a limit first with 'batt limit <percentage>'")
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	until := time.Now().Add(dur).Truncate(time.Second)
	previousLimit := conf.UpperLimit()
	previousUntil, previousPreLimit := conf.DisableUntil(), conf.PreDisableLimit()
	superseded := d.supersedeChargeOnce()
	conf.SetUpperLimit(100)
	conf.SetDisableTimer(until, prevLimit)
	if err := conf.Save(); err != nil {
		conf.SetUpperLimit(previousLimit)
		if previousUntil.IsZero() {
			conf.ClearDisableTimer()
		} else {
			conf.SetDisableTimer(previousUntil, previousPreLimit)
		}
		if superseded != 0 {
			conf.SetChargeOnceTarget(superseded)
		}
		slog.Error("saveConfig failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	d.reportSupersededChargeOnce(superseded, "charge limit temporarily disabled")
	d.activity.record("limit", "Charge limit temporarily disabled", fmt.Sprintf("Restores to %d%% at %s", prevLimit, until.Format(time.RFC3339)))

	slog.Info("disabled batt temporarily",
		"until", until.Format(time.DateTime),
		"prevLimit", prevLimit,
	)

	if applied := d.maintainLoopForced(); !applied && d.getCapabilities().NativeExactTargets {
		err := fmt.Errorf("temporary disable was saved, but releasing charge control failed; the daemon will retry")
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	d.publishStateChanged(stateChangedDisableUpdated)
	writeJSON(w, http.StatusCreated, fmt.Sprintf("batt disabled, charge limit will be restored to %d%% at %s", prevLimit, until.Format(time.DateTime)))
}

// setBoolSetting is the shared body of the simple boolean setters: it binds
// the request, applies set, and persists the config.
func (d *Daemon) setBoolSetting(w http.ResponseWriter, r *http.Request, feature compatibility.Feature, name string, set func(bool)) {
	if !d.requireCapability(w, feature) {
		return
	}
	var value bool
	if err := decodeJSON(r, &value); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	set(value)
	if err := d.conf.Save(); err != nil {
		slog.Error("saveConfig failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	slog.Info(fmt.Sprintf("set %s to %t", name, value))

	d.publishStateChanged(stateChangedSleepConfig)
	writeJSON(w, http.StatusCreated, "ok")
}

func (d *Daemon) setPreventIdleSleep(w http.ResponseWriter, r *http.Request) {
	d.setBoolSetting(w, r, compatibility.FeatureSleepHooks, "prevent idle sleep", d.conf.SetPreventIdleSleep)
}

func (d *Daemon) setDisableChargingPreSleep(w http.ResponseWriter, r *http.Request) {
	d.setBoolSetting(w, r, compatibility.FeatureSleepHooks, "disable charging pre sleep", d.conf.SetDisableChargingPreSleep)
}

func (d *Daemon) setPreventSystemSleep(w http.ResponseWriter, r *http.Request) {
	d.setBoolSetting(w, r, compatibility.FeatureSleepHooks, "prevent system sleep", d.conf.SetPreventSystemSleep)
}

func (d *Daemon) setAllowDisplaySleep(w http.ResponseWriter, r *http.Request) {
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
	previous := d.conf.AllowDisplaySleep()
	d.conf.SetAllowDisplaySleep(*enabled)
	if err := d.conf.Save(); err != nil {
		d.conf.SetAllowDisplaySleep(previous)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	if d.conf.PreventSystemSleep() {
		d.maintainLoopForced()
	}
	d.publishStateChanged(stateChangedSleepConfig)
	writeJSON(w, http.StatusCreated, "ok")
}

func (d *Daemon) setPreventSleepOnAdapterDisable(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureAdapterSleepPolicy) {
		return
	}
	var requested bool
	if err := decodeJSON(r, &requested); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()

	d.adapterPolicyMu.Lock()
	defer d.adapterPolicyMu.Unlock()

	adapterEnabled, err := d.smc.IsAdapterEnabled()
	if err != nil {
		slog.Error("failed to check adapter state for prevent-sleep setting", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	conf := d.conf
	current := conf.PreventSleepOnAdapterDisable()

	if requested {
		if !adapterEnabled {
			if err := d.holds.hold(sleepHoldAdapter); err != nil {
				slog.Error("failed to acquire sleep hold before saving config", "error", err)
				d.fail(w, http.StatusInternalServerError, err)
				return
			}
		}
		conf.SetPreventSleepOnAdapterDisable(true)
		if err := conf.Save(); err != nil {
			conf.SetPreventSleepOnAdapterDisable(current)
			if !adapterEnabled && !current {
				_ = d.holds.release(sleepHoldAdapter)
			}
			slog.Error("saveConfig failed", "error", err)
			d.fail(w, http.StatusInternalServerError, err)
			return
		}
	} else {
		conf.SetPreventSleepOnAdapterDisable(false)
		if err := conf.Save(); err != nil {
			conf.SetPreventSleepOnAdapterDisable(current)
			slog.Error("saveConfig failed", "error", err)
			d.fail(w, http.StatusInternalServerError, err)
			return
		}
		if err := d.holds.release(sleepHoldAdapter); err != nil {
			slog.Error("failed to release sleep hold after disabling setting", "error", err)
			d.fail(w, http.StatusInternalServerError, err)
			return
		}
	}

	slog.Info(fmt.Sprintf("set prevent sleep on adapter disable to %t", requested))

	d.publishStateChanged(stateChangedSleepConfig)
	writeJSON(w, http.StatusCreated, "ok")
}

func (d *Daemon) setAdapter(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureAdapterControl) {
		return
	}
	var enable bool
	if err := decodeJSON(r, &enable); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	message, status, err := d.applyAdapter(enable, 0, nil)
	if err != nil {
		d.fail(w, status, err)
		return
	}
	writeJSON(w, status, message)
}

func (d *Daemon) setAdapterDisableFor(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureAdapterControl) {
		return
	}
	var raw string
	if err := decodeJSON(r, &raw); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	dur, err := time.ParseDuration(raw)
	if err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	if dur <= 0 {
		err := fmt.Errorf("duration must be positive, got %s", dur)
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	message, status, err := d.applyAdapter(false, dur, nil)
	if err != nil {
		d.fail(w, status, err)
		return
	}
	writeJSON(w, status, message)
}

// applyAdapter handles explicit adapter requests, including automation rules.
// The explicit operation takes ownership from automatic discharge only after
// the hardware accepts it.
func (d *Daemon) applyAdapter(enable bool, duration time.Duration, target *int) (string, int, error) {
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	if d.chargeControlStopped {
		return "", http.StatusServiceUnavailable, errDaemonStopping
	}
	if !d.getCapabilities().Supports(compatibility.FeatureAdapterControl) {
		return "", http.StatusConflict, unsupportedFeature(compatibility.FeatureAdapterControl)
	}
	if d.calibrationOwnsChargeLimit() {
		return "", http.StatusBadRequest, ErrCalibrationControlsAdapter
	}

	conf := d.conf
	if !enable && conf.ChargeOnceTarget() != 0 {
		return "", http.StatusBadRequest, ErrChargeOnceInProgress
	}
	if enable {
		if err := d.enableAdapter(); err != nil {
			return "", http.StatusInternalServerError, err
		}
		d.setManualDischargeActive(false)
	}
	previousUntil, previousTarget := conf.AdapterDisableUntil(), conf.AdapterDisableTarget()
	var until time.Time
	if duration > 0 {
		until = time.Now().Add(duration).Truncate(time.Second)
		conf.SetAdapterDisableTimer(until)
	} else {
		conf.ClearAdapterDisableTimer()
	}
	conf.SetAdapterDisableTarget(target)
	rollbackDisable := func() {
		conf.SetAdapterDisableTarget(previousTarget)
		if previousUntil.IsZero() {
			conf.ClearAdapterDisableTimer()
		} else {
			conf.SetAdapterDisableTimer(previousUntil)
		}
	}

	// Persist a recovery deadline before cutting wall power.
	if err := conf.Save(); err != nil {
		rollbackDisable()
		if enable {
			d.clearAutoDischarge()
		}
		return "", http.StatusInternalServerError, err
	}
	if !enable {
		if err := d.disableAdapter(); err != nil {
			rollbackDisable()
			if saveErr := conf.Save(); saveErr != nil {
				err = errors.Join(err, saveErr)
			}
			return "", http.StatusInternalServerError, err
		}
	}

	d.clearAutoDischarge()
	if !enable {
		d.setManualDischargeActive(true)
	}
	if err := d.syncLowPowerMode(); err != nil {
		slog.Error("failed to sync automatic Low Power Mode after changing the adapter", "error", err)
	}
	d.publishStateChanged(stateChangedAdapterUpdated)
	if !until.IsZero() {
		return fmt.Sprintf("power adapter disabled, it will be enabled at %s", until.Format(time.DateTime)), http.StatusCreated, nil
	}
	return "ok", http.StatusCreated, nil
}

func (d *Daemon) getAdapter(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureAdapterControl) {
		return
	}
	enabled, err := d.smc.IsAdapterEnabled()
	if err != nil {
		slog.Error("getAdapter failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	writeJSON(w, http.StatusOK, enabled)
}

func (d *Daemon) getCharging(w http.ResponseWriter, r *http.Request) {
	caps := d.getCapabilities()
	if caps.ChargeControlMode != compatibility.ChargeControlLegacy {
		err := fmt.Errorf("direct charging state is not available in %s charge-control mode", caps.ChargeControlMode)
		d.fail(w, http.StatusConflict, err)
		return
	}
	charging, err := d.smc.IsChargingEnabled()
	if err != nil {
		slog.Error("getCharging failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	writeJSON(w, http.StatusOK, charging)
}

func (d *Daemon) getBatteryInfo(w http.ResponseWriter, r *http.Request) {
	b, err := d.battery.Snapshot()
	if err != nil {
		slog.Error("getBatteryInfo failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	var state powerinfo.BatteryState
	switch {
	case b.FullyCharged:
		state = powerinfo.Full
	case b.Charging:
		state = powerinfo.Charging
	default:
		state = powerinfo.Discharging
	}

	resp := powerinfo.Battery{
		State:          state,
		DesignCapacity: b.DesignCapacity,
		MaxCapacity:    b.MaxCapacity,
		ChargeRate:     int(math.Round(b.BatteryPower() * 1000)),
		DesignVoltage:  b.Voltage,
	}
	if d.getCapabilities().ChargeControlMode == compatibility.ChargeControlNative {
		if active, err := d.battery.FullChargeOverride(); err == nil {
			resp.ChargingToFullOverride = &active
		} else {
			slog.Debug("Full-charge override state unavailable", "error", err)
		}
	}
	if d.getCapabilities().NativeExactTargets {
		// macOS applies no charge limit on battery power, so nothing waits there.
		pending := d.pendingNativeLimit.Load() != 0 && !d.onBattery()
		resp.ChargeLimitPending = &pending
	}

	writeJSON(w, http.StatusOK, resp)
}

func (d *Daemon) setLowerLimitDelta(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureLowerLimit) {
		return
	}
	var delta int
	if err := decodeJSON(r, &delta); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()

	conf := d.conf
	if delta < 0 {
		err := fmt.Errorf("lower limit delta must be non-negative, got %d", delta)
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	if conf.UpperLimit()-delta < 10 {
		err := fmt.Errorf("lower limit delta must be less than limit - 10, got %d", delta)
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	conf.SetLowerLimit(conf.UpperLimit() - delta)
	if err := conf.Save(); err != nil {
		slog.Error("saveConfig failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	d.pauseProfileForLimit()
	ret := fmt.Sprintf("set lower limit delta to %d, current upper/lower limit is %d%%/%d%%", delta, conf.UpperLimit(), conf.LowerLimit())
	slog.Info(ret)
	d.maintainLoopForced()

	d.publishStateChanged(stateChangedLowerLimitUpdated)
	writeJSON(w, http.StatusCreated, ret)
}

func (d *Daemon) setControlMagSafeLED(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureMagSafeLED) {
		return
	}
	// Check if MasSafe is supported first. If not, return error.
	if !d.smc.CheckMagSafeExistence() {
		slog.Error("setControlMagSafeLED called but there is no MasSafe LED on this device")
		err := fmt.Errorf("there is no MasSafe on this device. You can only enable this setting on a compatible device, e.g. MacBook Pro 14-inch 2021")
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	var mode config.ControlMagSafeMode
	if err := decodeJSON(r, &mode); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	if !d.requireCapability(w, compatibility.FeatureMagSafeLED) {
		return
	}

	d.conf.SetControlMagSafeLED(mode)
	if err := d.conf.Save(); err != nil {
		slog.Error("saveConfig failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	if !d.magSafeSleepOff && !d.chargeControlStopped && d.isManagedChargeControl() && mode == config.ControlMagSafeModeDisabled {
		if err := d.smc.SetMagSafeLedState(smc.LEDSystem); err != nil {
			slog.Error("failed to return MagSafe LED control to the system", "error", err)
			d.fail(w, http.StatusInternalServerError, err)
			return
		}
	}

	slog.Info(fmt.Sprintf("set control MagSafe LED to %s", mode))

	d.publishStateChanged(stateChangedMagSafeUpdated)
	writeJSON(w, http.StatusCreated, fmt.Sprintf("ControlMagSafeLED set to %s. You should be able to see the effect in a few minutes.", mode))
}

func (d *Daemon) getCurrentCharge(w http.ResponseWriter, r *http.Request) {
	charge, err := d.smc.GetBatteryCharge()
	if err != nil {
		slog.Error("getCurrentCharge failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	writeJSON(w, http.StatusOK, charge)
}

func (d *Daemon) getPluggedIn(w http.ResponseWriter, r *http.Request) {
	pluggedIn, err := d.smc.IsPluggedIn()
	if err != nil {
		slog.Error("getPluggedIn failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	writeJSON(w, http.StatusOK, pluggedIn)
}

func (d *Daemon) getChargingControlCapable(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, d.getCapabilities().ChargingControl)
}

func (d *Daemon) setAdapterMode(w http.ResponseWriter, r *http.Request) {
	var enabled bool
	if err := decodeJSON(r, &enabled); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()

	conf := d.conf
	previous := conf.AdapterMode()
	previousTarget := conf.ChargeOnceTarget()
	conf.SetAdapterMode(enabled)
	// Native macOS cannot force a one-time target below 100%. Cancel such an
	// adapter-mode target in the same config update as the mode change.
	clearTarget := previousTarget > 0 && previousTarget < 100 &&
		d.getCapabilities().ChargeControlMode == compatibility.ChargeControlAdapter &&
		d.detectCapabilities().ChargeControlMode == compatibility.ChargeControlNative
	if clearTarget {
		conf.ClearChargeOnceTarget()
	}
	if err := conf.Save(); err != nil {
		conf.SetAdapterMode(previous)
		if clearTarget {
			conf.SetChargeOnceTarget(previousTarget)
		}
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	if err := d.reapplyChargeControlMode(); err != nil {
		conf.SetAdapterMode(previous)
		if clearTarget {
			conf.SetChargeOnceTarget(previousTarget)
		}
		if saveErr := conf.Save(); saveErr != nil {
			err = fmt.Errorf("%w; failed to save adapter mode rollback: %v", err, saveErr)
		}
		d.fail(w, http.StatusInternalServerError, err)
		return
	}
	if clearTarget {
		d.reportSupersededChargeOnce(previousTarget, "adapter mode disabled")
	}
	d.publishStateChanged(stateChangedAdapterMode)
	writeJSON(w, http.StatusCreated, fmt.Sprintf("adapter mode set to %t, charge control is now %s", enabled, d.getCapabilities().ChargeControlMode))
}

func (d *Daemon) getVersion(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, version.Version)
}

// TelemetryState is the daemon's own view of the machine: the live values the
// GUI shows next to the power and calibration blocks. Live reads that fail are
// omitted rather than failing the whole response, so one unreadable SMC key
// never blanks the GUI.
type TelemetryState struct {
	Smart          *smartStatus `json:"smart,omitempty"`
	CurrentCharge  *int         `json:"currentCharge,omitempty"`
	PluggedIn      *bool        `json:"pluggedIn,omitempty"`
	Charging       *bool        `json:"charging,omitempty"`
	AdapterEnabled *bool        `json:"adapterEnabled,omitempty"`
	UpperLimit     int          `json:"upperLimit"`
	LowerLimit     int          `json:"lowerLimit"`
	// ChargeControlMode is how batt enforces the limit on this Mac.
	ChargeControlMode    compatibility.ChargeControlMode `json:"chargeControlMode"`
	Capabilities         compatibility.Capabilities      `json:"capabilities"`
	Config               *config.RawFileConfig           `json:"config,omitempty"`
	Version              string                          `json:"version"`
	UpdatedAt            time.Time                       `json:"updatedAt"`
	HeatProtectionActive bool                            `json:"heatProtectionActive"`
	AutoDischargeActive  bool                            `json:"autoDischargeActive"`
	BatteryTemperatureC  float64                         `json:"batteryTemperatureC,omitempty"`
	LowPowerMode         *lowpower.Status                `json:"lowPowerMode,omitempty"`
	StatusMode           string                          `json:"statusMode"`
}

// telemetryState builds the daemon's state block for /telemetry. Every live
// SMC read is best-effort: a failed read logs and leaves that field out.
func (d *Daemon) telemetryState() TelemetryState {
	d.loopMu.Lock()
	b, batteryErr := d.battery.Snapshot()
	state := d.readTelemetryState(b, batteryErr == nil)
	d.loopMu.Unlock()
	if d.lowPower != nil {
		if status, err := d.lowPower.Status(); err == nil {
			state.LowPowerMode = &status
		} else {
			slog.Debug("Low Power Mode unavailable for unified telemetry", "error", err)
		}
	}
	if raw, err := config.NewRawFileConfigFromConfig(d.conf); err != nil {
		slog.Warn("config unavailable for unified telemetry", "error", err)
	} else {
		state.Config = raw
	}
	return state
}

// readTelemetryState reads the state shared by live telemetry and history.
func (d *Daemon) readTelemetryState(b BatterySnapshot, hasSnapshot bool) TelemetryState {
	caps := d.getCapabilities()
	upper, lower := d.limits()
	state := TelemetryState{
		Smart:                d.smartStatus(time.Now().Unix()),
		UpperLimit:           upper,
		LowerLimit:           lower,
		ChargeControlMode:    caps.ChargeControlMode,
		Capabilities:         caps,
		Version:              version.Version,
		UpdatedAt:            time.Now().UTC(),
		HeatProtectionActive: d.heatProtectionActive,
		AutoDischargeActive:  d.autoDischargeActive,
		BatteryTemperatureC:  d.batteryTemperature(b),
	}

	if charge, err := d.smc.GetBatteryCharge(); err != nil {
		slog.Warn("current charge unavailable for unified telemetry", "error", err)
	} else {
		state.CurrentCharge = &charge
	}
	if pluggedIn, err := d.smc.IsPluggedIn(); err != nil {
		slog.Warn("plugged-in state unavailable for unified telemetry", "error", err)
	} else {
		state.PluggedIn = &pluggedIn
	}
	if charging, err := d.smc.IsChargingEnabled(); err == nil {
		state.Charging = &charging
	} else if hasSnapshot {
		state.Charging = &b.Charging
	}

	if adapterEnabled, err := d.smc.IsAdapterEnabled(); err != nil {
		slog.Debug("adapter state unavailable for unified telemetry", "error", err)
	} else {
		state.AdapterEnabled = &adapterEnabled
	}

	state.StatusMode = d.statusMode(state, b, hasSnapshot)
	return state
}

// powerTelemetry builds the GUI's simplified telemetry from a battery snapshot.
func (d *Daemon) powerTelemetry() (powerinfo.PowerTelemetry, error) {
	var telemetry powerinfo.PowerTelemetry
	b, err := d.battery.Snapshot()
	if err != nil {
		return telemetry, err
	}

	telemetry.Adapter.InputVoltage = b.InputVoltage
	telemetry.Adapter.InputAmperage = b.InputAmperage
	telemetry.Adapter.RatedWatts = b.AdapterRatedWatts
	telemetry.Adapter.RatedVoltage = b.AdapterRatedVoltage
	telemetry.Adapter.RatedAmperage = b.AdapterRatedAmperage
	telemetry.Adapter.Name = b.AdapterName
	telemetry.Adapter.IsWireless = b.AdapterIsWireless
	telemetry.Adapter.ExternalConnected = b.ExternalConnected
	telemetry.Adapter.PDProfiles = b.AdapterPDProfiles
	if b.AdapterActivePDIndex >= 0 && len(b.AdapterPDProfiles) > 0 {
		telemetry.Adapter.ActivePDIndex = b.AdapterActivePDIndex + 1
	}
	telemetry.Adapter.PMUConfiguredMA = b.PMUConfiguredMA
	telemetry.Adapter.ChargerID = b.ChargerID
	telemetry.Adapter.SlowChargingReason = b.SlowChargingReason
	telemetry.Adapter.NotChargingReason = b.NotChargingReason

	telemetry.Battery.CycleCount = b.CycleCount
	telemetry.Battery.DesignCycleCount = b.DesignCycleCount
	telemetry.Battery.TemperatureC = d.batteryTemperature(b)
	telemetry.Battery.Voltage = b.Voltage
	telemetry.Battery.Amperage = b.Amperage
	telemetry.Battery.DesignCapacity = b.DesignCapacity
	telemetry.Battery.MaxCapacity = b.MaxCapacity
	telemetry.Battery.NominalChargeCapacity = b.NominalChargeCapacity
	telemetry.Battery.RawCurrentCapacity = b.RawCurrentCapacity
	telemetry.Battery.SystemChargePercent = b.SystemChargePercent
	telemetry.Battery.RawChargePercent = b.RawChargePercent()
	telemetry.Battery.Charging = b.Charging
	telemetry.Battery.FullyCharged = b.FullyCharged
	telemetry.Battery.TimeRemainingMinutes = b.TimeRemainingMinutes
	telemetry.Battery.DeviceName = b.DeviceName
	telemetry.Battery.Manufacturer = b.Manufacturer
	telemetry.Battery.Serial = b.Serial
	telemetry.Battery.CellCount = len(b.CellVoltagesMV)
	telemetry.Battery.CellVoltagesMV = b.CellVoltagesMV
	telemetry.Battery.CellImbalanceMV = b.CellImbalanceMV()
	telemetry.Battery.InternalResistanceMOhm = b.InternalResistanceMOhm
	telemetry.Battery.PermanentFailureStatus = b.PermanentFailureStatus
	telemetry.Battery.CellDisconnectCount = b.CellDisconnectCount
	telemetry.Battery.PackReserveMAh = b.PackReserveMAh
	telemetry.Battery.DailyMinSoc = b.DailyMinSoc
	telemetry.Battery.DailyMaxSoc = b.DailyMaxSoc
	telemetry.Battery.ChargingTargetVoltageV = b.ChargingTargetVoltageV
	telemetry.Battery.TimeChargingThermallyLimitedSec = b.TimeChargingThermallyLimitedSec
	telemetry.Battery.LifetimeOperatingMinutes = b.LifetimeOperatingMinutes
	if b.HasLifetimeTemp {
		telemetry.Battery.LifetimeMinTempC = b.LifetimeMinTempC
		telemetry.Battery.LifetimeAvgTempC = b.LifetimeAvgTempC
		telemetry.Battery.LifetimeMaxTempC = b.LifetimeMaxTempC
	}
	telemetry.Battery.LifetimeMinPackVoltageV = b.LifetimeMinPackVoltageV
	telemetry.Battery.LifetimeMaxPackVoltageV = b.LifetimeMaxPackVoltageV
	telemetry.Battery.LifetimeMaxChargeCurrentA = b.LifetimeMaxChargeCurrentA
	telemetry.Battery.LifetimeMaxDischargeCurrentA = b.LifetimeMaxDischargeCurrentA

	telemetry.Calculations.ACPower = b.AdapterPower()
	telemetry.Calculations.BatteryPower = b.BatteryPower()
	telemetry.Calculations.SystemPower = b.SystemPower()
	telemetry.Calculations.HealthByMaxCapacity = b.Health()
	telemetry.Calculations.HealthByNominalCapacity = b.NominalHealth()
	if b.HasEfficiencyLoss {
		telemetry.Calculations.EfficiencyLossW = b.EfficiencyLossW
		telemetry.Calculations.AdapterEfficiencyPercent = b.AdapterEfficiencyPercent()
	}
	telemetry.Calculations.DesignEnergyWh = b.EnergyWh(b.DesignCapacity)
	telemetry.Calculations.MaxEnergyWh = b.EnergyWh(b.MaxCapacity)
	telemetry.Calculations.CurrentEnergyWh = b.EnergyWh(b.RawCurrentCapacity)
	telemetry.Calculations.WearPercent = b.WearPercent()
	telemetry.Calculations.CycleUsagePercent = b.CycleUsagePercent()
	return telemetry, nil
}

func (d *Daemon) getPowerTelemetry(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Deprecated", "true")
	w.Header().Set("X-Deprecation-Info", "Use /telemetry?power=1 instead; /power-telemetry will be removed in a future release")
	snapshot, err := d.powerTelemetry()
	if err != nil {
		slog.Error("getPowerTelemetry failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	writeJSON(w, http.StatusOK, snapshot)
}

// Unified telemetry endpoint: /telemetry?power=1&calibration=1&state=1 (flags optional; default all)
func (d *Daemon) getUnifiedTelemetry(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	wantPower := query.Get("power") != "0"
	wantCal := query.Get("calibration") != "0"
	wantState := query.Get("state") != "0"

	resp := map[string]any{}

	if wantPower {
		snapshot, err := d.powerTelemetry()
		if err != nil {
			slog.Warn("power telemetry unavailable for unified telemetry", "error", err)
		} else {
			resp["power"] = snapshot
		}
	}

	if wantCal && d.getCapabilities().Calibration {
		resp["calibration"] = d.getCalibrationStatus()
	}

	if wantState {
		resp["state"] = d.telemetryState()
	}

	// Add deprecation header if caller still hitting legacy endpoints (not detectable here), but we can add a generic hint.
	w.Header().Set("X-Batt-Telemetry-Version", "1")
	writeJSON(w, http.StatusOK, resp)
}

// SSE endpoint: streams daemon events (first: calibration phase changes)
func (d *Daemon) getEventStream(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")

	flusher, ok := w.(http.Flusher)
	if !ok {
		d.fail(w, http.StatusInternalServerError, errors.New("streaming is not supported"))
		return
	}

	ch := d.hub.Subscribe()
	defer d.hub.Unsubscribe(ch)

	// Notify client that stream is open and suggest retry interval
	if _, err := io.WriteString(w, "retry: 10000\n"); err != nil {
		slog.Warn("failed to write initial retry for SSE stream", "error", err)
		return
	}
	if _, err := io.WriteString(w, ":ok\n\n"); err != nil {
		slog.Warn("failed to write initial comment for SSE stream", "error", err)
		return
	}
	flusher.Flush()

	// Heartbeat ticker: send SSE comment periodically to keep the connection alive
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()

	// Stream loop
	for {
		select {
		case <-r.Context().Done():
			return
		case <-ticker.C:
			// SSE comment line as heartbeat
			_, _ = io.WriteString(w, ":ping\n\n")
			flusher.Flush()
		case msg, ok := <-ch:
			if !ok {
				return
			}
			// SSE frame: event + data
			if msg.Name != "" {
				_, _ = io.WriteString(w, "event: "+msg.Name+"\n")
			}
			_, _ = io.WriteString(w, "data: ")
			_, _ = w.Write(msg.Data)
			_, _ = io.WriteString(w, "\n\n")
			flusher.Flush()
		}
	}
}

// ===== One-Time Charge Handlers =====

func (d *Daemon) postChargeOnceToLimit(w http.ResponseWriter, _ *http.Request) {
	d.startChargeOnceRequest(w, false, nil)
}

func (d *Daemon) postChargeOnceToFull(w http.ResponseWriter, _ *http.Request) {
	d.startChargeOnceRequest(w, true, nil)
}

func (d *Daemon) postChargeOnceToTarget(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Target *int `json:"target"`
	}
	if err := decodeJSON(r, &req); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	if req.Target == nil {
		d.fail(w, http.StatusBadRequest, errors.New("target is required"))
		return
	}
	d.startChargeOnceRequest(w, false, req.Target)
}

func (d *Daemon) startChargeOnceRequest(w http.ResponseWriter, full bool, customTarget *int) {
	if !d.requireCapability(w, compatibility.FeatureChargingControl) {
		return
	}

	message, status, err := d.applyChargeOnce(full, customTarget)
	if err != nil {
		d.fail(w, status, err)
		return
	}
	writeJSON(w, status, message)
}

func (d *Daemon) applyChargeOnce(full bool, customTarget *int) (string, int, error) {
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	return d.applyChargeOnceLocked(full, customTarget, false)
}
func (d *Daemon) applyChargeOnceLocked(full bool, customTarget *int, ready bool) (string, int, error) {

	if d.chargeControlStopped {
		return "", http.StatusServiceUnavailable, errDaemonStopping
	}
	if !d.getCapabilities().Supports(compatibility.FeatureChargingControl) {
		return "", http.StatusConflict, unsupportedFeature(compatibility.FeatureChargingControl)
	}

	// Conflicts come first: a pending temporary disable also reads as a
	// disabled charge limit, and naming the conflict tells the user what to do.
	if err := d.chargeOnceConflict(); err != nil {
		// A conflict is the caller's to resolve. A failed check is ours.
		var checkErr *chargeOnceCheckError
		if errors.As(err, &checkErr) {
			slog.Error("chargeOnceConflict failed", "error", err)
			return "", http.StatusInternalServerError, err
		}
		return "", http.StatusBadRequest, err
	}

	conf := d.conf
	limit, _ := d.limits()
	target, err := resolveChargeOnceTarget(conf, full)
	if d.profile() != nil {
		target, err = resolveTargetForLimit(limit, full)
	}
	if err != nil {
		return "", http.StatusBadRequest, err
	}
	if customTarget != nil {
		minimum := max(limit+1, 11)
		if *customTarget < minimum || *customTarget > 100 {
			err := fmt.Errorf("target must be between %d and 100", minimum)
			return "", http.StatusBadRequest, err
		}
		target = *customTarget
	}
	mode := d.getCapabilities().ChargeControlMode
	if mode == compatibility.ChargeControlNative {
		if customTarget != nil && target < 100 && !ready {
			err := errors.New("a one-time charge below 100% is not available in native charge control mode")
			return "", http.StatusConflict, err
		}
		if customTarget == nil && !full {
			return "", http.StatusConflict, ErrNativeChargeNow
		}
	}

	charge, err := d.smc.GetBatteryCharge()
	if err != nil {
		slog.Error("GetBatteryCharge failed", "error", err)
		return "", http.StatusInternalServerError, err
	}

	// Admission asks the same question completion does, so a charge the next
	// maintain loop would end right away is refused instead of started.
	if d.chargeOnceReachedTarget(target, charge) {
		err := fmt.Errorf("battery is already at %d%%, so a one-time charge to %d%% would end immediately", charge, target)
		return "", http.StatusBadRequest, err
	}

	// Adapter mode must not inherit a native macOS limit from a previous mode
	// or reboot. Remember the previous value in case admission fails.
	var nativePreviousLimit int
	var nativePreviouslyEnabled bool
	if mode == compatibility.ChargeControlAdapter && d.native.Supported() {
		var err error
		nativePreviousLimit, nativePreviouslyEnabled, err = d.native.Limit()
		if err == nil {
			_, err = d.ensureNativeChargeLimitDisabled()
		}
		if err != nil {
			return "", http.StatusInternalServerError, err
		}
	}
	restoreNativeLimit := func() error {
		if !nativePreviouslyEnabled {
			return nil
		}
		// A restored target that macOS applies later is still restored.
		if err := d.native.SetLimit(nativePreviousLimit); !errors.Is(err, powerui.ErrRegistrationPending) {
			return err
		}
		return nil
	}

	message := chargeOnceStartedMessage(target, charge, limit)
	if err := d.startChargeOnce(target); err != nil {
		if restoreErr := restoreNativeLimit(); restoreErr != nil {
			err = fmt.Errorf("%w; failed to restore native limit: %v", err, restoreErr)
		}
		return "", http.StatusInternalServerError, err
	}

	// A successful API response requires the first enforcement pass to work.
	if !d.maintainLoopForced() {
		conf.ClearChargeOnceTarget()
		if err := conf.Save(); err != nil {
			conf.SetChargeOnceTarget(target)
			err = fmt.Errorf("failed to enforce one-time charge and roll back target: %w", err)
			return "", http.StatusInternalServerError, err
		}
		err := fmt.Errorf("failed to enforce one-time charge")
		if restoreErr := restoreNativeLimit(); restoreErr != nil {
			err = fmt.Errorf("%w; failed to restore native limit: %v", err, restoreErr)
		}
		return "", http.StatusInternalServerError, err
	}
	d.reportChargeOnceStarted(target, charge)
	return message, http.StatusCreated, nil
}

func (d *Daemon) postCancelChargeOnce(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureChargingControl) {
		return
	}

	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()

	target, err := d.cancelChargeOnce()
	if err != nil {
		// Only the missing one-time charge is the caller's fault; a failed save
		// is ours.
		if !errors.Is(err, ErrChargeOnceNotRunning) {
			slog.Error("saveConfig failed", "error", err)
			d.fail(w, http.StatusInternalServerError, err)
			return
		}
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	d.maintainLoopForced()

	msg := fmt.Sprintf("cancelled the one-time charge to %d%%, the %d%% charge limit applies again", target, d.conf.UpperLimit())
	if notice := d.pendingNativeLimitNotice(d.conf.UpperLimit()); notice != "" {
		msg += ". " + notice
	}
	writeJSON(w, http.StatusOK, msg)
}

// ===== Calibration Handlers =====

func (d *Daemon) postStartCalibration(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	// Read threshold & hold from current config getters
	threshold := d.conf.CalibrationDischargeThreshold()
	hold := d.conf.CalibrationHoldDurationMinutes()
	if err := d.startCalibration(threshold, hold); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"ok": true})
}

func (d *Daemon) postPauseCalibration(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	if err := d.pauseCalibration(); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (d *Daemon) postResumeCalibration(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	if err := d.resumeCalibration(); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (d *Daemon) postCancelCalibration(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	if err := d.cancelCalibration(); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (d *Daemon) setSchedule(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	var cronExpr string
	if err := decodeJSON(r, &cronExpr); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	nextRuns, err := d.schedule(cronExpr)
	if err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	resp := map[string]any{"ok": true}
	if nextRuns != nil {
		resp["next_runs"] = nextRuns
	}

	writeJSON(w, http.StatusCreated, resp)
}

func (d *Daemon) skipSchedule(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	if err := d.skipNextSchedule(); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (d *Daemon) postponeSchedule(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	var raw string
	if err := decodeJSON(r, &raw); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	// default 1 hour
	if raw == "" {
		raw = "1h"
	}

	dur, err := time.ParseDuration(raw)
	if err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	if err := d.postpone(dur); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (d *Daemon) setCalibrationDischargeThreshold(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	var threshold int
	if err := decodeJSON(r, &threshold); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	if threshold < 10 || threshold > 50 {
		err := fmt.Errorf("calibration discharge threshold must be between 10 and 50, got %d", threshold)
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	d.conf.SetCalibrationDischargeThreshold(threshold)
	if err := d.conf.Save(); err != nil {
		slog.Error("saveConfig failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	slog.Info(fmt.Sprintf("set calibration discharge threshold to %d", threshold))

	// Check if calibration is running
	st := d.getCalibrationStatus()
	msg := fmt.Sprintf("Calibration discharge threshold set to %d%%", threshold)
	if st.Phase != calibration.PhaseIdle && st.Phase != calibration.PhaseRestore && st.Phase != calibration.PhaseError {
		msg += ". Note: A calibration is currently in progress. The new threshold will take effect on the next calibration."
	}

	writeJSON(w, http.StatusCreated, msg)
}

func (d *Daemon) setCalibrationHoldDurationMinutes(w http.ResponseWriter, r *http.Request) {
	if !d.requireCapability(w, compatibility.FeatureCalibration) {
		return
	}
	var minutes int
	if err := decodeJSON(r, &minutes); err != nil {
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	if minutes < 10 || minutes > 24*60 {
		err := fmt.Errorf("calibration hold duration must be between 10 and 1440 minutes (24 hours), got %d", minutes)
		d.fail(w, http.StatusBadRequest, err)
		return
	}

	d.conf.SetCalibrationHoldDurationMinutes(minutes)
	if err := d.conf.Save(); err != nil {
		slog.Error("saveConfig failed", "error", err)
		d.fail(w, http.StatusInternalServerError, err)
		return
	}

	slog.Info(fmt.Sprintf("set calibration hold duration to %d minutes", minutes))

	// Check if calibration is running
	st := d.getCalibrationStatus()
	msg := fmt.Sprintf("Calibration hold duration set to %d minutes", minutes)
	if st.Phase != calibration.PhaseIdle && st.Phase != calibration.PhaseRestore && st.Phase != calibration.PhaseError {
		msg += ". Note: A calibration is currently in progress. The new hold duration will take effect on the next calibration."
	}

	writeJSON(w, http.StatusCreated, msg)
}

// Query PowerUI only while the conflict checker is open, never on the control loop.
func (d *Daemon) systemChargeLimit(w http.ResponseWriter, _ *http.Request) {
	if d.native == nil || !d.native.Supported() {
		http.Error(w, "system charge limit unavailable", http.StatusServiceUnavailable)
		return
	}
	limit, enabled, err := d.native.Limit()
	if err != nil || (enabled && limit == 0) {
		http.Error(w, "system charge limit unknown", http.StatusServiceUnavailable)
		return
	}
	if !enabled {
		limit = 100
	}
	writeJSON(w, http.StatusOK, limit)
}
