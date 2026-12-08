package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/schedule"
)

// automationActions lists the actions a rule may use, in a stable order for
// help and error messages.
func automationActions() []string {
	return []string{
		string(schedule.ActionSetLimit),
		string(schedule.ActionTopUp),
		string(schedule.ActionDischarge),
		string(schedule.ActionRestoreLimit),
		string(schedule.ActionCalibrate),
		string(schedule.ActionLowPowerMode),
	}
}

func parseAutomationAction(value string) (schedule.ActionType, error) {
	normalized := schedule.ActionType(strings.ToLower(strings.TrimSpace(value)))
	switch normalized {
	case schedule.ActionSetLimit, schedule.ActionTopUp, schedule.ActionDischarge,
		schedule.ActionRestoreLimit, schedule.ActionCalibrate, schedule.ActionLowPowerMode:
		return normalized, nil
	default:
		return "", fmt.Errorf(cliText("unknown action %q: choose one of %s"), value, strings.Join(automationActions(), ", "))
	}
}

func NewAutomationCommand() *cobra.Command {
	cmd := &cobra.Command{
		Use:     "automation",
		Short:   "Manage multi-rule automation schedules",
		GroupID: gAdvanced,
		Long: `Manage multi-rule automation schedules.

An automation rule pairs a standard 5-field cron expression (minute hour
day-of-month month day-of-week) with an action. Rules run while the brim daemon
is running and are separate from the single calibration schedule managed by
"brim schedule", which keeps working unchanged.

Actions:
  set_limit      Set the charge limit. Requires --limit.
  top_up         Charge to 100% once.
  discharge      Discharge to the battery floor. Optional --limit and --duration.
  restore_limit  Restore the configured charge limit.
  calibrate      Start a calibration run.
  low_power_mode Toggle Low Power Mode. Requires --low-power.

Most actions reflect the hardware they need: "calibrate" needs a Mac that brim
can calibrate, and "low_power_mode" needs Low Power Mode support.`,
		Example: `  brim automation add --name "Morning limit" --cron "0 8 * * *" --action set_limit --limit 85
  brim automation add --name "Night mode" --cron "0 20 * * *" --action low_power_mode --low-power true
  brim automation add --name "Weekend drain" --cron "0 9 * * 6" --action discharge --limit 40 --duration 120
  brim automation list
  brim automation disable morning-limit
  brim automation enable morning-limit
  brim automation delete morning-limit`,
	}

	cmd.AddCommand(
		newAutomationListCommand(),
		newAutomationAddCommand(),
		newAutomationSetEnabledCommand(true),
		newAutomationSetEnabledCommand(false),
		newAutomationDeleteCommand(),
	)

	return cmd
}

func newAutomationListCommand() *cobra.Command {
	var jsonOutput bool

	cmd := &cobra.Command{
		Use:   "list",
		Short: "List automation rules",
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			rules, err := apiClient.ListSchedules()
			if err != nil {
				return explainUnsupported(err, cliText("automation schedule support"))
			}
			if jsonOutput {
				return printAutomationJSON(cmd, rules)
			}
			printAutomationRules(cmd, rules)
			return nil
		},
	}
	cmd.Flags().BoolVar(&jsonOutput, "json", false, "output the rules as JSON")
	return cmd
}

