package main

import (
	"fmt"

	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
)

// Default heat protection values, used only to describe the daemon's defaults
// in help text. The daemon owns the real values.
const (
	defaultHeatProtectionThresholdC  = 35.0
	defaultHeatProtectionHysteresisC = 3.0
	defaultAutoDischargeMinBattery   = 15
)

func NewHeatProtectionCommand() *cobra.Command {
	var threshold, hysteresis float64

	cmd := &cobra.Command{
		Use:     "heat-protection",
		Short:   "Pause charging when the battery gets hot",
		GroupID: gAdvanced,
		Long: `Pause charging when the battery gets hot.

While heat protection is enabled, brim stops charging once the battery reaches
the threshold temperature and resumes charging after it cools down by the
hysteresis margin. Wall power stays connected, so your Mac keeps running from
the adapter.

The threshold can be set from 25 to 50 °C and the hysteresis from 1 to 10 °C.
When a value is omitted, the daemon keeps its configured value.`,
		Example: `  brim heat-protection enable
  brim heat-protection enable --threshold 38 --hysteresis 4
  brim heat-protection disable`,
	}

	enable := &cobra.Command{
		Use:   "enable",
		Short: "Enable heat protection",
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			var thresholdPtr, hysteresisPtr *float64
			if cmd.Flags().Changed("threshold") {
				if threshold < config.MinHeatProtectionThresholdC || threshold > config.MaxHeatProtectionThresholdC {
					return fmt.Errorf(cliText("threshold must be between %d and %d °C, got %g"),
						config.MinHeatProtectionThresholdC, config.MaxHeatProtectionThresholdC, threshold)
				}
				thresholdPtr = &threshold
			}
			if cmd.Flags().Changed("hysteresis") {
				if hysteresis < config.MinHeatProtectionHysteresisC || hysteresis > config.MaxHeatProtectionHysteresisC {
					return fmt.Errorf(cliText("hysteresis must be between %d and %d °C, got %g"),
						config.MinHeatProtectionHysteresisC, config.MaxHeatProtectionHysteresisC, hysteresis)
				}
				hysteresisPtr = &hysteresis
			}

			if _, err := apiClient.SetHeatProtection(true, thresholdPtr, hysteresisPtr); err != nil {
				return explainUnsupported(fmt.Errorf(cliText("failed to enable heat protection: %w"), err), cliText("heat protection"))
			}
			cmd.Println(describeHeatProtection(thresholdPtr, hysteresisPtr))
			return nil
		},
	}
	enable.Flags().Float64Var(&threshold, "threshold", defaultHeatProtectionThresholdC,
		fmt.Sprintf(cliText("temperature in °C at which charging pauses (%d-%d)"),
			config.MinHeatProtectionThresholdC, config.MaxHeatProtectionThresholdC))
	enable.Flags().Float64Var(&hysteresis, "hysteresis", defaultHeatProtectionHysteresisC,
		fmt.Sprintf(cliText("cooling margin in °C before charging resumes (%d-%d)"),
			config.MinHeatProtectionHysteresisC, config.MaxHeatProtectionHysteresisC))

	disable := &cobra.Command{
		Use:   "disable",
		Short: "Disable heat protection",
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			if _, err := apiClient.SetHeatProtection(false, nil, nil); err != nil {
				return explainUnsupported(fmt.Errorf(cliText("failed to disable heat protection: %w"), err), cliText("heat protection"))
			}
			cmd.Println(cliText("Heat protection disabled."))
			return nil
		},
	}

	cmd.AddCommand(enable, disable)
	return annotateCapability(cmd, compatibility.FeatureChargingControl)
}

// describeHeatProtection reports the values now in effect. The daemon is the
// owner of the threshold and hysteresis, so ask it, and only fall back to the
// defaults when that is impossible.
func describeHeatProtection(threshold, hysteresis *float64) string {
	thresholdValue, hysteresisValue := defaultHeatProtectionThresholdC, defaultHeatProtectionHysteresisC
	if cfg, err := apiClient.GetConfig(); err == nil && cfg != nil {
		file := config.NewFileFromConfig(cfg, "")
		thresholdValue, hysteresisValue = file.HeatProtectionThresholdC(), file.HeatProtectionHysteresisC()
	}
	if threshold != nil {
		thresholdValue = *threshold
	}
	if hysteresis != nil {
		hysteresisValue = *hysteresis
	}
	return fmt.Sprintf(cliText("Heat protection enabled: charging pauses at %.1f °C and resumes at %.1f °C."),
		thresholdValue, thresholdValue-hysteresisValue)
}

func NewAutoDischargeCommand() *cobra.Command {
	var minBattery int

	cmd := &cobra.Command{
		Use:     cliText("auto-discharge"),
		Short:   "Discharge the battery to a floor while on wall power",
		GroupID: gAdvanced,
		Long: `Keep the battery near a chosen lower level by cutting wall power.

While auto-discharge is enabled, brim disconnects the power adapter once the
battery is above the configured floor and reconnects it when the battery
reaches the floor. This is useful on a Mac that lives plugged in, where holding
a high charge is hard on the battery.

The floor can be set from 5 to 50%. When it is omitted, the daemon keeps its
configured value. This requires a Mac whose power adapter brim can control.`,
		Example: `  brim auto-discharge enable
  brim auto-discharge enable --min-battery 20
  brim auto-discharge disable`,
	}

	enable := &cobra.Command{
		Use:   "enable",
		Short: "Enable automatic discharge",
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			var minPtr *int
			if cmd.Flags().Changed("min-battery") {
				if minBattery < config.MinAutoDischargeMinBattery || minBattery > config.MaxAutoDischargeMinBattery {
					return fmt.Errorf(cliText("min battery must be between %d and %d%%, got %d"),
						config.MinAutoDischargeMinBattery, config.MaxAutoDischargeMinBattery, minBattery)
				}
				minPtr = &minBattery
			}

			if _, err := apiClient.SetAutoDischarge(true, minPtr); err != nil {
				return explainUnsupported(fmt.Errorf(cliText("failed to enable auto-discharge: %w"), err), cliText("auto-discharge"))
			}
			floor := defaultAutoDischargeMinBattery
			if minPtr != nil {
				floor = *minPtr
			} else if cfg, err := apiClient.GetConfig(); err == nil && cfg != nil {
				floor = config.NewFileFromConfig(cfg, "").AutoDischargeMinBattery()
			}
			cmd.Printf(cliText("Auto-discharge enabled: the battery is held at or above %d%%.\n"), floor)
			return nil
		},
	}
	enable.Flags().IntVar(&minBattery, "min-battery", defaultAutoDischargeMinBattery,
		fmt.Sprintf(cliText("battery floor in percent (%d-%d)"),
			config.MinAutoDischargeMinBattery, config.MaxAutoDischargeMinBattery))

	disable := &cobra.Command{
		Use:   "disable",
		Short: "Disable automatic discharge",
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			if _, err := apiClient.SetAutoDischarge(false, nil); err != nil {
				return explainUnsupported(fmt.Errorf(cliText("failed to disable auto-discharge: %w"), err), cliText("auto-discharge"))
			}
			cmd.Println(cliText("Auto-discharge disabled."))
			return nil
		},
	}

	cmd.AddCommand(enable, disable)
	return annotateCapability(cmd, compatibility.FeatureAdapterControl)
}
