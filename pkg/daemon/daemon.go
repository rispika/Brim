package daemon

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/events"
	"github.com/charlie0129/batt/pkg/history"
	"github.com/charlie0129/batt/pkg/logging"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/powerui"
	"github.com/charlie0129/batt/pkg/schedule"
	"github.com/charlie0129/batt/pkg/smc"
)

// Daemon is one running batt daemon: its configuration, the system interfaces
// it drives, and all of its runtime state. New builds one, Run drives it.
//
// Nothing in this package is global, so tests build a Daemon per test against
// a simulated Mac and run in parallel.
type Daemon struct {
	conf config.Config

	smc        SMC
	native     powerui.Controller
	assertions SleepAssertions
	notifier   SleepNotifier
	battery    BatteryInfo

	activity  activityLog
	hub       *events.EventHub
	scheduler *Scheduler

	// These services are initialized before any daemon goroutines start.
	smart         smartRuntime
	historyStore  *history.Store
	ruleScheduler *schedule.Engine
	lowPower      lowpower.LowPowerController

	// euid reports the effective user id. Native charge control needs root.
	euid func() int

	// chargeControlMu guards capabilities and charger, which are set as a
	// pair at startup and whenever adapter mode is toggled at runtime. It is a
	// leaf lock.
	chargeControlMu sync.RWMutex
	capabilities    compatibility.Capabilities
	charger         chargeSwitch

	// transitionMu serializes policy changes with maintenance and calibration
	// admission. When multiple locks are needed, take transitionMu before
	// loopMu, then calibrationMu or adapterPolicyMu. Calibration may acquire
	// adapterPolicyMu while it restores or advances its workflow.
	transitionMu sync.Mutex

	// loopMu serializes maintenance passes and guards the loop state below.
	loopMu                       sync.Mutex
	maintainedChargingInProgress bool
	heatProtectionActive         bool
	heatPausedMode               compatibility.ChargeControlMode
	manualDischargeActive        bool
	autoDischargeActive          bool
	autoDischargeLimit           int
	magSafeSleepOff              bool
	lastHistorySample            time.Time
	lowPowerTracker              *lowpower.AutoTracker
	lowPowerManualOverride       bool
	// chargeControlStopped is set once shutdown has released charging. A
	// queued maintenance pass must not put the limit back before exit.
	chargeControlStopped bool
	// pendingNativeLimit is the native target macOS had accepted but not yet
	// applied at the last maintenance pass, or zero. Handlers read it without
	// waiting for a pass.
	pendingNativeLimit atomic.Int32
	// noDrainState describes whether the opt-in powerd policy is active,
	// waiting for foreign sleep assertions, or fell back to native control.
	noDrainState atomic.Pointer[noDrainStatus]
	// noDrainReloadPending records a saved policy whose powerd reload has not
	// completed. Saved policy absence alone must not mark a release complete.
	noDrainReloadPending atomic.Bool

	// loopDelay holds the maintain loop back around sleep and wake. See
	// holdMaintainLoop.
	loopDelay               sync.WaitGroup
	loopInterval            time.Duration
	loopRecorder            *TimeSeriesRecorder
	continuousLoopThreshold time.Duration
	// preSleepLoopDelay is how long the loop pauses after charging was
	// disabled for sleep; postSleepLoopDelay how long after wake.
	preSleepLoopDelay  time.Duration
	postSleepLoopDelay time.Duration
	lastWakeTime       time.Time
	lastPrintTime      time.Time
	lastStatus         loopStatus
	// liveObserved records that a maintenance pass has taken the baseline live
	// tuple, and lastLiveStatus is that tuple. Until then there is no previous
	// state to have changed from, and an unchanged tick publishes nothing.
	liveObserved   bool
	lastLiveStatus liveStatus

	calibrationMu         sync.Mutex
	calibrationState      *calibration.State
	calibrationStatePath  string
	lastCalibrationStatus calibrationStatus

	// adapterPolicyMu serializes adapter switches with the sleep policy that
	// protects them.
	adapterPolicyMu sync.Mutex
	holds           *sleepHolds
}

