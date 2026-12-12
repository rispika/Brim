package main

import (
	"fmt"

	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/client"
	"github.com/charlie0129/batt/pkg/lowpower"
)

func NewLowPowerCommand() *cobra.Command {
	cmd := &cobra.Command{
		Use:     "low-power",
		Short:   "Inspect and control macOS Low Power Mode",
		GroupID: gAdvanced,
		Long: `Inspect and control macOS Low Power Mode.

Low Power Mode is a macOS setting, not a brim-owned one. brim can switch it for
the power sources you choose and can also automate it based on how your Mac is
powered. Some Macs do not offer Low Power Mode; their status reports it as
unsupported.`,
		Example: `  brim low-power status
  brim low-power enable
  brim low-power enable --scope battery
  brim low-power disable --scope ac
  brim low-power mode high --scope ac
  brim low-power auto --on-discharge true --on-battery false`,
	}

	cmd.AddCommand(
		newLowPowerStatusCommand(),
		newLowPowerSetCommand(true),
		newLowPowerSetCommand(false),
		newPowerModeCommand(),
		newLowPowerAutoCommand(),
	)

	return cmd
}

func newLowPowerStatusCommand() *cobra.Command {
	return &cobra.Command{
		Use:   "status",
		Short: "Show the Low Power Mode state",
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			status, err := apiClient.GetLowPowerMode()
			if err != nil {
				return explainUnsupported(err, cliText("Low Power Mode control"))
			}
			if !status.Supported {
				cmd.Println(cliText("Low Power Mode is not supported on this Mac."))
				return nil
			}
			onOff := func(v bool) string {
				if v {
					return cliText("on")
				}
				return cliText("off")
			}
			cmd.Printf(cliText("Low Power Mode: %s\n"), onOff(status.Active))
			cmd.Printf(cliText("  On battery: %s\n"), onOff(status.BatteryActive))
			cmd.Printf(cliText("  On AC power: %s\n"), onOff(status.ACActive))
			if cfg, err := apiClient.GetConfig(); err == nil && cfg != nil {
				onDischarge, onBattery := false, false
				if cfg.LowPowerModeOnDischarge != nil {
					onDischarge = *cfg.LowPowerModeOnDischarge
				}
				if cfg.LowPowerModeBelowPercent != nil && *cfg.LowPowerModeBelowPercent > 0 {
					cmd.Printf("Battery threshold: %d%%\n", *cfg.LowPowerModeBelowPercent)
				}
				if cfg.LowPowerModeOnBattery != nil {
					onBattery = *cfg.LowPowerModeOnBattery
				}
				cmd.Printf(cliText("  Automatic on discharge: %s\n"), onOff(onDischarge))
				cmd.Printf(cliText("  Automatic on battery power: %s\n"), onOff(onBattery))
			}
			return nil
		},
	}
}

func newLowPowerSetCommand(enabled bool) *cobra.Command {
	var scopeFlag string
	verb, action, short := "enable", "enabled", cliText("Turn Low Power Mode on")
	if !enabled {
		verb, action, short = "disable", "disabled", cliText("Turn Low Power Mode off")
	}

	cmd := &cobra.Command{
		Use:   verb,
		Short: short,
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			scope, err := lowpower.ParseScope(scopeFlag)
			if err != nil {
				return fmt.Errorf(cliText("%w (choose all, battery or ac)"), err)
			}
			if _, err := apiClient.SetLowPowerMode(scope, enabled); err != nil {
				return explainUnsupported(fmt.Errorf(cliText("failed to %s Low Power Mode: %w"), cliText(verb), err), cliText("Low Power Mode control"))
			}
			cmd.Printf(cliText("Low Power Mode %s for %s power.\n"), cliText(action), cliText(string(scope)))
			return nil
		},
	}
	cmd.Flags().StringVar(&scopeFlag, "scope", string(lowpower.ScopeAll), "power source to change: all, battery or ac")
	return cmd
}

