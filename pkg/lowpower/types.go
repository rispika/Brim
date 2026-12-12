// Package lowpower controls macOS Low Power Mode.
//
// pmset(8) exposes the setting under two names. macOS 12 through 14 call it
// lowpowermode, a plain on/off switch. macOS 15 and later replaced it with the
// three-state powermode: 0 is Automatic, 1 is Low Power and 2 is High Power.
// The controllers in this package detect which one the running macOS uses, so
// callers can ask for "Low Power Mode" without knowing the macOS version.
//
// Changing a power setting needs root; the daemon runs as root, the CLI does
// not.
package lowpower

import (
	"errors"
	"fmt"
	"strings"
)

// Scope selects the power source a Low Power Mode change applies to. It maps
// to pmset's -a, -b and -c flags.
type Scope string

const (
	// ScopeAll applies the change to every power source (pmset -a).
	ScopeAll Scope = "all"
	// ScopeBattery applies the change on battery power only (pmset -b).
	ScopeBattery Scope = "battery"
	// ScopeAC applies the change on AC power only (pmset -c).
	ScopeAC Scope = "ac"
)

// ErrInvalidScope reports a Scope that is not one of ScopeAll, ScopeBattery or
// ScopeAC.
var ErrInvalidScope = errors.New("invalid Low Power Mode scope")

// ParseScope turns a user-supplied scope name into a Scope. It accepts the
// values used in configuration and telemetry, in any letter case.
func ParseScope(value string) (Scope, error) {
	scope := Scope(strings.ToLower(strings.TrimSpace(value)))
	switch scope {
	case ScopeAll, ScopeBattery, ScopeAC:
		return scope, nil
	default:
		return "", fmt.Errorf("%w: %q", ErrInvalidScope, value)
	}
}

// PowerMode is the power profile selected in macOS.
type PowerMode string

const (
	ModeAutomatic PowerMode = "automatic"
	ModeLow       PowerMode = "low"
	ModeHigh      PowerMode = "high"
)

var (
	ErrInvalidPowerMode     = errors.New("invalid power mode")
	ErrHighPowerUnsupported = errors.New("this Mac does not support High Power Mode")
)

// ParsePowerMode parses a power profile name, ignoring case and whitespace.
func ParsePowerMode(value string) (PowerMode, error) {
	mode := PowerMode(strings.ToLower(strings.TrimSpace(value)))
	switch mode {
	case ModeAutomatic, ModeLow, ModeHigh:
		return mode, nil
	default:
		return "", fmt.Errorf("%w: %q", ErrInvalidPowerMode, value)
	}
}

// Status is the Low Power Mode state macOS reports.
type Status struct {
	// Supported is false on a Mac whose pmset has neither backend setting.
	// A machine that does not offer Low Power Mode is not an error.
	Supported bool `json:"supported"`
	// BackendKey is the pmset setting that holds the state on this macOS:
	// "powermode" on macOS 15 and later, "lowpowermode" before that. It is
	// empty when Supported is false.
	BackendKey string `json:"backendKey,omitempty"`
	// BatteryActive is the setting stored for battery power, whether or not
	// the Mac is on battery right now.
	BatteryActive bool `json:"batteryActive"`
	// ACActive is the setting stored for AC power.
	ACActive bool `json:"acActive"`
	// Active is the state in effect right now, from `pmset -g`. It falls back
	// to BatteryActive || ACActive when that reading is unavailable.
	Active            bool      `json:"active"`
	SupportsHighPower bool      `json:"supportsHighPower"`
	CurrentMode       PowerMode `json:"currentMode,omitempty"`
	BatteryMode       PowerMode `json:"batteryMode,omitempty"`
	ACMode            PowerMode `json:"acMode,omitempty"`
}

// activeFor reports the stored state for one scope. ScopeAll asks for the
// state in effect right now, because a change to every power source is visible
// there first.
func (s Status) activeFor(scope Scope) bool {
	switch scope {
	case ScopeBattery:
		return s.BatteryActive
	case ScopeAC:
		return s.ACActive
	default:
		return s.Active
	}
}

// LowPowerController reads and changes macOS Low Power Mode.
//
//nolint:revive // Public interface retained for clients. Controller is the concrete implementation.
type LowPowerController interface {
	// Status reports the Low Power Mode state. A Mac without Low Power Mode
	// reports Supported false and no error.
	Status() (Status, error)
	// Set turns Low Power Mode on or off for one scope. Enabling selects Low
	// Power, not High Power, on macOS 15 and later; disabling returns to
	// Automatic.
	Set(scope Scope, enabled bool) error
}

// PowerModeController supports explicit selection of all available macOS profiles.
type PowerModeController interface {
	LowPowerController
	SetMode(scope Scope, mode PowerMode) error
}
