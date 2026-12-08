package main

import (
	"fmt"
	"log/slog"
	"strconv"

	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/compatibility"
)

// NewChargeCommand returns the one-time charge commands. A one-time charge
// charges the battery once and then hands control straight back to the
// configured charge limit, which it never changes.
func NewChargeCommand() *cobra.Command {
	cmd := &cobra.Command{
		Use:     "charge",
		Aliases: []string{"chg"},
		Short:   "Charge once without changing the charge limit",
		GroupID: gBasic,
		Long: `Charge the battery once, then let the configured charge limit apply again.

Your charge limit and lower-limit delta stay as they are, so normal behavior resumes as soon as the battery reaches the target. A one-time charge survives a daemon restart or reboot. Cancel it with "brim charge cancel"; setting a limit with "brim limit" cancels it too. Native mode does not support "brim charge now"; "brim charge full" remains available.`,
		Example: `  brim charge now
  brim charge full
  brim charge target 90
  brim charge cancel`,
	}

	cmd.AddCommand(
		&cobra.Command{
			Use:   "now",
			Short: "Charge to the configured limit now",
			Long: `Charge to the configured upper limit now.

In modes with a lower limit, this starts charging without waiting for the charge to fall below that threshold. The lower limit is not changed. Native mode does not support this action because macOS controls when charging resumes. Use "brim charge full" instead.`,
			Args: cobra.NoArgs,
			RunE: func(_ *cobra.Command, _ []string) error {
				return runChargeOnce(
					apiClient.ChargeOnceToLimit,
					cliText("failed to start charging to the charge limit"),
					cliText("successfully started charging to the charge limit"),
				)
			},
		},
		&cobra.Command{
			Use:   "full",
			Short: "Charge to 100% once",
			Long: `Charge to 100% once.

Your charge limit is restored automatically as soon as the battery reaches 100%.`,
			Args: cobra.NoArgs,
			RunE: func(_ *cobra.Command, _ []string) error {
				return runChargeOnce(
					apiClient.ChargeOnceToFull,
					cliText("failed to start charging to 100%"),
					cliText("successfully started charging to 100%. The charge limit will be restored automatically"),
				)
			},
		},
		&cobra.Command{
			Use:   "target <percent>",
			Short: "Charge once to a custom percentage above the configured limit",
			Args:  cobra.ExactArgs(1),
			RunE: func(_ *cobra.Command, args []string) error {
				target, err := strconv.Atoi(args[0])
				if err != nil || target < 11 || target > 100 {
					return fmt.Errorf(cliText("target must be an integer between 11 and 100, got %q"), args[0])
				}
				return runChargeOnce(
					func() (string, error) { return apiClient.ChargeOnceToTarget(target) },
					fmt.Sprintf(cliText("failed to start charging to %d%%"), target),
					fmt.Sprintf(cliText("successfully started charging to %d%%"), target),
				)
			},
		},
		&cobra.Command{
			Use:   "cancel",
			Short: "Cancel the one-time charge",
			Long: `Cancel a running one-time charge.

brim restores the configured charge limit immediately. In native mode, macOS can take a few minutes to apply it while the battery is charging, and the battery can take a minute or more to respond.`,
			Args: cobra.NoArgs,
			RunE: func(_ *cobra.Command, _ []string) error {
				return runChargeOnce(
					apiClient.CancelChargeOnce,
					cliText("failed to cancel the one-time charge"),
					cliText("successfully cancelled the one-time charge"),
				)
			},
		},
	)

	return annotateCapability(cmd, compatibility.FeatureChargingControl)
}

func runChargeOnce(call func() (string, error), failure, success string) error {
	ret, err := call()
	if err != nil {
		return fmt.Errorf("%s: %v", failure, err)
	}

	if ret != "" {
		slog.Info(fmt.Sprintf(cliText("daemon responded: %s"), ret))
	}

	slog.Info(success)

	return nil
}
