package schedule

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"sort"
	"strings"
	"sync"
	"time"
)

// Event types passed to OnEvent. Daemon integrations are expected to forward
// these as SSE events / notifications.
const (
	// EventTriggered is emitted after a rule ran successfully, with a snapshot
	// of the rule including the updated LastRunAt. err is always nil.
	EventTriggered = "schedule.triggered"
	// EventError is emitted when a rule failed to execute, with a snapshot of
	// the rule including the updated LastError. err is the executor error.
	EventError = "schedule.error"
	// EventSkipped is emitted when a due run was deliberately not executed,
	// either because it was too far in the past (system slept through it) or
	// because the previous run of the same rule is still in flight. err is nil.
	EventSkipped = "schedule.skipped"
)

// DefaultStaleRunThreshold is how old a due run may be and still be executed.
//
// Missed-run policy, in full: when the engine notices a rule whose next run is
// in the past, the run is executed if it is at most this old. Anything older is
// treated as slept-through: the schedule is advanced to the next occurrence
// after now without executing and without replaying the backlog, so waking from
// a long sleep can never cause a storm of historical runs. The same check runs
// on the normal timer path and on HandleWakeUp.
const DefaultStaleRunThreshold = 2 * time.Minute

// idleWait bounds how long the timer sleeps when nothing is scheduled. The loop
// is nudged awake by any CRUD change, so this is only a safety net.
const idleWait = 24 * time.Hour

// Executor performs a rule's action. It is called with a context that is
// cancelled when the engine stops. Returning an error records LastError on the
// rule and emits EventError; nil clears LastError and emits EventTriggered.
type Executor func(ctx context.Context, rule Rule) error

// OnEvent observes scheduler activity. It is called from the goroutine that
// executed the rule, after the rule's bookkeeping has been persisted, so it
// must not block for long. A panic inside OnEvent is recovered and logged.
type OnEvent func(eventType string, rule Rule, err error)

// Option configures an Engine.
type Option func(*Engine)

// WithClock replaces the engine's time source. It is primarily useful in tests.
func WithClock(now func() time.Time) Option {
	return func(e *Engine) {
		if now != nil {
			e.now = now
		}
	}
}

// WithOnEvent installs the event hook.
func WithOnEvent(fn OnEvent) Option {
	return func(e *Engine) {
		e.onEvent = fn
	}
}

// WithStaleRunThreshold overrides DefaultStaleRunThreshold. Values <= 0 are
// ignored.
func WithStaleRunThreshold(d time.Duration) Option {
	return func(e *Engine) {
		if d > 0 {
			e.staleThreshold = d
		}
	}
}

// Engine owns the rule set, persists it, and fires due rules.
//
// All exported methods are safe for concurrent use. The engine keeps a single
// timer goroutine and never executes a rule while holding the lock, so a slow
// action cannot delay CRUD, Stop, or timer recalculation.
type Engine struct {
	storePath string
	exec      Executor
	onEvent   OnEvent
	now       func() time.Time

	staleThreshold time.Duration

	mu sync.Mutex
	// rules holds the authoritative rule set, keyed by ID.
	rules map[string]Rule
	// next holds the pending fire time per enabled rule. It is derived state:
	// it is never persisted and is rebuilt from Cron on load.
	next map[string]time.Time
	// inflight marks rules whose executor is currently running, so a slow
	// action cannot be started twice concurrently.
	inflight map[string]bool

	running  bool
	cancel   context.CancelFunc
	loopDone chan struct{}
	wakeCh   chan struct{}

	// wg tracks in-flight executions so Stop can wait for them.
	wg sync.WaitGroup
}

