// Package schedule implements a standalone, multi-rule cron automation
// scheduler. A Rule pairs a standard 5-field cron expression with an action
// (set a charge limit, top up, discharge, calibrate, ...). The package knows
// nothing about the daemon: callers wire the actual battery behaviour in
// through an Executor and observe scheduling through an optional OnEvent hook.
package schedule

import (
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/robfig/cron/v3"
)

// ActionType is the action a Rule performs when it fires.
type ActionType string

// Supported actions.
const (
	// ActionSetLimit sets the charge limit to TargetLimit (10..100).
	ActionSetLimit ActionType = "set_limit"
	// ActionTopUp lets the battery charge to full (native 100%).
	ActionTopUp ActionType = "top_up"
	// ActionDischarge discharges the battery, optionally down to TargetLimit
	// and/or for at most DurationMinutes.
	ActionDischarge ActionType = "discharge"
	// ActionRestoreLimit restores the user-configured default charge limit.
	ActionRestoreLimit ActionType = "restore_limit"
	// ActionCalibrate starts a battery calibration run.
	ActionCalibrate ActionType = "calibrate"
	// ActionLowPowerMode toggles low power mode to LowPowerEnabled.
	ActionLowPowerMode ActionType = "low_power_mode"
)

// Validation bounds.
const (
	// MinTargetLimit and MaxTargetLimit bound a charge limit managed by batt.
	MinTargetLimit = 10
	MaxTargetLimit = 100
	// MinDischargeLimit is the lowest limit a discharge action may target.
	MinDischargeLimit = 0
	// MaxDurationMinutes is the longest accepted Discharge duration (7 days).
	MaxDurationMinutes = 7 * 24 * 60
	// MaxIDLength and MaxNameLength bound the human/maintained identifiers.
	MaxIDLength   = 64
	MaxNameLength = 128
)

var (
	// ErrNotFound is returned by engine operations that address a rule id that
	// does not exist (currently Delete and SetEnabled).
	ErrNotFound = errors.New("schedule: rule not found")
	// ErrInvalidRule is the sentinel wrapped by every Validate failure. Use
	// errors.Is(err, ErrInvalidRule) to distinguish bad input from I/O errors.
	ErrInvalidRule = errors.New("schedule: invalid rule")
)

// Field names used in validation errors. Referencing them as constants keeps
// the messages and the tests in sync.
const (
	fieldID              = "id"
	fieldName            = "name"
	fieldCron            = "cron"
	fieldAction          = "action"
	fieldTargetLimit     = "targetLimit"
	fieldDurationMinutes = "durationMinutes"
	fieldLowPowerEnabled = "lowPowerEnabled"
)

// parser is the standard 5-field cron parser (minute hour day-of-month month
// day-of-week). Descriptors such as "@daily" and second fields are rejected on
// purpose so that a persisted rule means the same thing everywhere.
var parser = cron.NewParser(cron.Minute | cron.Hour | cron.Dom | cron.Month | cron.Dow)

// Rule is a single automation rule.
//
// ID is assigned by Engine.Upsert when empty. NextRunAt is never persisted as
// authoritative state: the engine computes it fresh whenever rules are listed.
// LastRunAt and LastError are runtime bookkeeping owned by the engine.
type Rule struct {
	ID              string     `json:"id"`
	Name            string     `json:"name"`
	Enabled         bool       `json:"enabled"`
	Cron            string     `json:"cron"` // standard 5-field cron: min hour dom month dow
	Action          ActionType `json:"action"`
	TargetLimit     *int       `json:"targetLimit,omitempty"`
	DurationMinutes *int       `json:"durationMinutes,omitempty"`
	LowPowerEnabled *bool      `json:"lowPowerEnabled,omitempty"`
	LastRunAt       *time.Time `json:"lastRunAt,omitempty"`
	LastError       string     `json:"lastError,omitempty"`
	NextRunAt       *time.Time `json:"nextRunAt,omitempty"` // computed dynamically when listing
}

// Normalized returns a copy of the rule with surrounding whitespace removed
// from the identifying fields. It never assigns an ID.
func (r Rule) Normalized() Rule {
	r.ID = strings.TrimSpace(r.ID)
	r.Name = strings.TrimSpace(r.Name)
	r.Cron = strings.TrimSpace(r.Cron)
	return r
}

// clone deep-copies the pointer fields so callers outside the package cannot
// mutate engine-owned state through a returned Rule.
func (r Rule) clone() Rule {
	c := r
	c.TargetLimit = clonePtr(r.TargetLimit)
	c.DurationMinutes = clonePtr(r.DurationMinutes)
	c.LowPowerEnabled = clonePtr(r.LowPowerEnabled)
	c.LastRunAt = clonePtr(r.LastRunAt)
	c.NextRunAt = clonePtr(r.NextRunAt)
	return c
}

func clonePtr[T any](p *T) *T {
	if p == nil {
		return nil
	}
	v := *p
	return &v
}

