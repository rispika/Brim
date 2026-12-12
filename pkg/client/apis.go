package client

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	pkgerrors "github.com/pkg/errors"

	"github.com/charlie0129/batt/pkg/calibration"
	"github.com/charlie0129/batt/pkg/compatibility"
	"github.com/charlie0129/batt/pkg/config"
	"github.com/charlie0129/batt/pkg/events"
	"github.com/charlie0129/batt/pkg/history"
	"github.com/charlie0129/batt/pkg/lowpower"
	"github.com/charlie0129/batt/pkg/powerinfo"
	"github.com/charlie0129/batt/pkg/schedule"
)

func (c *Client) SetLimit(l int) (string, error) {
	return c.Put("/limit", strconv.Itoa(l))
}

func (c *Client) DisableFor(d time.Duration) (string, error) {
	return c.Put("/disable", strconv.Quote(d.String()))
}

// ChargeOnceToLimit starts a one-time charge to the configured upper limit.
func (c *Client) ChargeOnceToLimit() (string, error) {
	return c.Send("POST", "/charge-once/limit", "")
}

// ChargeOnceToFull starts a one-time charge to 100%.
func (c *Client) ChargeOnceToFull() (string, error) {
	return c.Send("POST", "/charge-once/full", "")
}

// ChargeOnceToTarget starts a one-time charge to a custom percentage.
func (c *Client) ChargeOnceToTarget(target int) (string, error) {
	return c.Send("POST", "/charge-once/target", fmt.Sprintf(`{"target":%d}`, target))
}

// CancelChargeOnce stops a running one-time charge.
func (c *Client) CancelChargeOnce() (string, error) {
	return c.Send("POST", "/charge-once/cancel", "")
}

func (c *Client) SetAdapter(enabled bool) (string, error) {
	return c.Put("/adapter", strconv.FormatBool(enabled))
}

func (c *Client) DisableAdapterFor(d time.Duration) (string, error) {
	return c.Put("/adapter/disable", strconv.Quote(d.String()))
}

func (c *Client) GetAdapter() (bool, error) {
	ret, err := c.Get("/adapter")
	if err != nil {
		return false, pkgerrors.Wrapf(err, "failed to get power adapter status")
	}
	return parseBoolResponse(ret)
}

func (c *Client) SetLowerLimitDelta(delta int) (string, error) {
	return c.Put("/lower-limit-delta", strconv.Itoa(delta))
}

func (c *Client) SetPreventIdleSleep(enabled bool) (string, error) {
	return c.Put("/prevent-idle-sleep", strconv.FormatBool(enabled))
}

func (c *Client) SetDisableChargingPreSleep(enabled bool) (string, error) {
	return c.Put("/disable-charging-pre-sleep", strconv.FormatBool(enabled))
}

func (c *Client) SetPreventSystemSleep(enabled bool) (string, error) {
	return c.Put("/prevent-system-sleep", strconv.FormatBool(enabled))
}

// SetAllowDisplaySleep sets whether the display can sleep during maintained charging.
func (c *Client) SetAllowDisplaySleep(enabled bool) (string, error) {
	return c.Put("/allow-display-sleep", strconv.FormatBool(enabled))
}

func (c *Client) SetPreventSleepOnAdapterDisable(enabled bool) (string, error) {
	return c.Put("/prevent-sleep-on-adapter-disable", strconv.FormatBool(enabled))
}

func (c *Client) SetAdapterMode(enabled bool) (string, error) {
	return c.Put("/adapter-mode", strconv.FormatBool(enabled))
}

// NoDrainStatus describes the saved opt-in and whether its powerd policy is
// active or waiting for other applications' sleep assertions to end.
type NoDrainStatus struct {
	Enabled bool   `json:"enabled"`
	Phase   string `json:"phase"`
	Message string `json:"message,omitempty"`
}

