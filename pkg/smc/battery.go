package smc

import (
	"fmt"
	"math"

	"github.com/charlie0129/gosmc"

	"github.com/charlie0129/batt/pkg/logging"
)

// GetBatteryCharge returns the battery charge.
func (c *AppleSMC) GetBatteryCharge() (int, error) {
	logging.Trace("GetBatteryCharge called")

	v, err := c.Read(BatteryChargeKey)
	if err != nil {
		return 0, err
	}

	if len(v.Bytes) != 1 {
		return 0, fmt.Errorf("incorrect data length %d!=1", len(v.Bytes))
	}

	return int(v.Bytes[0]), nil
}

// batteryTempSensors are the SMC keys that may hold the battery temperature.
// Not every Mac exposes all of them.
var batteryTempSensors = []string{BatteryTempKey0, BatteryTempKey1, BatteryTempKey2}

// minBatteryTempC and maxBatteryTempC bound the temperatures reported as a
// battery temperature. Anything outside is a decoding artefact or a sensor
// that is not a battery sensor at all.
const (
	minBatteryTempC = -10.0
	maxBatteryTempC = 100.0
)

// DecodeTemperature converts an SMC temperature reading to degrees Celsius.
// Apple Silicon reports battery temperatures as an IEEE-754 float32 ("flt "),
// while Intel and older firmware use the signed 8.8 fixed-point "sp78" type.
// The second result is false when the value is not a temperature type, cannot
// be decoded, or decodes to something no battery would report.
func DecodeTemperature(val gosmc.Value) (float64, bool) {
	if len(val.Bytes) == 0 {
		return 0, false
	}
	switch val.DataType {
	case gosmc.TypeFloat32, gosmc.TypeSP78:
	default:
		return 0, false
	}
	c, err := val.Float64()
	if err != nil {
		return 0, false
	}
	if math.IsNaN(c) || math.IsInf(c, 0) {
		return 0, false
	}
	if c < minBatteryTempC || c > maxBatteryTempC {
		return 0, false
	}
	return c, true
}

// ReadBatteryTemperature reads the battery temperature in degrees Celsius from
// the SMC temperature sensors, averaging the ones that answer. reader is any
// SMC that can read a key: *AppleSMC, or the daemon's SMC interface. Sensors
// that are missing, unreadable or implausible are skipped. The second result
// is false when no sensor answered.
func ReadBatteryTemperature(reader interface {
	Read(string) (gosmc.Value, error)
}) (float64, bool) {
	if reader == nil {
		return 0, false
	}
	var (
		sum   float64
		count int
	)
	for _, key := range batteryTempSensors {
		v, err := reader.Read(key)
		if err != nil {
			logging.Trace("battery temperature unavailable from SMC", "key", key, "error", err)
			continue
		}
		c, ok := DecodeTemperature(v)
		if !ok {
			continue
		}
		sum += c
		count++
	}
	if count == 0 {
		return 0, false
	}
	// Sensors report float32 precision, so tenths keep the JSON tidy without
	// losing anything battery telemetry can use.
	return math.Round(sum/float64(count)*10) / 10, true
}
