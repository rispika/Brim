package config

import (
	"log/slog"
	"time"
)

type Config interface {
	UpperLimit() int
	LowerLimit() int
	PreventIdleSleep() bool
	DisableChargingPreSleep() bool
	PreventSystemSleep() bool
	AllowDisplaySleep() bool
	PreventSleepOnAdapterDisable() bool
	AllowNonRootAccess() bool
	AdapterMode() bool
	NoDrain() bool
	ControlMagSafeLED() ControlMagSafeMode
	CalibrationDischargeThreshold() int
	CalibrationHoldDurationMinutes() int
	Cron() string
	DisableUntil() time.Time
	PreDisableLimit() int
	AdapterDisableUntil() time.Time
	AdapterDisableTarget() *int
	ChargeOnceTarget() int
	HeatProtectionEnabled() bool
	HeatProtectionThresholdC() float64
	HeatProtectionHysteresisC() float64
	AutoDischarge() bool
	AutoDischargeMinBattery() int
	TurnOffMagSafeLEDOnSleep() bool
	LowPowerModeOnDischarge() bool
	LowPowerModeOnBattery() bool
	LowPowerModeBelowPercent() int

	SetUpperLimit(int)
	SetLowerLimit(int)
	SetPreventIdleSleep(bool)
	SetDisableChargingPreSleep(bool)
	SetPreventSystemSleep(bool)
	SetAllowDisplaySleep(bool)
	SetPreventSleepOnAdapterDisable(bool)
	SetAllowNonRootAccess(bool)
	SetAdapterMode(bool)
	SetNoDrain(bool)
	SetControlMagSafeLED(ControlMagSafeMode)
	SetCron(string)
	SetCalibrationDischargeThreshold(int)
	SetCalibrationHoldDurationMinutes(int)
	SetDisableTimer(time.Time, int)
	ClearDisableTimer()
	SetAdapterDisableTimer(time.Time)
	ClearAdapterDisableTimer()
	SetAdapterDisableTarget(*int)
	SetChargeOnceTarget(int)
	ClearChargeOnceTarget()
	SetHeatProtectionEnabled(bool)
	SetHeatProtectionThresholdC(float64)
	SetHeatProtectionHysteresisC(float64)
	SetAutoDischarge(bool)
	SetAutoDischargeMinBattery(int)
	SetTurnOffMagSafeLEDOnSleep(bool)
	SetLowPowerModeOnDischarge(bool)
	SetLowPowerModeOnBattery(bool)
	SetLowPowerModeBelowPercent(int)

	// LogValue renders the settings for a log line.
	LogValue() slog.Value

	// Load reads the configuration from the source.
	Load() error
	// Save saves the configuration to the source.
	Save() error
}

const (
	MinHeatProtectionThresholdC  = 25
	MaxHeatProtectionThresholdC  = 50
	MinHeatProtectionHysteresisC = 1
	MaxHeatProtectionHysteresisC = 10
	MinAutoDischargeMinBattery   = 5
	MaxAutoDischargeMinBattery   = 50
)
