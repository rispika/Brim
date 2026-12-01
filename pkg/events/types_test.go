package events

import (
	"encoding/json"
	"testing"
)

func TestStateChangedEventRoundTrips(t *testing.T) {
	// A client decodes the payload it gets over SSE from the same struct the
	// daemon marshals, so both sides stay in step by construction.
	encoded, err := json.Marshal(StateChangedEvent{Reason: "limit.updated", Ts: 1700000000})
	if err != nil {
		t.Fatal(err)
	}
	if got, want := string(encoded), `{"reason":"limit.updated","ts":1700000000}`; got != want {
		t.Fatalf("encoded = %s, want %s", got, want)
	}

	decoded, err := DecodeAs[StateChangedEvent](Event{Name: StateChanged, Data: encoded})
	if err != nil {
		t.Fatal(err)
	}
	if decoded.Reason != "limit.updated" || decoded.Ts != 1700000000 {
		t.Fatalf("decoded = %+v", decoded)
	}
}

func TestStateChangedEventNameIsStable(t *testing.T) {
	// The SSE event name is part of the wire contract clients match on.
	if StateChanged != "state.changed" {
		t.Fatalf("StateChanged = %q, want %q", StateChanged, "state.changed")
	}
}

func TestPublishStateChangedReachesEverySubscriber(t *testing.T) {
	hub := NewEventHub()
	first, second := hub.Subscribe(), hub.Subscribe()
	defer hub.Unsubscribe(first)
	defer hub.Unsubscribe(second)

	hub.Publish(StateChanged, StateChangedEvent{Reason: "adapter.updated", Ts: 1})

	for i, ch := range []chan Event{first, second} {
		select {
		case ev := <-ch:
			if ev.Name != StateChanged {
				t.Fatalf("subscriber %d got %q, want %q", i, ev.Name, StateChanged)
			}
			payload, err := DecodeAs[StateChangedEvent](ev)
			if err != nil {
				t.Fatal(err)
			}
			if payload.Reason != "adapter.updated" {
				t.Fatalf("subscriber %d got reason %q", i, payload.Reason)
			}
		default:
			t.Fatalf("subscriber %d received nothing", i)
		}
	}
}

func TestDecodeAsIgnoresAnEmptyPayload(t *testing.T) {
	// The hub never sends an empty state.changed payload, but DecodeAs is used
	// for every event type, so the zero-value contract must hold.
	decoded, err := DecodeAs[StateChangedEvent](Event{Name: StateChanged})
	if err != nil {
		t.Fatal(err)
	}
	if decoded != (StateChangedEvent{}) {
		t.Fatalf("decoded = %+v, want the zero value", decoded)
	}
}