// Validate reports whether the rule is well formed. It validates the ID shape
// (when set; an empty ID is assigned by Engine.Upsert), the name, the cron
// expression and every action-specific parameter. All failures wrap
// ErrInvalidRule.
func (r Rule) Validate() error {
	if err := r.validateID(); err != nil {
		return err
	}
	if err := r.validateName(); err != nil {
		return err
	}
	if err := r.validateCron(); err != nil {
		return err
	}
	return r.validateAction()
}

func (r Rule) validateID() error {
	if r.ID == "" {
		// Blank ids are legal on input; the engine generates one.
		return nil
	}
	if len(r.ID) > MaxIDLength {
		return invalidField(fieldID, "must be at most %d characters", MaxIDLength)
	}
	if strings.TrimSpace(r.ID) != r.ID {
		return invalidField(fieldID, "must not have leading or trailing whitespace")
	}
	for _, c := range r.ID {
		switch {
		case c >= 'a' && c <= 'z',
			c >= 'A' && c <= 'Z',
			c >= '0' && c <= '9',
			c == '-', c == '_', c == '.':
		default:
			return invalidField(fieldID, "contains an unsupported character %q (allowed: letters, digits, '-', '_', '.')", c)
		}
	}
	return nil
}

func (r Rule) validateName() error {
	if r.Name == "" {
		return invalidField(fieldName, "is required")
	}
	if len(r.Name) > MaxNameLength {
		return invalidField(fieldName, "must be at most %d characters", MaxNameLength)
	}
	if strings.TrimSpace(r.Name) != r.Name {
		return invalidField(fieldName, "must not have leading or trailing whitespace")
	}
	return nil
}

func (r Rule) validateCron() error {
	if r.Cron == "" {
		return invalidField(fieldCron, "is required")
	}
	if strings.TrimSpace(r.Cron) != r.Cron {
		return invalidField(fieldCron, "must not have leading or trailing whitespace")
	}
	if _, err := parser.Parse(r.Cron); err != nil {
		return invalidField(fieldCron, "must be a valid 5-field cron expression (min hour dom month dow): %v", err)
	}
	return nil
}

func (r Rule) validateAction() error {
	switch r.Action {
	case ActionSetLimit:
		if r.TargetLimit == nil {
			return invalidField(fieldTargetLimit, "is required for action %q", r.Action)
		}
		if *r.TargetLimit < MinTargetLimit || *r.TargetLimit > MaxTargetLimit {
			return invalidField(fieldTargetLimit, "must be between %d and %d for action %q, got %d",
				MinTargetLimit, MaxTargetLimit, r.Action, *r.TargetLimit)
		}
	case ActionDischarge:
		if r.TargetLimit != nil && (*r.TargetLimit < MinDischargeLimit || *r.TargetLimit > MaxTargetLimit) {
			return invalidField(fieldTargetLimit, "must be between %d and %d for action %q, got %d",
				MinDischargeLimit, MaxTargetLimit, r.Action, *r.TargetLimit)
		}
	case ActionLowPowerMode:
		if r.LowPowerEnabled == nil {
			return invalidField(fieldLowPowerEnabled, "is required for action %q", r.Action)
		}
	case ActionTopUp, ActionRestoreLimit, ActionCalibrate:
		// No action-specific parameters.
	case "":
		return invalidField(fieldAction, "is required")
	default:
		return invalidField(fieldAction, "must be one of %s, got %q", actionList(), r.Action)
	}

	if r.DurationMinutes != nil {
		if r.Action != ActionDischarge {
			return invalidField(fieldDurationMinutes, "is not supported by action %q", r.Action)
		}
		if *r.DurationMinutes <= 0 {
			return invalidField(fieldDurationMinutes, "must be positive when set, got %d", *r.DurationMinutes)
		}
		if *r.DurationMinutes > MaxDurationMinutes {
			return invalidField(fieldDurationMinutes, "must be at most %d minutes, got %d", MaxDurationMinutes, *r.DurationMinutes)
		}
	}

	if r.TargetLimit != nil && r.Action != ActionSetLimit && r.Action != ActionDischarge {
		return invalidField(fieldTargetLimit, "is not supported by action %q", r.Action)
	}

	if r.LowPowerEnabled != nil && r.Action != ActionLowPowerMode {
		return invalidField(fieldLowPowerEnabled, "is not supported by action %q", r.Action)
	}

	return nil
}

// schedule parses the rule's cron expression.
func (r Rule) schedule() (cron.Schedule, error) {
	return parser.Parse(r.Cron)
}

func actionList() string {
	return fmt.Sprintf("%q, %q, %q, %q, %q, %q",
		ActionSetLimit, ActionTopUp, ActionDischarge,
		ActionRestoreLimit, ActionCalibrate, ActionLowPowerMode)
}

func invalidField(field, format string, args ...any) error {
	return fmt.Errorf("%w: %s %s", ErrInvalidRule, field, fmt.Sprintf(format, args...))
}