// NewEngine loads the rule store at storePath and returns a stopped engine.
// A missing store file is not an error. The engine does not run until Start is
// called; CRUD works either way.
func NewEngine(storePath string, exec Executor, opts ...Option) (*Engine, error) {
	if strings.TrimSpace(storePath) == "" {
		return nil, errors.New("schedule: store path is required")
	}
	if exec == nil {
		return nil, errors.New("schedule: executor is required")
	}

	e := &Engine{
		storePath:      storePath,
		exec:           exec,
		now:            time.Now,
		staleThreshold: DefaultStaleRunThreshold,
		rules:          make(map[string]Rule),
		next:           make(map[string]time.Time),
		inflight:       make(map[string]bool),
		wakeCh:         make(chan struct{}, 1),
	}
	for _, opt := range opts {
		if opt != nil {
			opt(e)
		}
	}

	rules, err := LoadRules(storePath)
	if err != nil {
		return nil, err
	}

	now := e.now()
	for _, r := range rules {
		if r.ID == "" {
			slog.Warn("schedule: dropping stored rule without id", "name", r.Name)
			continue
		}
		e.rules[r.ID] = r
		if t, ok := e.computeNext(r, now); ok {
			e.next[r.ID] = t
		}
	}

	return e, nil
}

// StorePath reports the file backing the rule set.
func (e *Engine) StorePath() string { return e.storePath }

// List returns every rule, sorted by name then ID, with NextRunAt populated for
// enabled rules that have a valid cron expression. The returned rules are deep
// copies: mutating them does not affect the engine.
func (e *Engine) List() []Rule {
	e.mu.Lock()
	defer e.mu.Unlock()

	out := make([]Rule, 0, len(e.rules))
	for id := range e.rules {
		out = append(out, e.viewLocked(id))
	}

	sort.Slice(out, func(i, j int) bool {
		if out[i].Name != out[j].Name {
			return out[i].Name < out[j].Name
		}
		return out[i].ID < out[j].ID
	})
	return out
}

// Get returns the rule with the given ID, with NextRunAt populated.
func (e *Engine) Get(id string) (Rule, bool) {
	e.mu.Lock()
	defer e.mu.Unlock()

	if _, ok := e.rules[id]; !ok {
		return Rule{}, false
	}
	return e.viewLocked(id), true
}

// viewLocked returns a deep copy of a stored rule with the computed NextRunAt,
// for handing to callers. The caller must hold e.mu.
func (e *Engine) viewLocked(id string) Rule {
	c := e.rules[id].clone()
	c.NextRunAt = nil
	if t, ok := e.next[id]; ok && !t.IsZero() {
		tt := t
		c.NextRunAt = &tt
	}
	return c
}

// Upsert validates and stores a rule, assigning a unique ID when rule.ID is
// empty, then persists the rule set. The stored rule is returned with its
// computed NextRunAt. An existing rule with the same ID is replaced; its
// LastRunAt/LastError are preserved unless the caller supplies them.
func (e *Engine) Upsert(rule Rule) (Rule, error) {
	rule = rule.Normalized()
	if err := rule.Validate(); err != nil {
		return Rule{}, err
	}

	e.mu.Lock()
	defer e.mu.Unlock()

	now := e.now()
	if rule.ID == "" {
		rule.ID = e.uniqueIDLocked(rule.Name)
	} else if prev, ok := e.rules[rule.ID]; ok {
		// Keep runtime bookkeeping when the caller leaves it out, so editing a
		// rule through the API does not erase its execution history.
		if rule.LastRunAt == nil {
			rule.LastRunAt = clonePtr(prev.LastRunAt)
		}
		if rule.LastError == "" {
			rule.LastError = prev.LastError
		}
	}
	// NextRunAt is always derived, whatever the caller sent.
	rule.NextRunAt = nil

	prev, existed := e.rules[rule.ID]
	prevNext, hadNext := e.next[rule.ID]

	e.rules[rule.ID] = rule
	e.recomputeNextLocked(rule, now)

	if err := e.persistLocked(); err != nil {
		// Roll back so memory never diverges from disk.
		if existed {
			e.rules[rule.ID] = prev
		} else {
			delete(e.rules, rule.ID)
		}
		if hadNext {
			e.next[rule.ID] = prevNext
		} else {
			delete(e.next, rule.ID)
		}
		return Rule{}, err
	}

	stored := e.viewLocked(rule.ID)
	e.nudge()
	return stored, nil
}

// Delete removes a rule and persists the change. It returns ErrNotFound when
// the ID does not exist.
func (e *Engine) Delete(id string) error {
	e.mu.Lock()
	defer e.mu.Unlock()

	prev, ok := e.rules[id]
	if !ok {
		return fmt.Errorf("%w: %s", ErrNotFound, id)
	}
	prevNext, hadNext := e.next[id]

	delete(e.rules, id)
	delete(e.next, id)

	if err := e.persistLocked(); err != nil {
		e.rules[id] = prev
		if hadNext {
			e.next[id] = prevNext
		}
		return err
	}

	e.nudge()
	return nil
}

