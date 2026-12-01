package gui

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/charlie0129/batt/pkg/utils/daemon"
)

func fakeAppExecutable(t *testing.T) string {
	t.Helper()
	dir := filepath.Join(t.TempDir(), "Documents", "batt.app", "Contents", "MacOS")
	if err := os.MkdirAll(dir, 0755); err != nil {
		t.Fatal(err)
	}
	exe := filepath.Join(dir, "batt")
	if err := os.WriteFile(exe, []byte("app executable"), 0555); err != nil {
		t.Fatal(err)
	}
	return exe
}

func checkStagedExecutable(t *testing.T, tempDir string) string {
	t.Helper()
	matches, err := filepath.Glob(filepath.Join(tempDir, "batt-install-*", "batt"))
	if err != nil || len(matches) != 1 {
		t.Fatalf("staged executables = %v, error = %v", matches, err)
	}
	staged := matches[0]
	data, err := os.ReadFile(staged)
	if err != nil || string(data) != "app executable" {
		t.Fatalf("staged executable = %q, error = %v", data, err)
	}
	for path, mode := range map[string]os.FileMode{staged: 0755, filepath.Dir(staged): 0700} {
		info, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		if got := info.Mode().Perm(); got != mode {
			t.Errorf("%s mode = %04o, want %04o", path, got, mode)
		}
	}
	return staged
}

func assertStagingCleanedUp(t *testing.T, tempDir string) {
	t.Helper()
	entries, err := os.ReadDir(tempDir)
	if err != nil || len(entries) != 0 {
		t.Errorf("staging directory contents = %v, error = %v, want empty", entries, err)
	}
}

func TestInstallDaemonStagesExecutable(t *testing.T) {
	elevationErr := errors.New("administrator authentication canceled")
	for _, tc := range []struct {
		name    string
		replace bool
		runErr  error
	}{
		{name: "new installation"},
		{name: "upgrade with elevation failure", replace: true, runErr: elevationErr},
	} {
		t.Run(tc.name, func(t *testing.T) {
			exe := fakeAppExecutable(t)
			tempDir := t.TempDir()
			t.Setenv("TMPDIR", tempDir)
			called := false
			err := installDaemonWith(exe, tc.replace, func(script string) error {
				called = true
				staged := checkStagedExecutable(t, tempDir)
				want := "set -e\n"
				if tc.replace {
					want += fmt.Sprintf("'%s' uninstall --no-reset-charging\n", staged)
				}
				want += fmt.Sprintf("'%s' install --allow-non-root-access\n", staged)
				want += "/bin/mkdir -p '/usr/local/bin'\n"
				want += "/bin/ln -sfn '/Library/PrivilegedHelperTools/cc.chlc.batt' '/usr/local/bin/batt'\n"
				if script != want || strings.Contains(script, exe) {
					t.Errorf("install script = %q, want %q", script, want)
				}
				return tc.runErr
			})
			if !called || !errors.Is(err, tc.runErr) {
				t.Errorf("elevated runner called = %v, error = %v, want %v", called, err, tc.runErr)
			}
			assertStagingCleanedUp(t, tempDir)
		})
	}
}

func TestUninstallDaemonChoosesAccessibleExecutable(t *testing.T) {
	for _, installed := range []bool{true, false} {
		name := "legacy installation"
		if installed {
			name = "installed helper"
		}
		t.Run(name, func(t *testing.T) {
			exe := fakeAppExecutable(t)
			tempDir := t.TempDir()
			t.Setenv("TMPDIR", tempDir)
			helper := filepath.Join(t.TempDir(), filepath.Base(daemon.InstalledBinaryPath))
			if installed {
				if err := os.WriteFile(helper, []byte("installed executable"), 0755); err != nil {
					t.Fatal(err)
				}
			}
			called := false
			err := uninstallDaemonWith(exe, helper, func(script string) error {
				called = true
				wantBinary := helper
				if installed {
					assertStagingCleanedUp(t, tempDir)
				} else {
					wantBinary = checkStagedExecutable(t, tempDir)
				}
				want := fmt.Sprintf("set -e\n'%s' uninstall\n/bin/rm -f '/usr/local/bin/batt'\n", wantBinary)
				if script != want || strings.Contains(script, exe) {
					t.Errorf("uninstall script = %q, want %q", script, want)
				}
				return nil
			})
			if err != nil || !called {
				t.Errorf("elevated runner called = %v, error = %v", called, err)
			}
			assertStagingCleanedUp(t, tempDir)
		})
	}
}

func TestStagingCleansUpWhenSourceCannotOpen(t *testing.T) {
	tempDir := t.TempDir()
	t.Setenv("TMPDIR", tempDir)
	err := withStagedExecutable(filepath.Join(t.TempDir(), "missing"), func(string) error {
		t.Fatal("attempted to run a missing executable")
		return nil
	})
	if !errors.Is(err, os.ErrNotExist) {
		t.Errorf("staging error = %v, want missing executable", err)
	}
	assertStagingCleanedUp(t, tempDir)
}

func TestShellQuotePreservesLiteralPath(t *testing.T) {
	path := `/tmp/it's a "path" with $HOME and $(printf modified)/batt`
	out, err := exec.Command("/bin/sh", "-c", "printf %s "+shellQuote(path)).CombinedOutput()
	if err != nil || string(out) != path {
		t.Errorf("shell argument = %q, error = %v, want %q", out, err, path)
	}
}