// New wires a daemon to conf and sys. It does not touch the hardware; Run and
// start do.
func New(conf config.Config, sys System) *Daemon {
	const loopInterval = 10 * time.Second
	d := &Daemon{
		conf:       conf,
		smc:        sys.SMC,
		native:     sys.NativeLimit,
		assertions: sys.Assertions,
		notifier:   sys.Notifier,
		battery:    sys.Battery,
		lowPower:   sys.LowPower,
		hub:        events.NewEventHub(),
		euid:       os.Geteuid,

		loopInterval:            loopInterval,
		loopRecorder:            NewTimeSeriesRecorder(60, loopInterval),
		continuousLoopThreshold: 1*time.Minute + 20*time.Second, // add 20s to be sure
		preSleepLoopDelay:       60 * time.Second,
		postSleepLoopDelay:      30 * time.Second,
		lastWakeTime:            time.Now(),

		calibrationState: &calibration.State{Phase: calibration.PhaseIdle},
		holds:            newSleepHolds(sys.Sleep),
	}
	// Default to the legacy charge keys until capabilities are detected.
	d.charger = chargeKeySwitch{d}
	d.scheduler = NewScheduler(d.runScheduledCalibration, d.scheduledCalibrationPreCheck, d.notifyScheduleUpcoming, d.notifyScheduleError)
	return d
}

// routes is the daemon's HTTP API.
func (d *Daemon) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /config", d.getConfig)
	mux.HandleFunc("GET /limit", d.getLimit)
	mux.HandleFunc("PUT /limit", d.setLimit)
	mux.HandleFunc("PUT /disable", d.setDisableFor)
	mux.HandleFunc("POST /charge-once/limit", d.postChargeOnceToLimit)
	mux.HandleFunc("POST /charge-once/full", d.postChargeOnceToFull)
	mux.HandleFunc("POST /charge-once/target", d.postChargeOnceToTarget)
	mux.HandleFunc("POST /charge-once/cancel", d.postCancelChargeOnce)
	mux.HandleFunc("PUT /lower-limit-delta", d.setLowerLimitDelta)
	mux.HandleFunc("PUT /prevent-idle-sleep", d.setPreventIdleSleep)
	mux.HandleFunc("PUT /disable-charging-pre-sleep", d.setDisableChargingPreSleep)
	mux.HandleFunc("PUT /prevent-system-sleep", d.setPreventSystemSleep)
	mux.HandleFunc("PUT /allow-display-sleep", d.setAllowDisplaySleep)
	mux.HandleFunc("PUT /prevent-sleep-on-adapter-disable", d.setPreventSleepOnAdapterDisable)
	mux.HandleFunc("PUT /adapter", d.setAdapter)
	mux.HandleFunc("PUT /adapter/disable", d.setAdapterDisableFor)
	mux.HandleFunc("GET /adapter", d.getAdapter)
	mux.HandleFunc("GET /charging", d.getCharging)
	mux.HandleFunc("GET /battery-info", d.getBatteryInfo)
	mux.HandleFunc("PUT /magsafe-led", d.setControlMagSafeLED)
	mux.HandleFunc("PUT /adapter-mode", d.setAdapterMode)
	mux.HandleFunc("PUT /no-drain", d.setNoDrain)
	mux.HandleFunc("GET /no-drain", d.getNoDrain)
	mux.HandleFunc("GET /current-charge", d.getCurrentCharge)
	mux.HandleFunc("GET /plugged-in", d.getPluggedIn)
	mux.HandleFunc("GET /charging-control-capable", d.getChargingControlCapable)
	mux.HandleFunc("GET /compatibility", d.getCompatibility)
	mux.HandleFunc("GET /version", d.getVersion)
	mux.HandleFunc("GET /system-charge-limit", d.systemChargeLimit)
	// Deprecated
	mux.HandleFunc("GET /power-telemetry", d.getPowerTelemetry)
	mux.HandleFunc("GET /telemetry", d.getUnifiedTelemetry)
	mux.HandleFunc("GET /event", d.getEventStream)
	mux.HandleFunc("GET /events/recent", d.getRecentEvents)

	// Calibration endpoints (status folded into /telemetry)
	mux.HandleFunc("POST /calibration/start", d.postStartCalibration)
	mux.HandleFunc("POST /calibration/pause", d.postPauseCalibration)
	mux.HandleFunc("POST /calibration/resume", d.postResumeCalibration)
	mux.HandleFunc("POST /calibration/cancel", d.postCancelCalibration)
	mux.HandleFunc("PUT /smart", d.updateSmart)
	mux.HandleFunc("GET /config/bundle", d.bundle)
	mux.HandleFunc("PUT /config/bundle", d.bundle)
	mux.HandleFunc("GET /archive", d.getArchive)
	mux.HandleFunc("PUT /schedule", d.setSchedule)
	mux.HandleFunc("PUT /schedule/postpone", d.postponeSchedule)
	mux.HandleFunc("PUT /schedule/skip", d.skipSchedule)

	// Calibration settings endpoints
	mux.HandleFunc("PUT /calibration/discharge-threshold", d.setCalibrationDischargeThreshold)
	mux.HandleFunc("PUT /calibration/hold-duration", d.setCalibrationHoldDurationMinutes)

	d.registerAutomationRoutes(mux)
	return accessLog(recoverPanics(mux))
}

