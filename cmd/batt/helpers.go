package main

import (
	"fmt"
	"log/slog"
	"math"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/pkg/errors"
	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/client"
)

var extendedDurationRe = regexp.MustCompile(`^(\d+)([dw])$`)

// parseDuration parses a duration like time.ParseDuration, additionally
// accepting whole days ("1d") and weeks ("2w").
func parseDuration(s string) (time.Duration, error) {
	s = strings.TrimSpace(s)

	if m := extendedDurationRe.FindStringSubmatch(s); m != nil {
		n, err := strconv.Atoi(m[1])
		if err != nil {
			return 0, fmt.Errorf(cliText("invalid duration %q: %v"), s, err)
		}
		unit := 24 * time.Hour
		if m[2] == "w" {
			unit = 7 * 24 * time.Hour
		}
		if int64(n) > math.MaxInt64/int64(unit) {
			return 0, fmt.Errorf(cliText("invalid duration %q: value out of range"), s)
		}
		return time.Duration(n) * unit, nil
	}

	d, err := time.ParseDuration(s)
	if err != nil {
		return 0, fmt.Errorf(cliText("invalid duration %q: use a value like 30m, 2h, 1d or 1w"), s)
	}

	return d, nil
}

func parseIntArg(args []string, valueName string) (int, error) {
	if len(args) != 1 {
		return 0, fmt.Errorf("%s", cliText("invalid number of arguments"))
	}

	value, err := strconv.Atoi(args[0])
	if err != nil {
		return 0, fmt.Errorf(cliText("invalid %s: %v"), cliText(valueName), err)
	}

	return value, nil
}

// formatRestoreDelay renders a countdown at minute granularity.
func formatRestoreDelay(d time.Duration) string {
	if d < time.Minute {
		return cliText("less than a minute")
	}

	return d.Round(time.Minute).String()
}

func newEnableDisableCommand(
	use, short, long string,
	enableFunc func() (string, error),
	disableFunc func() (string, error),
) *cobra.Command {
	cmd := &cobra.Command{
		Use:     use,
		Short:   short,
		Long:    long,
		GroupID: gAdvanced,
	}

	cmd.AddCommand(
		&cobra.Command{
			Use:   "enable",
			Short: "Enable " + short,
			RunE: func(_ *cobra.Command, _ []string) error {
				ret, err := enableFunc()
				if err != nil {
					return fmt.Errorf(cliText("failed to enable %s: %v"), use, err)
				}
				if ret != "" {
					slog.Info(fmt.Sprintf(cliText("daemon responded: %s"), ret))
				}
				slog.Info(fmt.Sprintf(cliText("successfully enabled %s"), use))
				return nil
			},
		},
		&cobra.Command{
			Use:   "disable",
			Short: "Disable " + short,
			RunE: func(_ *cobra.Command, _ []string) error {
				ret, err := disableFunc()
				if err != nil {
					return fmt.Errorf(cliText("failed to disable %s: %v"), use, err)
				}
				if ret != "" {
					slog.Info(fmt.Sprintf(cliText("daemon responded: %s"), ret))
				}
				slog.Info(fmt.Sprintf(cliText("successfully disabled %s"), use))
				return nil
			},
		},
	)

	return cmd
}

// explainUnsupported turns the daemon's 404 into an actionable message. The
// Phase 2 routes only exist on a matching daemon, so running an upgraded CLI
// against an old daemon is a very likely cause of a 404 here.
func explainUnsupported(err error, feature string) error {
	if err == nil {
		return nil
	}
	if errors.Is(err, client.ErrNotFound) {
		return fmt.Errorf(cliText("%s is not available: your brim daemon is older than this brim CLI, so update the daemon"), feature)
	}
	return err
}

// parseBoolFlag reads an explicit boolean flag value such as "--flag false".
// The flags that use it take their value as a separate argument, so "false"
// can be spelled out instead of relying on negation.
func parseBoolFlag(name, value string) (bool, error) {
	parsed, err := strconv.ParseBool(value)
	if err != nil {
		return false, fmt.Errorf(cliText("%s needs true or false, got %q"), name, value)
	}
	return parsed, nil
}
