package history

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// fixedClock returns a clock stuck at ts, which keeps every test deterministic.
func fixedClock(t time.Time) func() time.Time {
	return func() time.Time { return t }
}

// newTestStore builds a store whose clock is frozen at now.
func newTestStore(t *testing.T, now time.Time, opts ...Option) *Store {
	t.Helper()
	opts = append([]Option{WithClock(fixedClock(now))}, opts...)
	s, err := NewStore(t.TempDir(), opts...)
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	return s
}

// writeSegment writes raw content to a segment file, mimicking an older writer
// or a crashed one.
func writeSegment(t *testing.T, dir, day, content string) {
	t.Helper()
	path := filepath.Join(dir, day+dayFileSuffix)
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatalf("write segment %s: %v", day, err)
	}
}

func TestNewStoreRejectsEmptyDir(t *testing.T) {
	if _, err := NewStore("  "); err == nil {
		t.Fatal("NewStore(\"  \") = nil error, want error")
	}
}

func TestNewStoreDefaults(t *testing.T) {
	s := newTestStore(t, time.Unix(1700000000, 0))
	if got := s.RetentionDays(); got != DefaultRetentionDays {
		t.Fatalf("RetentionDays() = %d, want %d", got, DefaultRetentionDays)
	}
	if info, err := os.Stat(s.Dir()); err != nil || !info.IsDir() {
		t.Fatalf("store dir %q not created: %v", s.Dir(), err)
	}

	// Negative retention disables pruning rather than meaning "delete all".
	raw, err := NewStore(t.TempDir(), WithRetentionDays(-5))
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	if got := raw.RetentionDays(); got != 0 {
		t.Fatalf("RetentionDays() = %d, want 0 for disabled pruning", got)
	}
}

func TestAppendFillsTimestampFromClock(t *testing.T) {
	now := time.Date(2024, 3, 1, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, now)

	if err := s.Append(Sample{Charge: 55}); err != nil {
		t.Fatalf("Append: %v", err)
	}

	entries, err := os.ReadDir(s.Dir())
	if err != nil {
		t.Fatalf("ReadDir: %v", err)
	}
	if len(entries) != 1 || entries[0].Name() != "2024-03-01.jsonl" {
		t.Fatalf("segments = %v, want [2024-03-01.jsonl]", entryNames(entries))
	}

	got, err := s.QueryWindow(now.Add(-time.Hour), now.Add(time.Hour), 0)
	if err != nil {
		t.Fatalf("QueryWindow: %v", err)
	}
	if len(got.Samples) != 1 {
		t.Fatalf("samples = %d, want 1", len(got.Samples))
	}
	if ts := got.Samples[0].Timestamp; ts != now.Unix() {
		t.Fatalf("timestamp = %d, want %d", ts, now.Unix())
	}
	if got.Samples[0].Charge != 55 {
		t.Fatalf("charge = %d, want 55", got.Samples[0].Charge)
	}
}

func TestAppendWritesOneLinePerSample(t *testing.T) {
	now := time.Date(2024, 3, 1, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, now)

	for i := 0; i < 3; i++ {
		if err := s.Append(Sample{Timestamp: now.Unix() + int64(i), Charge: 60 + i}); err != nil {
			t.Fatalf("Append: %v", err)
		}
	}

	content, err := os.ReadFile(filepath.Join(s.Dir(), "2024-03-01.jsonl"))
	if err != nil {
		t.Fatalf("ReadFile: %v", err)
	}
	lines := strings.Split(strings.TrimSuffix(string(content), "\n"), "\n")
	if len(lines) != 3 {
		t.Fatalf("lines = %d, want 3:\n%s", len(lines), content)
	}
	for i, line := range lines {
		var sample Sample
		if err := json.Unmarshal([]byte(line), &sample); err != nil {
			t.Fatalf("line %d is not JSON: %v (%q)", i, err, line)
		}
		if want := 60 + i; sample.Charge != want {
			t.Fatalf("line %d charge = %d, want %d", i, sample.Charge, want)
		}
	}
	if !strings.HasSuffix(string(content), "\n") {
		t.Fatal("segment does not end with a newline")
	}
}

