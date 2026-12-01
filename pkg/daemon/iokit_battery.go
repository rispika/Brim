package daemon

/*
#cgo LDFLAGS: -framework CoreFoundation -framework IOKit

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>

// battCopyBattery returns the AppleSmartBattery IORegistry entry, or
// IO_OBJECT_NULL when the Mac has none. The caller releases it.
static io_registry_entry_t battCopyBattery(void) {
	CFMutableDictionaryRef matching = IOServiceMatching("AppleSmartBattery");
	if (matching == NULL) {
		return IO_OBJECT_NULL;
	}
	// IOServiceGetMatchingService consumes matching.
	return IOServiceGetMatchingService(kIOMainPortDefault, matching);
}

// battNumber returns ref as an integer, or 0 when ref is not one.
static long long battNumber(CFTypeRef ref) {
	long long value = 0;
	if (ref == NULL || CFGetTypeID(ref) != CFNumberGetTypeID() ||
	    !CFNumberGetValue((CFNumberRef)ref, kCFNumberSInt64Type, &value)) {
		return 0;
	}
	return value;
}

// battDictInt returns the integer stored under key in dict, or 0 when the key
// is missing or does not hold an integer.
static long long battDictInt(CFDictionaryRef dict, CFStringRef key) {
	return battNumber(CFDictionaryGetValue(dict, key));
}

// battEntryInt returns the integer property key of entry, or 0 when the
// entry lacks it or it is not an integer.
static long long battEntryInt(io_registry_entry_t entry, CFStringRef key) {
	CFTypeRef ref = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
	long long value = battNumber(ref);
	if (ref != NULL) {
		CFRelease(ref);
	}
	return value;
}

// battEntryBool returns the boolean property key of entry, or 0 when the
// entry lacks it or it is not a boolean.
static int battEntryBool(io_registry_entry_t entry, CFStringRef key) {
	CFTypeRef ref = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
	if (ref == NULL) {
		return 0;
	}
	int value = CFGetTypeID(ref) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)ref);
	CFRelease(ref);
	return value;
}

// battEntryDict returns the dictionary property key of entry, or NULL when the
// entry lacks it or it is not a dictionary. The caller releases it.
static CFDictionaryRef battEntryDict(io_registry_entry_t entry, CFStringRef key) {
	CFTypeRef ref = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
	if (ref != NULL && CFGetTypeID(ref) != CFDictionaryGetTypeID()) {
		CFRelease(ref);
		return NULL;
	}
	return (CFDictionaryRef)ref;
}

typedef struct {
	int is_charging;
	int fully_charged;
	int external_connected;
	long long voltage;
	long long amperage;
	long long cycle_count;
	long long design_capacity;
	long long raw_max_capacity;
	long long system_voltage_in;
	long long system_current_in;
	long long current_capacity;
	long long temperature;
	long long time_remaining;
	long long avg_time_to_empty;
	long long avg_time_to_full;
	long long raw_current_capacity;
	long long nominal_charge_capacity;
	long long adapter_watts;
	long long adapter_voltage;
	long long adapter_current;
	int adapter_is_wireless;
} battSmartBattery;

// battDictString copies the string stored under key in dict into out as a
// truncated, NUL-terminated C string. It returns 1 when the dict has a string
// and 0 otherwise.
static int battDictString(CFDictionaryRef dict, CFStringRef key, char *out, size_t size) {
	if (dict == NULL || size == 0) {
		return 0;
	}
	CFTypeRef ref = CFDictionaryGetValue(dict, key);
	if (ref == NULL || CFGetTypeID(ref) != CFStringGetTypeID()) {
		return 0;
	}
	return CFStringGetCString((CFStringRef)ref, out, (CFIndex)size, kCFStringEncodingUTF8) ? 1 : 0;
}

// battDictFirstString tries each of the two keys in dict and copies the first
// string it finds into out. It returns 1 on success and 0 otherwise.
static int battDictFirstString(CFDictionaryRef dict, CFStringRef key, CFStringRef fallback, char *out, size_t size) {
	return battDictString(dict, key, out, size) || battDictString(dict, fallback, out, size);
}

// battReadSmartBattery reads the properties of the AppleSmartBattery entry
// that batt uses. It returns 0 on success and 1 when there is no
// AppleSmartBattery. Strings are copied into name out-parameters: adapter_name
// is the adapter's Name, falling back to its Description.
static int battReadSmartBattery(battSmartBattery *out, char *adapter_name, size_t adapter_name_size) {
	io_registry_entry_t battery = battCopyBattery();
	if (battery == IO_OBJECT_NULL) {
		return 1;
	}
	out->is_charging = battEntryBool(battery, CFSTR("IsCharging"));
	out->fully_charged = battEntryBool(battery, CFSTR("FullyCharged"));
	out->external_connected = battEntryBool(battery, CFSTR("ExternalConnected"));
	out->voltage = battEntryInt(battery, CFSTR("Voltage"));
	out->amperage = battEntryInt(battery, CFSTR("Amperage"));
	out->cycle_count = battEntryInt(battery, CFSTR("CycleCount"));
	out->design_capacity = battEntryInt(battery, CFSTR("DesignCapacity"));
	out->raw_max_capacity = battEntryInt(battery, CFSTR("AppleRawMaxCapacity"));
	out->current_capacity = battEntryInt(battery, CFSTR("CurrentCapacity"));
	out->temperature = battEntryInt(battery, CFSTR("Temperature"));
	out->time_remaining = battEntryInt(battery, CFSTR("TimeRemaining"));
	out->avg_time_to_empty = battEntryInt(battery, CFSTR("AvgTimeToEmpty"));
	out->avg_time_to_full = battEntryInt(battery, CFSTR("AvgTimeToFull"));
	out->raw_current_capacity = battEntryInt(battery, CFSTR("AppleRawCurrentCapacity"));
	out->nominal_charge_capacity = battEntryInt(battery, CFSTR("NominalChargeCapacity"));

	CFDictionaryRef data = battEntryDict(battery, CFSTR("BatteryData"));
	if (data != NULL) {
		// The remaining charge and the nominal capacity live in BatteryData
		// only, even where the top level still has the other capacities.
		if (out->raw_current_capacity == 0) {
			out->raw_current_capacity = battDictInt(data, CFSTR("AppleRawCurrentCapacity"));
		}
		if (out->nominal_charge_capacity == 0) {
			out->nominal_charge_capacity = battDictInt(data, CFSTR("NominalChargeCapacity"));
		}
		CFRelease(data);
	}

	CFDictionaryRef adapter = battEntryDict(battery, CFSTR("AdapterDetails"));
	if (adapter != NULL) {
		out->adapter_watts = battDictInt(adapter, CFSTR("Watts"));
		out->adapter_voltage = battDictInt(adapter, CFSTR("AdapterVoltage"));
		out->adapter_current = battDictInt(adapter, CFSTR("Current"));
		CFTypeRef wireless = CFDictionaryGetValue(adapter, CFSTR("IsWireless"));
		out->adapter_is_wireless = wireless != NULL &&
			CFGetTypeID(wireless) == CFBooleanGetTypeID() &&
			CFBooleanGetValue((CFBooleanRef)wireless);
		battDictFirstString(adapter, CFSTR("Name"), CFSTR("Description"), adapter_name, adapter_name_size);
		CFRelease(adapter);
	}

	CFDictionaryRef telemetry = battEntryDict(battery, CFSTR("PowerTelemetryData"));
	if (telemetry != NULL) {
		out->system_voltage_in = battDictInt(telemetry, CFSTR("SystemVoltageIn"));
		out->system_current_in = battDictInt(telemetry, CFSTR("SystemCurrentIn"));
		CFRelease(telemetry);
	}
	IOObjectRelease(battery);
	return 0;
}

// battReadBatteryData copies the mAh capacities out of the BatteryData
// dictionary of the AppleSmartBattery entry. It returns 0 on success, 1 when
// there is no AppleSmartBattery and 2 when the entry has no BatteryData
// dictionary.
static int battReadBatteryData(long long *design, long long *rawMax) {
	io_registry_entry_t battery = battCopyBattery();
	if (battery == IO_OBJECT_NULL) {
		return 1;
	}
	CFDictionaryRef data = battEntryDict(battery, CFSTR("BatteryData"));
	IOObjectRelease(battery);
	if (data == NULL) {
		return 2;
	}
	*design = battDictInt(data, CFSTR("DesignCapacity"));
	*rawMax = battDictInt(data, CFSTR("AppleRawMaxCapacity"));
	CFRelease(data);
	return 0;
}
*/
import "C"

