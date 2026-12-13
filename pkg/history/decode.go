package history

import (
	"bytes"
	"strconv"
)

// decodeSample handles the compact, ordered fields written by Append. Return
// false for other encodings so encoding/json remains the authority for older
// records, escaped strings, exponents and malformed input.
func decodeSample(line []byte) (Sample, bool) {
	var s Sample
	d := sampleDecoder(line)
	if !readInteger(&d, `{"ts":`, &s.Timestamp) || !readInteger(&d, `,"charge":`, &s.Charge) {
		return Sample{}, false
	}
	d.decimal(`,"rawCharge":`, &s.RawCharge)
	d.decimal(`,"temperatureC":`, &s.TemperatureC)
	if !d.decimal(`,"acPower":`, &s.ACPower) ||
		!d.decimal(`,"batteryPower":`, &s.BatteryPower) ||
		!d.decimal(`,"systemPower":`, &s.SystemPower) {
		return Sample{}, false
	}
	readInteger(&d, `,"health":`, &s.Health)
	readInteger(&d, `,"cycleCount":`, &s.CycleCount)
	readInteger(&d, `,"upperLimit":`, &s.UpperLimit)
	if state, ok := bytes.CutPrefix(d, []byte(`,"state":"`)); ok {
		state, ok = bytes.CutSuffix(state, []byte(`"}`))
		if !ok {
			return Sample{}, false
		}
		for _, c := range state {
			if c < ' ' || c >= 0x80 || c == '"' || c == '\\' {
				return Sample{}, false
			}
		}
		s.State = string(state)
		return s, true
	}
	return s, len(d) == 1 && d[0] == '}'
}

type sampleDecoder []byte

// number recognizes only JSON integers and plain decimals. The caller checks
// the following delimiter, so any extra characters force the fallback.
func (d sampleDecoder) number(prefix string, fraction bool) ([]byte, bool) {
	v, ok := bytes.CutPrefix(d, []byte(prefix))
	if !ok || len(v) == 0 {
		return nil, false
	}
	i := 0
	if v[0] == '-' {
		i++
	}
	start := i
	for i < len(v) && v[i] >= '0' && v[i] <= '9' {
		i++
	}
	if i == start || (i-start > 1 && v[start] == '0') {
		return nil, false
	}
	if fraction && i < len(v) && v[i] == '.' {
		i++
		start = i
		for i < len(v) && v[i] >= '0' && v[i] <= '9' {
			i++
		}
		if i == start {
			return nil, false
		}
	}
	return v[:i], true
}

func readInteger[T int | int64](d *sampleDecoder, prefix string, dst *T) bool {
	v, ok := d.number(prefix, false)
	if !ok {
		return false
	}
	n, err := strconv.ParseInt(string(v), 10, 64)
	if err != nil || int64(T(n)) != n {
		return false
	}
	*dst = T(n)
	*d = (*d)[len(prefix)+len(v):]
	return true
}

func (d *sampleDecoder) decimal(prefix string, dst *float64) bool {
	v, ok := d.number(prefix, true)
	if !ok {
		return false
	}
	n, err := strconv.ParseFloat(string(v), 64)
	if err != nil {
		return false
	}
	*dst = n
	*d = (*d)[len(prefix)+len(v):]
	return true
}