// TestMultiDayAppendAndCrossDayQuery covers the primary flow: samples land in
// per-day segments and a window spanning several days reads all of them in
// chronological order.
func TestMultiDayAppendAndCrossDayQuery(t *testing.T) {
	start := time.Date(2024, 3, 1, 0, 0, 0, 0, time.UTC)
	now := start.Add(3*24*time.Hour - time.Hour) // day 2, 23:00
	s := newTestStore(t, now)

	// Two samples per day at midnight and noon, for three days.
	want := make([]int, 0, 6)
	for day := 0; day < 3; day++ {
		for _, hour := range []int{0, 12} {
			ts := start.Add(time.Duration(day)*24*time.Hour + time.Duration(hour)*time.Hour)
			charge := 50 + day*10 + hour/12
			if err := s.Append(Sample{
				Timestamp:    ts.Unix(),
				Charge:       charge,
				TemperatureC: 30 + float64(day),
				ACPower:      float64(hour),
				SystemPower:  float64(10 + day),
			}); err != nil {
				t.Fatalf("Append: %v", err)
			}
			want = append(want, charge)
		}
	}

	entries, err := os.ReadDir(s.Dir())
	if err != nil {
		t.Fatalf("ReadDir: %v", err)
	}
	if got := entryNames(entries); len(got) != 3 {
		t.Fatalf("segments = %v, want one per day", got)
	}

	result, err := s.QueryWindow(start, now, 0)
	if err != nil {
		t.Fatalf("QueryWindow: %v", err)
	}
	if len(result.Samples) != len(want) {
		t.Fatalf("samples = %d, want %d", len(result.Samples), len(want))
	}
	for i, sample := range result.Samples {
		if sample.Charge != want[i] {
			t.Fatalf("sample %d charge = %d, want %d (order broken)", i, sample.Charge, want[i])
		}
		if i > 0 && result.Samples[i-1].Timestamp > sample.Timestamp {
			t.Fatalf("samples not sorted at %d", i)
		}
	}

	if result.Summary.Count != len(want) {
		t.Fatalf("summary count = %d, want %d", result.Summary.Count, len(want))
	}
	if result.Summary.MinCharge != 50 || result.Summary.MaxCharge != 71 {
		t.Fatalf("summary charge range = [%d, %d], want [50, 71]",
			result.Summary.MinCharge, result.Summary.MaxCharge)
	}
	// Temps are 30, 30, 31, 31, 32, 32.
	if result.Summary.AvgTempC != 31 || result.Summary.MaxTempC != 32 {
		t.Fatalf("summary temp = avg %v max %v, want 31 / 32",
			result.Summary.AvgTempC, result.Summary.MaxTempC)
	}

	// A window confined to the middle day must only see that day's samples.
	day1 := start.Add(24 * time.Hour)
	oneDay, err := s.QueryWindow(day1, day1.Add(24*time.Hour-time.Second), 0)
	if err != nil {
		t.Fatalf("QueryWindow: %v", err)
	}
	if len(oneDay.Samples) != 2 {
		t.Fatalf("day-1 samples = %d, want 2", len(oneDay.Samples))
	}
}

func TestQueryRangeCoversNamedRanges(t *testing.T) {
	now := time.Date(2024, 3, 8, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, now)

	if err := s.Append(Sample{Timestamp: now.Add(-30 * time.Minute).Unix(), Charge: 42}); err != nil {
		t.Fatalf("Append: %v", err)
	}
	if err := s.Append(Sample{Timestamp: now.Add(-3 * 24 * time.Hour).Unix(), Charge: 77}); err != nil {
		t.Fatalf("Append: %v", err)
	}

	tests := []struct {
		spec  string
		want  int
		label string
	}{
		{"1h", 1, Range1h},
		{"6h", 1, Range6h},
		{"24h", 1, Range24h},
		{"7d", 2, Range7d},
		{"30d", 2, Range30d},
		{" 24H ", 1, Range24h}, // normalised, not rejected
	}
	for _, tc := range tests {
		t.Run(tc.spec, func(t *testing.T) {
			result, err := s.QueryRange(tc.spec, 0)
			if err != nil {
				t.Fatalf("QueryRange(%q): %v", tc.spec, err)
			}
			if result.Range != tc.label {
				t.Fatalf("range label = %q, want %q", result.Range, tc.label)
			}
			if len(result.Samples) != tc.want {
				t.Fatalf("samples = %d, want %d", len(result.Samples), tc.want)
			}
			if result.To != now.Unix() {
				t.Fatalf("to = %d, want %d", result.To, now.Unix())
			}
		})
	}
}

