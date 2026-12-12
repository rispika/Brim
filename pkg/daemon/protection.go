package daemon

import (
	"errors"
	"fmt"
	"log/slog"
	"math"
	"time"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/events"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/smc"
)

func (d *Daemon) batteryTemperature(b BatterySnapshot) float64 {
	if b.TemperatureC > 0 && !math.IsInf(b.TemperatureC, 0) {
		return b.TemperatureC
	}
	if temp, ok := smc.ReadBatteryTemperature(d.smc); ok && temp > 0 && !math.IsInf(temp, 0) {
		return temp
	}
	return 0
}

// updateHeatProtection and the other policy helpers below run under loopMu.
func (d *Daemon) updateHeatProtection() {
	enabled := d.conf.HeatProtectionEnabled()
	if !enabled && !d.heatProtectionActive {
		return
	}
	var b BatterySnapshot
	if d.battery != nil {
		b, _ = d.battery.Snapshot()
	}
	temp := d.batteryTemperature(b)
	threshold := d.conf.HeatProtectionThresholdC()
	active := d.heatProtectionActive
	switch {
	case !enabled:
		active = false
	case temp > 0 && !active && temp >= threshold:
		active = true
	case temp > 0 && active && temp <= threshold-d.conf.HeatProtectionHysteresisC():
		active = false
	}
	if active != d.heatProtectionActive {
		d.heatProtectionActive = active
		title := "Heat protection released"
		if active {
			title = "Heat protection activated"
		}
		d.activity.record("heat_protection", title, fmt.Sprintf("Battery temperature %.1f °C", temp))
		d.hub.Publish(events.HeatProtectionChanged, events.HeatProtectionEvent{
			Active: active, TemperatureC: temp, ThresholdC: threshold, Ts: time.Now().Unix(),
		})
		d.publishStateChanged("heat_protection.updated")
	}
}

// pauseForHeat uses the current charge switch. In managed modes it can only
// use the direct charge keys, which may be unavailable on this firmware.
func (d *Daemon) pauseForHeat(mode compatibility.ChargeControlMode) (bool, error) {
	ch := d.getCharger()
	enabled, err := ch.IsEnabled()
	if errors.Is(err, smc.ErrNotLegacyChargeControl) || errors.Is(err, smc.ErrNoChargingCapability) {
		return false, nil
	}
	if err != nil || !enabled {
		return true, err
	}
	if err := ch.Disable(); err != nil {
		return true, err
	}
	d.heatPausedMode = mode
	return true, nil
}

func (d *Daemon) releaseHeatPause() error {
	if d.heatPausedMode == "" {
		return nil
	}
	if err := d.selectCharger(d.heatPausedMode).Enable(); err != nil {
		return err
	}
	d.heatPausedMode = ""
	return nil
}

func (d *Daemon) restoreAutoDischarge() error {
	if !d.autoDischargeActive {
		return nil
	}
	if err := d.enableAdapter(); err != nil {
		return err
	}
	d.clearAutoDischarge()
	return nil
}

// setManualDischargeActive records transitions for explicit adapter requests.
// Callers hold loopMu. Scheduled discharge uses the same adapter controls.
func (d *Daemon) setManualDischargeActive(active bool) {
	if d.manualDischargeActive == active {
		return
	}
	d.manualDischargeActive = active
	title := "Manual discharge stopped"
	if active {
		title = "Manual discharge started"
	}
	d.activity.record("discharge", title, "")
}

func (d *Daemon) clearAutoDischarge() {
	if d.autoDischargeActive {
		d.autoDischargeActive = false
		d.autoDischargeLimit = 0
		d.activity.record("discharge", "Automatic discharge stopped", "")
		d.publishStateChanged("auto_discharge.updated")
	}
}

// maintainProtections runs before normal charge control. A true handled result
// means the normal loop must leave the charging or adapter switch alone.
func (d *Daemon) maintainProtections(caps compatibility.Capabilities, startAutoDischarge bool) (bool, error) {
	if d.calibrationOwnsChargeLimit() {
		// Still report configuration changes while calibration owns the hardware.
		d.updateHeatProtection()
		return false, nil
	}

	var charge int
	var chargeErr error
	if d.autoDischargeActive || d.conf.AutoDischarge() {
		charge, chargeErr = d.smc.GetBatteryCharge()
	}
	emergency := d.autoDischargeActive && (chargeErr != nil || charge <= d.conf.AutoDischargeMinBattery())
	if emergency {
		if err := d.restoreAutoDischarge(); err != nil {
			return true, err
		}
		if chargeErr != nil {
			slog.Warn("restored wall power because automatic discharge could not read the battery charge", "error", chargeErr)
		} else {
			slog.Warn("restored wall power at the automatic discharge battery floor", "charge", charge)
		}
	}

	d.updateHeatProtection()
	upper, _ := d.limits()
	autoEligible := d.canAutoDischarge(caps, upper)
	limitRaised := d.autoDischargeActive && upper > d.autoDischargeLimit
	if d.autoDischargeActive {
		if !autoEligible || limitRaised || charge <= upper {
			if err := d.restoreAutoDischarge(); err != nil {
				return true, err
			}
		} else {
			d.autoDischargeLimit = upper
			return true, nil
		}
	}

	if handled, err := d.maintainHeatPause(caps, upper); handled || err != nil || d.heatProtectionActive {
		return handled, err
	}

	if startAutoDischarge && !emergency && !limitRaised && autoEligible && chargeErr == nil && charge > upper && charge > d.conf.AutoDischargeMinBattery() {
		return d.startAutoDischarge(upper)
	}
	return false, nil
}