// removeStaleSocket removes a unix socket file left behind by a daemon that was
// killed uncleanly, so a launchd-restarted daemon can bind again. It refuses to
// remove a socket that another daemon is still actively listening on.
func removeStaleSocket(path string) error {
	info, err := os.Stat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("stat socket %s: %w", path, err)
	}
	if info.Mode()&os.ModeSocket == 0 {
		return fmt.Errorf("%s exists and is not a socket; refusing to remove", path)
	}
	if c, derr := net.DialTimeout("unix", path, 500*time.Millisecond); derr == nil {
		_ = c.Close()
		return fmt.Errorf("another batt daemon is already listening on %s", path)
	}
	if err := os.Remove(path); err != nil {
		return fmt.Errorf("remove stale socket %s: %w", path, err)
	}
	slog.Info(fmt.Sprintf("removed stale unix socket %s left by a previous daemon", path))
	return nil
}

const SupportDir = "/Library/Application Support/Brim"

// Custom configs remain self-contained, including development and test instances.
func stateDir(configPath string) string {
	if configPath == "" || filepath.Clean(configPath) == "/etc/brim.json" {
		return SupportDir
	}
	return filepath.Dir(configPath)
}

// Run loads the config, opens the Apple SMC and runs a daemon on the real
// hardware until SIGINT or SIGTERM.
func Run(configPath string, unixSocketPath string, allowNonRoot bool) error {
	conf, err := config.NewFile(configPath)
	if err != nil {
		return fmt.Errorf("failed to parse config during startup: %w", err)
	}
	slog.Info("config loaded", "config", conf)

	// Open Apple SMC and detect the charge-control mechanism from key
	// presence before starting any loop, listener, scheduler, or API server.
	conn := smc.New()
	if err := conn.Open(); err != nil {
		return fmt.Errorf("open Apple SMC: %w", err)
	}

	d := New(conf, darwinSystem(conn))
	return d.Run(stateDir(configPath), unixSocketPath, allowNonRoot)
}