func TestQueryRangeRejectsInvalidSpecs(t *testing.T) {
	s := newTestStore(t, time.Unix(1700000000, 0))
	for _, spec := range []string{"", "   ", "yesterday", "0h", "-5h", "h", "24x", "1.5h"} {
		if _, err := s.QueryRange(spec, 0); err == nil {
			t.Fatalf("QueryRange(%q) = nil error, want error", spec)
		}
	}
}

func TestQueryWindowRejectsInvalidBounds(t *testing.T) {
	now := time.Unix(1700000000, 0)
	s := newTestStore(t, now)

	if _, err := s.QueryWindow(now, now.Add(-time.Hour), 0); err == nil {
		t.Fatal("QueryWindow with to < from = nil error, want error")
	}
	if _, err := s.QueryWindow(time.Time{}, now, 0); err == nil {
		t.Fatal("QueryWindow with zero from = nil error, want error")
	}
}

// TestEmptyResultMarshalsEmptySamples guards the wire contract: clients iterate
// samples unconditionally, so JSON must carry [] and never null.
func TestEmptyResultMarshalsEmptySamples(t *testing.T) {
	now := time.Unix(1700000000, 0)
	s := newTestStore(t, now)

	result, err := s.QueryRange(Range24h, 0)
	if err != nil {
		t.Fatalf("QueryRange: %v", err)
	}
	if result.Samples == nil {
		t.Fatal("Samples = nil, want empty non-nil slice")
	}
	if result.Summary != (Summary{}) {
		t.Fatalf("summary = %+v, want zero", result.Summary)
	}

	encoded, err := json.Marshal(result)
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}
	if !strings.Contains(string(encoded), `"samples":[]`) {
		t.Fatalf("encoded = %s, want empty samples array", encoded)
	}
}

// TestCorruptedLineTolerance simulates a crash mid-append: the store must skip
// blank lines, garbage and truncated JSON while still returning every intact
// sample.
func TestCorruptedLineTolerance(t *testing.T) {
	now := time.Date(2024, 3, 2, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, now, WithRetentionDays(0))

	day := "2024-03-01"
	good := func(offset int64, charge int) string {
		return fmt.Sprintf(`{"ts":%d,"charge":%d,"temperatureC":31.5,"acPower":10,"batteryPower":-5,"systemPower":12}`,
			time.Date(2024, 3, 1, 12, 0, 0, 0, time.UTC).Unix()+offset, charge)
	}
	content := strings.Join([]string{
		good(0, 60),
		"",                         // blank line
		"   ",                      // whitespace-only line
		`{"ts": 1700000000, "cha`,  // truncated by a crash
		"not json at all",          // corrupted
		`{"ts":"nope","charge":1}`, // wrong types
		good(60, 61),
	}, "\n") + "\n"
	writeSegment(t, s.Dir(), day, content)

	// Unrelated files that merely look segment-ish must be ignored, not parsed.
	if err := os.WriteFile(filepath.Join(s.Dir(), "notes.txt"), []byte("hello"), 0o644); err != nil {
		t.Fatalf("write notes: %v", err)
	}
	if err := os.WriteFile(filepath.Join(s.Dir(), "2024-03-01.jsonl.bak"), []byte("nope"), 0o644); err != nil {
		t.Fatalf("write backup: %v", err)
	}

	result, err := s.QueryWindow(now.Add(-48*time.Hour), now, 0)
	if err != nil {
		t.Fatalf("QueryWindow: %v", err)
	}
	if len(result.Samples) != 2 {
		t.Fatalf("samples = %d, want 2 (only intact lines): %+v", len(result.Samples), result.Samples)
	}
	if result.Samples[0].Charge != 60 || result.Samples[1].Charge != 61 {
		t.Fatalf("charges = %d, %d, want 60, 61", result.Samples[0].Charge, result.Samples[1].Charge)
	}
	if result.Summary.Count != 2 || result.Summary.MinCharge != 60 || result.Summary.MaxCharge != 61 {
		t.Fatalf("summary = %+v", result.Summary)
	}
	if result.Summary.AvgTempC != 31.5 {
		t.Fatalf("avg temp = %v, want 31.5", result.Summary.AvgTempC)
	}
}

