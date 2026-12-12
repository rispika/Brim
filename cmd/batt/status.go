package main

import (
	"fmt"
	"time"

	"github.com/fatih/color"
	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/client"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/powerinfo"
)

type statusData struct {
	smart         *client.SmartSummary
	charging      bool
	pluggedIn     bool
	adapter       bool
	currentCharge int
	batteryInfo   *powerinfo.Battery
	cycleCount    *int
	calibration   *calibration.Status
	config        *config.RawFileConfig
	capabilities  compatibility.Capabilities
	noDrain       *client.NoDrainStatus
	// power is the deep telemetry snapshot. It is nil when the daemon does not
	// report it, which is why every field read from it is guarded.
	power *powerinfo.PowerTelemetry
}

// adapterRatedWatts reports what the attached power adapter is rated for.
// Zero means the daemon or the hardware did not report it.
func (d *statusData) adapterRatedWatts() int {
	if d.power == nil {
		return 0
	}
	return d.power.Adapter.RatedWatts
}

// batteryTemperatureC reports the battery temperature. Zero means unknown.
func (d *statusData) batteryTemperatureC() float64 {
	if d.power == nil {
		return 0
	}
	return d.power.Battery.TemperatureC
}

// chargeTarget returns the percentage brim is charging the battery towards. A
// running one-time charge overrides the configured limit until it ends. The
// second result is false when brim steers nothing: no limit and no one-time
// charge.
func chargeTarget(cfg *config.File) (int, bool) {
	if target := cfg.ChargeOnceTarget(); target > 0 {
		return target, true
	}
	limit := cfg.UpperLimit()
	return limit, limit < 100
}

// computeTimeToLimit calculates the estimated minutes until the charge target
// is reached. Returns nil when not applicable (not charging, no target, charge
// already at/above the target, or result is zero).
func computeTimeToLimit(data *statusData, cfg *config.File) *int {
	if data.batteryInfo.FullChargeOverrideActive() {
		return nil
	}
	target, ok := chargeTarget(cfg)
	if !ok || data.batteryInfo.State != powerinfo.Charging || data.currentCharge >= target {
		return nil
	}

	// Work in mAh directly (no Wh conversions)
	maxCapacitymAh := float64(data.batteryInfo.MaxCapacity)
	targetCapacitymAh := float64(target) / 100.0 * maxCapacitymAh
	currentCapacitymAh := float64(data.currentCharge) / 100.0 * maxCapacitymAh
	capacityToChargemAh := targetCapacitymAh - currentCapacitymAh

	// Convert charge rate (mW) to mA using V: mA = mW / V
	var chargeRatemA float64
	if data.batteryInfo.DesignVoltage > 0 {
		chargeRatemA = float64(data.batteryInfo.ChargeRate) / data.batteryInfo.DesignVoltage
	}

	if chargeRatemA <= 0 || capacityToChargemAh <= 0 {
		return nil
	}

	timeToLimitHours := capacityToChargemAh / chargeRatemA
	minutes := int(timeToLimitHours * 60)
	if minutes <= 0 {
		return nil
	}

	return &minutes
}

// chargingNarration explains the legacy "Allow charging" line. It returns an
// empty string when there is nothing to add.
func chargingNarration(data *statusData, cfg *config.File) string {
	if data.charging {
		if !data.pluggedIn {
			return cliText("Your Mac will charge, but you are not plugged in yet.")
		}
		return cliText("Your Mac will charge.")
	}

	if cfg.UpperLimit() >= 100 {
		return ""
	}

	// A one-time charge ignores the lower limit until it reaches its target, so
	// the hysteresis explanation below would contradict what brim is doing.
	if target := cfg.ChargeOnceTarget(); target > 0 {
		if data.capabilities.AdapterControl && data.pluggedIn && !data.adapter {
			return fmt.Sprintf(cliText("Your Mac will not charge to its %d%% one-time target, because adapter is disabled."), target)
		}
		return fmt.Sprintf(cliText("Your Mac will charge to %d%% once, starting with the next refresh."), target)
	}

	sentence := cliText("Your Mac will not charge")
	low := cfg.LowerLimit()
	switch {
	case data.currentCharge >= cfg.UpperLimit():
		sentence += cliText(", because your current charge is above the limit.")
	case data.currentCharge >= low:
		sentence += cliText(", because your current charge is above the lower limit. Charging will be allowed after current charge drops below the lower limit.")
	}
	if data.capabilities.AdapterControl && data.pluggedIn && data.currentCharge < low && !data.adapter {
		sentence += cliText(", because adapter is disabled.")
	}
	return sentence
}

