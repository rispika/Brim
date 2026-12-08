package main

import (
	"encoding/json"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/history"
)

func NewHistoryCommand() *cobra.Command {
	var rangeSpec string
	var maxPoints int
	var jsonOutput bool

	cmd := &cobra.Command{
		Use:     "history",
		Short:   "Show recorded battery history",
		GroupID: gAdvanced,
		Long: `Show recorded battery history.

The daemon samples the battery every minute and keeps up to 30 days of samples.
This command summarises a window and reports how many raw samples back it. Use
--json for every sample and the full aggregate, which is what scripts want.

Ranges are written as a positive number followed by "h" or "d". The daemon
exposes 1h, 6h, 24h, 7d and 30d, but any window works, such as 12h or 3d.`,
		Example: `  brim history
  brim history --range 7d
  brim history --range 1h --max-points 60
  brim history --range 30d --json`,
		Args: cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			rangeSpec = strings.ToLower(strings.TrimSpace(rangeSpec))
			if !isSupportedHistoryRange(rangeSpec) {
				return fmt.Errorf(cliText("unsupported range %q: use a duration such as %s"),
					rangeSpec, strings.Join(history.SupportedRanges(), ", "))
			}
			if maxPoints <= 0 {
				return fmt.Errorf(cliText("max points must be a positive integer, got %d"), maxPoints)
			}

			result, err := apiClient.GetHistory(rangeSpec, maxPoints)
			if err != nil {
				return explainUnsupported(err, cliText("battery history"))
			}
			if jsonOutput {
				return printHistoryJSON(cmd.OutOrStdout(), result)
			}
			printHistorySummary(cmd, result)
			return nil
		},
	}

	cmd.Flags().StringVar(&rangeSpec, "range", history.Range24h, "window to summarise, such as 1h, 24h or 7d")
	cmd.Flags().IntVar(&maxPoints, "max-points", history.DefaultMaxPoints, "maximum number of samples to return with --json")
	cmd.Flags().BoolVar(&jsonOutput, "json", false, "output the full history as JSON")

	return cmd
}

// historyRangePattern matches the "<positive integer><h|d>" form the daemon
// accepts, so a value like 12h works while obvious typos fail before the daemon
// is asked.
var historyRangePattern = regexp.MustCompile(`^[1-9][0-9]*[hd]$`)

// isSupportedHistoryRange rejects values the daemon cannot parse.
func isSupportedHistoryRange(spec string) bool {
	return historyRangePattern.MatchString(spec)
}

// printHistoryJSON writes the daemon's answer as indented JSON, re-encoded so
// the output does not depend on how the daemon formats its response.
func printHistoryJSON(w io.Writer, result *history.QueryResult) error {
	enc := json.NewEncoder(w)
	enc.SetIndent("", "  ")
	return enc.Encode(result)
}

func printHistorySummary(cmd *cobra.Command, result *history.QueryResult) {
	cmd.Printf(cliText("Battery history (%s):\n"), result.Range)
	if result.From > 0 && result.To > 0 {
		cmd.Printf(cliText("  Window: %s to %s\n"),
			formatHistoryTime(result.From),
			formatHistoryTime(result.To),
		)
	}

	summary := result.Summary
	if summary.Count == 0 {
		cmd.Println(cliText("  No samples recorded in this window."))
		return
	}

	cmd.Printf(cliText("  Samples: %s over %s\n"),
		bold("%d", summary.Count),
		formatHistorySpan(result),
	)
	cmd.Printf(cliText("  Charge: %d%% to %d%%\n"), summary.MinCharge, summary.MaxCharge)
	if summary.AvgTempC > 0 || summary.MaxTempC > 0 {
		cmd.Printf(cliText("  Temperature: avg %.1f °C, max %.1f °C\n"), summary.AvgTempC, summary.MaxTempC)
	}
	cmd.Printf(cliText("  System power: avg %.1f W\n"), summary.AvgSystemPower)
	if summary.MaxACPower > 0 {
		cmd.Printf(cliText("  Adapter power: max %.1f W\n"), summary.MaxACPower)
	}
	if summary.LatestHealth > 0 {
		cmd.Printf(cliText("  Battery health: %d%%\n"), summary.LatestHealth)
	}
	if summary.LatestCycles > 0 {
		cmd.Printf(cliText("  Cycle count: %d\n"), summary.LatestCycles)
	}
	cmd.Printf(cliText("  Points returned: %d\n"), len(result.Samples))
}

func formatHistoryTime(unix int64) string {
	return time.Unix(unix, 0).Local().Format(time.DateTime)
}

// formatHistorySpan renders how long the queried window is, from the daemon's
// inclusive bounds, so a partial window is never mistaken for a full one.
func formatHistorySpan(result *history.QueryResult) string {
	if result.To <= result.From {
		return cliText("less than a second")
	}
	span := time.Duration(result.To-result.From) * time.Second
	if span%time.Hour == 0 {
		return strconv.Itoa(int(span.Hours())) + "h"
	}
	return span.Round(time.Minute).String()
}