func (c *Client) SetNoDrain(enabled bool) (string, error) {
	return c.Put("/no-drain", strconv.FormatBool(enabled))
}

func (c *Client) GetNoDrain() (*NoDrainStatus, error) {
	ret, err := c.Get("/no-drain")
	if err != nil {
		return nil, err
	}
	var status NoDrainStatus
	if err := json.Unmarshal([]byte(ret), &status); err != nil {
		return nil, err
	}
	return &status, nil
}

func (c *Client) SetControlMagSafeLED(mode config.ControlMagSafeMode) (string, error) {
	payload, err := json.Marshal(mode)
	if err != nil {
		return "", err
	}
	return c.Put("/magsafe-led", string(payload))
}

func (c *Client) GetCharging() (bool, error) {
	ret, err := c.Get("/charging")
	if err != nil {
		return false, pkgerrors.Wrapf(err, "failed to get charging status")
	}
	return parseBoolResponse(ret)
}

func (c *Client) GetPluggedIn() (bool, error) {
	ret, err := c.Get("/plugged-in")
	if err != nil {
		return false, pkgerrors.Wrapf(err, "failed to check if you are plugged in")
	}
	return parseBoolResponse(ret)
}

func (c *Client) GetCurrentCharge() (int, error) {
	ret, err := c.Get("/current-charge")
	if err != nil {
		return 0, pkgerrors.Wrapf(err, "failed to get current charge")
	}
	currentCharge, err := strconv.Atoi(ret)
	if err != nil {
		return 0, pkgerrors.Wrapf(err, "failed to unmarshal current charge")
	}
	return currentCharge, nil
}

func (c *Client) GetBatteryInfo() (*powerinfo.Battery, error) {
	ret, err := c.Get("/battery-info")
	if err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to get battery info")
	}

	var bat powerinfo.Battery
	if err := json.Unmarshal([]byte(ret), &bat); err != nil {
		return nil, fmt.Errorf("failed to unmarshal battery info: %w", err)
	}

	return &bat, nil
}

func (c *Client) GetChargingControlCapable() (bool, error) {
	ret, err := c.Get("/charging-control-capable")
	if err != nil {
		return false, pkgerrors.Wrapf(err, "failed to get charging control capability")
	}

	capable, err := strconv.ParseBool(ret)
	if err != nil {
		return false, pkgerrors.Wrapf(err, "failed to parse charging control capability response")
	}

	return capable, nil
}

// GetCompatibility returns detailed hardware-dependent daemon capabilities.
func (c *Client) GetCompatibility() (*compatibility.Capabilities, error) {
	ret, err := c.Get("/compatibility")
	if err != nil {
		return nil, pkgerrors.Wrap(err, "failed to get compatibility")
	}
	var capabilities compatibility.Capabilities
	if err := json.Unmarshal([]byte(ret), &capabilities); err != nil {
		return nil, pkgerrors.Wrap(err, "failed to unmarshal compatibility")
	}
	return &capabilities, nil
}

func (c *Client) GetConfig() (*config.RawFileConfig, error) {
	ret, err := c.Get("/config")
	if err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to get config")
	}

	var conf config.RawFileConfig
	if err := json.Unmarshal([]byte(ret), &conf); err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to unmarshal config")
	}

	return &conf, nil
}

func (c *Client) GetVersion() (string, error) {
	ret, err := c.Get("/version")
	if err != nil {
		return "", pkgerrors.Wrapf(err, "failed to get version")
	}
	// Remove "" around JSON string. I don't want to use a JSON decoder just for this.
	ret = ret[1 : len(ret)-1] // remove the surrounding quotes
	return ret, nil
}

func (c *Client) GetPowerTelemetry() (*powerinfo.PowerTelemetry, error) {
	ret, err := c.Get("/power-telemetry")
	if err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to get power telemetry")
	}

	var info powerinfo.PowerTelemetry
	if err := json.Unmarshal([]byte(ret), &info); err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to unmarshal power telemetry")
	}
	return &info, nil
}

