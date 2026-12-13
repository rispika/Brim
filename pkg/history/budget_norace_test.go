//go:build !race

package history

import "time"

const query30DaysBudget = 5 * time.Second