// SetEnabled enables or disables a rule, persists the change and recalculates
// its next run. It returns ErrNotFound when the ID does not exist.
func (e *Engine) SetEnabled(id string, enabled bool) (Rule, error) {
	e.mu.Lock()
	defer e.mu.Unlock()

	prev, ok := e.rules[id]
	if !ok {
		return Rule{}, fmt.Errorf("%w: %s", ErrNotFound, id)
	}

	updated := prev.clone()
	updated.Enabled = enabled
	updated.NextRunAt = nil

	e.rules[id] = updated
	e.recomputeNextLocked(updated, e.now())

	if err := e.persistLocked(); err != nil {
		e.rules[id] = prev
		// Restore the previous schedule state.
		if prev.Enabled {
			if t, ok := e.computeNext(prev, e.now()); ok {
				e.next[id] = t
			}
		} else {
			delete(e.next, id)
		}
		return Rule{}, err
	}

	stored := e.viewLocked(id)
	e.nudge()
	return stored, nil
}

// Start launches the timer goroutine. It is safe to call more than once; calls
// after the first while running are no-ops. The engine stops when ctx is
// cancelled or when Stop is called.
func (e *Engine) Start(ctx context.Context) {
	e.mu.Lock()
	defer e.mu.Unlock()

	if e.running {
		return
	}

	runCtx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})

	e.running = true
	e.cancel = cancel
	e.loopDone = done

	go e.loop(runCtx, done)
}

// Stop halts the timer goroutine and waits for any in-flight executions to
// finish. It is idempotent and safe to call when the engine was never started.
func (e *Engine) Stop() {
	e.mu.Lock()
	cancel := e.cancel
	done := e.loopDone
	e.running = false
	e.cancel = nil
	e.loopDone = nil
	e.mu.Unlock()

	if cancel != nil {
		cancel()
	}
	if done != nil {
		<-done
	}
	// The loop has returned, so nothing can dispatch a new run: this wait only
	// covers executions that were already in flight.
	e.wg.Wait()
}

// HandleWakeUp must be called after the system wakes from sleep. It
// recalculates every pending run:
//
//   - runs that are still in the future are left untouched;
//   - runs that were missed by less than the stale threshold stay due, so the
//     loop executes them immediately;
//   - runs missed by more than the stale threshold are dropped and the schedule
//     advances to the next occurrence after now (EventSkipped), never replaying
//     the backlog.
func (e *Engine) HandleWakeUp() {
	now := e.now()

	var skipped []Rule

	e.mu.Lock()
	for id, r := range e.rules {
		if !r.Enabled {
			delete(e.next, id)
			continue
		}

		pending, ok := e.next[id]
		if !ok || pending.IsZero() {
			e.recomputeNextLocked(r, now)
			continue
		}
		if !pending.Before(now) {
			continue // still in the future
		}
		if now.Sub(pending) <= e.staleThreshold {
			continue // recently missed: let the loop run it now
		}

		sched, err := r.schedule()
		if err != nil {
			slog.Warn("schedule: rule has invalid cron, unscheduling",
				"id", id, "cron", r.Cron, "error", err)
			delete(e.next, id)
			continue
		}
		e.next[id] = sched.Next(now)
		skipped = append(skipped, r.clone())
	}
	e.mu.Unlock()

	for _, r := range skipped {
		slog.Info("schedule: skipping run missed during sleep",
			"id", r.ID, "name", r.Name, "cron", r.Cron)
		e.emit(EventSkipped, r, nil)
	}

	e.nudge()
}

