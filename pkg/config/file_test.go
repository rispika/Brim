package config

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/charlie0129/batt/pkg/utils/ptr"
)

func TestAdapterDisableTimerPersists(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	configured, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	until := time.Date(2026, time.July, 21, 12, 30, 0, 0, time.FixedZone("UTC+8", 8*60*60))
	configured.SetAdapterDisableTimer(until)
	if err := configured.Save(); err != nil {
		t.Fatal(err)
	}

	reloaded, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := reloaded.AdapterDisableUntil(); !got.Equal(until) {
		t.Fatalf("AdapterDisableUntil() = %s, want %s", got, until)
	}

	reloaded.ClearAdapterDisableTimer()
	if err := reloaded.Save(); err != nil {
		t.Fatal(err)
	}
	reloadedAgain, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := reloadedAgain.AdapterDisableUntil(); !got.IsZero() {
		t.Fatalf("AdapterDisableUntil() after clear = %s, want zero", got)
	}
}

func TestPreventSleepOnAdapterDisablePersists(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	configured, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if configured.PreventSleepOnAdapterDisable() {
		t.Fatal("the feature must be off by default")
	}

	configured.SetPreventSleepOnAdapterDisable(true)
	if err := configured.Save(); err != nil {
		t.Fatal(err)
	}

	reloaded, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if !reloaded.PreventSleepOnAdapterDisable() {
		t.Fatal("PreventSleepOnAdapterDisable() did not survive a save/load cycle")
	}
}

// The /config endpoint serves NewRawFileConfigFromConfig, not the stored struct.
// A setting missing here is writable but not readable by any client.
func TestRawFileConfigExposesPreventSleepOnAdapterDisable(t *testing.T) {
	configured := NewFileFromConfig(nil, filepath.Join(t.TempDir(), "batt.json"))
	configured.SetPreventSleepOnAdapterDisable(true)

	raw, err := NewRawFileConfigFromConfig(configured)
	if err != nil {
		t.Fatal(err)
	}
	if raw.PreventSleepOnAdapterDisable == nil {
		t.Fatal("field missing from the served config")
	}
	if !*raw.PreventSleepOnAdapterDisable {
		t.Fatal("served config does not reflect the configured value")
	}
}

func TestChargeOnceTargetPersists(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	configured, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	configured.SetUpperLimit(70)
	configured.SetChargeOnceTarget(100)
	if err := configured.Save(); err != nil {
		t.Fatal(err)
	}

	reloaded, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := reloaded.ChargeOnceTarget(); got != 100 {
		t.Fatalf("ChargeOnceTarget() = %d, want 100", got)
	}
	// The whole point of a one-time charge is that it leaves the configured
	// limit alone, so there is nothing to restore afterwards.
	if got := reloaded.UpperLimit(); got != 70 {
		t.Fatalf("UpperLimit() = %d, want 70", got)
	}

	reloaded.ClearChargeOnceTarget()
	if err := reloaded.Save(); err != nil {
		t.Fatal(err)
	}
	reloadedAgain, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := reloadedAgain.ChargeOnceTarget(); got != 0 {
		t.Fatalf("ChargeOnceTarget() after clear = %d, want 0", got)
	}
}

func TestChargeOnceTargetIgnoresOutOfRangeValue(t *testing.T) {
	for _, target := range []int{-1, 0, 5, 101} {
		path := filepath.Join(t.TempDir(), "batt.json")
		raw := fmt.Sprintf(`{"limit": 70, "chargeOnceTarget": %d}`, target)
		if err := os.WriteFile(path, []byte(raw), 0o600); err != nil {
			t.Fatal(err)
		}

		loaded, err := NewFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if got := loaded.ChargeOnceTarget(); got != 0 {
			t.Fatalf("ChargeOnceTarget() for stored %d = %d, want 0", target, got)
		}
	}
}

func TestRawConfigCarriesChargeOnceTarget(t *testing.T) {
	configured := NewFileFromConfig(&RawFileConfig{Limit: ptr.To(70), LowerLimitDelta: ptr.To(30)}, "")

	raw, err := NewRawFileConfigFromConfig(configured)
	if err != nil {
		t.Fatal(err)
	}
	if raw.ChargeOnceTarget != nil {
		t.Fatalf("ChargeOnceTarget = %d, want absent", *raw.ChargeOnceTarget)
	}

	configured.SetChargeOnceTarget(100)
	raw, err = NewRawFileConfigFromConfig(configured)
	if err != nil {
		t.Fatal(err)
	}
	if raw.ChargeOnceTarget == nil || *raw.ChargeOnceTarget != 100 {
		t.Fatalf("ChargeOnceTarget = %v, want 100", raw.ChargeOnceTarget)
	}
}

