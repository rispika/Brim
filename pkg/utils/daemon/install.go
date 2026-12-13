package daemon

import (
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/charlie0129/batt/hack"
)

const (
	daemonLabel         = "dev.brim.daemon"
	serviceTarget       = "system/" + daemonLabel
	InstalledBinaryPath = "/Library/PrivilegedHelperTools/" + daemonLabel
	PlistPath           = "/Library/LaunchDaemons/" + daemonLabel + ".plist"
	// tempFilePrefix keeps partially written files out of the way until they
	// are atomically renamed into place.
	tempFilePrefix = ".brim-*"
)

type daemonInstallation struct {
	binaryPath string
	plistPath  string
	chown      func(*os.File, int, int) error
	launchctl  func(...string) ([]byte, error)
}

var systemDaemon = daemonInstallation{
	binaryPath: InstalledBinaryPath,
	plistPath:  PlistPath,
	chown:      (*os.File).Chown,
	launchctl: func(args ...string) ([]byte, error) {
		return exec.Command("/bin/launchctl", args...).CombinedOutput()
	},
}

func Install() error {
	exePath, err := os.Executable()
	if err != nil {
		return fmt.Errorf("failed to get the path to the current executable: %w", err)
	}
	return systemDaemon.install(exePath)
}

func (d daemonInstallation) install(exePath string) error {
	if err := d.installBinary(exePath); err != nil {
		return err
	}

	plistDir := filepath.Dir(d.plistPath)
	if err := os.MkdirAll(plistDir, 0755); err != nil {
		return fmt.Errorf("failed to create %s: %w", plistDir, err)
	}

	var escapedPath strings.Builder
	_ = xml.EscapeText(&escapedPath, []byte(d.binaryPath))
	plist := strings.Replace(hack.LaunchDaemonPlistTemplate, "/path/to/brim", escapedPath.String(), 1)
	if err := d.writeFile(d.plistPath, strings.NewReader(plist), 0644); err != nil {
		return err
	}

	if err := d.stop(); err != nil {
		return err
	}

	// Legacy launchctl load/unload can report failures with a zero exit status.
	slog.Info("starting brim", "binary", d.binaryPath)
	for attempt := 0; ; attempt++ {
		output, err := d.launchctl("bootstrap", "system", d.plistPath)
		if err == nil {
			return nil
		}
		var exit interface{ ExitCode() int }
		if attempt >= 5 || !errors.As(err, &exit) || (exit.ExitCode() != 5 && exit.ExitCode() != 37) {
			return launchctlError("bootstrap", d.plistPath, output, err)
		}
		// bootout can return while the old daemon is still shutting down.
		time.Sleep(time.Duration(300+50*attempt) * time.Millisecond)
	}
}

func (d daemonInstallation) installBinary(exePath string) error {
	exePath, err := filepath.Abs(exePath)
	if err != nil {
		return fmt.Errorf("failed to get the absolute path to the current executable: %w", err)
	}
	resolvedExe, err := filepath.EvalSymlinks(exePath)
	if err != nil {
		return fmt.Errorf("failed to resolve the current executable: %w", err)
	}

	binaryDir := filepath.Dir(d.binaryPath)
	if err := os.MkdirAll(binaryDir, 0755); err != nil {
		return fmt.Errorf("failed to create %s: %w", binaryDir, err)
	}
	resolvedDir, err := filepath.EvalSymlinks(binaryDir)
	if err != nil {
		return fmt.Errorf("failed to resolve %s: %w", binaryDir, err)
	}
	if resolvedExe == filepath.Join(resolvedDir, filepath.Base(d.binaryPath)) {
		return nil
	}

	source, err := os.Open(resolvedExe)
	if err != nil {
		return fmt.Errorf("failed to open the current executable: %w", err)
	}
	defer func() { _ = source.Close() }()

	return d.writeFile(d.binaryPath, source, 0755)
}

func (d daemonInstallation) writeFile(path string, source io.Reader, mode os.FileMode) error {
	temp, err := os.CreateTemp(filepath.Dir(path), tempFilePrefix)
	if err != nil {
		return fmt.Errorf("failed to create temporary file for %s: %w", path, err)
	}
	defer func() { _ = os.Remove(temp.Name()) }()
	defer func() { _ = temp.Close() }()

	if _, err := io.Copy(temp, source); err != nil {
		return fmt.Errorf("failed to write %s: %w", path, err)
	}
	if err := d.chown(temp, 0, 0); err != nil {
		return fmt.Errorf("failed to chown %s: %w", path, err)
	}
	if err := temp.Chmod(mode); err != nil {
		return fmt.Errorf("failed to chmod %s: %w", path, err)
	}
	if err := temp.Sync(); err != nil {
		return fmt.Errorf("failed to sync %s: %w", path, err)
	}
	if err := temp.Close(); err != nil {
		return fmt.Errorf("failed to close %s: %w", path, err)
	}
	if err := os.Rename(temp.Name(), path); err != nil {
		return fmt.Errorf("failed to replace %s: %w", path, err)
	}
	return nil
}

func launchctlError(action, path string, output []byte, err error) error {
	if detail := strings.TrimSpace(string(output)); detail != "" {
		return fmt.Errorf("failed to %s %s: %w: %s", action, path, err, detail)
	}
	return fmt.Errorf("failed to %s %s: %w", action, path, err)
}