// loop is the single timer goroutine.
func (e *Engine) loop(ctx context.Context, done chan struct{}) {
	defer func() {
		// If the loop ended because ctx was cancelled (rather than through
		// Stop), release the run state so Start can be called again.
		e.mu.Lock()
		if e.loopDone == done {
			e.running = false
			e.cancel = nil
			e.loopDone = nil
		}
		e.mu.Unlock()
		close(done)
	}()

	timer := time.NewTimer(idleWait)
	defer timer.Stop()

	for {
		e.mu.Lock()
		wait, scheduled := e.waitLocked()
		e.mu.Unlock()

		if !scheduled {
			wait = idleWait
		}
		resetTimer(timer, wait)

		select {
		case <-ctx.Done():
			stopTimer(timer)
			slog.Debug("schedule: engine stopped")
			return

		case <-e.wakeCh:
			// Rule set or clock changed: recompute the wait from scratch.
			stopTimer(timer)

		case <-timer.C:
			e.runDue(ctx)
		}
	}
}

// waitLocked returns how long to sleep until the earliest due rule.
func (e *Engine) waitLocked() (time.Duration, bool) {
	now := e.now()
	var earliest time.Time
	for id, r := range e.rules {
		if !r.Enabled {
			continue
		}
		t, ok := e.next[id]
		if !ok || t.IsZero() {
			continue
		}
		if earliest.IsZero() || t.Before(earliest) {
			earliest = t
		}
	}
	if earliest.IsZero() {
		return 0, false
	}
	wait := earliest.Sub(now)
	if wait < 0 {
		wait = 0
	}
	return wait, true
}

// runDue dispatches every rule whose pending run is due. The pending time is
// advanced before dispatch so a slow or failing action can never be retriggered
// for the same occurrence.
func (e *Engine) runDue(ctx context.Context) {
	now := e.now()

	var due, skipped []Rule

	e.mu.Lock()
	for id, r := range e.rules {
		if !r.Enabled {
			continue
		}
		pending, ok := e.next[id]
		if !ok || pending.IsZero() || pending.After(now) {
			continue
		}

		sched, err := r.schedule()
		if err != nil {
			slog.Warn("schedule: rule has invalid cron, unscheduling",
				"id", id, "cron", r.Cron, "error", err)
			delete(e.next, id)
			continue
		}
		e.next[id] = sched.Next(now)

		if now.Sub(pending) > e.staleThreshold {
			skipped = append(skipped, r.clone())
			continue
		}
		if e.inflight[id] {
			slog.Info("schedule: previous run still in flight, skipping occurrence",
				"id", id, "name", r.Name, "pending", pending)
			skipped = append(skipped, r.clone())
			continue
		}

		e.inflight[id] = true
		due = append(due, r.clone())
	}
	e.mu.Unlock()

	for _, r := range skipped {
		e.emit(EventSkipped, r, nil)
	}
	for _, r := range due {
		e.dispatch(ctx, r)
	}
}

// dispatch executes one rule in its own goroutine, tracked by the wait group.
func (e *Engine) dispatch(ctx context.Context, rule Rule) {
	e.wg.Add(1)

	go func() {
		defer e.wg.Done()

		startedAt := e.now()
		err := e.safeExec(ctx, rule)
		if err != nil {
			slog.Warn("schedule: rule execution failed",
				"id", rule.ID, "name", rule.Name, "action", rule.Action, "error", err)
		} else {
			slog.Debug("schedule: rule executed",
				"id", rule.ID, "name", rule.Name, "action", rule.Action)
		}

		e.mu.Lock()
		updated, ok := e.rules[rule.ID]
		if ok {
			// Only touch bookkeeping; leave concurrent edits to the action
			// parameters intact.
			at := startedAt
			updated.LastRunAt = &at
			if err != nil {
				updated.LastError = err.Error()
			} else {
				updated.LastError = ""
			}
			e.rules[rule.ID] = updated
			if persistErr := e.persistLocked(); persistErr != nil {
				slog.Warn("schedule: failed to persist run bookkeeping",
					"id", rule.ID, "error", persistErr)
			}
			rule = e.viewLocked(rule.ID)
		}
		delete(e.inflight, rule.ID)
		e.mu.Unlock()

		if err != nil {
			e.emit(EventError, rule, err)
		} else {
			e.emit(EventTriggered, rule, nil)
		}
	}()
}

func (e *Engine) safeExec(ctx context.Context, rule Rule) (err error) {
	defer func() {
		if rec := recover(); rec != nil {
			err = fmt.Errorf("schedule: executor panicked: %v", rec)
		}
	}()
	return e.exec(ctx, rule)
}

