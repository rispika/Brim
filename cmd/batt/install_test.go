//go:build !brew

package main

import (
	"errors"
	"path/filepath"
	"testing"

	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/powerui"
)

type fakeUninstallHardware struct {
	adapterEnabled bool
	chargeResets   int
	resetErr       error
	enableErr      error
}

func (*fakeUninstallHardware) IsChargingControlCapable() bool { return true }
func (h *fakeUninstallHardware) ResetChargeControl() error {
	h.chargeResets++
	return h.resetErr
}
func (*fakeUninstallHardware) IsAdapterControlCapable() bool { return true }
func (h *fakeUninstallHardware) EnableAdapter() error {
	if h.enableErr != nil {
		return h.enableErr
	}
	h.adapterEnabled = true
	return nil
}

func noSleepRecovery() error { return nil }

func TestUninstallNoResetStillRestoresAdapter(t *testing.T) {
	hardware := &fakeUninstallHardware{}
	if err := restoreUninstallState(hardware, false, noSleepRecovery); err != nil {
		t.Fatal(err)
	}
	if !hardware.adapterEnabled || hardware.chargeResets != 0 {
		t.Fatalf("no-reset must restore wall power without resetting charging: %+v", hardware)
	}

	hardware.enableErr = errors.New("SMC unavailable")
	if err := restoreUninstallState(hardware, false, noSleepRecovery); err == nil {
		t.Fatal("adapter failure must stop uninstall before sleep-state recovery")
	}
}

func TestUninstallRestoresAdapterEvenWhenChargeResetFails(t *testing.T) {
	hardware := &fakeUninstallHardware{resetErr: errors.New("charge keys gated")}
	if err := restoreUninstallState(hardware, true, noSleepRecovery); err == nil {
		t.Fatal("charge reset failure must be reported")
	}
	if !hardware.adapterEnabled {
		t.Fatal("restore wall power even when charge-limit reset fails")
	}
}

func TestUninstallRecoversSleepEvenWhenChargeResetFails(t *testing.T) {
	// Nothing restores SleepDisabled once the daemon is gone, and the README
	// tells users to delete /etc/batt* next. The recovery must not depend on
	// the charge-limit reset.
	hardware := &fakeUninstallHardware{resetErr: errors.New("charge keys gated")}
	recovered := 0

	err := restoreUninstallState(hardware, true, func() error {
		recovered++
		return nil
	})

	if err == nil {
		t.Fatal("charge reset failure must be reported")
	}
	if !hardware.adapterEnabled || recovered != 1 {
		t.Fatalf("wall power and sleep must both be restored: adapterEnabled=%v, recoveries=%d", hardware.adapterEnabled, recovered)
	}
}

func TestUninstallSkipsSleepRecoveryWhenAdapterCannotBeRestored(t *testing.T) {
	hardware := &fakeUninstallHardware{enableErr: errors.New("SMC unavailable")}
	recovered := 0

	err := restoreUninstallState(hardware, true, func() error {
		recovered++
		return nil
	})

	if err == nil {
		t.Fatal("adapter failure must be reported")
	}
	if recovered != 0 {
		t.Fatal("sleep must stay held while wall power is still cut")
	}
}

func TestUninstallReportsSleepRecoveryFailure(t *testing.T) {
	hardware := &fakeUninstallHardware{}

	err := restoreUninstallState(hardware, true, func() error { return errors.New("IOPM unavailable") })

	if err == nil {
		t.Fatal("sleep recovery failure must be reported")
	}
}

func TestInstallPreservesAccessUnlessExplicit(t *testing.T) {
	path := filepath.Join(t.TempDir(), "config.json")
	conf, err := config.NewFile(path)
	if err != nil {
		t.Fatal(err)
	}
	cmd := NewInstallCommand()
	if err := saveInstallAccess(cmd, conf, path, false); err != nil {
		t.Fatal(err)
	}
	conf.SetAllowNonRootAccess(true)
	if err := conf.Save(); err != nil {
		t.Fatal(err)
	}
	for _, explicit := range []bool{false, true} {
		if explicit {
			if err := cmd.Flags().Set("allow-non-root-access", "false"); err != nil {
				t.Fatal(err)
			}
		}
		if err := saveInstallAccess(cmd, conf, path, false); err != nil {
			t.Fatal(err)
		}
		loaded, err := config.NewFile(path)
		if err != nil || loaded.AllowNonRootAccess() == explicit {
			t.Fatalf("explicit=%t err=%v", explicit, err)
		}
	}
}

type uninstallNative struct {
	powerui.Controller
	disabled, cleared bool
}

func (*uninstallNative) Supported() bool                  { return true }
func (*uninstallNative) SupportsExactTargets() bool       { return true }
func (*uninstallNative) NoDrainLimit() (int, bool, error) { return 80, true, nil }
func (n *uninstallNative) DisableNoDrain() error          { n.cleared = true; return nil }
func (n *uninstallNative) Disable() error                 { n.disabled = true; return nil }

func TestUninstallReleasesNativePolicies(t *testing.T) {
	n := &uninstallNative{}
	if err := resetNativePolicy(n); err != nil || !n.cleared || !n.disabled {
		t.Fatalf("native=%+v err=%v", n, err)
	}
}
