package events

import "encoding/json"

// Event name constants
const (
	CalibrationPhase  = "calibration.phase"
	CalibrationAction = "calibration.action"
	ChargeOnceAction  = "charge-once.action"
	// StateChanged announces that the daemon's state or configuration changed,
	// so a client can refresh instead of polling.
	StateChanged = "state.changed"
)

// Event is a generic SSE event from daemon.
type Event struct {
	Name string          // SSE event name
	Data json.RawMessage // Raw JSON payload
}

// CalibrationPhaseEvent is the typed payload for calibration.phase.
type CalibrationPhaseEvent struct {
	From    string `json:"from"`
	To      string `json:"to"`
	Message string `json:"message,omitempty"`
	Ts      int64  `json:"ts"`
}

// CalibrationActionEvent is the typed payload for calibration.action.
type CalibrationActionEvent struct {
	Action  string `json:"action"`
	Message string `json:"message,omitempty"`
	Ts      int64  `json:"ts"`
}

// ChargeOnceActionEvent is the typed payload for charge-once.action.
type ChargeOnceActionEvent struct {
	Action  string `json:"action"`
	Target  int    `json:"target"`
	Message string `json:"message,omitempty"`
	Ts      int64  `json:"ts"`
}

// StateChangedEvent is the typed payload for state.changed. Reason names what
// changed, so a client can react to the parts it cares about.
type StateChangedEvent struct {
	Reason string `json:"reason"`
	Ts     int64  `json:"ts"`
}

// DecodeAs decodes the event payload into the caller-specified generic type T.
// It ignores the event name and simply unmarshals Data into T. If Data is empty,
// it returns the zero value of T with a nil error.
//
// Example:
//
//	payload, err := events.DecodeAs[events.CalibrationPhaseEvent](ev)
//	if err != nil { /* handle */ }
//	fmt.Println(payload.From, payload.To)
func DecodeAs[T any](e Event) (T, error) {
	var zero T
	if len(e.Data) == 0 {
		return zero, nil
	}
	var v T
	if err := json.Unmarshal(e.Data, &v); err != nil {
		return zero, err
	}
	return v, nil
}

const (
	HeatProtectionChanged = "heat_protection.changed"
	ScheduleEvent         = "schedule.event"
)

type HeatProtectionEvent struct {
	Active       bool    `json:"active"`
	TemperatureC float64 `json:"temperatureC"`
	ThresholdC   float64 `json:"thresholdC"`
	Ts           int64   `json:"ts"`
}

type ScheduleEventPayload struct {
	Type     string `json:"type"`
	RuleID   string `json:"ruleId"`
	RuleName string `json:"ruleName"`
	Action   string `json:"action"`
	Error    string `json:"error,omitempty"`
	Ts       int64  `json:"ts"`
}
