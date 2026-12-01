// Package history provides a small, dependency-free time-series store for
// Brim's battery telemetry.
//
// Samples are appended to daily segmented NDJSON files named
// "YYYY-MM-DD.jsonl" (UTC date) inside a single directory. Appends are a
// single write of one newline-terminated JSON object, so a crash can at worst
// truncate the last line of the newest file; readers skip such lines instead of
// failing.
//
// The package deliberately uses only the Go standard library: no database, no
// CGO, no background goroutines. Retention is enforced lazily (once per UTC
// day on Append) or explicitly via Store.Prune.
package history

// Sample is a single telemetry observation.
//
// Timestamps are Unix seconds in UTC. Zero values for the optional fields mean
// "unknown" and are omitted from the JSON encoding.
type Sample struct {
	Timestamp    int64   `json:"ts"`                     // Unix seconds (UTC)
	Charge       int     `json:"charge"`                 // 0-100 macOS charge %
	RawCharge    float64 `json:"rawCharge,omitempty"`    // 0-100 hardware charge %
	TemperatureC float64 `json:"temperatureC,omitempty"` // Celsius
	ACPower      float64 `json:"acPower"`                // Watts
	BatteryPower float64 `json:"batteryPower"`           // Watts (negative = discharging)
	SystemPower  float64 `json:"systemPower"`            // Watts
	Health       int     `json:"health,omitempty"`       // %
	CycleCount   int     `json:"cycleCount,omitempty"`
	UpperLimit   int     `json:"upperLimit,omitempty"`
	State        string  `json:"state,omitempty"` // e.g. "charging", "holding", "sailing", "discharging", "heat_protection", "calibrating", "on_battery"
}

// Summary aggregates a set of samples. It is always computed over the raw
// samples of the queried window, never over the downsampled series, so min/max
// and averages stay exact regardless of how aggressively the samples are
// reduced for rendering.
type Summary struct {
	Count          int     `json:"count"`
	MinCharge      int     `json:"minCharge"`
	MaxCharge      int     `json:"maxCharge"`
	AvgTempC       float64 `json:"avgTempC,omitempty"`
	MaxTempC       float64 `json:"maxTempC,omitempty"`
	AvgSystemPower float64 `json:"avgSystemPower"`
	MaxACPower     float64 `json:"maxACPower"`
	LatestHealth   int     `json:"latestHealth,omitempty"`
	LatestCycles   int     `json:"latestCycles,omitempty"`
}

// QueryResult is the answer to a history query.
//
// Samples is never nil: an empty window marshals as "samples":[] rather than
// "samples":null so clients can always iterate it.
type QueryResult struct {
	Range   string   `json:"range"` // "24h", "7d", "30d", ...
	From    int64    `json:"from"`
	To      int64    `json:"to"`
	Samples []Sample `json:"samples"`
	Summary Summary  `json:"summary"`
}

// Supported query ranges. The values double as the QueryResult.Range label.
const (
	Range1h  = "1h"
	Range6h  = "6h"
	Range24h = "24h"
	Range7d  = "7d"
	Range30d = "30d"

	// RangeCustom labels windows asked for by absolute time (QueryWindow)
	// instead of by named range (QueryRange).
	RangeCustom = "custom"
)

const (
	// DefaultMaxPoints is the number of samples a query returns when the
	// caller does not ask for a specific budget.
	DefaultMaxPoints = 360

	// DefaultRetentionDays is how long daily files are kept by default.
	DefaultRetentionDays = 30
)