// TestTruncatedFinalLineAndOverlongLine covers the two shapes a real crash or
// disk corruption produces: a final line with no newline, and a runaway line
// larger than the read buffer.
func TestTruncatedFinalLineAndOverlongLine(t *testing.T) {
	now := time.Date(2024, 3, 2, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, now, WithRetentionDays(0))

	base := time.Date(2024, 3, 1, 12, 0, 0, 0, time.UTC).Unix()
	good := func(offset int64, charge int) string {
		return fmt.Sprintf(`{"ts":%d,"charge":%d}`, base+offset, charge)
	}
	// The over-long line has no newline inside the buffer window, so it must be
	// skipped entirely rather than poisoning the rest of the file.
	overlong := `{"ts":` + strings.Repeat("9", readBufferBytes*2) + `,"charge":1}`
	content := strings.Join([]string{
		good(0, 60),
		overlong,
		good(60, 61),
	}, "\n") + "\n" + `{"ts":1` // truncated tail with no newline
	writeSegment(t, s.Dir(), "2024-03-01", content)

	result, err := s.QueryWindow(now.Add(-48*time.Hour), now, 0)
	if err != nil {
		t.Fatalf("QueryWindow: %v", err)
	}
	if len(result.Samples) != 2 {
		t.Fatalf("samples = %d, want 2: %+v", len(result.Samples), result.Samples)
	}
	if result.Samples[0].Charge != 60 || result.Samples[1].Charge != 61 {
		t.Fatalf("charges = %d, %d, want 60, 61", result.Samples[0].Charge, result.Samples[1].Charge)
	}
}

func TestPruneRemovesOnlyStaleSegments(t *testing.T) {
	now := time.Date(2024, 4, 1, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, now, WithRetentionDays(7))

	// cutoff is 2024-03-25; files strictly older than that go away.
	stale := []string{"2024-03-01", "2024-03-24"}
	keep := []string{"2024-03-25", "2024-03-31", "2024-04-01"}
	for _, day := range append(append([]string{}, stale...), keep...) {
		writeSegment(t, s.Dir(), day, `{"ts":1,"charge":1}`+"\n")
	}
	unrelated := []string{"notes.txt", "2024-03-01.jsonl.bak", "1999-01-01.txt", "2024-3-1.jsonl"}
	for _, name := range unrelated {
		if err := os.WriteFile(filepath.Join(s.Dir(), name), []byte("keep me"), 0o644); err != nil {
			t.Fatalf("write %s: %v", name, err)
		}
	}
	if err := os.Mkdir(filepath.Join(s.Dir(), "2020-01-01.jsonl"), 0o755); err != nil {
		t.Fatalf("mkdir: %v", err)
	}

	if err := s.Prune(); err != nil {
		t.Fatalf("Prune: %v", err)
	}

	entries, err := os.ReadDir(s.Dir())
	if err != nil {
		t.Fatalf("ReadDir: %v", err)
	}
	got := entryNames(entries)
	for _, day := range stale {
		if contains(got, day+dayFileSuffix) {
			t.Fatalf("stale segment %s survived prune; dir = %v", day, got)
		}
	}
	for _, day := range keep {
		if !contains(got, day+dayFileSuffix) {
			t.Fatalf("recent segment %s was pruned; dir = %v", day, got)
		}
	}
	for _, name := range append(unrelated, "2020-01-01.jsonl") {
		if !contains(got, name) {
			t.Fatalf("unrelated entry %s was removed; dir = %v", name, got)
		}
	}
}

func TestPruneDisabledKeepsEverything(t *testing.T) {
	now := time.Date(2024, 4, 1, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, now, WithRetentionDays(0))
	writeSegment(t, s.Dir(), "1999-01-01", `{"ts":1,"charge":1}`+"\n")

	if err := s.Prune(); err != nil {
		t.Fatalf("Prune: %v", err)
	}
	if _, err := os.Stat(filepath.Join(s.Dir(), "1999-01-01.jsonl")); err != nil {
		t.Fatalf("old segment removed with pruning disabled: %v", err)
	}
}