// SmartSummary intentionally excludes profile conditions and SSIDs from CLI output.
type SmartSummary struct {
	Active     string  `json:"active,omitempty"`
	Paused     bool    `json:"paused"`
	Deficit    bool    `json:"deficit"`
	Bottleneck bool    `json:"bottleneck"`
	Input      float64 `json:"input"`
	Load       float64 `json:"load"`
	Plan       *struct {
		Deadline int64 `json:"deadline"`
		Start    int64 `json:"start"`
		Target   int   `json:"target"`
	} `json:"plan,omitempty"`
}

// TelemetryResponse represents unified telemetry returned from the daemon.
type TelemetryResponse struct {
	State *struct {
		Smart      *SmartSummary `json:"smart"`
		UpperLimit int           `json:"upperLimit"`
		LowerLimit int           `json:"lowerLimit"`
	} `json:"state,omitempty"`
	Power       *powerinfo.PowerTelemetry `json:"power,omitempty"`
	Calibration *calibration.Status       `json:"calibration,omitempty"`
}

// GetTelemetry fetches unified telemetry; set power or calibration to false to exclude.
func (c *Client) GetTelemetry(includePower, includeCalibration bool) (*TelemetryResponse, error) {
	// Build query params: default include if true
	q := ""
	if !includePower {
		q += "power=0&"
	}
	if !includeCalibration {
		q += "calibration=0&"
	}
	if len(q) > 0 {
		q = "?" + q[:len(q)-1]
	}
	ret, err := c.Get("/telemetry" + q)
	if err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to get unified telemetry")
	}
	var tr TelemetryResponse
	if err := json.Unmarshal([]byte(ret), &tr); err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to unmarshal unified telemetry")
	}
	return &tr, nil
}

// SubscribeEvents connects to /event and streams SSE events.
// It will auto-reconnect until ctx is canceled. Returned channel is closed on ctx.Done().
func (c *Client) SubscribeEvents(ctx context.Context) <-chan events.Event {
	ch := make(chan events.Event, 32)
	go func() {
		defer close(ch)
		retry := 3 * time.Second
		for {
			if ctx.Err() != nil {
				return
			}

			req, err := http.NewRequestWithContext(ctx, "GET", "http://unix/event", nil)
			if err != nil {
				slog.Warn("SSE request build failed; retrying", "error", err)
				select {
				case <-time.After(retry):
				case <-ctx.Done():
					return
				}
				continue
			}
			resp, err := c.httpClient.Do(req)
			if err != nil {
				slog.Warn("SSE connect failed; retrying", "error", err)
				select {
				case <-time.After(retry):
				case <-ctx.Done():
					return
				}
				continue
			}

			reader := bufio.NewReader(resp.Body)
			var curName string
			var curData strings.Builder

			flushFrame := func() {
				if curName == "" || curData.Len() == 0 {
					curName = ""
					curData.Reset()
					return
				}
				payload := json.RawMessage([]byte(curData.String()))
				select {
				case ch <- events.Event{Name: curName, Data: payload}:
				default:
					// drop if slow
				}
				curName = ""
				curData.Reset()
			}

		loop:
			for {
				select {
				case <-ctx.Done():
					_ = resp.Body.Close()
					return
				default:
					line, err := reader.ReadString('\n')
					if err != nil {
						_ = resp.Body.Close()
						slog.Debug("SSE stream ended", "error", err)
						break loop
					}
					line = strings.TrimRight(line, "\r\n")
					if len(line) == 0 { // frame end
						flushFrame()
						continue
					}
					if strings.HasPrefix(line, ":") {
						continue
					}
					if strings.HasPrefix(line, "retry:") {
						// parse retry ms if provided
						v := strings.TrimSpace(strings.TrimPrefix(line, "retry:"))
						if ms, err := time.ParseDuration(v + "ms"); err == nil && ms > 0 {
							retry = ms
						}
						continue
					}
					if strings.HasPrefix(line, "event:") {
						curName = strings.TrimSpace(strings.TrimPrefix(line, "event:"))
						continue
					}
					if strings.HasPrefix(line, "data:") {
						if curData.Len() > 0 {
							curData.WriteByte('\n')
						}
						curData.WriteString(strings.TrimSpace(strings.TrimPrefix(line, "data:")))
						continue
					}
				}
			}

			time.Sleep(retry)
		}
	}()
	return ch
}