import "errors"

var errNoSmartBattery = errors.New("no AppleSmartBattery in the IORegistry")

// The ranges of a battery temperature that batt reports, in degrees Celsius.
// A reading outside them comes from a sensor that is not a battery sensor or
// from a bogus encoding.
const (
	minBatteryTempC = -10.0
	maxBatteryTempC = 100.0
)

// smartBattery is what the AppleSmartBattery IORegistry entry reports, in its
// own units. A property the entry lacks reads as 0.
type smartBattery struct {
	IsCharging        bool
	FullyCharged      bool
	ExternalConnected bool
	Voltage           int // mV
	Amperage          int // mA, negative while discharging
	CycleCount        int
	DesignCapacity    int // mAh
	MaxCapacity       int // mAh, AppleRawMaxCapacity
	// CurrentCapacity is the charge percentage macOS displays, 0-100.
	CurrentCapacity int
	// RawCurrentCapacity is the remaining charge in mAh.
	RawCurrentCapacity int
	// NominalChargeCapacity is the capacity the battery gauge reports as its
	// nominal design value, in mAh. It is often higher than MaxCapacity, so
	// health by nominal capacity differs from health by max capacity.
	NominalChargeCapacity int
	// Temperature is the raw Temperature property, in centi-Kelvin on most
	// firmware and centi-Celsius on some. 0 means the entry does not report
	// it, as on newer macOS versions.
	Temperature int
	// TimeRemaining, AvgTimeToEmpty and AvgTimeToFull are minutes. 65535
	// (0xFFFF) means macOS has no estimate.
	TimeRemaining  int
	AvgTimeToEmpty int
	AvgTimeToFull  int
	// SystemVoltageIn and SystemCurrentIn come from PowerTelemetryData: what
	// the Mac draws from the power adapter, in mV and mA.
	SystemVoltageIn int
	SystemCurrentIn int
	// Adapter* come from the AdapterDetails dictionary: what the attached
	// power adapter is rated for, in W, mV and mA.
	AdapterWatts      int
	AdapterVoltage    int
	AdapterCurrent    int
	AdapterName       string
	AdapterIsWireless bool
}

