package daemon

import (
	"log/slog"
	"time"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/history"
)

func (d *Daemon) sampleHistory(now time.Time) {
	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	const interval = time.Minute
	if d.historyStore == nil || d.chargeControlStopped || now.Sub(d.lastHistorySample) < interval {
		return
	}

	b, err := d.battery.Snapshot()
	if err != nil {
		slog.Warn("failed to read battery history sample", "error", err)
		return
	}
	state := d.readTelemetryState(b, true)
	d.smart.archive.record(now.Unix(), b, state)
	charge := b.SystemChargePercent
	if state.CurrentCharge != nil {
		charge = *state.CurrentCharge
	}
	err = d.historyStore.Append(history.Sample{
		Timestamp: now.Unix(), Charge: charge, RawCharge: b.RawChargePercent(),
		TemperatureC: state.BatteryTemperatureC, ACPower: b.AdapterPower(),
		BatteryPower: b.BatteryPower(), SystemPower: b.SystemPower(),
		Health: b.Health(), CycleCount: b.CycleCount, UpperLimit: state.UpperLimit,
		State: state.StatusMode,
	})
	if err != nil {
		slog.Warn("failed to record battery history sample", "error", err)
		return
	}
	d.lastHistorySample = now
}

func (d *Daemon) statusMode(state TelemetryState, b BatterySnapshot, hasSnapshot bool) string {
	pluggedIn := b.ExternalConnected
	if state.PluggedIn != nil {
		pluggedIn = *state.PluggedIn
	}
	charging := b.Charging
	if !hasSnapshot && state.Charging != nil {
		charging = *state.Charging
	}
	switch {
	case d.calibrationOwnsChargeLimit():
		return "calibrating"
	case state.HeatProtectionActive:
		return "heat_protection"
	case d.conf.ChargeOnceTarget() != 0:
		return "top_up"
	case state.AutoDischargeActive:
		return "auto_discharging"
	case state.AdapterEnabled != nil && !*state.AdapterEnabled:
		return "discharging"
	case !pluggedIn:
		return "on_battery"
	case state.Config != nil && state.Config.DisableUntil != nil:
		return "disabled"
	case charging:
		return "charging"
	case state.UpperLimit >= 100 || !state.Capabilities.ChargingControl:
		return "disabled"
	case state.ChargeControlMode == compatibility.ChargeControlNative:
		// A resting pack can report about -0.09 A (over 1 W). Filter only
		// the native status label, leaving raw power and control unchanged.
		if b.BatteryPower() <= -2 {
			return "sailing"
		}
		return "holding"
	case b.BatteryPower() < 0:
		return "sailing"
	default:
		return "holding"
	}
}
