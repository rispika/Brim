package main

import (
	"encoding/json"
	"fmt"
	"strconv"
	"time"

	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/client"
)

func newReadyCommand() *cobra.Command {
	return &cobra.Command{Use: "ready-by [HH:MM [85|90|95|100] | cancel]", Short: "Schedule a top-up by local time or show the countdown", GroupID: gBasic, Args: cobra.MaximumNArgs(2), RunE: func(cmd *cobra.Command, args []string) error {
		if len(args) > 0 {
			body := map[string]any{"Action": "cancel"}
			if args[0] != "cancel" || len(args) != 1 {
				clock, err := time.Parse("15:04", args[0])
				if err != nil {
					return fmt.Errorf("%s", cliText("Use HH:MM in local time"))
				}
				target := 100
				if len(args) > 1 {
					target, err = strconv.Atoi(args[1])
				}
				if err != nil || target < 85 || target > 100 || target%5 != 0 {
					return fmt.Errorf("%s", cliText("Choose 85, 90, 95 or 100"))
				}
				now := time.Now()
				deadline := time.Date(now.Year(), now.Month(), now.Day(), clock.Hour(), clock.Minute(), 0, 0, now.Location())
				if !deadline.After(now) {
					deadline = deadline.AddDate(0, 0, 1)
				}
				body = map[string]any{"Action": "ready", "Deadline": deadline.Unix(), "Target": target}
			}
			data, err := json.Marshal(body)
			if err != nil {
				return err
			}
			if _, err = apiClient.Send("PUT", "/smart", string(data)); err != nil {
				return err
			}
		}
		response, err := apiClient.GetTelemetry(false, false)
		if err != nil {
			return err
		}
		if response.State == nil || response.State.Smart == nil {
			return client.ErrNotFound
		}
		if response.State.Smart.Plan == nil {
			cmd.Println(cliText("No pending Ready By plan"))
		} else {
			printPlan(cmd, response.State.Smart)
		}
		return nil
	}}
}

func printPlan(cmd *cobra.Command, smart *client.SmartSummary) {
	plan := smart.Plan
	if plan != nil {
		cmd.Printf(cliText("%d%% by %s · starts in %s\n"), plan.Target, time.Unix(plan.Deadline, 0).Format("Mon 15:04"), max(0, time.Until(time.Unix(plan.Start, 0))).Round(time.Second))
	}
}

func printSmartStatus(cmd *cobra.Command, smart *client.SmartSummary) {
	if smart.Paused {
		cmd.Println(cliText("Profiles paused"))
	} else if smart.Active != "" {
		cmd.Printf(cliText("Power profile: %s\n"), smart.Active)
	}
	if smart.Deficit {
		cmd.Printf(cliText("Adapter %.1f W < load %.1f W. Battery is discharging.\n"), smart.Input, smart.Load)
	}
	if smart.Bottleneck {
		cmd.Println(cliText("Check the 5 A e-marked cable or dock port."))
	}
	printPlan(cmd, smart)
}
