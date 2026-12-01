package daemon

import (
	"errors"
	"os"
	"reflect"
	"strings"
	"syscall"
	"testing"
)

func TestUninstallRemovesPresentFiles(t *testing.T) {
	for _, tc := range []struct {
		name           string
		plist          bool
		binary         bool
		bootoutExit    int
		bootoutMessage string
	}{
		{name: "both present", plist: true, binary: true},
		{name: "helper missing", plist: true},
		{name: "plist missing (ESRCH)", binary: true, bootoutExit: int(syscall.ESRCH), bootoutMessage: "Boot-out failed: 3: No such process"},
		{name: "both missing (113)", bootoutExit: launchctlServiceNotFound, bootoutMessage: "Boot-out failed: 113: Could not find specified service"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			d := testDaemon(t)
			if tc.plist {
				writeTestFile(t, d.plistPath, "test plist", 0644)
			}
			if tc.binary {
				writeTestFile(t, d.binaryPath, "test executable", 0755)
			}
			var calls [][]string
			d.launchctl = func(args ...string) ([]byte, error) {
				calls = append(calls, args)
				if tc.bootoutExit != 0 {
					return []byte(tc.bootoutMessage), launchctlExitCode(tc.bootoutExit)
				}
				return nil, nil
			}

			if err := d.uninstall(); err != nil {
				t.Fatal(err)
			}
			for _, path := range []string{d.plistPath, d.binaryPath} {
				if _, err := os.Stat(path); !errors.Is(err, os.ErrNotExist) {
					t.Errorf("%s should be absent, stat error = %v", path, err)
				}
			}
			want := [][]string{{"bootout", serviceTarget}}
			if !reflect.DeepEqual(calls, want) {
				t.Errorf("launchctl calls = %v, want %v", calls, want)
			}
		})
	}
}

func TestUninstallReportsLaunchctlOutput(t *testing.T) {
	d := testDaemon(t)
	writeTestFile(t, d.plistPath, "test plist", 0644)
	writeTestFile(t, d.binaryPath, "test executable", 0755)
	unloadErr := errors.New("exit status 5")
	d.launchctl = func(...string) ([]byte, error) {
		return []byte("Boot-out failed: Input/output error\n"), unloadErr
	}

	err := d.uninstall()
	if !errors.Is(err, unloadErr) || !strings.Contains(err.Error(), "Boot-out failed: Input/output error") {
		t.Fatalf("uninstall error = %v, want launchctl diagnostics", err)
	}
	for _, path := range []string{d.plistPath, d.binaryPath} {
		if _, err := os.Stat(path); err != nil {
			t.Errorf("%s should be retained after unload fails: %v", path, err)
		}
	}
}
