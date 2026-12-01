package daemon

import (
	"context"
	"fmt"
	"time"

	"github.com/charlie0129/batt/pkg/events"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/schedule"
)

func (d *Daemon) executeScheduleRule(ctx context.Context, rule schedule.Rule) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if err := rule.Validate(); err != nil {
		return err
	}

	switch rule.Action {
	case schedule.ActionSetLimit:
		_, _, err := d.applyLimit(*rule.TargetLimit)
		return err
	case schedule.ActionTopUp:
		_, _, err := d.applyChargeOnce(true, nil)
		return err
	case schedule.ActionDischarge:
		var duration time.Duration
		if rule.DurationMinutes != nil {
			duration = time.Duration(*rule.DurationMinutes) * time.Minute
		}
		_, _, err := d.applyAdapter(false, duration, rule.TargetLimit)
		return err
	case schedule.ActionRestoreLimit:
		return d.restoreScheduledLimit()
	case schedule.ActionCalibrate:
		if err := d.scheduledCalibrationPreCheck(); err != nil {
			return err
		}
		return d.runScheduledCalibration()
	case schedule.ActionLowPowerMode:
		return d.applyLowPowerMode(lowpower.ScopeAll, *rule.LowPowerEnabled)
	default:
		return fmt.Errorf("unsupported schedule action %q", rule.Action)
	}
}

func (d *Daemon) restoreScheduledLimit() error {
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	if d.chargeControlStopped {
		return errDaemonStopping
	}
	if d.calibrationOwnsChargeLimit() {
		return ErrCalibrationControlsChargeLimit
	}

	conf := d.conf
	if conf.ChargeOnceTarget() != 0 {
		if _, err := d.cancelChargeOnce(); err != nil {
			return err
		}
	}
	if d.getCapabilities().AdapterControl {
		if err := d.restoreScheduledAdapter(); err != nil {
			return err
		}
	}
	if until := conf.DisableUntil(); !until.IsZero() {
		if _, err := d.restoreDisabledLimitLocked(until); err != nil {
			return err
		}
	}
	// Apply the restored ceiling now. Automatic discharge can reconsider
	// whether to start again on the next periodic pass.
	if d.getCapabilities().ChargingControl && !d.maintainLoopWithProtection(true, false) {
		return fmt.Errorf("failed to enforce restored charge limit")
	}
	d.publishStateChanged(stateChangedLimitUpdated)
	return nil
}

// restoreScheduledAdapter runs under transitionMu.
func (d *Daemon) restoreScheduledAdapter() error {
	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	if err := d.enableAdapter(); err != nil {
		return err
	}
	d.clearAutoDischarge()
	d.setManualDischargeActive(false)

	conf := d.conf
	until, target := conf.AdapterDisableUntil(), conf.AdapterDisableTarget()
	if !until.IsZero() || target != nil {
		conf.ClearAdapterDisableTimer()
		conf.SetAdapterDisableTarget(nil)
		if err := conf.Save(); err != nil {
			if !until.IsZero() {
				conf.SetAdapterDisableTimer(until)
			}
			conf.SetAdapterDisableTarget(target)
			return err
		}
	}
	return nil
}

func (d *Daemon) handleScheduleEngineEvent(eventType string, rule schedule.Rule, err error) {
	event := events.ScheduleEventPayload{
		Type: eventType, RuleID: rule.ID, RuleName: rule.Name,
		Action: string(rule.Action), Ts: time.Now().Unix(),
	}
	if err != nil {
		event.Error = err.Error()
	}
	detail := fmt.Sprintf("%s (%s)", rule.Name, rule.Action)
	switch eventType {
	case schedule.EventTriggered:
		d.activity.record("schedule", "Schedule rule ran", detail)
	case schedule.EventError:
		d.activity.record("schedule", "Schedule rule failed", detail+": "+event.Error)
	}
	d.hub.Publish(events.ScheduleEvent, event)
	d.publishStateChanged("schedule.updated")
}