func newAutomationAddCommand() *cobra.Command {
	var (
		name        string
		cronExpr    string
		actionValue string
		limit       int
		duration    int
		lowPower    string
		disabled    bool
	)

	cmd := &cobra.Command{
		Use:   "add",
		Short: "Create an automation rule",
		Long: `Create an automation rule.

Action-specific flags are validated locally first, so a missing --limit for
set_limit is reported before the daemon sees the rule.`,
		Example: `  brim automation add --name "Morning limit" --cron "0 8 * * *" --action set_limit --limit 85
  brim automation add --name "Night mode" --cron "0 20 * * *" --action low_power_mode --low-power true
  brim automation add --name "Weekend drain" --cron "0 9 * * 6" --action discharge --limit 40 --duration 120`,
		Args: cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			action, err := parseAutomationAction(actionValue)
			if err != nil {
				return err
			}
			rule := schedule.Rule{
				Name:    strings.TrimSpace(name),
				Cron:    strings.TrimSpace(cronExpr),
				Action:  action,
				Enabled: !disabled,
			}
			if rule.Name == "" {
				return fmt.Errorf("%s", cliText("--name is required"))
			}
			if rule.Cron == "" {
				return fmt.Errorf("%s", cliText("--cron is required"))
			}

			switch action {
			case schedule.ActionSetLimit:
				if !cmd.Flags().Changed("limit") {
					return fmt.Errorf(cliText("--limit is required for action %q"), action)
				}
				if limit < schedule.MinTargetLimit || limit > schedule.MaxTargetLimit {
					return fmt.Errorf(cliText("--limit must be between %d and %d, got %d"),
						schedule.MinTargetLimit, schedule.MaxTargetLimit, limit)
				}
				rule.TargetLimit = &limit
			case schedule.ActionDischarge:
				if cmd.Flags().Changed("limit") {
					if limit < schedule.MinDischargeLimit || limit > schedule.MaxTargetLimit {
						return fmt.Errorf(cliText("--limit must be between %d and %d, got %d"),
							schedule.MinDischargeLimit, schedule.MaxTargetLimit, limit)
					}
					rule.TargetLimit = &limit
				}
			default:
				if cmd.Flags().Changed("limit") {
					return fmt.Errorf(cliText("--limit is not supported by action %q"), action)
				}
			}

			if cmd.Flags().Changed("duration") {
				if action != schedule.ActionDischarge {
					return fmt.Errorf(cliText("--duration is not supported by action %q"), action)
				}
				if duration <= 0 || duration > schedule.MaxDurationMinutes {
					return fmt.Errorf(cliText("--duration must be between 1 and %d minutes, got %d"),
						schedule.MaxDurationMinutes, duration)
				}
				rule.DurationMinutes = &duration
			}

			if cmd.Flags().Changed("low-power") {
				if action != schedule.ActionLowPowerMode {
					return fmt.Errorf(cliText("--low-power is not supported by action %q"), action)
				}
				value, err := parseBoolFlag("--low-power", lowPower)
				if err != nil {
					return err
				}
				rule.LowPowerEnabled = &value
			}
			if action == schedule.ActionLowPowerMode && rule.LowPowerEnabled == nil {
				return fmt.Errorf(cliText("--low-power is required for action %q"), action)
			}

			// Let the schedule package judge the cron expression and the rule as a
			// whole, so the CLI and the daemon reject the same input.
			if err := rule.Validate(); err != nil {
				return err
			}

			saved, err := apiClient.UpsertSchedule(rule)
			if err != nil {
				return explainUnsupported(err, cliText("automation schedule support"))
			}
			cmd.Printf(cliText("Created automation rule %s (%s).\n"), bold("%s", saved.ID), saved.Name)
			printAutomationRuleDetail(cmd, *saved)
			return nil
		},
	}

	cmd.Flags().StringVar(&name, "name", "", "human-readable rule name (required)")
	cmd.Flags().StringVar(&cronExpr, "cron", "", "5-field cron expression: minute hour day-of-month month day-of-week (required)")
	cmd.Flags().StringVar(&actionValue, "action", "", cliText("action to run: ")+strings.Join(automationActions(), ", ")+cliText(" (required)"))
	cmd.Flags().IntVar(&limit, "limit", 0, "charge limit percentage for set_limit, or discharge target for discharge")
	cmd.Flags().IntVar(&duration, "duration", 0, "maximum discharge duration in minutes (discharge only)")
	// The value is required on purpose: --low-power true and --low-power false
	// read the same way, without a separate negation flag.
	cmd.Flags().StringVar(&lowPower, "low-power", "", "Low Power Mode state to switch to, true or false (low_power_mode only)")
	cmd.Flags().BoolVar(&disabled, "disabled", false, "create the rule without enabling it")

	return cmd
}