func newPowerModeCommand() *cobra.Command {
	var scopeFlag string
	cmd := &cobra.Command{
		Use:   "mode <low|automatic|high>",
		Short: "Select a macOS power mode",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, args []string) error {
			mode, err := lowpower.ParsePowerMode(args[0])
			if err != nil {
				return fmt.Errorf(cliText("%w (choose low, automatic or high)"), err)
			}
			scope, err := lowpower.ParseScope(scopeFlag)
			if err != nil {
				return fmt.Errorf(cliText("%w (choose all, battery or ac)"), err)
			}
			if _, err := apiClient.SetPowerMode(scope, mode); err != nil {
				return explainUnsupported(err, cliText("macOS power mode control"))
			}
			cmd.Printf(cliText("Power mode set to %s for %s power.\n"), cliText(string(mode)), cliText(string(scope)))
			return nil
		},
	}
	cmd.Flags().StringVar(&scopeFlag, "scope", string(lowpower.ScopeAll), "power source to change: all, battery or ac")
	return cmd
}

func newLowPowerAutoCommand() *cobra.Command {
	var threshold int
	var onDischarge, onBattery string

	cmd := &cobra.Command{
		Use:   "auto",
		Short: "Automatically switch Low Power Mode based on the power source",
		Long: `Automatically switch Low Power Mode based on the power source.

With "on discharge", brim turns Low Power Mode on while the battery is draining
and off while the Mac is on wall power. With "on battery", Low Power Mode is
switched based on the power source setting macOS keeps, which is what enables it
on battery. Only the flags you pass are changed.`,
		Example: `  brim low-power auto --on-discharge true
  brim low-power auto --on-battery false
  brim low-power auto --on-discharge true --on-battery false`,
		Args: cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			onDischargeSet := cmd.Flags().Changed("on-discharge")
			onBatterySet := cmd.Flags().Changed("on-battery")
			var below *int
			if cmd.Flags().Changed("below-percent") {
				if threshold < 0 || threshold > 100 {
					return fmt.Errorf("--below-percent must be 0–100")
				}
				below = &threshold
			}
			if !onDischargeSet && !onBatterySet && below == nil {
				return fmt.Errorf("%s", cliText("nothing to change: pass --on-discharge and/or --on-battery"))
			}
			var dischargePtr, batteryPtr *bool
			if onDischargeSet {
				value, err := parseBoolFlag("--on-discharge", onDischarge)
				if err != nil {
					return err
				}
				dischargePtr = &value
			}
			if onBatterySet {
				value, err := parseBoolFlag("--on-battery", onBattery)
				if err != nil {
					return err
				}
				batteryPtr = &value
			}
			if _, err := apiClient.ConfigureLowPowerMode(client.LowPowerModeAutoRequest{OnDischarge: dischargePtr, OnBattery: batteryPtr, BelowPercent: below}); err != nil {
				return explainUnsupported(fmt.Errorf(cliText("failed to configure automatic Low Power Mode: %w"), err), cliText("Low Power Mode control"))
			}
			if below != nil {
				cmd.Printf("Battery threshold: %d%% (0 = unrestricted)\n", *below)
			}
			// Report what the daemon now enforces, not just the flags.
			onOff := func(v bool) string {
				if v {
					return cliText("on")
				}
				return cliText("off")
			}
			dischargeValue, batteryValue := false, false
			if dischargePtr != nil {
				dischargeValue = *dischargePtr
			}
			if batteryPtr != nil {
				batteryValue = *batteryPtr
			}
			if cfg, err := apiClient.GetConfig(); err == nil && cfg != nil {
				if cfg.LowPowerModeOnDischarge != nil {
					dischargeValue = *cfg.LowPowerModeOnDischarge
				}
				if cfg.LowPowerModeOnBattery != nil {
					batteryValue = *cfg.LowPowerModeOnBattery
				}
			}
			cmd.Printf(cliText("Automatic Low Power Mode: on discharge %s, on battery power %s.\n"),
				onOff(dischargeValue), onOff(batteryValue))
			return nil
		},
	}
	cmd.Flags().StringVar(&onDischarge, "on-discharge", "", "turn Low Power Mode on while discharging, true or false")
	cmd.Flags().IntVar(&threshold, "below-percent", 0, "restrict --on-battery to below this percent (0 for any charge)")
	cmd.Flags().StringVar(&onBattery, "on-battery", "", "turn Low Power Mode on for battery power, true or false")
	return cmd
}