// TestAppendPrunesLazilyOncePerDay verifies retention runs during Append
// without doing a directory scan on every sample.
func TestAppendPrunesLazilyOncePerDay(t *testing.T) {
	day1 := time.Date(2024, 4, 1, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, day1, WithRetentionDays(2))
	writeSegment(t, s.Dir(), "2024-03-01", `{"ts":1,"charge":1}`+"\n")

	if err := s.Append(Sample{Charge: 50}); err != nil {
		t.Fatalf("Append: %v", err)
	}
	if _, err := os.Stat(filepath.Join(s.Dir(), "2024-03-01.jsonl")); !os.IsNotExist(err) {
		t.Fatalf("stale segment survived lazy prune: %v", err)
	}

	// Recreate the stale file: a second append on the same UTC day must not
	// scan again, so the file stays put.
	writeSegment(t, s.Dir(), "2024-03-01", `{"ts":1,"charge":1}`+"\n")
	if err := s.Append(Sample{Charge: 51}); err != nil {
		t.Fatalf("Append: %v", err)
	}
	if _, err := os.Stat(filepath.Join(s.Dir(), "2024-03-01.jsonl")); err != nil {
		t.Fatalf("second append on the same day pruned again: %v", err)
	}

	// An explicit Prune is not subject to the once-per-day shortcut.
	if err := s.Prune(); err != nil {
		t.Fatalf("Prune: %v", err)
	}
	if _, err := os.Stat(filepath.Join(s.Dir(), "2024-03-01.jsonl")); !os.IsNotExist(err) {
		t.Fatalf("explicit Prune did not remove the stale segment: %v", err)
	}
}

func TestAppendRoundTripsAllFields(t *testing.T) {
	now := time.Date(2024, 5, 6, 7, 8, 9, 0, time.UTC)
	s := newTestStore(t, now)

	in := Sample{
		Timestamp:    now.Unix(),
		Charge:       80,
		RawCharge:    80.4,
		TemperatureC: 34.25,
		ACPower:      45.5,
		BatteryPower: -12.75,
		SystemPower:  33.25,
		Health:       91,
		CycleCount:   123,
		UpperLimit:   80,
		State:        "holding",
	}
	if err := s.Append(in); err != nil {
		t.Fatalf("Append: %v", err)
	}

	result, err := s.QueryWindow(now.Add(-time.Minute), now.Add(time.Minute), 0)
	if err != nil {
		t.Fatalf("QueryWindow: %v", err)
	}
	if len(result.Samples) != 1 {
		t.Fatalf("samples = %d, want 1", len(result.Samples))
	}
	if got := result.Samples[0]; got != in {
		t.Fatalf("round trip = %+v, want %+v", got, in)
	}
	if result.Summary.LatestHealth != 91 || result.Summary.LatestCycles != 123 {
		t.Fatalf("summary gauges = %+v, want health 91 / cycles 123", result.Summary)
	}
}

