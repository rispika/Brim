package history

import (
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// QueryRange answers a named range ("1h", "6h", "24h", "7d", "30d") ending at
// the store's current time.
//
// maxPoints caps how many samples the result carries; values <= 0 select
// DefaultMaxPoints. The Summary is always computed from every raw sample in the
// window, so downsampleng for rendering never distorts min/max/average metrics.
func (s *Store) QueryRange(rangeSpec string, maxPoints int) (QueryResult, error) {
	label, d, err := parseRange(rangeSpec)
	if err != nil {
		return QueryResult{}, err
	}
	now := s.Now()
	return s.query(label, now.Add(-d), now, maxPoints)
}

// QueryWindow answers an absolute time window. Both bounds are inclusive and
// truncated to whole seconds, matching Sample.Timestamp's resolution.
func (s *Store) QueryWindow(from, to time.Time, maxPoints int) (QueryResult, error) {
	if from.IsZero() || to.IsZero() {
		return QueryResult{}, errors.New("history: query window bounds must be set")
	}
	if to.Before(from) {
		return QueryResult{}, fmt.Errorf("history: query window end %s is before start %s",
			to.UTC().Format(time.RFC3339), from.UTC().Format(time.RFC3339))
	}
	return s.query(RangeCustom, from, to, maxPoints)
}

// SupportedRanges lists the named ranges QueryRange accepts.
func SupportedRanges() []string {
	return []string{Range1h, Range6h, Range24h, Range7d, Range30d}
}

// parseRange normalises a range spec and returns its label and length. Only
// "<positive integer><h|d>" forms are accepted; named ranges are simply the
// subset the UI exposes.
func parseRange(spec string) (string, time.Duration, error) {
	spec = strings.ToLower(strings.TrimSpace(spec))
	if spec == "" {
		return "", 0, errors.New("history: range must not be empty")
	}

	unit := spec[len(spec)-1]
	var unitLen time.Duration
	switch unit {
	case 'h':
		unitLen = time.Hour
	case 'd':
		unitLen = 24 * time.Hour
	default:
		return "", 0, fmt.Errorf("history: unsupported range %q: want a duration like %q, %q or %q",
			spec, Range24h, Range7d, Range30d)
	}

	n, err := strconv.Atoi(spec[:len(spec)-1])
	if err != nil || n <= 0 {
		return "", 0, fmt.Errorf("history: unsupported range %q: want a positive duration like %q, %q or %q",
			spec, Range24h, Range7d, Range30d)
	}

	return spec, time.Duration(n) * unitLen, nil
}

func (s *Store) query(label string, from, to time.Time, maxPoints int) (QueryResult, error) {
	if maxPoints <= 0 {
		maxPoints = DefaultMaxPoints
	}

	fromSec, toSec := from.Unix(), to.Unix()
	if toSec < fromSec {
		// Truncation to seconds can only collapse an already-valid window.
		toSec = fromSec
	}

	raw, err := s.read(fromSec, toSec)
	if err != nil {
		return QueryResult{}, err
	}

	return QueryResult{
		Range:   label,
		From:    fromSec,
		To:      toSec,
		Samples: downsample(raw, maxPoints),
		Summary: summarize(raw),
	}, nil
}

// summarize computes exact statistics over the raw window.
func summarize(samples []Sample) Summary {
	summary := Summary{Count: len(samples)}
	if len(samples) == 0 {
		return summary
	}

	summary.MinCharge = samples[0].Charge
	summary.MaxCharge = samples[0].Charge

	var tempSum float64
	var tempCount int
	for _, sample := range samples {
		if sample.Charge < summary.MinCharge {
			summary.MinCharge = sample.Charge
		}
		if sample.Charge > summary.MaxCharge {
			summary.MaxCharge = sample.Charge
		}

		// A zero temperature means the reading was unavailable, so it must
		// not drag the average down.
		if sample.TemperatureC > 0 {
			tempSum += sample.TemperatureC
			tempCount++
			if sample.TemperatureC > summary.MaxTempC {
				summary.MaxTempC = sample.TemperatureC
			}
		}

		summary.AvgSystemPower += sample.SystemPower
		if sample.ACPower > summary.MaxACPower {
			summary.MaxACPower = sample.ACPower
		}
	}

	if tempCount > 0 {
		summary.AvgTempC = round2(tempSum / float64(tempCount))
	}
	summary.AvgSystemPower = round2(summary.AvgSystemPower / float64(len(samples)))

	// Health and cycle count are gauge values: the newest known reading wins.
	for i := len(samples) - 1; i >= 0; i-- {
		if summary.LatestHealth == 0 && samples[i].Health > 0 {
			summary.LatestHealth = samples[i].Health
		}
		if summary.LatestCycles == 0 && samples[i].CycleCount > 0 {
			summary.LatestCycles = samples[i].CycleCount
		}
		if summary.LatestHealth != 0 && summary.LatestCycles != 0 {
			break
		}
	}

	return summary
}

// downsample reduces samples to at most maxPoints points by averaging
// evenly-spaced time buckets. The first and last raw samples are preserved
// verbatim so trend endpoints stay exact; everything between them is averaged
// into maxPoints-2 buckets, which bounds the output at maxPoints.
//
// The returned slice is never nil.
func downsample(samples []Sample, maxPoints int) []Sample {
	if maxPoints <= 0 {
		maxPoints = DefaultMaxPoints
	}

	if len(samples) <= maxPoints {
		out := make([]Sample, len(samples))
		copy(out, samples)
		return out
	}

	switch maxPoints {
	case 1:
		return []Sample{samples[len(samples)-1]}
	case 2:
		return []Sample{samples[0], samples[len(samples)-1]}
	}

	first, last := samples[0], samples[len(samples)-1]
	interior := samples[1 : len(samples)-1]
	bucketCount := maxPoints - 2

	out := make([]Sample, 0, maxPoints)
	out = append(out, first)

	start, end := first.Timestamp, last.Timestamp
	span := end - start

	var acc bucketAcc
	bucket := -1
	flush := func() {
		if acc.count == 0 {
			return
		}
		out = append(out, acc.sample())
		acc = bucketAcc{}
	}

	for idx, sample := range interior {
		next := 0
		if span > 0 {
			offset := sample.Timestamp - start
			if offset < 0 {
				offset = 0
			}
			next = int(offset * int64(bucketCount) / span)
		} else {
			// Every sample shares one second: fall back to index positions so
			// the budget is still filled instead of collapsing into one bucket.
			next = idx * bucketCount / len(interior)
		}
		if next >= bucketCount {
			next = bucketCount - 1
		}
		if next != bucket {
			flush()
			bucket = next
		}
		acc.add(sample)
	}
	flush()

	return append(out, last)
}

// bucketAcc accumulates the members of one downsample bucket.
type bucketAcc struct {
	count     int
	tsSum     int64
	chargeSum int
	rawSum    float64
	rawCount  int
	tempSum   float64
	tempCount int
	acSum     float64
	batSum    float64
	sysSum    float64
	health    int
	cycles    int
	upper     int
	state     string
}

func (b *bucketAcc) add(sample Sample) {
	b.count++
	b.tsSum += sample.Timestamp
	b.chargeSum += sample.Charge
	if sample.RawCharge > 0 {
		b.rawSum += sample.RawCharge
		b.rawCount++
	}
	if sample.TemperatureC > 0 {
		b.tempSum += sample.TemperatureC
		b.tempCount++
	}
	b.acSum += sample.ACPower
	b.batSum += sample.BatteryPower
	b.sysSum += sample.SystemPower
	// Gauges keep the newest known value inside the bucket.
	if sample.Health > 0 {
		b.health = sample.Health
	}
	if sample.CycleCount > 0 {
		b.cycles = sample.CycleCount
	}
	if sample.UpperLimit > 0 {
		b.upper = sample.UpperLimit
	}
	if sample.State != "" {
		b.state = sample.State
	}
}

// sample turns the bucket back into one representative Sample, stamped at the
// members' mean timestamp so the downsampled series stays chronologically
// interleaved with the preserved endpoints.
func (b *bucketAcc) sample() Sample {
	n := float64(b.count)
	out := Sample{
		Timestamp:    b.tsSum / int64(b.count),
		Charge:       roundInt(float64(b.chargeSum) / n),
		ACPower:      round2(b.acSum / n),
		BatteryPower: round2(b.batSum / n),
		SystemPower:  round2(b.sysSum / n),
		Health:       b.health,
		CycleCount:   b.cycles,
		UpperLimit:   b.upper,
		State:        b.state,
	}
	if b.rawCount > 0 {
		out.RawCharge = round2(b.rawSum / float64(b.rawCount))
	}
	if b.tempCount > 0 {
		out.TemperatureC = round2(b.tempSum / float64(b.tempCount))
	}
	return out
}

// round2 rounds to two decimals, which is below the resolution of every
// telemetry value we store and keeps JSON output tidy.
func round2(v float64) float64 {
	if v < 0 {
		return -round2(-v)
	}
	return float64(int64(v*100+0.5)) / 100
}

// roundInt rounds to the nearest integer, half away from zero, so an averaged
// charge percentage does not silently truncate downwards.
func roundInt(v float64) int {
	if v < 0 {
		return -roundInt(-v)
	}
	return int(v + 0.5)
}