// start detects the hardware, reconciles persisted state with it and restores
// what a previous run left behind. It runs before any loop, listener or API
// server, so a failure leaves the hardware untouched.
func (d *Daemon) start(stateDir string) error {
	caps := d.detectCapabilities()
	if caps.NativeExactTargets && d.euid() != 0 {
		return fmt.Errorf("native macOS 27 charge control requires the root batt daemon")
	}
	d.setChargeControl(caps)
	slog.Info("detected hardware capabilities", capabilityLogAttrs(caps)...)
	d.disableUnsupportedConfiguredFeatures()

	statePath := func(name string) string {
		if stateDir == SupportDir {
			return migratePath("/etc", stateDir, name)
		}
		return filepath.Join(stateDir, name)
	}
	d.loadCalibrationState(statePath("batt.state.json"))
	if err := d.holds.init(statePath("batt.sleep.json")); err != nil {
		slog.Warn("failed to initialize sleep disabled state", "error", err)
	}
	d.disableUnsupportedCalibrationState()
	d.restoreCalibrationSleepAssertion()

	if err := d.ensureStartupSleepPolicy(); err != nil {
		return err
	}

	var err error
	d.smart.init(filepath.Join(stateDir, "smart.json"))
	d.historyStore, err = history.NewStore(statePath("history"))
	if err != nil {
		slog.Warn("battery history unavailable", "error", err)
	}
	d.ruleScheduler, err = schedule.NewEngine(statePath("schedules.json"), d.executeScheduleRule,
		schedule.WithOnEvent(d.handleScheduleEngineEvent))
	if err != nil {
		slog.Warn("automation schedules unavailable", "error", err)
	}
	if d.lowPower != nil {
		d.lowPowerTracker = lowpower.NewAutoTracker(d.lowPower, lowpower.ScopeBattery)
	}

	// Load persisted schedule from config
	if cronExpr := d.conf.Cron(); d.getCapabilities().Calibration && cronExpr != "" {
		if err := d.scheduler.Schedule(cronExpr); err != nil {
			slog.Warn("failed to restore schedule from config", "error", err)
		} else {
			d.scheduler.Start()
			slog.Info("restored schedule from config", "cron", cronExpr)
		}
	}
	return nil
}

// Run starts the daemon and blocks until SIGINT or SIGTERM, then hands the
// hardware back to macOS.
func (d *Daemon) Run(stateDir string, unixSocketPath string, allowNonRoot bool) error {
	if stateDir == SupportDir {
		if err := prepareSupportDir(stateDir); err != nil {
			_ = d.smc.Close()
			return err
		}
	}
	if err := d.start(stateDir); err != nil {
		_ = d.smc.Close()
		return err
	}
	defer d.scheduler.Stop()

	srv := &http.Server{
		Handler: d.routes(),
	}

	// A daemon killed uncleanly (SIGKILL, panic, power loss) leaves its unix
	// socket file behind. bind() then fails with EADDRINUSE and, because
	// launchd keeps restarting us, traps the daemon in a crash loop that never
	// recovers — leaving the charge limit unenforced (and, in adapter mode, the
	// adapter cut and the Mac on battery). launchd runs a single instance, so
	// no live daemon owns the path here; remove a stale socket before binding.
	if err := removeStaleSocket(unixSocketPath); err != nil {
		_ = d.smc.Close()
		return err
	}

	// Create the socket to listen on:
	l, err := net.Listen("unix", unixSocketPath)
	if err != nil {
		_ = d.smc.Close()
		return fmt.Errorf("listen on %s: %w", unixSocketPath, err)
	}

	allowConsole := d.conf.AllowNonRootAccess() || allowNonRoot
	if err := secureSocket(unixSocketPath, allowConsole); err != nil {
		_ = l.Close()
		_ = d.smc.Close()
		return err
	}
	srv.ConnContext = peerContext
	srv.Handler = authorizeRequests(srv.Handler, allowConsole)

	// Register signals before starting goroutines that can take hardware ownership.
	sigc := make(chan os.Signal, 1)
	signal.Notify(sigc, syscall.SIGINT, syscall.SIGTERM)
	defer signal.Stop(sigc)
	reloadSignal := make(chan os.Signal, 1)
	signal.Notify(reloadSignal, syscall.SIGHUP)
	defer signal.Stop(reloadSignal)

	// Serve HTTP on unix socket
	go func() {
		slog.Info(fmt.Sprintf("http server listening on %s", l.Addr().String()))
		if err := srv.Serve(l); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logging.Fatal("http server failed", "error", err)
		}
	}()

	// Always listen: the callbacks no-op unless batt actively controls charging,
	// and this lets a runtime adapter-mode toggle get working sleep hooks.
	go func() {
		if err := d.notifier.Listen(daemonSleepHandler{d}); err != nil {
			slog.Error("failed to listen to system sleep notifications", "error", err)
			os.Exit(1)
		}
	}()

	loopCtx, stopLoop := context.WithCancel(context.Background())
	defer stopLoop()
	go func() {
		slog.Debug("main loop starts")
		d.runLoop(loopCtx)
	}()

	if d.ruleScheduler != nil {
		d.ruleScheduler.Start(loopCtx)
	}

	var sig os.Signal
	for sig == nil {
		select {
		case sig = <-sigc:
		case <-reloadSignal:
			if err := d.reload(); err != nil {
				slog.Error("failed to reload config safely", "error", err)
			} else {
				slog.Info("config reloaded")
			}
		}
	}
	slog.Info(fmt.Sprintf("caught signal \"%s\": shutting down.", sig))

	slog.Info("gracefully shutting down http server")
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	err = srv.Shutdown(ctx)
	if err != nil {
		slog.Error("failed to gracefully shutdown http server, closing it immediately", "error", err)
		_ = srv.Close()
	}
	cancel()

	slog.Info("stopping listening notifications")
	d.notifier.Stop()
	stopLoop()
	if d.ruleScheduler != nil {
		d.ruleScheduler.Stop()
	}
	d.scheduler.Stop()

	cleanupErr := d.shutdown()
	slog.Info("exiting")
	return cleanupErr
}

