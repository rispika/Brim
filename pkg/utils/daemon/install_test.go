package daemon

import (
	"encoding/xml"
	"errors"
	"io"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"syscall"
	"testing"
)

type launchctlExitCode int

func (code launchctlExitCode) Error() string { return "launchctl exited unsuccessfully" }
func (code launchctlExitCode) ExitCode() int { return int(code) }

func testDaemon(t *testing.T) daemonInstallation {
	t.Helper()
	dir := t.TempDir()
	return daemonInstallation{
		binaryPath: filepath.Join(dir, "PrivilegedHelperTools", "cc.chlc.batt"),
		plistPath:  filepath.Join(dir, "LaunchDaemons", "cc.chlc.batt.plist"),
		chown: func(_ *os.File, uid, gid int) error {
			if uid != 0 || gid != 0 {
				t.Errorf("ownership = %d:%d, want 0:0", uid, gid)
			}
			return nil
		},
		launchctl: func(args ...string) ([]byte, error) {
			t.Fatalf("unexpected launchctl call: %v", args)
			return nil, nil
		},
	}
}

func writeTestFile(t *testing.T, path, content string, mode os.FileMode) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), mode); err != nil {
		t.Fatal(err)
	}
}

func assertMode(t *testing.T, path string, want os.FileMode) {
	t.Helper()
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if got := info.Mode().Perm(); got != want {
		t.Errorf("%s mode = %04o, want %04o", path, got, want)
	}
}

func TestInstallCopiesReadOnlyExecutable(t *testing.T) {
	d := testDaemon(t)
	var calls [][]string
	d.launchctl = func(args ...string) ([]byte, error) {
		calls = append(calls, args)
		if args[0] == "bootout" {
			return []byte("Boot-out failed: 3: No such process"), launchctlExitCode(syscall.ESRCH)
		}
		return nil, nil
	}
	sourceDir := filepath.Join(t.TempDir(), "Documents", "batt.app", "Contents", "MacOS")
	source := filepath.Join(sourceDir, "batt")
	writeTestFile(t, source, "test executable", 0444)
	if err := os.Chmod(sourceDir, 0555); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := os.Chmod(sourceDir, 0755); err != nil {
			t.Error(err)
		}
	})

	if err := d.install(source); err != nil {
		t.Fatal(err)
	}
	assertMode(t, source, 0444)
	assertMode(t, sourceDir, 0555)
	assertMode(t, d.binaryPath, 0755)
	assertMode(t, d.plistPath, 0644)
	installed, err := os.ReadFile(d.binaryPath)
	if err != nil || string(installed) != "test executable" {
		t.Fatalf("installed executable = %q, error = %v", installed, err)
	}

	plist, err := os.ReadFile(d.plistPath)
	if err != nil {
		t.Fatal(err)
	}
	var config struct {
		ProgramArguments []string `xml:"dict>array>string"`
	}
	if err := xml.Unmarshal(plist, &config); err != nil {
		t.Fatal(err)
	}
	if len(config.ProgramArguments) == 0 || config.ProgramArguments[0] != d.binaryPath {
		t.Errorf("ProgramArguments = %q, want first argument %q", config.ProgramArguments, d.binaryPath)
	}
	if want := [][]string{{"bootout", serviceTarget}, {"bootstrap", "system", d.plistPath}}; !reflect.DeepEqual(calls, want) {
		t.Errorf("launchctl calls = %v, want %v", calls, want)
	}
}

func TestReinstallReplacesExecutableAtomically(t *testing.T) {
	d := testDaemon(t)
	writeTestFile(t, d.binaryPath, "old executable", 0755)
	writeTestFile(t, d.plistPath, "old plist", 0644)
	source := filepath.Join(t.TempDir(), "batt")
	writeTestFile(t, source, "new executable", 0755)
	old, err := os.Open(d.binaryPath)
	if err != nil {
		t.Fatal(err)
	}
	defer old.Close()

	var calls [][]string
	d.launchctl = func(args ...string) ([]byte, error) {
		calls = append(calls, args)
		return nil, nil
	}

	if err := d.install(source); err != nil {
		t.Fatal(err)
	}
	previous, err := io.ReadAll(old)
	if err != nil || string(previous) != "old executable" {
		t.Fatalf("previous open executable = %q, error = %v", previous, err)
	}
	replacement, err := os.ReadFile(d.binaryPath)
	if err != nil || string(replacement) != "new executable" {
		t.Fatalf("replacement executable = %q, error = %v", replacement, err)
	}
	want := [][]string{{"bootout", serviceTarget}, {"bootstrap", "system", d.plistPath}}
	if !reflect.DeepEqual(calls, want) {
		t.Errorf("launchctl calls = %v, want %v", calls, want)
	}
}

func TestInstallFromLinkToInstalledExecutable(t *testing.T) {
	d := testDaemon(t)
	writeTestFile(t, d.binaryPath, "installed executable", 0755)
	link := filepath.Join(t.TempDir(), "batt")
	if err := os.Symlink(d.binaryPath, link); err != nil {
		t.Fatal(err)
	}
	before, err := os.Stat(d.binaryPath)
	if err != nil {
		t.Fatal(err)
	}

	d.chown = func(file *os.File, _, _ int) error {
		if filepath.Dir(file.Name()) == filepath.Dir(d.binaryPath) {
			t.Error("already installed executable was copied")
		}
		return nil
	}
	d.launchctl = func(...string) ([]byte, error) { return nil, nil }
	if err := d.install(link); err != nil {
		t.Fatal(err)
	}
	after, err := os.Stat(d.binaryPath)
	if err != nil || !os.SameFile(before, after) {
		t.Fatalf("installed executable was replaced, stat error = %v", err)
	}
}

func TestInstallCleansTemporaryFileOnFailure(t *testing.T) {
	d := testDaemon(t)
	writeTestFile(t, d.binaryPath, "old executable", 0755)
	source := filepath.Join(t.TempDir(), "batt")
	writeTestFile(t, source, "new executable", 0755)
	chownErr := errors.New("chown failed")
	d.chown = func(*os.File, int, int) error { return chownErr }

	if err := d.install(source); !errors.Is(err, chownErr) {
		t.Fatalf("install error = %v, want %v", err, chownErr)
	}
	entries, err := os.ReadDir(filepath.Dir(d.binaryPath))
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Name() != filepath.Base(d.binaryPath) {
		t.Fatalf("helper directory contains %v, want only the installed binary", entries)
	}
	installed, err := os.ReadFile(d.binaryPath)
	if err != nil || string(installed) != "old executable" {
		t.Fatalf("installed executable = %q, error = %v", installed, err)
	}
}

func TestInstallReportsLaunchctlOutput(t *testing.T) {
	d := testDaemon(t)
	source := filepath.Join(t.TempDir(), "batt")
	writeTestFile(t, source, "test executable", 0755)
	loadErr := errors.New("exit status 5")
	d.launchctl = func(args ...string) ([]byte, error) {
		if args[0] == "bootout" {
			return nil, nil
		}
		return []byte("Bootstrap failed: Input/output error\n"), loadErr
	}
	if err := d.install(source); !errors.Is(err, loadErr) || !strings.Contains(err.Error(), "Bootstrap failed: Input/output error") {
		t.Fatalf("install error = %v, want launchctl diagnostics", err)
	}
}
