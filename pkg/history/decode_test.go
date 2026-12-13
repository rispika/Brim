package history

import (
	"encoding/json"
	"strings"
	"testing"
	"time"
)

func TestDecodeSample(t *testing.T) {
	for _, sample := range []Sample{
		{}, minuteSample(time.Unix(1700000000, 0), 17),
		{Timestamp: -1, TemperatureC: 32.75, BatteryPower: -4.8, CycleCount: 2},
		{Timestamp: 1, Health: 98, UpperLimit: 80, State: "on_battery"},
	} {
		line, err := json.Marshal(sample)
		if err != nil {
			t.Fatal(err)
		}
		if got, ok := decodeSample(line); !ok || got != sample {
			t.Fatalf("decodeSample(%s) = %+v, %t, want %+v", line, got, ok, sample)
		}
	}
}

func FuzzDecodeSample(f *testing.F) {
	const line = `{"ts":42,"charge":60,"acPower":1,"batteryPower":-2.5,"systemPower":3,"state":"holding"}`
	f.Add(line)
	for _, value := range []string{"00", "-0", ".1", "1.", "1e20", "+2", "NaN", "1_2", "null", "1.25"} {
		f.Add(strings.Replace(line, "-2.5", value, 1))
	}
	for _, state := range []string{`a\"b`, "充电", "a\nb", `a","charge":99,"state":"b`} {
		f.Add(strings.Replace(line, "holding", state, 1))
	}
	f.Fuzz(func(t *testing.T, input string) {
		got, ok := decodeSample([]byte(input))
		if !ok {
			return
		}
		var want Sample
		if err := json.Unmarshal([]byte(input), &want); err != nil || got != want {
			t.Fatalf("decoded %+v, encoding/json returned %+v, %v", got, want, err)
		}
	})
}

func TestQueryMixedEncodingsAndStableOrder(t *testing.T) {
	s := newTestStore(t, time.Unix(100, 0))
	writeSegment(t, s.Dir(), "1970-01-01", `{"ts":42,"charge":60,"acPower":1,"batteryPower":-2.5,"systemPower":3,"state":"holding"}
{"charge":61,"ts":42,"state":"a\"b","acPower":1e2}
{"ts":41,"charge":01}
{"ts":40,"charge":50}`)
	result, err := s.QueryRange(Range1h, 10)
	if err != nil {
		t.Fatal(err)
	}
	want := []Sample{
		{Timestamp: 40, Charge: 50},
		{Timestamp: 42, Charge: 60, ACPower: 1, BatteryPower: -2.5, SystemPower: 3, State: "holding"},
		{Timestamp: 42, Charge: 61, ACPower: 100, State: `a"b`},
	}
	if len(result.Samples) != len(want) {
		t.Fatalf("unexpected samples: %+v", result.Samples)
	}
	for i, sample := range want {
		if result.Samples[i] != sample {
			t.Fatalf("sample %d = %+v, want %+v", i, result.Samples[i], sample)
		}
	}
}