// fetchStatusData gathers all data required for the status command from the daemon.
func fetchStatusData() (*statusData, error) {
	capabilities := compatibility.Permissive()
	if detected, err := apiClient.GetCompatibility(); err == nil {
		capabilities = *detected
	}

	pluggedIn, err := apiClient.GetPluggedIn()
	if err != nil {
		return nil, fmt.Errorf(cliText("failed to check if you are plugged in: %w"), err)
	}

	currentCharge, err := apiClient.GetCurrentCharge()
	if err != nil {
		return nil, fmt.Errorf(cliText("failed to get current charge: %w"), err)
	}

	bat, err := apiClient.GetBatteryInfo()
	if err != nil {
		return nil, fmt.Errorf(cliText("failed to get battery info: %w"), err)
	}

	conf, err := apiClient.GetConfig()
	if err != nil {
		return nil, fmt.Errorf(cliText("failed to get config: %w"), err)
	}
	// Older daemons do not have this endpoint. Their status remains usable.
	noDrain, _ := apiClient.GetNoDrain()

	charging := false
	if capabilities.ChargeControlMode == compatibility.ChargeControlLegacy {
		charging, err = apiClient.GetCharging()
		if err != nil {
			return nil, fmt.Errorf(cliText("failed to get charging status: %w"), err)
		}
	}

	adapter := false
	if capabilities.AdapterControl {
		adapter, err = apiClient.GetAdapter()
		if err != nil {
			return nil, fmt.Errorf(cliText("failed to get power adapter status: %w"), err)
		}
	}

	data := &statusData{
		charging:      charging,
		pluggedIn:     pluggedIn,
		adapter:       adapter,
		currentCharge: currentCharge,
		batteryInfo:   bat,
		config:        conf,
		capabilities:  capabilities,
		noDrain:       noDrain,
	}
	if tr, err := apiClient.GetTelemetry(true, capabilities.Calibration); err == nil {
		if tr.Power != nil {
			data.cycleCount = &tr.Power.Battery.CycleCount
			data.power = tr.Power
		}
		data.calibration = tr.Calibration
		if tr.State != nil && tr.State.Smart != nil {
			data.smart = tr.State.Smart
			if data.smart.Active != "" {
				upper, delta := tr.State.UpperLimit, tr.State.UpperLimit-tr.State.LowerLimit
				data.config.Limit, data.config.LowerLimitDelta = &upper, &delta
			}
		}
	}
	return data, nil
}