// TestDownsamplePreservesEndpointsAndExactSummary checks the two invariants
// that make downsampling safe: the rendered series fits the point budget while
// keeping its true endpoints, and the summary is computed from raw data.
func TestDownsamplePreservesEndpointsAndExactSummary(t *testing.T) {
	start := time.Date(2024, 3, 1, 0, 0, 0, 0, time.UTC)
	now := start.Add(24 * time.Hour)
	s := newTestStore(t, now)

	// 1440 one-minute samples; charge ramps 0..99 then dips to a known floor.
	const count = 1440
	firstCharge, lastCharge := 100, 7
	minCharge := 100
	maxCharge := 0
	for i := 0; i < count; i++ {
		charge := int(float64(i) / float64(count) * 100)
		if i == 0 {
			charge = firstCharge
		}
		if i == count-1 {
			charge = lastCharge
		}
		if i == count/2 {
			charge = 3 // the true minimum, in the middle of the series
		}
		if charge < minCharge {
			minCharge = charge
		}
		if charge > maxCharge {
			maxCharge = charge
		}
		if err := s.Append(Sample{
			Timestamp:    start.Add(time.Duration(i) * time.Minute).Unix(),
			Charge:       charge,
			TemperatureC: 30 + float64(i%5),
			SystemPower:  float64(i % 40),
		}); err != nil {
			t.Fatalf("Append: %v", err)
		}
	}

	const maxPoints = 120
	result, err := s.QueryWindow(start, now, maxPoints)
	if err != nil {
		t.Fatalf("QueryWindow: %v", err)
	}

	if len(result.Samples) > maxPoints {
		t.Fatalf("samples = %d, want <= %d", len(result.Samples), maxPoints)
	}
	if len(result.Samples) < 2 {
		t.Fatalf("samples = %d, want a downsampled curve", len(result.Samples))
	}
	if got := result.Samples[0]; got.Timestamp != start.Unix() || got.Charge != firstCharge {
		t.Fatalf("first point = %+v, want exact first sample", got)
	}
	if got := result.Samples[len(result.Samples)-1]; got.Timestamp != now.Unix()-60 || got.Charge != lastCharge {
		t.Fatalf("last point = %+v, want exact last sample", got)
	}
	for i := 1; i < len(result.Samples); i++ {
		if result.Samples[i-1].Timestamp > result.Samples[i].Timestamp {
			t.Fatalf("downsampled series not chronological at %d", i)
		}
	}

	// The extreme lives only in the interior: it must survive in the summary
	// even though it was averaged away in the rendered series.
	if result.Summary.Count != count {
		t.Fatalf("summary count = %d, want %d raw samples", result.Summary.Count, count)
	}
	if result.Summary.MinCharge != minCharge || result.Summary.MaxCharge != maxCharge {
		t.Fatalf("summary charge range = [%d, %d], want exact raw [%d, %d]",
			result.Summary.MinCharge, result.Summary.MaxCharge, minCharge, maxCharge)
	}
	if result.Summary.MaxTempC != 34 {
		t.Fatalf("summary max temp = %v, want 34", result.Summary.MaxTempC)
	}
	for _, sample := range result.Samples {
		if sample.Charge < minCharge || sample.Charge > maxCharge {
			t.Fatalf("bucket average %d outside raw range [%d, %d]", sample.Charge, minCharge, maxCharge)
		}
	}
}

// TestDownsampleBucketAverages pins the exact bucket math on a small,
// hand-checkable series.
func TestDownsampleBucketAverages(t *testing.T) {
	samples := make([]Sample, 0, 10)
	for i := 0; i < 10; i++ {
		samples = append(samples, Sample{
			Timestamp:    1000 + int64(i),
			Charge:       i,
			TemperatureC: float64(20 + i),
			ACPower:      float64(i * 10),
		})
	}

	got := downsample(samples, 4)
	if len(got) != 4 {
		t.Fatalf("points = %d, want 4: %+v", len(got), got)
	}

	// Buckets: interior indices 1..4 and 5..8 (see downsample for the math).
	wantCharge := []int{0, 3, 7, 9}
	for i, want := range wantCharge {
		if got[i].Charge != want {
			t.Fatalf("point %d charge = %d, want %d", i, got[i].Charge, want)
		}
	}
	if got[0].Timestamp != 1000 || got[3].Timestamp != 1009 {
		t.Fatalf("endpoints = %d..%d, want 1000..1009", got[0].Timestamp, got[3].Timestamp)
	}
	if got[1].Timestamp != 1002 || got[2].Timestamp != 1006 {
		t.Fatalf("bucket timestamps = %d, %d, want 1002, 1006", got[1].Timestamp, got[2].Timestamp)
	}
	if got[1].TemperatureC != 22.5 || got[2].TemperatureC != 26.5 {
		t.Fatalf("bucket temps = %v, %v, want 22.5, 26.5", got[1].TemperatureC, got[2].TemperatureC)
	}
	if got[1].ACPower != 25 || got[2].ACPower != 65 {
		t.Fatalf("bucket ac power = %v, %v, want 25, 65", got[1].ACPower, got[2].ACPower)
	}
}

func TestDownsampleEdgeBudgets(t *testing.T) {
	tests := []struct {
		name      string
		count     int
		maxPoints int
		want      int
	}{
		{"passthrough", 10, 360, 10},
		{"empty", 0, 360, 0},
		{"single", 1, 360, 1},
		{"budget-one", 100, 1, 1},
		{"budget-two", 100, 2, 2},
		{"budget-three", 100, 3, 3},
		{"default-budget", 1000, 0, DefaultMaxPoints},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			samples := make([]Sample, 0, tc.count)
			for i := 0; i < tc.count; i++ {
				samples = append(samples, Sample{Timestamp: int64(i + 1), Charge: i % 100})
			}
			got := downsample(samples, tc.maxPoints)
			if len(got) != tc.want {
				t.Fatalf("points = %d, want %d", len(got), tc.want)
			}
			if got == nil {
				t.Fatal("downsample returned nil, want non-nil slice")
			}
		})
	}
}