// reload re-reads the config file, as on SIGHUP, and applies the parts of it
// that take effect without a restart.
func (d *Daemon) reload() error {
	d.transitionMu.Lock()
	defer d.transitionMu.Unlock()
	previousLimit := d.conf.UpperLimit()
	previousTarget := d.conf.ChargeOnceTarget()
	previousPreventSleep := d.conf.PreventSystemSleep()
	if err := d.conf.Load(); err != nil {
		return err
	}
	d.disableUnsupportedConfiguredFeatures()
	if limit := d.conf.UpperLimit(); limit != previousLimit {
		d.activity.record("limit", "Charge limit changed", fmt.Sprintf("%d%% to %d%%", previousLimit, limit))
	}
	if previousTarget != 0 && d.conf.ChargeOnceTarget() == 0 {
		d.reportSupersededChargeOnce(previousTarget, "configuration reloaded")
	}
	if err := d.reconcileReloadedSleepPolicy(); err != nil {
		return err
	}
	// A config reload can disable protection while it owns a hardware switch.
	d.loopMu.Lock()
	enforce := previousPreventSleep || d.conf.PreventSystemSleep() || d.heatProtectionActive || d.autoDischargeActive || d.conf.HeatProtectionEnabled() ||
		d.conf.AutoDischarge() || (d.lowPowerTracker != nil && (d.lowPowerTracker.Owned() ||
		d.conf.LowPowerModeOnDischarge() || d.conf.LowPowerModeOnBattery()))
	d.loopMu.Unlock()
	if enforce {
		d.maintainLoopForced()
	}
	return nil
}

// shutdown hands charging, the adapter, sleep and the MagSafe LED back to
// macOS and closes the SMC connection. It is the last thing Run does.
func (d *Daemon) shutdown() error {
	cleanupErr := d.releaseHardwareOnExit()
	if err := d.assertions.AllowSleepOnAC(); err != nil {
		slog.Error("failed to remove PM assertion before exiting", "error", err)
	}
	if err := d.assertions.AllowCalibrationSleep(); err != nil {
		slog.Error("failed to remove calibration sleep assertion before exiting", "error", err)
	}

	slog.Info("closing smc connection")
	if err := d.smc.Close(); err != nil {
		slog.Error("failed to close smc connection", "error", err)
		cleanupErr = errors.Join(cleanupErr, err)
	}
	return cleanupErr
}

func (d *Daemon) reconcileReloadedSleepPolicy() error {
	if !d.adapterSleepPolicyCapable() {
		return nil
	}
	if err := d.reconcileAdapterSleepPolicy(); err != nil {
		return d.restoreAdapterAfterPolicyError(err)
	}
	return nil
}