func (c *Client) StartCalibration() (string, error) {
	return c.Send("POST", "/calibration/start", "")
}

func (c *Client) PauseCalibration() (string, error) { return c.Send("POST", "/calibration/pause", "") }
func (c *Client) ResumeCalibration() (string, error) {
	return c.Send("POST", "/calibration/resume", "")
}
func (c *Client) CancelCalibration() (string, error) {
	return c.Send("POST", "/calibration/cancel", "")
}

type scheduleResponse struct {
	OK       bool        `json:"ok"`
	NextRuns []time.Time `json:"next_runs"`
}

func (c *Client) Schedule(cronExpr string) ([]time.Time, error) {
	body, err := c.Put("/schedule", strconv.Quote(cronExpr))
	if err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to set cron expression")
	}
	var resp scheduleResponse
	if err := json.Unmarshal([]byte(body), &resp); err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to read next runs")
	}
	return resp.NextRuns, nil
}

func (c *Client) PostponeSchedule(d time.Duration) (string, error) {
	return c.Put("/schedule/postpone", strconv.Quote(d.String()))
}

func (c *Client) SkipSchedule() (string, error) {
	return c.Put("/schedule/skip", "")
}

func (c *Client) SetCalibrationDischargeThreshold(threshold int) (string, error) {
	return c.Put("/calibration/discharge-threshold", strconv.Itoa(threshold))
}

func (c *Client) SetCalibrationHoldDurationMinutes(minutes int) (string, error) {
	return c.Put("/calibration/hold-duration", strconv.Itoa(minutes))
}

// HeatProtectionRequest is the body of PUT /heat-protection. Nil optionals are
// omitted so the daemon keeps its current value.
type HeatProtectionRequest struct {
	Enabled     bool     `json:"enabled"`
	ThresholdC  *float64 `json:"thresholdC,omitempty"`
	HysteresisC *float64 `json:"hysteresisC,omitempty"`
}

// AutoDischargeRequest is the body of PUT /auto-discharge.
type AutoDischargeRequest struct {
	Enabled    bool `json:"enabled"`
	MinBattery *int `json:"minBattery,omitempty"`
}

// LowPowerModeRequest is the body of PUT /low-power-mode.
type LowPowerModeRequest struct {
	Scope   lowpower.Scope `json:"scope"`
	Enabled bool           `json:"enabled"`
}

// LowPowerModeAutoRequest is the body of PUT /low-power-mode/auto.
type LowPowerModeAutoRequest struct {
	BelowPercent *int  `json:"belowPercent,omitempty"`
	OnDischarge  *bool `json:"onDischarge,omitempty"`
	OnBattery    *bool `json:"onBattery,omitempty"`
}

// SetHeatProtection enables or disables heat protection. A nil threshold or
// hysteresis keeps the configured value.
func (c *Client) SetHeatProtection(enabled bool, thresholdC, hysteresisC *float64) (string, error) {
	payload, err := json.Marshal(HeatProtectionRequest{
		Enabled:     enabled,
		ThresholdC:  thresholdC,
		HysteresisC: hysteresisC,
	})
	if err != nil {
		return "", pkgerrors.Wrap(err, "failed to encode heat protection request")
	}
	return c.Put("/heat-protection", string(payload))
}