//nolint:gocyclo
func NewStatusCommand() *cobra.Command {
	var jsonOutput bool

	cmd := &cobra.Command{
		Use:     "status",
		Aliases: []string{"st"},
		GroupID: gBasic,
		Short:   "Get the current status of brim",
		Long:    `Get brim status, battery info, and configuration.`,
		RunE: func(cmd *cobra.Command, _ []string) error {
			// Get various info first.
			data, err := fetchStatusData()
			if err != nil {
				return err
			}

			cfg := config.NewFileFromConfig(data.config, "")

			if jsonOutput {
				return printStatusJSON(cmd, data, cfg)
			}

			if data.smart != nil {
				printSmartStatus(cmd, data.smart)
			}
			// Charging status.
			cmd.Println(bold("%s", cliText("Charging status:")))

			switch data.capabilities.ChargeControlMode {
			case compatibility.ChargeControlFirmware:
				cmd.Println(cliText("  Control mode: ") + bold("%s", cliText("firmware-managed")))
				cmd.Println(cliText("  Charge limit active: ") + bool2Text(cfg.UpperLimit() < 100))
				cmd.Println(cliText("    The firmware decides when to charge and can continue enforcing the limit during sleep."))
			case compatibility.ChargeControlNative:
				cmd.Println(cliText("  Control mode: ") + bold("%s", cliText("native macOS charge limit")))
				if data.capabilities.NativeExactTargets {
					cmd.Println(cliText("  Charge limit configured: ") + bool2Text(cfg.UpperLimit() < 100))
					cmd.Println(cliText("    The battery can take a minute or more to respond to a new target."))
					cmd.Println(cliText("    macOS decides when to charge and retains the target during sleep."))
				} else {
					cmd.Println(cliText("  Charge limit active: ") + bool2Text(cfg.UpperLimit() < 100 && !data.batteryInfo.FullChargeOverrideActive()))
					cmd.Println(cliText("    brim sets the limit built into macOS (System Settings -> Battery -> Charge Limit). macOS decides when to charge and retains the limit during sleep."))
				}
				if cfg.UpperLimit() < 100 && data.batteryInfo.FullChargeOverrideActive() {
					notice := powerinfo.FullChargeOverrideNotice
					if data.batteryInfo.FullChargeOverrideAtFull(data.currentCharge) {
						notice = powerinfo.FullChargeOverrideAtFullNotice
					}
					cmd.Println(cliText("  Notice: ") + cliText(notice))
				} else if cfg.UpperLimit() < 100 && data.batteryInfo.ChargeLimitPendingActive() {
					cmd.Println(cliText("  Notice: ") + cliText(powerinfo.ChargeLimitPendingNotice))
				}
			case compatibility.ChargeControlAdapter:
				cmd.Println(cliText("  Control mode: ") + bold("%s", cliText("adapter (wall power)")))
				cmd.Println(cliText("  Charge limit active: ") + bool2Text(cfg.UpperLimit() < 100))
				cmd.Println(cliText("    brim holds the limit by cutting wall power at the upper limit and restoring it at the lower limit, so any limit works, including below 80%. See the battery state below for whether it is currently charging. The limit is only enforced while brim is awake; it is disabled just before sleep to avoid overcharging."))
			case compatibility.ChargeControlUnsupported:
				cmd.Println(cliText("  Control mode: ") + bold("%s", cliText("unsupported")))
			default:
				additionalMsg := cliText(" (refreshes can take up to 2 minutes)")
				cmd.Println(cliText("  Allow charging: ") + bool2Text(data.charging) + additionalMsg)
				if narration := chargingNarration(data, cfg); narration != "" {
					cmd.Println("    " + narration)
				}
			}

			if data.capabilities.AdapterControl {
				cmd.Println(cliText("  Use power adapter: ") + bool2Text(data.adapter))
				if until := cfg.AdapterDisableUntil(); !until.IsZero() {
					cmd.Printf(cliText("  Re-enabling power adapter: %s\n"), bold(cliText("in %s (%s)"), formatRestoreDelay(time.Until(until)), until.Local().Format(time.DateTime)))
				}
			}

			cmd.Println()

			// Battery Info.
			cmd.Println(bold("%s", cliText("Battery status:")))

			cmd.Printf(cliText("  Current charge: %s\n"), bold("%d%%", data.currentCharge))

			if ttl := computeTimeToLimit(data, cfg); ttl != nil {
				target, _ := chargeTarget(cfg)
				label := cliText("Time to limit")
				if cfg.ChargeOnceTarget() > 0 {
					label = cliText("Time to one-time target")
				}
				cmd.Printf("  %s (%d%%): %s\n", label, target, bold(cliText("~%d minutes"), *ttl))
			}

			var displayState string
			switch data.batteryInfo.State {
			case powerinfo.Charging:
				displayState = color.GreenString("%s", cliText("charging"))
			case powerinfo.Discharging:
				if data.batteryInfo.ChargeRate != 0 {
					displayState = color.RedString("%s", cliText("discharging"))
				} else {
					displayState = cliText("not charging")
				}
			case powerinfo.Full:
				displayState = cliText("full")
			default:
				displayState = cliText("not charging")
			}
			cmd.Printf(cliText("  State: %s\n"), bold("%s", displayState))
			batteryHealth := 0.0
			if data.batteryInfo.DesignCapacity > 0 {
				batteryHealth = float64(data.batteryInfo.MaxCapacity) / float64(data.batteryInfo.DesignCapacity) * 100
			}
			cmd.Printf(cliText("  Full capacity: %s / %d mAh (%d%%)\n"),
				bold("%d mAh", data.batteryInfo.MaxCapacity),
				data.batteryInfo.DesignCapacity,
				int(batteryHealth),
			)
			if data.cycleCount != nil {
				cmd.Printf(cliText("  Cycle count: %s\n"), bold("%d", *data.cycleCount))
			}
			if temperature := data.batteryTemperatureC(); temperature > 0 {
				cmd.Printf(cliText("  Temperature: %s\n"), bold("%.1f °C", temperature))
			}
			// Only shown when the adapter reports a rating; USB-C cables that do
			// not carry it leave the field empty rather than showing "0 W".
			if rated := data.adapterRatedWatts(); rated > 0 {
				cmd.Printf(cliText("  Adapter rated power: %s\n"), bold("%d W", rated))
			}
			// Show charge rate in Watts with sign (+ charging, - discharging) and bright color (bold)
			watts := float64(data.batteryInfo.ChargeRate) / 1e3
			var rateStr string
			switch {
			case watts > 0:
				rateStr = color.New(color.Bold, color.FgGreen).Sprintf("%+.1f W", watts)
			case watts < 0:
				rateStr = color.New(color.Bold, color.FgRed).Sprintf("%+.1f W", watts)
			default:
				rateStr = bold("%+.1f W", watts)
			}
			cmd.Printf(cliText("  Charge rate: %s\n"), rateStr)
			cmd.Printf(cliText("  Voltage: %s\n"), bold("%.2f V", data.batteryInfo.DesignVoltage))

			cmd.Println()

			// Protection and automation. Both settings belong to the daemon and
			// are only meaningful where the hardware supports them.
			if data.capabilities.ChargingControl || data.capabilities.AdapterControl {
				cmd.Println(bold("%s", cliText("Protection:")))
				if data.capabilities.ChargingControl {
					if cfg.HeatProtectionEnabled() {
						threshold, hysteresis := cfg.HeatProtectionThresholdC(), cfg.HeatProtectionHysteresisC()
						cmd.Printf(cliText("  Heat protection: %s (pauses at %.1f °C, resumes at %.1f °C)\n"),
							bold("%s", cliText("enabled")), threshold, threshold-hysteresis)
					} else {
						cmd.Printf(cliText("  Heat protection: %s\n"), bold("%s", cliText("disabled")))
					}
				}
				if data.capabilities.AdapterControl {
					if cfg.AutoDischarge() {
						cmd.Printf(cliText("  Auto-discharge: %s (battery floor %d%%)\n"),
							bold("%s", cliText("enabled")), cfg.AutoDischargeMinBattery())
					} else {
						cmd.Printf(cliText("  Auto-discharge: %s\n"), bold("%s", cliText("disabled")))
					}
				}
				cmd.Println()
			}

			// Config.
			cmd.Println(bold("%s", cliText("Battery configuration:")))
			if cfg.UpperLimit() < 100 {
				cmd.Printf(cliText("  Upper limit: %s\n"), bold("%d%%", cfg.UpperLimit()))
				if data.capabilities.Supports(compatibility.FeatureLowerLimit) {
					cmd.Printf(cliText("  Lower limit: %s\n"), bold("%d%%", cfg.LowerLimit()))
				}
			} else {
				cmd.Printf(cliText("  Charge limit: %s\n"), bold("%s", cliText("100% (brim disabled)")))
				if until := cfg.DisableUntil(); !until.IsZero() {
					cmd.Printf(cliText("  Restoring %d%% limit: %s\n"), cfg.PreDisableLimit(), bold(cliText("in %s (%s)"), formatRestoreDelay(time.Until(until)), until.Local().Format(time.DateTime)))
				}
			}
			if target := cfg.ChargeOnceTarget(); target > 0 {
				cmd.Printf(cliText("  One-time charge: %s\n"), bold(cliText("to %d%% (now %d%%)"), target, data.currentCharge))
			}
			if data.capabilities.SleepHooks {
				cmd.Printf(cliText("  Prevent idle-sleep when charging: %s\n"), bool2Text(cfg.PreventIdleSleep()))
				cmd.Printf(cliText("  Disable charging before sleep if charge limit is enabled: %s\n"), bool2Text(cfg.DisableChargingPreSleep()))
				cmd.Printf(cliText("  Prevent system-sleep when charging: %s\n"), bool2Text(cfg.PreventSystemSleep()))
			} else {
				cmd.Println(cliText("  Legacy sleep controls: ") + bold("%s", cliText("unsupported/not required")))
			}
			if data.capabilities.Supports(compatibility.FeatureAdapterSleepPolicy) {
				cmd.Printf(cliText("  Prevent sleep while adapter is disabled: %s\n"), bool2Text(cfg.PreventSleepOnAdapterDisable()))
			}
			cmd.Printf(cliText("  Allow non-root users to access the daemon: %s\n"), bool2Text(cfg.AllowNonRootAccess()))
			if data.noDrain != nil && data.capabilities.NativeExactTargets {
				label := cliText("disabled")
				switch data.noDrain.Phase {
				case "active":
					label = cliText("active (wall power above the limit)")
				case "waiting":
					label = cliText("waiting for other apps' sleep prevention")
				case "error":
					label = cliText("unavailable; regular native limit restored")
				case "off":
					if data.noDrain.Enabled {
						label = cliText("enabled")
					}
				}
				cmd.Printf(cliText("  No-drain (powerd): %s\n"), bold("%s", label))
				if data.noDrain.Message != "" && data.noDrain.Phase != "active" {
					cmd.Printf("    %s\n", data.noDrain.Message)
				}
			}

			if data.capabilities.MagSafeLED {
				mode := cfg.ControlMagSafeLED()
				enabled := mode != config.ControlMagSafeModeDisabled
				ledStatus := bool2Text(enabled)
				if mode == config.ControlMagSafeModeAlwaysOff {
					ledStatus += " (" + bold("%s", cliText("always off")) + ")"
				}
				cmd.Printf(cliText("  Control MagSafe LED: %s\n"), ledStatus)
			} else {
				cmd.Println(cliText("  Control MagSafe LED: ") + bold("%s", cliText("unsupported")))
			}

			cmd.Println()
			cmd.Println(bold("%s", cliText("Hardware compatibility:")))
			cmd.Printf(cliText("  Charge control mode: %s\n"), bold("%s", cliText(string(data.capabilities.ChargeControlMode))))
			if limits := data.capabilities.SupportedLimits; len(limits) > 0 && !data.capabilities.NativeExactTargets {
				cmd.Printf(cliText("  Supported charge limits: %s\n"), bold("%s", compatibility.FormatLimits(limits)))
			}
			cmd.Printf(cliText("  Sleep hooks: %s\n"), bool2Text(data.capabilities.SleepHooks))
			cmd.Printf(cliText("  MagSafe LED control: %s\n"), bool2Text(data.capabilities.MagSafeLED))
			cmd.Printf(cliText("  Power adapter control: %s\n"), bool2Text(data.capabilities.AdapterControl))
			cmd.Printf(cliText("  Auto calibration: %s\n"), bool2Text(data.capabilities.Calibration))

			cmd.Println()

			if cal := data.calibration; cal != nil {
				cmd.Println(bold("%s", cliText("Calibration status:")))
				cmd.Printf(cliText("  Phase: %s\n"), bold("%s", cliText(string(cal.Phase))))
				if cal.Phase != calibration.PhaseIdle {
					cmd.Printf(cliText("  Start: %s\n"), bold("%s", cal.StartedAt.Format(time.DateTime)))
				}

				cron := cfg.Cron()
				if cron == "" {
					cmd.Printf(cliText("  Schedule: %s\n"), bold("%s", cliText("disabled")))
				} else {
					cmd.Printf(cliText("  Schedule: %s (%s)\n"), bold("%s", cal.ScheduledAt.Format(time.DateTime)), cfg.Cron())
				}
			}

			return nil
		},
	}

	cmd.Flags().BoolVar(&jsonOutput, "json", false, "Output status in JSON format")

	return cmd
}

func bool2Text(b bool) string {
	if b {
		return color.New(color.Bold, color.FgGreen).Sprint("✔")
	}
	return color.New(color.Bold, color.FgRed).Sprint("✘")
}

func bold(format string, a ...interface{}) string {
	return color.New(color.Bold).Sprintf(format, a...)
}