// ensureStartupSleepPolicy reconciles the sleep hold with the adapter state
// before the daemon serves requests. An unusable snapshot file does not stop the
// daemon: the charge limit does not depend on it. The file stays in place, no
// hold can be taken while it exists, and wall power is already restored when
// protection was missing. Every other failure stops the start.
func (d *Daemon) ensureStartupSleepPolicy() error {
	err := d.reconcileStartupSleepPolicy()
	var snapshotErr *sleepSnapshotError
	if errors.As(err, &snapshotErr) {
		slog.Error(fmt.Sprintf("ignoring the unusable sleep snapshot %s; batt starts without it and cannot hold sleep until it is fixed or removed. If the Mac no longer sleeps, run `sudo pmset -a disablesleep 0`", snapshotErr.path), "error", err)
		return nil
	}
	return err
}

func (d *Daemon) reconcileStartupSleepPolicy() error {
	if d.adapterSleepPolicyCapable() {
		if err := d.reconcileAdapterSleepPolicy(); err != nil {
			return fmt.Errorf("startup: %w", d.restoreAdapterAfterPolicyError(err))
		}
		return nil
	}
	if err := d.holds.restorePending(); err != nil {
		return fmt.Errorf("failed to restore pending sleep-disabled state during startup: %w", err)
	}
	return nil
}

// releaseHardwareOnExit hands charging, the adapter, sleep and the MagSafe
// LED back to macOS before the SMC connection is closed.
func (d *Daemon) releaseHardwareOnExit() error {
	var cleanupErr error
	if err := d.stopChargeControl(); err != nil {
		slog.Error("failed to reset charge control before exiting", "error", err)
		cleanupErr = errors.Join(cleanupErr, err)
	}

	if err := d.shutdownAdapterAndSleep(); err != nil {
		slog.Error("failed to restore adapter/sleep state before exiting", "error", err)
		cleanupErr = errors.Join(cleanupErr, err)
	}

	if err := d.releaseMagSafeLEDOnExit(); err != nil {
		slog.Error("failed to return MagSafe LED control to the system before exiting", "error", err)
		cleanupErr = errors.Join(cleanupErr, err)
	}
	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	if d.lowPowerTracker != nil {
		if _, err := d.lowPowerTracker.Release(); err != nil {
			slog.Error("failed to release automatic Low Power Mode", "error", err)
			cleanupErr = errors.Join(cleanupErr, err)
		}
	}
	return cleanupErr
}

func (d *Daemon) shutdownAdapterAndSleep() error {
	d.loopMu.Lock()
	defer d.loopMu.Unlock()
	if d.adapterSleepPolicyCapable() || d.autoDischargeActive {
		if err := d.enableAdapter(); err != nil {
			slog.Error("failed to re-enable adapter before exiting", "error", err)
			return err
		}
	}
	d.autoDischargeActive = false
	if err := d.holds.releaseAll(); err != nil {
		slog.Error("failed to restore SleepDisabled before exiting", "error", err)
		return err
	}
	return nil
}

// stateChangedReasons name what a state.changed event announces. Clients use
// them to decide which part of their state needs refreshing.
const (
	stateChangedTelemetryUpdated  = "telemetry.updated"
	stateChangedLimitUpdated      = "limit.updated"
	stateChangedDisableUpdated    = "disable.updated"
	stateChangedLowerLimitUpdated = "lower_limit.updated"
	stateChangedSleepConfig       = "sleep_config.updated"
	stateChangedAdapterUpdated    = "adapter.updated"
	stateChangedMagSafeUpdated    = "magsafe.updated"
	stateChangedAdapterMode       = "adapter_mode.updated"
	stateChangedNoDrainUpdated    = "no_drain.updated"
	stateChangedChargeOnceUpdated = "charge_once.updated"
	stateChangedTimerElapsed      = "timer.elapsed"
)

// publishStateChanged tells every event stream subscriber that daemon state or
// configuration changed. It is cheap: publishing without subscribers only
// marshals the payload.
func (d *Daemon) publishStateChanged(reason string) {
	d.hub.Publish(events.StateChanged, events.StateChangedEvent{
		Reason: reason,
		Ts:     time.Now().Unix(),
	})
}
