package history

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

// dayFileLayout is the name layout of one daily segment. It is also the exact
// format used to parse names back, so a file only ever counts as a segment
// when its name round-trips.
const dayFileLayout = "2006-01-02"

// dayFileSuffix is appended to the UTC date of a segment.
const dayFileSuffix = ".jsonl"

// readBufferBytes is the streaming read buffer. Well-formed Sample lines are
// far smaller, so a line that does not fit belongs to a corrupted file and is
// skipped rather than parsed.
const readBufferBytes = 64 << 10

// Store is a crash-safe, append-only time-series store backed by daily NDJSON
// files. It is safe for concurrent use by multiple goroutines and by multiple
// processes (each append is a single O_APPEND write).
type Store struct {
	dir string

	mu            sync.RWMutex
	retentionDays int
	clock         func() time.Time
	// lastPruneDay is the UTC date (dayFileLayout) of the last lazy prune.
	// Appends trigger at most one prune per UTC day.
	lastPruneDay string
}

// Option configures a Store.
type Option func(*Store)

// WithRetentionDays sets how many days of segments are kept. Values below 1
// disable pruning entirely, so files are retained forever.
func WithRetentionDays(days int) Option {
	return func(s *Store) {
		if days < 0 {
			days = 0
		}
		s.retentionDays = days
	}
}

// WithClock replaces the store's clock. It exists so tests can write and query
// history deterministically; production code uses the default (time.Now).
func WithClock(clock func() time.Time) Option {
	return func(s *Store) {
		if clock != nil {
			s.clock = clock
		}
	}
}

// NewStore opens (creating if needed) a history directory.
func NewStore(dir string, opts ...Option) (*Store, error) {
	if strings.TrimSpace(dir) == "" {
		return nil, errors.New("history: store directory must not be empty")
	}

	s := &Store{
		dir:           dir,
		retentionDays: DefaultRetentionDays,
		clock:         time.Now,
	}
	for _, opt := range opts {
		if opt != nil {
			opt(s)
		}
	}

	if err := os.MkdirAll(s.dir, 0o755); err != nil {
		return nil, fmt.Errorf("history: create store directory %q: %w", s.dir, err)
	}
	return s, nil
}

// Dir returns the directory backing the store.
func (s *Store) Dir() string { return s.dir }

// RetentionDays returns the configured retention in days, or 0 when pruning is
// disabled.
func (s *Store) RetentionDays() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.retentionDays
}

// Now returns the store's current time using its configured clock.
func (s *Store) Now() time.Time {
	s.mu.RLock()
	clock := s.clock
	s.mu.RUnlock()
	if clock == nil {
		return time.Now()
	}
	return clock()
}

// Append writes one sample to today's (or the sample's own day's) segment.
//
// A zero Timestamp is filled in from the store's clock. The sample is encoded
// as a single newline-terminated JSON line and written with one O_APPEND write,
// so a crash can at worst leave a truncated final line that readers skip.
func (s *Store) Append(sample Sample) error {
	if sample.Timestamp == 0 {
		sample.Timestamp = s.Now().Unix()
	}

	line, err := json.Marshal(sample)
	if err != nil {
		return fmt.Errorf("history: encode sample: %w", err)
	}
	line = append(line, '\n')

	path := filepath.Join(s.dir, dayFile(sample.Timestamp))

	s.mu.Lock()
	defer s.mu.Unlock()

	// Best effort: a failed prune must never lose the sample being appended.
	_ = s.pruneLocked(false)

	f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
	if err != nil {
		return fmt.Errorf("history: open segment %q: %w", path, err)
	}

	if _, err := f.Write(line); err != nil {
		_ = f.Close()
		return fmt.Errorf("history: append to segment %q: %w", path, err)
	}
	if err := f.Close(); err != nil {
		return fmt.Errorf("history: close segment %q: %w", path, err)
	}
	return nil
}

// Prune deletes segments strictly older than now minus the retention window.
// Files in the store directory that are not segment names are left alone, and a
// store with pruning disabled keeps everything.
//
// Unlike the lazy cleanup Append performs once per UTC day, Prune always runs a
// full pass, so callers can force reclamation at any time.
func (s *Store) Prune() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.pruneLocked(true)
}