func TestAutomationSettingsDefaultsAndRoundTrip(t *testing.T) {
	path := filepath.Join(t.TempDir(), "batt.json")
	if err := os.WriteFile(path, []byte(`{"limit":70}`), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.HeatProtectionEnabled() || cfg.AutoDischarge() || cfg.TurnOffMagSafeLEDOnSleep() ||
		cfg.LowPowerModeOnDischarge() || cfg.LowPowerModeOnBattery() {
		t.Fatal("new features should default to off when opening an older file")
	}
	if cfg.HeatProtectionThresholdC() != 35 || cfg.HeatProtectionHysteresisC() != 3 || cfg.AutoDischargeMinBattery() != 15 {
		t.Fatal("unexpected automation defaults")
	}

	cfg.SetHeatProtectionEnabled(true)
	cfg.SetHeatProtectionThresholdC(42.5)
	cfg.SetHeatProtectionHysteresisC(5.5)
	cfg.SetAutoDischarge(true)
	cfg.SetAutoDischargeMinBattery(25)
	cfg.SetTurnOffMagSafeLEDOnSleep(true)
	cfg.SetLowPowerModeOnDischarge(true)
	cfg.SetLowPowerModeOnBattery(true)
	if err := cfg.Save(); err != nil {
		t.Fatal(err)
	}
	reloaded, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	raw, err := NewRawFileConfigFromConfig(reloaded)
	if err != nil {
		t.Fatal(err)
	}
	if !*raw.HeatProtectionEnabled || !*raw.AutoDischarge || !*raw.TurnOffMagSafeLEDOnSleep ||
		!*raw.LowPowerModeOnDischarge || !*raw.LowPowerModeOnBattery ||
		*raw.HeatProtectionThresholdC != 42.5 || *raw.HeatProtectionHysteresisC != 5.5 || *raw.AutoDischargeMinBattery != 25 ||
		*raw.Limit != 70 {
		t.Fatalf("settings changed on round trip: %+v", raw)
	}
}

func TestAutomationSettingsValidateBounds(t *testing.T) {
	cfg := NewFileFromConfig(&RawFileConfig{
		HeatProtectionThresholdC:  ptr.To(51.0),
		HeatProtectionHysteresisC: ptr.To(0.5),
		AutoDischargeMinBattery:   ptr.To(4),
	}, "")
	if cfg.HeatProtectionThresholdC() != 35 || cfg.HeatProtectionHysteresisC() != 3 || cfg.AutoDischargeMinBattery() != 15 {
		t.Fatal("invalid stored settings must fall back to safe defaults")
	}
	for _, tt := range []struct {
		name string
		set  func()
	}{
		{"threshold low", func() { cfg.SetHeatProtectionThresholdC(24.9) }},
		{"threshold high", func() { cfg.SetHeatProtectionThresholdC(50.1) }},
		{"hysteresis low", func() { cfg.SetHeatProtectionHysteresisC(0.9) }},
		{"hysteresis high", func() { cfg.SetHeatProtectionHysteresisC(10.1) }},
		{"battery low", func() { cfg.SetAutoDischargeMinBattery(4) }},
		{"battery high", func() { cfg.SetAutoDischargeMinBattery(51) }},
	} {
		t.Run(tt.name, func(t *testing.T) {
			defer func() {
				if recover() == nil {
					t.Fatal("setter accepted invalid value")
				}
			}()
			tt.set()
		})
	}
	cfg.SetHeatProtectionThresholdC(MinHeatProtectionThresholdC)
	cfg.SetHeatProtectionHysteresisC(MaxHeatProtectionHysteresisC)
	cfg.SetAutoDischargeMinBattery(MaxAutoDischargeMinBattery)
	if cfg.HeatProtectionThresholdC() != 25 || cfg.HeatProtectionHysteresisC() != 10 || cfg.AutoDischargeMinBattery() != 50 {
		t.Fatal("valid endpoints were rejected")
	}
}

func TestLegacySettingsWithoutBundleVersion(t *testing.T) {
	path := filepath.Join(t.TempDir(), "brim.json")
	if err := os.WriteFile(path, []byte(`{"limit":77,"lowerLimitDelta":6,"allowNonRootAccess":true}`), 0600); err != nil {
		t.Fatal(err)
	}
	cfg, err := NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.UpperLimit() != 77 || cfg.LowerLimit() != 71 || !cfg.AllowNonRootAccess() || cfg.HeatProtectionThresholdC() != 35 || cfg.AutoDischargeMinBattery() != 15 {
		t.Fatal("legacy config defaults changed")
	}
}