// SetAutoDischarge enables or disables automatic discharge. A nil minBattery
// keeps the configured battery floor.
func (c *Client) SetAutoDischarge(enabled bool, minBattery *int) (string, error) {
	payload, err := json.Marshal(AutoDischargeRequest{Enabled: enabled, MinBattery: minBattery})
	if err != nil {
		return "", pkgerrors.Wrap(err, "failed to encode auto-discharge request")
	}
	return c.Put("/auto-discharge", string(payload))
}

// SetMagSafeLEDSleepOff controls whether the MagSafe LED is turned off during
// sleep.
func (c *Client) SetMagSafeLEDSleepOff(enabled bool) (string, error) {
	payload, err := json.Marshal(enabled)
	if err != nil {
		return "", pkgerrors.Wrap(err, "failed to encode MagSafe LED sleep request")
	}
	return c.Put("/magsafe-led/sleep-off", string(payload))
}

// GetLowPowerMode reports the Low Power Mode state macOS holds.
func (c *Client) GetLowPowerMode() (*lowpower.Status, error) {
	ret, err := c.Get("/low-power-mode")
	if err != nil {
		return nil, pkgerrors.Wrap(err, "failed to get Low Power Mode status")
	}
	var status lowpower.Status
	if err := json.Unmarshal([]byte(ret), &status); err != nil {
		return nil, pkgerrors.Wrap(err, "failed to unmarshal Low Power Mode status")
	}
	return &status, nil
}

// SetLowPowerMode turns Low Power Mode on or off for one power source scope.
func (c *Client) SetLowPowerMode(scope lowpower.Scope, enabled bool) (string, error) {
	if scope == "" {
		scope = lowpower.ScopeAll
	}
	payload, err := json.Marshal(LowPowerModeRequest{Scope: scope, Enabled: enabled})
	if err != nil {
		return "", pkgerrors.Wrap(err, "failed to encode Low Power Mode request")
	}
	return c.Put("/low-power-mode", string(payload))
}

// SetPowerMode selects a macOS power profile for one power source scope.
func (c *Client) SetPowerMode(scope lowpower.Scope, mode lowpower.PowerMode) (string, error) {
	if scope == "" {
		scope = lowpower.ScopeAll
	}
	payload, err := json.Marshal(struct {
		Scope lowpower.Scope     `json:"scope"`
		Mode  lowpower.PowerMode `json:"mode"`
	}{Scope: scope, Mode: mode})
	if err != nil {
		return "", pkgerrors.Wrap(err, "failed to encode power mode request")
	}
	return c.Put("/low-power-mode", string(payload))
}

// SetLowPowerModeAuto configures automatic Low Power Mode. Nil optionals keep
// the configured rule.
func (c *Client) SetLowPowerModeAuto(onDischarge, onBattery *bool) (string, error) {
	return c.ConfigureLowPowerMode(LowPowerModeAutoRequest{OnDischarge: onDischarge, OnBattery: onBattery})
}

func (c *Client) ConfigureLowPowerMode(req LowPowerModeAutoRequest) (string, error) {
	payload, err := json.Marshal(req)
	if err != nil {
		return "", pkgerrors.Wrap(err, "failed to encode automatic Low Power Mode request")
	}
	return c.Put("/low-power-mode/auto", string(payload))
}

// GetHistory queries the battery history. An empty range defaults to 24h and a
// non-positive maxPoints defaults to the daemon's own default.
func (c *Client) GetHistory(rangeSpec string, maxPoints int) (*history.QueryResult, error) {
	query := url.Values{}
	if rangeSpec != "" {
		query.Set("range", rangeSpec)
	}
	if maxPoints > 0 {
		query.Set("maxPoints", strconv.Itoa(maxPoints))
	}
	path := "/history"
	if encoded := query.Encode(); encoded != "" {
		path += "?" + encoded
	}
	ret, err := c.Get(path)
	if err != nil {
		return nil, pkgerrors.Wrap(err, "failed to get battery history")
	}
	var result history.QueryResult
	if err := json.Unmarshal([]byte(ret), &result); err != nil {
		return nil, pkgerrors.Wrap(err, "failed to unmarshal battery history")
	}
	return &result, nil
}