// emit calls the event hook, isolating the engine from panics inside it.
func (e *Engine) emit(eventType string, rule Rule, err error) {
	if e.onEvent == nil {
		return
	}
	defer func() {
		if rec := recover(); rec != nil {
			slog.Error("schedule: event hook panicked",
				"event", eventType, "id", rule.ID, "panic", rec)
		}
	}()
	e.onEvent(eventType, rule, err)
}

// persistLocked writes the current rule set. The caller must hold e.mu.
func (e *Engine) persistLocked() error {
	rules := make([]Rule, 0, len(e.rules))
	for _, r := range e.rules {
		rules = append(rules, r.clone())
	}
	sort.Slice(rules, func(i, j int) bool { return rules[i].ID < rules[j].ID })
	return SaveRules(e.storePath, rules)
}

// recomputeNextLocked rebuilds the pending time for one rule. The caller must
// hold e.mu.
func (e *Engine) recomputeNextLocked(rule Rule, now time.Time) {
	delete(e.next, rule.ID)
	if t, ok := e.computeNext(rule, now); ok {
		e.next[rule.ID] = t
	}
}

// computeNext derives the next fire time, reporting false when the rule is
// disabled, has no valid cron expression, or has no future occurrence.
func (e *Engine) computeNext(rule Rule, now time.Time) (time.Time, bool) {
	if !rule.Enabled {
		return time.Time{}, false
	}
	sched, err := rule.schedule()
	if err != nil {
		return time.Time{}, false
	}
	next := sched.Next(now)
	if next.IsZero() {
		return time.Time{}, false
	}
	return next, true
}

// uniqueIDLocked derives a readable, unique, validateID-safe id from name.
func (e *Engine) uniqueIDLocked(name string) string {
	base := slugify(name)
	if base == "" {
		base = "rule"
	}
	if len(base) > MaxIDLength-8 {
		base = strings.TrimRight(base[:MaxIDLength-8], "-.")
		if base == "" {
			base = "rule"
		}
	}

	candidate := base
	for i := 2; ; i++ {
		if _, taken := e.rules[candidate]; !taken {
			return candidate
		}
		candidate = fmt.Sprintf("%s-%d", base, i)
	}
}

// slugify lowercases s and keeps only [a-z0-9] runs joined by single dashes.
func slugify(s string) string {
	var b strings.Builder
	dash := false
	for _, c := range strings.ToLower(s) {
		switch {
		case c >= 'a' && c <= 'z', c >= '0' && c <= '9':
			if dash && b.Len() > 0 {
				b.WriteByte('-')
			}
			dash = false
			b.WriteRune(c)
		default:
			dash = true
		}
	}
	return b.String()
}

// nudge wakes the timer loop without blocking. It is safe to call before the
// engine is started: the signal is buffered and consumed by the first loop
// iteration.
func (e *Engine) nudge() {
	select {
	case e.wakeCh <- struct{}{}:
	default:
		// A wake-up is already queued; the loop will recompute everything.
	}
}

// resetTimer resets t to d, draining a possibly pending tick first.
func resetTimer(t *time.Timer, d time.Duration) {
	if d < 0 {
		d = 0
	}
	if !t.Stop() {
		select {
		case <-t.C:
		default:
		}
	}
	t.Reset(d)
}

func stopTimer(t *time.Timer) {
	if !t.Stop() {
		select {
		case <-t.C:
		default:
		}
	}
}

// Replace validates and persists the complete rule set before waking the timer.
func (e *Engine) Replace(rules []Rule) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	next := make(map[string]Rule, len(rules))
	for _, r := range rules {
		if err := r.Validate(); err != nil {
			return err
		}
		if _, exists := next[r.ID]; exists || r.ID == "" {
			return ErrInvalidRule
		}
		r.LastRunAt, r.LastError, r.NextRunAt = e.rules[r.ID].LastRunAt, e.rules[r.ID].LastError, nil
		next[r.ID] = r.clone()
	}
	old := e.rules
	e.rules = next
	if err := e.persistLocked(); err != nil {
		e.rules = old
		return err
	}
	clear(e.next)
	now := e.now()
	for _, r := range next {
		e.recomputeNextLocked(r, now)
	}
	e.nudge()
	return nil
}
