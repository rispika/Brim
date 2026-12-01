package daemon

import (
	"errors"
	"fmt"
	"log/slog"
	"os"
	"syscall"
)

func Uninstall() error {
	return systemDaemon.uninstall()
}

func (d daemonInstallation) uninstall() error {
	slog.Info("stopping brim")
	if err := d.stop(); err != nil {
		return err
	}

	var errs []error
	for _, path := range []string{d.plistPath, d.binaryPath} {
		if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
			errs = append(errs, fmt.Errorf("failed to remove %s: %w", path, err))
		}
	}
	return errors.Join(errs...)
}

const launchctlServiceNotFound = 113

func (d daemonInstallation) stop() error {
	// Target the service directly so a missing plist does not prevent unloading it.
	output, err := d.launchctl("bootout", serviceTarget)
	if err == nil {
		return nil
	}
	var exit interface{ ExitCode() int }
	if errors.As(err, &exit) && (exit.ExitCode() == int(syscall.ESRCH) || exit.ExitCode() == launchctlServiceNotFound) {
		return nil // The service is already absent.
	}
	return launchctlError("bootout", serviceTarget, output, err)
}
