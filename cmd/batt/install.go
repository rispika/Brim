//go:build !brew

package main

import (
	"errors"
	"fmt"
	"log/slog"
	"os"
	"path/filepath"

	pkgerrors "github.com/pkg/errors"
	"github.com/spf13/cobra"

	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/daemon"
	"github.com/charlie0129/batt/pkg/smc"
	daemonutils "github.com/charlie0129/batt/pkg/utils/daemon"
)

func init() {
	// Only non-homebrew version has install and uninstall commands.
	commandGroups = append(commandGroups, gInstallation)
}

// NewInstallCommand .
func NewInstallCommand() *cobra.Command {
	allowNonRootAccess := false

	cmd := &cobra.Command{
		Use:     "install",
		Short:   "Install brim (system-wide)",
		GroupID: gInstallation,
		Long: `Install brim daemon to launchd (system-wide).

This makes brim run in the background and automatically start on boot. You must run this command as root.

By default, only root user is allowed to access the brim daemon for security reasons. As a result, you will need to run brim client as root to control battery charging, e.g. setting charge limit. If you want to allow non-root users, i.e., you, to access the daemon, you can use the --allow-non-root-access flag, so you don't have to use sudo every time.`,
		RunE: func(cmd *cobra.Command, _ []string) error {
			conf, err := config.NewFile(configPath)
			if err != nil {
				return err
			}

			conf.SetAllowNonRootAccess(allowNonRootAccess)
			if allowNonRootAccess {
				slog.Info(cliText("non-root users are allowed to access the brim daemon."))
			} else {
				slog.Info(cliText("only root user is allowed to access the brim daemon."))
			}

			if os.Geteuid() != 0 {
				return fmt.Errorf("%s", cliText("failed to install daemon: root privileges are required"))
			}

			// Persist allowNonRootAccess before bootstrapping launchd so the
			// newly started daemon immediately creates the socket with the
			// requested permissions instead of racing against the config write.
			if err = conf.Save(); err != nil {
				return pkgerrors.Wrap(err, cliText("failed to save config"))
			}

			err = daemonutils.Install()
			if err != nil {
				return fmt.Errorf(cliText("failed to install daemon: %w"), err)
			}

			slog.Info(cliText("installation succeeded"))

			cmd.Printf(cliText("Installed daemon binary: %s. launchd will use this binary at startup.\n"), daemonutils.InstalledBinaryPath)

			return nil
		},
	}

	cmd.Flags().BoolVar(&allowNonRootAccess, "allow-non-root-access", false, "Allow non-root users to access brim daemon.")

	return cmd
}

type uninstallHardware interface {
	IsChargingControlCapable() bool
	ResetChargeControl() error
	IsAdapterControlCapable() bool
	EnableAdapter() error
}

// restoreUninstallState puts the Mac back into its normal state once the daemon
// is gone: wall power first, then the system sleep setting. Nothing restores the
// sleep setting after this command, so a failed charge-limit reset must not skip
// it. Every failure is reported after all steps ran. An adapter that stays cut
// is the exception: sleep stays held then, because the Mac still runs on battery.
func restoreUninstallState(hardware uninstallHardware, resetCharging bool, recoverSleep func() error) error {
	var resetErr error
	if resetCharging && hardware.IsChargingControlCapable() {
		slog.Info(cliText("resetting charge limits"))
		resetErr = hardware.ResetChargeControl()
	}
	if hardware.IsAdapterControlCapable() {
		if err := hardware.EnableAdapter(); err != nil {
			return fmt.Errorf(cliText("failed to enable adapter (charge-limit reset: %v): %w"), resetErr, err)
		}
	}

	var errs []error
	if resetErr != nil {
		errs = append(errs, fmt.Errorf(cliText("failed to reset charge control: %w"), resetErr))
	}
	if err := recoverSleep(); err != nil {
		errs = append(errs, fmt.Errorf(cliText("failed to restore system sleep setting: %w"), err))
	}
	return errors.Join(errs...)
}

// NewUninstallCommand .
func NewUninstallCommand() *cobra.Command {
	noResetCharging := false

	cmd := &cobra.Command{
		Use:     "uninstall",
		Short:   "Uninstall brim (system-wide)",
		GroupID: gInstallation,
		Long: `Uninstall brim daemon from launchd (system-wide).

This stops brim and removes it from launchd.

You must run this command as root.`,
		RunE: func(cmd *cobra.Command, _ []string) error {
			err := daemonutils.Uninstall()
			if err != nil {
				// check if current user is root
				if os.Geteuid() != 0 {
					slog.Error(cliText("you must run this command as root"))
				}
				return fmt.Errorf(cliText("failed to uninstall daemon: %v"), err)
			}

			// Wall power must be restored before recovering SleepDisabled, even
			// when --no-reset-charging skips the charge-limit reset.
			smcC := smc.New()
			if err := smcC.Open(); err != nil {
				return fmt.Errorf(cliText("failed to open SMC: %w"), err)
			}
			defer func() { _ = smcC.Close() }()

			// The daemon owns this file name (pkg/daemon writes batt.sleep.json
			// next to the config file), so it must not be rebranded here.
			sleepStatePath := filepath.Join("/etc", "batt.sleep.json")
			if configPath != "" {
				sleepStatePath = filepath.Join(filepath.Dir(configPath), "batt.sleep.json")
			}
			err = restoreUninstallState(smcC, !noResetCharging, func() error {
				return daemon.RecoverSleepDisabled(sleepStatePath)
			})
			if err != nil {
				return err
			}

			fmt.Println(cliText("successfully uninstalled"))

			cmd.Printf(cliText("Your config is kept in %s, in case you want to use `brim' again. If you want a complete uninstall, you can remove both config file and brim itself manually.\n"), configPath)

			return nil
		},
	}

	cmd.Flags().BoolVar(&noResetCharging, "no-reset-charging", false, "Do not reset charging limits after uninstalling. This is useful if you want to keep the current charging limits for future use.")

	return cmd
}