func (d *Daemon) canAutoDischarge(caps compatibility.Capabilities, upper int) bool {
	return d.conf.AutoDischarge() && caps.Supports(compatibility.FeatureAdapterControl) &&
		upper < 100 && d.conf.ChargeOnceTarget() == 0 && d.conf.DisableUntil().IsZero() &&
		d.conf.AdapterDisableUntil().IsZero() && d.conf.AdapterDisableTarget() == nil && !d.heatProtectionActive
}

func (d *Daemon) startAutoDischarge(upper int) (bool, error) {
	pluggedIn, plugErr := d.smc.IsPluggedIn()
	adapterEnabled, adapterErr := d.smc.IsAdapterEnabled()
	// A disabled adapter we do not own is a manual or pre-existing cut.
	if plugErr == nil && pluggedIn && adapterErr == nil && adapterEnabled {
		if err := d.disableAdapter(); err != nil {
			return true, err
		}
		d.autoDischargeActive = true
		d.autoDischargeLimit = upper
		d.activity.record("discharge", "Automatic discharge started", fmt.Sprintf("Target %d%%", upper))
		d.publishStateChanged("auto_discharge.updated")
		return true, nil
	}
	return false, nil
}

func (d *Daemon) maintainHeatPause(caps compatibility.Capabilities, upper int) (bool, error) {
	if d.heatProtectionActive {
		paused, err := d.pauseForHeat(caps.ChargeControlMode)
		if err != nil || paused {
			return true, err
		}
		// Managed charging still enforces the normal limit if direct controls
		// are unavailable. It also defers any one-time charge until cooldown.
		return false, nil
	}
	if d.heatPausedMode != "" {
		// If the ceiling changed while hot, let the regular limit keep the
		// switch off at the new ceiling without briefly enabling charging.
		target := max(upper, d.conf.ChargeOnceTarget())
		if modeUsesActiveChargeControl(d.heatPausedMode) && target < 100 {
			current, err := d.smc.GetBatteryCharge()
			if err != nil {
				return true, err
			}
			if current >= target {
				d.heatPausedMode = ""
			}
		}
		if err := d.releaseHeatPause(); err != nil {
			return true, err
		}
	}

	return false, nil
}

func (d *Daemon) automaticLowPowerDesired() (bool, error) {
	onDischarge, onBattery := d.conf.LowPowerModeOnDischarge(), d.conf.LowPowerModeOnBattery()
	p := d.profile()
	if p != nil {
		onDischarge, onBattery = false, p.BatterySaver
	}
	var adapterErr error
	if onDischarge && d.adapterSleepPolicyCapable() {
		if d.autoDischargeActive {
			return true, nil
		}
		enabled, err := d.smc.IsAdapterEnabled()
		if err == nil && !enabled {
			return true, nil
		}
		adapterErr = err
	}
	if onBattery {
		pluggedIn, err := d.smc.IsPluggedIn()
		if err != nil {
			return false, err
		}
		if !pluggedIn {
			threshold := d.conf.LowPowerModeBelowPercent()
			if p != nil || threshold == 0 {
				return true, nil
			}
			charge, err := d.smc.GetBatteryCharge()
			if err != nil {
				return false, err
			}
			return lowpower.BelowThreshold(charge, threshold), nil
		}
	}
	return false, adapterErr
}

// syncLowPowerMode uses the battery setting because both triggers mean the Mac
// is drawing from the battery. This leaves any separate AC setting intact.
func (d *Daemon) syncLowPowerMode() error {
	t := d.lowPowerTracker
	if t == nil {
		return nil
	}
	desired, err := d.automaticLowPowerDesired()
	if err != nil {
		return err
	}

	if !desired {
		d.lowPowerManualOverride = false
	}
	if d.lowPowerManualOverride || (!desired && !t.Owned()) {
		return nil
	}

	owned := t.Owned()
	action, err := t.Sync(desired)
	if err == nil && desired && owned && !t.Owned() {
		// AutoTracker detected an external write. Keep the user's choice for
		// the rest of this discharge, including across maintenance ticks.
		d.lowPowerManualOverride = true
	}
	if action != lowpower.ActionNone {
		title := "Automatic Low Power Mode turned off"
		if action == lowpower.ActionEnabled {
			title = "Automatic Low Power Mode enabled"
		}
		d.activity.record("power_mode", title, "")
		d.publishStateChanged("low_power_mode.updated")
	}
	return err
}