func TestDownsampleSameSecondSamples(t *testing.T) {
	// Every sample sharing one timestamp collapses the span to zero; the
	// endpoint preservation and the budget must still hold.
	samples := make([]Sample, 0, 100)
	for i := 0; i < 100; i++ {
		samples = append(samples, Sample{Timestamp: 1700000000, Charge: i})
	}
	got := downsample(samples, 10)
	if len(got) != 10 {
		t.Fatalf("points = %d, want 10", len(got))
	}
	if got[0].Charge != 0 || got[len(got)-1].Charge != 99 {
		t.Fatalf("endpoints = %d, %d, want 0, 99", got[0].Charge, got[len(got)-1].Charge)
	}
}

// TestConcurrentAppendQueryPrune is the race-detector test: appenders, readers
// and a pruning goroutine all touch the store at once.
func TestConcurrentAppendQueryPrune(t *testing.T) {
	now := time.Date(2024, 6, 1, 12, 0, 0, 0, time.UTC)
	s := newTestStore(t, now, WithRetentionDays(1))

	// Stale and unrelated files give Prune real work while readers scan.
	writeSegment(t, s.Dir(), "2024-01-01", `{"ts":1,"charge":1}`+"\n")
	writeSegment(t, s.Dir(), "2024-05-30", `{"ts":1,"charge":2}`+"\n")
	if err := os.WriteFile(filepath.Join(s.Dir(), "notes.txt"), []byte("x"), 0o644); err != nil {
		t.Fatalf("write notes: %v", err)
	}

	const writers = 4
	const perWriter = 60

	var wg sync.WaitGroup
	errCh := make(chan error, writers+3)
	stop := make(chan struct{})

	for w := 0; w < writers; w++ {
		w := w
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := 0; i < perWriter; i++ {
				ts := now.Add(time.Duration(i)*time.Second - time.Duration(w)*time.Minute)
				if err := s.Append(Sample{
					Timestamp:    ts.Unix(),
					Charge:       50 + w,
					TemperatureC: 30 + float64(w),
					State:        "holding",
				}); err != nil {
					errCh <- err
					return
				}
			}
		}()
	}

	for r := 0; r < 2; r++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for {
				select {
				case <-stop:
					return
				default:
				}
				result, err := s.QueryRange(Range24h, 60)
				if err != nil {
					errCh <- err
					return
				}
				if result.Samples == nil {
					errCh <- fmt.Errorf("nil samples from query")
					return
				}
				if len(result.Samples) > DefaultMaxPoints {
					errCh <- fmt.Errorf("query returned %d points, want <= %d",
						len(result.Samples), DefaultMaxPoints)
					return
				}
				// A concurrent writer may add a sample between the last two
				// appends, so only sanity-check the summary ordering.
				if result.Summary.Count > 0 && result.Summary.MinCharge > result.Summary.MaxCharge {
					errCh <- fmt.Errorf("summary min %d > max %d",
						result.Summary.MinCharge, result.Summary.MaxCharge)
					return
				}
			}
		}()
	}

	wg.Add(1)
	go func() {
		defer wg.Done()
		for i := 0; i < 20; i++ {
			if err := s.Prune(); err != nil {
				errCh <- err
				return
			}
			time.Sleep(time.Millisecond)
		}
		close(stop)
	}()

	wg.Wait()
	close(errCh)
	for err := range errCh {
		t.Fatalf("concurrent operation failed: %v", err)
	}

	// Everything landed in today's segment and is now readable.
	result, err := s.QueryWindow(now.Add(-24*time.Hour), now.Add(24*time.Hour), 0)
	if err != nil {
		t.Fatalf("QueryWindow: %v", err)
	}
	if want := writers * perWriter; len(result.Samples) != want {
		t.Fatalf("samples = %d, want %d", len(result.Samples), want)
	}
	if _, err := os.Stat(filepath.Join(s.Dir(), "2024-01-01.jsonl")); !os.IsNotExist(err) {
		t.Fatalf("stale segment survived concurrent prune: %v", err)
	}
	if _, err := os.Stat(filepath.Join(s.Dir(), "notes.txt")); err != nil {
		t.Fatalf("unrelated file removed by prune: %v", err)
	}
}

