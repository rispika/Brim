//go:build race

package history

import "time"

// Race instrumentation and concurrent package tests add CPU contention in CI.
const query30DaysBudget = 12 * time.Second
