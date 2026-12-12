package daemon

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"os"
)

type healthDay struct {
	Day          int64   `json:"day"`
	HighSeconds  int64   `json:"highSeconds"`
	SavedSeconds int64   `json:"savedSeconds"`
	HeatEvents   int64   `json:"heatEvents"`
	Count        int64   `json:"count"`
	Cycles       int     `json:"cycles"`
	Capacity     int     `json:"capacity"`
	Health       int     `json:"health"`
	Mean         float64 `json:"mean"`
	Peak         float64 `json:"peak"`
}

type healthArchive struct {
	Days            []healthDay
	Last            int64
	Hot, High, Held bool
	path            string
}

func (a *healthArchive) load(path string) {
	a.path = path
	if data, err := os.ReadFile(path); err == nil {
		var saved healthArchive
		if json.Unmarshal(data, &saved) == nil {
			*a = saved
			a.path = path
		} else {
			slog.Warn("invalid daily health archive")
		}
	}
}

func (a *healthArchive) record(ts int64, b BatterySnapshot, state TelemetryState) {
	day := ts - ts%86400
	if ts <= a.Last {
		return
	}
	delta := ts - a.Last
	if delta > 120 {
		delta = 0
	}
	// Only integrate observed intervals. Do not count sleep or offline time.
	if n := len(a.Days); n > 0 {
		last := &a.Days[n-1]
		elapsed := min(delta, last.Day+86400-a.Last)
		if a.High {
			last.HighSeconds += elapsed
		}
		if a.Held {
			last.SavedSeconds += elapsed
		}
		delta -= elapsed
	}
	if len(a.Days) == 0 || a.Days[len(a.Days)-1].Day != day {
		a.Days = append(a.Days, healthDay{Day: day})
	}
	x := &a.Days[len(a.Days)-1]
	if a.High {
		x.HighSeconds += delta
	}
	if a.Held {
		x.SavedSeconds += delta
	}
	if state.HeatProtectionActive && !a.Hot {
		x.HeatEvents++
	}
	a.Hot = state.HeatProtectionActive
	a.High = b.SystemChargePercent > 90
	a.Held = b.ExternalConnected && b.SystemChargePercent > 0 && !a.High && state.UpperLimit <= 90 && (state.StatusMode == "holding" || state.StatusMode == "sailing") && b.SystemChargePercent >= state.LowerLimit
	a.Last = ts
	if b.MaxCapacity > 0 {
		x.Capacity = b.MaxCapacity
	}
	if b.Health() > 0 {
		x.Health = b.Health()
	}
	x.Cycles = max(x.Cycles, b.CycleCount)
	if t := state.BatteryTemperatureC; t > 0 {
		x.Count++
		x.Mean += (t - x.Mean) / float64(x.Count)
		x.Peak = max(x.Peak, t)
	}
	if err := saveAtomic(a.path, a); err != nil {
		slog.Warn("saving daily health archive", "error", err)
	}
}

func (a *healthArchive) insights(now int64) (int64, int64) {
	var saved, events int64
	for i := len(a.Days) - 1; i >= 0; i-- {
		x := a.Days[i]
		if x.Day < now-now%86400-29*86400 {
			break
		}
		saved += x.SavedSeconds
		events += x.HeatEvents
	}
	return saved, events
}

func (d *Daemon) getArchive(w http.ResponseWriter, _ *http.Request) {
	d.loopMu.Lock()
	days := append([]healthDay{}, d.smart.archive.Days...)
	d.loopMu.Unlock()
	writeJSON(w, 200, days)
}