// TestQuery30DaysOfMinuteSamples exercises the production shape: a full
// retention window of 1-minute samples must query and downsample promptly.
func TestQuery30DaysOfMinuteSamples(t *testing.T) {
	if testing.Short() {
		t.Skip("skipping large dataset test in -short mode")
	}

	const days = 30
	const perDay = 24 * 60 // 43,200 samples over 30 days
	start := time.Date(2024, 1, 1, 0, 0, 0, 0, time.UTC)
	now := start.Add(days * 24 * time.Hour)
	s := newTestStore(t, now)

	seedMinuteSamples(t, s, start, days*perDay)

	begin := time.Now()
	result, err := s.QueryRange(Range30d, DefaultMaxPoints)
	elapsed := time.Since(begin)
	if err != nil {
		t.Fatalf("QueryRange: %v", err)
	}

	if want := days * perDay; result.Summary.Count != want {
		t.Fatalf("summary count = %d, want %d", result.Summary.Count, want)
	}
	if len(result.Samples) > DefaultMaxPoints {
		t.Fatalf("samples = %d, want <= %d", len(result.Samples), DefaultMaxPoints)
	}
	if elapsed >= query30DaysBudget {
		t.Fatalf("querying %d samples took %s, want < %s", days*perDay, elapsed, query30DaysBudget)
	}
	t.Logf("queried %d samples from %d segments in %s, downsampled to %d points",
		result.Summary.Count, days, elapsed, len(result.Samples))
}

// BenchmarkQuery30Days measures the same shape as the test above so regressions
// show up as numbers rather than a single threshold.
func BenchmarkQuery30Days(b *testing.B) {
	const days = 30
	const perDay = 24 * 60
	start := time.Date(2024, 1, 1, 0, 0, 0, 0, time.UTC)
	now := start.Add(days * 24 * time.Hour)

	dir := b.TempDir()
	s, err := NewStore(dir, WithClock(fixedClock(now)))
	if err != nil {
		b.Fatalf("NewStore: %v", err)
	}
	seedMinuteSamplesB(b, s, start, days*perDay)

	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		result, err := s.QueryRange(Range30d, DefaultMaxPoints)
		if err != nil {
			b.Fatalf("QueryRange: %v", err)
		}
		if len(result.Samples) == 0 {
			b.Fatal("no samples returned")
		}
	}
}

// seedMinuteSamples writes count 1-minute samples starting at start.
func seedMinuteSamples(t *testing.T, s *Store, start time.Time, count int) {
	t.Helper()
	for i := 0; i < count; i++ {
		if err := s.Append(minuteSample(start, i)); err != nil {
			t.Fatalf("Append(%d): %v", i, err)
		}
	}
}

func seedMinuteSamplesB(b *testing.B, s *Store, start time.Time, count int) {
	b.Helper()
	for i := 0; i < count; i++ {
		if err := s.Append(minuteSample(start, i)); err != nil {
			b.Fatalf("Append(%d): %v", i, err)
		}
	}
}

func minuteSample(start time.Time, i int) Sample {
	return Sample{
		Timestamp:    start.Add(time.Duration(i) * time.Minute).Unix(),
		Charge:       60 + i%30,
		RawCharge:    60.5 + float64(i%30),
		TemperatureC: 30 + float64(i%7)*0.5,
		ACPower:      float64(i % 60),
		BatteryPower: -float64(i % 30),
		SystemPower:  float64(i % 45),
		Health:       90,
		CycleCount:   200 + i/1440,
		UpperLimit:   80,
		State:        "holding",
	}
}

func entryNames(entries []os.DirEntry) []string {
	names := make([]string, 0, len(entries))
	for _, entry := range entries {
		names = append(names, entry.Name())
	}
	return names
}

func contains(haystack []string, needle string) bool {
	for _, item := range haystack {
		if item == needle {
			return true
		}
	}
	return false
}
