package gui

import (
	"errors"
	"fmt"
	"io"
	"log/slog"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	pkgerrors "github.com/pkg/errors"

	"github.com/charlie0129/batt/pkg/utils/daemon"
)

const battSymlinkLocation = "/usr/local/bin/batt"

func isDaemonInstalled() bool {
	_, err := os.Stat(daemon.PlistPath)
	if err != nil {
		if os.IsNotExist(err) {
			return false
		}
		slog.Warn(fmt.Sprintf("Failed to check if %s exists: %s", daemon.PlistPath, err))
		return false
	}
	return true
}

func escapeShellInAppleScript(in string) string {
	out := strings.Builder{}
	for _, r := range in {
		switch r {
		case '"':
			out.WriteString(`\"`)
		case '\\':
			out.WriteString(`\\`)
		case '\n':
			out.WriteString(`\n`)
		default:
			out.WriteRune(r)
		}
	}
	return out.String()
}

// uninstallDaemon removes the daemon and resets charging limits.
func uninstallDaemon(exe string) error {
	if !isDaemonInstalled() {
		return nil
	}
	return uninstallDaemonWith(exe, daemon.InstalledBinaryPath, runElevatedShell)
}

func uninstallDaemonWith(exe, installedBinary string, runElevated func(string) error) error {
	uninstall := func(binary string) error {
		return runElevated(fmt.Sprintf("set -e\n%s uninstall\n/bin/rm -f %s\n",
			shellQuote(binary), shellQuote(battSymlinkLocation)))
	}

	var err error
	if _, err = os.Stat(installedBinary); err == nil {
		err = uninstall(installedBinary)
	} else if errors.Is(err, os.ErrNotExist) {
		err = withStagedExecutable(exe, uninstall)
	}
	if err != nil {
		return fmt.Errorf("failed to uninstall batt daemon: %w", err)
	}
	return nil
}

// installDaemon installs or upgrades the daemon and links the installed binary.
func installDaemon(exe string) error {
	return installDaemonWith(exe, isDaemonInstalled(), runElevatedShell)
}

func installDaemonWith(exe string, replace bool, runElevated func(string) error) error {
	err := withStagedExecutable(exe, func(staged string) error {
		binary := shellQuote(staged)
		var script strings.Builder
		script.WriteString("set -e\n")
		if replace {
			fmt.Fprintf(&script, "%s uninstall --no-reset-charging\n", binary)
		}
		fmt.Fprintf(&script, "%s install --allow-non-root-access\n", binary)
		fmt.Fprintf(&script, "/bin/mkdir -p %s\n", shellQuote(filepath.Dir(battSymlinkLocation)))
		fmt.Fprintf(&script, "/bin/ln -sfn %s %s\n",
			shellQuote(daemon.InstalledBinaryPath), shellQuote(battSymlinkLocation))
		return runElevated(script.String())
	})
	if err != nil {
		return fmt.Errorf("failed to install batt daemon: %w", err)
	}
	return nil
}

func withStagedExecutable(exe string, run func(string) error) error {
	// Copy with the GUI's access permissions before asking for elevation.
	stageDir, err := os.MkdirTemp("", "batt-install-*")
	if err != nil {
		return fmt.Errorf("failed to create a staging directory: %w", err)
	}
	defer func() { _ = os.RemoveAll(stageDir) }()

	staged := filepath.Join(stageDir, "batt")
	if err := stageExecutable(exe, staged); err != nil {
		return fmt.Errorf("failed to stage the batt executable: %w", err)
	}
	return run(staged)
}

func stageExecutable(exe, staged string) error {
	source, err := os.Open(exe)
	if err != nil {
		return err
	}
	defer func() { _ = source.Close() }()

	file, err := os.OpenFile(staged, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	defer func() { _ = file.Close() }()

	if _, err := io.Copy(file, source); err != nil {
		return err
	}
	if err := file.Chmod(0755); err != nil {
		return err
	}
	return file.Close()
}

func shellQuote(arg string) string {
	return "'" + strings.ReplaceAll(arg, "'", `'"'"'`) + "'"
}

func runElevatedShell(script string) error {
	appleScript := fmt.Sprintf(`do shell script "%s" with administrator privileges`, escapeShellInAppleScript(script))
	output, err := exec.Command("/usr/bin/osascript", "-e", appleScript).CombinedOutput()
	if err != nil {
		if detail := strings.TrimSpace(string(output)); detail != "" {
			return fmt.Errorf("%w: %s", err, detail)
		}
		return err
	}
	return nil
}

func startAppAtBoot() error {
	if IsLoginItemRegistered() {
		slog.Info("Application is already registered to start at login")
		return nil
	}

	if err := RegisterLoginItem(); err != nil {
		return pkgerrors.Wrapf(err, "failed to register application to start at login")
	}
	slog.Info("Application registered to start at login")
	return nil
}