// readSmartBattery reads the AppleSmartBattery IORegistry entry.
func readSmartBattery() (smartBattery, error) {
	var raw C.battSmartBattery
	var name [128]C.char
	if C.battReadSmartBattery(&raw, &name[0], C.size_t(len(name))) != 0 {
		return smartBattery{}, errNoSmartBattery
	}
	return smartBattery{
		IsCharging:            raw.is_charging != 0,
		FullyCharged:          raw.fully_charged != 0,
		ExternalConnected:     raw.external_connected != 0,
		Voltage:               int(raw.voltage),
		Amperage:              int(raw.amperage),
		CycleCount:            int(raw.cycle_count),
		DesignCapacity:        int(raw.design_capacity),
		MaxCapacity:           int(raw.raw_max_capacity),
		CurrentCapacity:       int(raw.current_capacity),
		RawCurrentCapacity:    int(raw.raw_current_capacity),
		NominalChargeCapacity: int(raw.nominal_charge_capacity),
		Temperature:           int(raw.temperature),
		TimeRemaining:         int(raw.time_remaining),
		AvgTimeToEmpty:        int(raw.avg_time_to_empty),
		AvgTimeToFull:         int(raw.avg_time_to_full),
		SystemVoltageIn:       int(raw.system_voltage_in),
		SystemCurrentIn:       int(raw.system_current_in),
		AdapterWatts:          int(raw.adapter_watts),
		AdapterVoltage:        int(raw.adapter_voltage),
		AdapterCurrent:        int(raw.adapter_current),
		AdapterName:           C.GoString(&name[0]),
		AdapterIsWireless:     raw.adapter_is_wireless != 0,
	}, nil
}

// decodeBatteryTemperature converts the raw Temperature property to degrees
// Celsius. macOS reports centi-Kelvin on most firmware (30215 -> 29.0 °C) and
// centi-Celsius on some (2950 -> 29.5 °C); values below 10000 are the latter.
// A value that is not a plausible battery temperature reads as 0.
func decodeBatteryTemperature(raw int) float64 {
	if raw <= 0 {
		return 0
	}
	var c float64
	if raw >= 10000 {
		// Subtract in centi-Kelvin first so 30215 lands exactly on 29.0.
		c = float64(raw-27315) / 100
	} else {
		c = float64(raw) / 100
	}
	if c < minBatteryTempC || c > maxBatteryTempC {
		return 0
	}
	return c
}

// timeRemainingMinutes is macOS's estimate of the minutes until the battery is
// empty, or until it is full while charging. TimeRemaining is the property
// macOS reports for exactly that, but it reads 0xFFFF while macOS has no
// estimate, so fall back to the average times to empty or full then. 0 means
// no estimate.
func (b smartBattery) timeRemainingMinutes() int {
	if m, ok := validTimeEstimate(b.TimeRemaining); ok {
		return m
	}
	if b.IsCharging {
		if m, ok := validTimeEstimate(b.AvgTimeToFull); ok {
			return m
		}
		return 0
	}
	if m, ok := validTimeEstimate(b.AvgTimeToEmpty); ok {
		return m
	}
	return 0
}

// validTimeEstimate rejects the estimates macOS does not have: 0 and the
// 0xFFFF sentinel, as well as anything beyond it.
func validTimeEstimate(minutes int) (int, bool) {
	if minutes <= 0 || minutes >= 65535 {
		return 0, false
	}
	return minutes, true
}

// batteryCapacities are battery capacities in mAh. 0 means unknown.
type batteryCapacities struct {
	Design int // DesignCapacity
	Max    int // AppleRawMaxCapacity, what the battery holds when full today
}

// readBatteryDataCapacities reads the mAh capacities from the BatteryData
// dictionary of the AppleSmartBattery IORegistry entry. A capacity missing
// from the dictionary is 0. Before macOS 27 the dictionary has
// DesignCapacity but not AppleRawMaxCapacity.
func readBatteryDataCapacities() (batteryCapacities, error) {
	var design, rawMax C.longlong
	switch C.battReadBatteryData(&design, &rawMax) {
	case 0:
		return batteryCapacities{Design: int(design), Max: int(rawMax)}, nil
	case 1:
		return batteryCapacities{}, errNoSmartBattery
	default:
		return batteryCapacities{}, errors.New("AppleSmartBattery has no BatteryData dictionary")
	}
}