// pruneLocked runs a retention pass. Unless force is set it runs at most once
// per UTC day. s.mu must be held.
func (s *Store) pruneLocked(force bool) error {
	if s.retentionDays < 1 {
		return nil
	}
	now := s.clock()
	day := now.UTC().Format(dayFileLayout)
	if !force && day == s.lastPruneDay {
		return nil
	}
	// Record the attempt even if it fails so a broken directory does not make
	// every subsequent append retry the cleanup.
	s.lastPruneDay = day

	cutoff := now.UTC().AddDate(0, 0, -s.retentionDays).Format(dayFileLayout)

	entries, err := os.ReadDir(s.dir)
	if err != nil {
		return fmt.Errorf("history: read store directory %q: %w", s.dir, err)
	}
	var errs []error
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		day, ok := segmentDay(entry.Name())
		if !ok || day >= cutoff {
			continue
		}
		if err := os.Remove(filepath.Join(s.dir, entry.Name())); err != nil && !os.IsNotExist(err) {
			errs = append(errs, fmt.Errorf("history: remove segment %q: %w", entry.Name(), err))
		}
	}
	return errors.Join(errs...)
}

// read samples every segment overlapping [from, to] (Unix seconds, inclusive).
// Corrupt or truncated lines are skipped, not treated as errors, so a crash
// mid-write costs at most the one line it interrupted.
func (s *Store) read(from, to int64) ([]Sample, error) {
	entries, err := os.ReadDir(s.dir)
	if err != nil {
		return nil, fmt.Errorf("history: read store directory %q: %w", s.dir, err)
	}

	fromDay := time.Unix(from, 0).UTC().Format(dayFileLayout)
	toDay := time.Unix(to, 0).UTC().Format(dayFileLayout)

	names := make([]string, 0, len(entries))
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		day, ok := segmentDay(entry.Name())
		if !ok || day < fromDay || day > toDay {
			continue
		}
		names = append(names, entry.Name())
	}
	if len(names) == 0 {
		return nil, nil
	}

	// Estimate one sample per minute, capped for sparse or very long windows.
	const minutesPerDay = 24 * 60
	capacity := min(int64(min(len(names), DefaultRetentionDays)*minutesPerDay), to/60-from/60+1)
	samples := make([]Sample, 0, capacity)
	ordered := true
	var fallback Sample
	consume := func(line []byte) {
		line = bytes.TrimSpace(line)
		if len(line) == 0 {
			return
		}
		sample, ok := decodeSample(line)
		if !ok {
			fallback = Sample{}
			if err := json.Unmarshal(line, &fallback); err != nil {
				return
			}
			sample = fallback
		}
		if sample.Timestamp < from || sample.Timestamp > to {
			return
		}
		if n := len(samples); n > 0 && samples[n-1].Timestamp > sample.Timestamp {
			ordered = false
		}
		samples = append(samples, sample)
	}

	// os.ReadDir returns names in lexical (UTC day) order.
	reader := bufio.NewReaderSize(nil, readBufferBytes)
	for _, name := range names {
		if err := readSegment(filepath.Join(s.dir, name), reader, consume); err != nil {
			return nil, err
		}
	}

	// Concurrent appends can arrive out of order. Preserve same-second writes.
	if !ordered {
		sort.SliceStable(samples, func(i, j int) bool {
			return samples[i].Timestamp < samples[j].Timestamp
		})
	}
	return samples, nil
}

func readSegment(path string, reader *bufio.Reader, consume func([]byte)) error {
	f, err := os.Open(path)
	if err != nil {
		// A segment pruned between ReadDir and Open is simply gone.
		if os.IsNotExist(err) {
			return nil
		}
		return fmt.Errorf("history: open segment %q: %w", path, err)
	}
	defer func() { _ = f.Close() }()

	reader.Reset(f)
	if err := readLines(reader, consume); err != nil {
		return fmt.Errorf("history: read segment %q: %w", path, err)
	}
	return nil
}

// readLines calls fn for every newline-delimited line in reader, including a final
// line without a trailing newline (which is what a crash mid-write leaves
// behind). Lines larger than the read buffer are skipped instead of exhausting
// memory or aborting the read.
func readLines(reader *bufio.Reader, fn func([]byte)) error {
	var skipping bool
	for {
		chunk, err := reader.ReadSlice('\n')
		switch {
		case err == nil:
			if skipping {
				skipping = false // tail of an already-skipped over-long line
				break
			}
			fn(chunk)
		case errors.Is(err, bufio.ErrBufferFull):
			skipping = true
		case errors.Is(err, io.EOF):
			if !skipping && len(chunk) > 0 {
				fn(chunk)
			}
			return nil
		default:
			return err
		}
	}
}

// dayFile returns the segment file name for a Unix timestamp.
func dayFile(ts int64) string {
	return time.Unix(ts, 0).UTC().Format(dayFileLayout) + dayFileSuffix
}

// segmentDay extracts the UTC date from a segment file name.
func segmentDay(name string) (string, bool) {
	day, ok := strings.CutSuffix(name, dayFileSuffix)
	if !ok || len(day) != len(dayFileLayout) {
		return "", false
	}
	if _, err := time.Parse(dayFileLayout, day); err != nil {
		return "", false
	}
	return day, true
}
