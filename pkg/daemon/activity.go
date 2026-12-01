package daemon

import (
	"crypto/rand"
	"errors"
	"net/http"
	"strconv"
	"sync"
	"time"
)

const activityCapacity = 100

// ActivityEvent is a user-visible change recorded by the daemon.
type ActivityEvent struct {
	ID       string `json:"id"`
	Ts       int64  `json:"ts"`
	Category string `json:"category"`
	Title    string `json:"title"`
	Detail   string `json:"detail,omitempty"`
}

type activityLog struct {
	mu     sync.Mutex
	events [activityCapacity]ActivityEvent
	next   int
	count  int
}

func (a *activityLog) record(category, title, detail string) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.events[a.next] = ActivityEvent{
		ID: rand.Text(), Ts: time.Now().Unix(), Category: category, Title: title, Detail: detail,
	}
	a.next = (a.next + 1) % activityCapacity
	a.count = min(a.count+1, activityCapacity)
}

func (a *activityLog) recent(limit int) []ActivityEvent {
	a.mu.Lock()
	defer a.mu.Unlock()
	result := make([]ActivityEvent, min(limit, a.count))
	for i := range result {
		result[i] = a.events[(a.next-1-i+activityCapacity)%activityCapacity]
	}
	return result
}

func (d *Daemon) getRecentEvents(w http.ResponseWriter, r *http.Request) {
	limit := 50
	if raw := r.URL.Query().Get("limit"); raw != "" {
		var err error
		limit, err = strconv.Atoi(raw)
		if err != nil || limit <= 0 {
			d.fail(w, http.StatusBadRequest, errors.New("limit must be a positive integer"))
			return
		}
	}
	writeJSON(w, http.StatusOK, d.activity.recent(limit))
}
