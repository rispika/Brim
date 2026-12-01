package smc

import (
	"errors"
	"math"
	"testing"

	"github.com/charlie0129/gosmc"
)

func TestDecodeTemperature(t *testing.T) {
	tests := []struct {
		name     string
		dataType gosmc.DataType
		data     []byte
		want     float64
		wantOK   bool
	}{
		{
			// "flt " is a little-endian IEEE-754 float32 on Apple Silicon.
			name:     "float32 battery sensor",
			dataType: gosmc.TypeFloat32,
			data:     []byte{0x00, 0x00, 0xec, 0x41}, // 29.5
			want:     29.5, wantOK: true,
		},
		{
			name:     "float32 at ambient",
			dataType: gosmc.TypeFloat32,
			data:     []byte{0x00, 0x00, 0x70, 0x41}, // 15.0
			want:     15.0, wantOK: true,
		},
		{
			// "sp78" is big-endian signed 8.8 fixed point on Intel and older
			// firmware: 0x1d80 is 29.5 °C.
			name:     "fixed point battery sensor",
			dataType: gosmc.TypeSP78,
			data:     []byte{0x1d, 0x80},
			want:     29.5, wantOK: true,
		},
		{
			name:     "fixed point below freezing",
			dataType: gosmc.TypeSP78,
			data:     []byte{0xfd, 0x00}, // -3.0
			want:     -3.0, wantOK: true,
		},
		{
			name:     "too hot for a battery",
			dataType: gosmc.TypeFloat32,
			data:     []byte{0x00, 0x00, 0x16, 0x43}, // 150.0
			wantOK:   false,
		},
		{
			name:     "too cold for a battery",
			dataType: gosmc.TypeSP78,
			data:     []byte{0xec, 0x00}, // -20.0
			wantOK:   false,
		},
		{
			name:     "not a number",
			dataType: gosmc.TypeFloat32,
			data:     []byte{0x00, 0x00, 0xc0, 0x7f}, // NaN
			wantOK:   false,
		},
		{
			name:     "not a temperature type",
			dataType: gosmc.TypeUInt8,
			data:     []byte{0x1d},
			wantOK:   false,
		},
		{
			name:     "no bytes",
			dataType: gosmc.TypeFloat32,
			wantOK:   false,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			v := smcValue(t, BatteryTempKey0, tt.dataType, tt.data...)
			got, ok := DecodeTemperature(v)
			if ok != tt.wantOK {
				t.Fatalf("DecodeTemperature() ok = %t, want %t", ok, tt.wantOK)
			}
			if !tt.wantOK {
				return
			}
			if math.Abs(got-tt.want) > 1e-6 {
				t.Fatalf("DecodeTemperature() = %v °C, want %v °C", got, tt.want)
			}
		})
	}
}

// fakeTempSMC answers battery temperature reads from a map, as the firmware
// of a Mac that exposes only some of the sensors does.
type fakeTempSMC struct {
	values map[string]gosmc.Value
}

func (f fakeTempSMC) Read(key string) (gosmc.Value, error) {
	v, ok := f.values[key]
	if !ok {
		return gosmc.Value{}, errors.New("no such key")
	}
	return v, nil
}

func TestReadBatteryTemperature(t *testing.T) {
	flt := func(c float32) []byte {
		bits := math.Float32bits(c)
		return []byte{byte(bits), byte(bits >> 8), byte(bits >> 16), byte(bits >> 24)}
	}

	tests := []struct {
		name   string
		values map[string]gosmc.Value
		want   float64
		wantOK bool
	}{
		{
			name: "averages the sensors that answer",
			values: map[string]gosmc.Value{
				BatteryTempKey0: smcValue(t, BatteryTempKey0, gosmc.TypeFloat32, flt(29)...),
				BatteryTempKey1: smcValue(t, BatteryTempKey1, gosmc.TypeFloat32, flt(31)...),
			},
			want: 30, wantOK: true,
		},
		{
			name: "skips sensors that fail to read",
			values: map[string]gosmc.Value{
				BatteryTempKey2: smcValue(t, BatteryTempKey2, gosmc.TypeSP78, 0x1d, 0x80),
			},
			want: 29.5, wantOK: true,
		},
		{
			name: "skips sensors with a nonsense reading",
			values: map[string]gosmc.Value{
				BatteryTempKey0: smcValue(t, BatteryTempKey0, gosmc.TypeFloat32, flt(150)...),
				BatteryTempKey1: smcValue(t, BatteryTempKey1, gosmc.TypeFloat32, flt(28)...),
			},
			want: 28, wantOK: true,
		},
		{
			name: "no battery temperature sensor",
		},
		{
			name: "every sensor is out of range",
			values: map[string]gosmc.Value{
				BatteryTempKey0: smcValue(t, BatteryTempKey0, gosmc.TypeFloat32, flt(-40)...),
			},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, ok := ReadBatteryTemperature(fakeTempSMC{values: tt.values})
			if ok != tt.wantOK {
				t.Fatalf("ReadBatteryTemperature() ok = %t, want %t", ok, tt.wantOK)
			}
			if !tt.wantOK {
				return
			}
			if math.Abs(got-tt.want) > 1e-6 {
				t.Fatalf("ReadBatteryTemperature() = %v °C, want %v °C", got, tt.want)
			}
		})
	}
}

func TestReadBatteryTemperatureWithoutReader(t *testing.T) {
	if _, ok := ReadBatteryTemperature(nil); ok {
		t.Fatal("ReadBatteryTemperature(nil) reported a temperature")
	}
}