func newAutomationSetEnabledCommand(enabled bool) *cobra.Command {
	verb, short := "enable", cliText("Enable an automation rule")
	if !enabled {
		verb, short = "disable", cliText("Disable an automation rule")
	}

	return &cobra.Command{
		Use:   verb + " <id>",
		Short: short,
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, args []string) error {
			id := strings.TrimSpace(args[0])
			if id == "" {
				return fmt.Errorf("%s", cliText("rule id cannot be empty"))
			}
			saved, err := apiClient.SetScheduleEnabled(id, enabled)
			if err != nil {
				return explainUnsupported(err, cliText("automation schedule support"))
			}
			state := cliText("disabled")
			if saved.Enabled {
				state = cliText("enabled")
			}
			cmd.Printf(cliText("Automation rule %s is now %s.\n"), bold("%s", saved.ID), state)
			return nil
		},
	}
}

func newAutomationDeleteCommand() *cobra.Command {
	return &cobra.Command{
		Use:   "delete <id>",
		Short: "Delete an automation rule",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, args []string) error {
			id := strings.TrimSpace(args[0])
			if id == "" {
				return fmt.Errorf("%s", cliText("rule id cannot be empty"))
			}
			if err := apiClient.DeleteSchedule(id); err != nil {
				return explainUnsupported(err, cliText("automation schedule support"))
			}
			cmd.Printf(cliText("Deleted automation rule %s.\n"), bold("%s", id))
			return nil
		},
	}
}

func printAutomationRules(cmd *cobra.Command, rules []schedule.Rule) {
	if len(rules) == 0 {
		cmd.Println(cliText("No automation rules configured."))
		return
	}
	cmd.Printf(cliText("Automation rules (%d):\n"), len(rules))
	for _, rule := range rules {
		state := cliText("disabled")
		if rule.Enabled {
			state = cliText("enabled")
		}
		cmd.Printf("  %s  %s  (%s)\n", bold("%s", rule.ID), rule.Name, state)
		cmd.Printf(cliText("    cron:   %s\n"), rule.Cron)
		cmd.Printf(cliText("    action: %s\n"), describeAutomationAction(rule))
		if rule.Enabled && rule.NextRunAt != nil {
			cmd.Printf(cliText("    next:   %s\n"), rule.NextRunAt.Local().Format(time.DateTime))
		}
		if rule.LastRunAt != nil {
			cmd.Printf(cliText("    last:   %s\n"), rule.LastRunAt.Local().Format(time.DateTime))
		}
		if rule.LastError != "" {
			cmd.Printf(cliText("    error:  %s\n"), rule.LastError)
		}
	}
}

func printAutomationRuleDetail(cmd *cobra.Command, rule schedule.Rule) {
	state := cliText("disabled")
	if rule.Enabled {
		state = cliText("enabled")
	}
	cmd.Printf(cliText("  State: %s\n"), state)
	cmd.Printf(cliText("  Cron: %s\n"), rule.Cron)
	cmd.Printf(cliText("  Action: %s\n"), describeAutomationAction(rule))
	if rule.Enabled && rule.NextRunAt != nil {
		cmd.Printf(cliText("  Next run: %s\n"), rule.NextRunAt.Local().Format(time.DateTime))
	}
}

// describeAutomationAction renders an action together with its parameters, so
// a listed rule explains itself without a second lookup.
func describeAutomationAction(rule schedule.Rule) string {
	parts := []string{cliText(string(rule.Action))}
	if rule.TargetLimit != nil {
		parts = append(parts, fmt.Sprintf(cliText("limit %d%%"), *rule.TargetLimit))
	}
	if rule.DurationMinutes != nil {
		parts = append(parts, fmt.Sprintf(cliText("for at most %d minutes"), *rule.DurationMinutes))
	}
	if rule.LowPowerEnabled != nil {
		value := cliText("off")
		if *rule.LowPowerEnabled {
			value = cliText("on")
		}
		parts = append(parts, cliText("low power ")+value)
	}
	return strings.Join(parts, ", ")
}

func printAutomationJSON(cmd *cobra.Command, rules []schedule.Rule) error {
	if rules == nil {
		rules = []schedule.Rule{}
	}
	payload, err := json.MarshalIndent(rules, "", "  ")
	if err != nil {
		return fmt.Errorf(cliText("failed to encode automation rules: %w"), err)
	}
	cmd.Println(string(payload))
	return nil
}