// ActivityEvent describes a change recorded by the daemon.
type ActivityEvent struct {
	ID       string `json:"id"`
	Ts       int64  `json:"ts"`
	Category string `json:"category"`
	Title    string `json:"title"`
	Detail   string `json:"detail,omitempty"`
}

// GetRecentEvents reads activity in newest-first order. A non-positive
// limit uses the daemon's default.
func (c *Client) GetRecentEvents(limit int) ([]ActivityEvent, error) {
	path := "/events/recent"
	if limit > 0 {
		path += "?limit=" + strconv.Itoa(limit)
	}
	ret, err := c.Get(path)
	if err != nil {
		return nil, pkgerrors.Wrap(err, "failed to get recent events")
	}
	var events []ActivityEvent
	if err := json.Unmarshal([]byte(ret), &events); err != nil {
		return nil, pkgerrors.Wrap(err, "failed to unmarshal recent events")
	}
	return events, nil
}

// ListSchedules returns every automation rule, sorted by name.
func (c *Client) ListSchedules() ([]schedule.Rule, error) {
	ret, err := c.Get("/schedules")
	if err != nil {
		return nil, pkgerrors.Wrap(err, "failed to list automation schedules")
	}
	var rules []schedule.Rule
	if err := json.Unmarshal([]byte(ret), &rules); err != nil {
		return nil, pkgerrors.Wrap(err, "failed to unmarshal automation schedules")
	}
	return rules, nil
}

// UpsertSchedule creates a rule when its ID is empty and updates it otherwise.
func (c *Client) UpsertSchedule(rule schedule.Rule) (*schedule.Rule, error) {
	payload, err := json.Marshal(rule)
	if err != nil {
		return nil, pkgerrors.Wrap(err, "failed to encode automation schedule")
	}
	method, path := "POST", "/schedules"
	if rule.ID != "" {
		method, path = "PUT", "/schedules/"+url.PathEscape(rule.ID)
	}
	ret, err := c.Send(method, path, string(payload))
	if err != nil {
		return nil, pkgerrors.Wrap(err, "failed to save automation schedule")
	}
	var saved schedule.Rule
	if err := json.Unmarshal([]byte(ret), &saved); err != nil {
		return nil, pkgerrors.Wrap(err, "failed to unmarshal automation schedule")
	}
	return &saved, nil
}

// DeleteSchedule removes one automation rule.
func (c *Client) DeleteSchedule(id string) error {
	if _, err := c.Delete("/schedules/" + url.PathEscape(id)); err != nil {
		return pkgerrors.Wrapf(err, "failed to delete automation schedule %q", id)
	}
	return nil
}

// SetScheduleEnabled enables or disables one automation rule and returns the
// updated rule.
func (c *Client) SetScheduleEnabled(id string, enabled bool) (*schedule.Rule, error) {
	payload, err := json.Marshal(enabled)
	if err != nil {
		return nil, pkgerrors.Wrap(err, "failed to encode schedule enabled state")
	}
	ret, err := c.Put("/schedules/"+url.PathEscape(id)+"/enabled", string(payload))
	if err != nil {
		return nil, pkgerrors.Wrapf(err, "failed to set automation schedule %q enabled state", id)
	}
	var saved schedule.Rule
	if err := json.Unmarshal([]byte(ret), &saved); err != nil {
		return nil, pkgerrors.Wrap(err, "failed to unmarshal automation schedule")
	}
	return &saved, nil
}

func parseBoolResponse(resp string) (bool, error) {
	switch resp {
	case "true":
		return true, nil
	case "false":
		return false, nil
	default:
		return false, pkgerrors.Errorf("unexpected response: %s", resp)
	}
}
