package daemon

/*
#cgo LDFLAGS: -framework CoreFoundation -framework IOKit

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <string.h>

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

// battDictHasKey returns 1 when key exists in dict.
static int battDictHasKey(CFDictionaryRef dict, CFStringRef key) {
	return dict != NULL && CFDictionaryGetValue(dict, key) != NULL ? 1 : 0;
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

// battEntryString copies the string property key of entry into out.
static int battEntryString(io_registry_entry_t entry, CFStringRef key, char *out, size_t size) {
	if (size == 0) {
		return 0;
	}
	out[0] = '\0';
	CFTypeRef ref = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
	if (ref == NULL) {
		return 0;
	}
	int ok = 0;
	if (CFGetTypeID(ref) == CFStringGetTypeID()) {
		ok = CFStringGetCString((CFStringRef)ref, out, (CFIndex)size, kCFStringEncodingUTF8) ? 1 : 0;
	}
	CFRelease(ref);
	return ok;
}

// battEntryData copies up to size bytes of a CFData property into out and returns the byte count.
static int battEntryData(io_registry_entry_t entry, CFStringRef key, unsigned char *out, size_t size) {
	CFTypeRef ref = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
	if (ref == NULL) {
		return 0;
	}
	int copied = 0;
	if (CFGetTypeID(ref) == CFDataGetTypeID()) {
		CFIndex len = CFDataGetLength((CFDataRef)ref);
		if (len > 0) {
			CFIndex n = len < (CFIndex)size ? len : (CFIndex)size;
			CFDataGetBytes((CFDataRef)ref, CFRangeMake(0, n), out);
			copied = (int)n;
		}
	}
	CFRelease(ref);
	return copied;
}

#define BATT_MAX_CELLS 16
#define BATT_MAX_PDO 12

typedef struct {
	long long index;
	long long max_voltage_mv;
	long long max_current_ma;
} battPDProfile;

typedef struct {
	int is_charging;
	int fully_charged;
	int external_connected;
	long long voltage;
	long long amperage;
	long long cycle_count;
	long long design_cycle_count;
	long long design_capacity;
	long long raw_max_capacity;
	long long system_voltage_in;
	long long system_current_in;
	long long adapter_efficiency_loss_mw;
	int has_efficiency_loss;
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
	int active_pd_index;
	int pd_count;
	battPDProfile pd_profiles[BATT_MAX_PDO];
	long long pmu_configured_ma;
	long long charger_id;
	long long slow_charging_reason;
	long long not_charging_reason;
	long long charging_voltage_mv;
	long long time_thermally_limited_sec;
	int cell_count;
	long long cell_voltages_mv[BATT_MAX_CELLS];
	int ra_count;
	long long weighted_ra_sum;
	long long permanent_failure_status;
	long long cell_disconnect_count;
	long long pack_reserve_mah;
	long long daily_min_soc;
	long long daily_max_soc;
	long long lifetime_operating_min;
	long long lifetime_min_temp;
	long long lifetime_avg_temp_tenths;
	long long lifetime_max_temp;
	int has_lifetime_temp;
	long long lifetime_min_pack_mv;
	long long lifetime_max_pack_mv;
	long long lifetime_max_charge_ma;
	long long lifetime_max_discharge_ma;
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

static void battReadLifetimeDict(CFDictionaryRef lifetime, battSmartBattery *out) {
	if (lifetime == NULL || CFGetTypeID(lifetime) != CFDictionaryGetTypeID()) {
		return;
	}
	long long op = battDictInt(lifetime, CFSTR("TotalOperatingTime"));
	if (op > 0 && out->lifetime_operating_min == 0) {
		out->lifetime_operating_min = op;
	}
	if (!out->has_lifetime_temp && battDictHasKey(lifetime, CFSTR("MaximumTemperature"))) {
		out->has_lifetime_temp = 1;
		out->lifetime_min_temp = battDictInt(lifetime, CFSTR("MinimumTemperature"));
		out->lifetime_avg_temp_tenths = battDictInt(lifetime, CFSTR("AverageTemperature"));
		out->lifetime_max_temp = battDictInt(lifetime, CFSTR("MaximumTemperature"));
	}
	long long minV = battDictInt(lifetime, CFSTR("MinimumPackVoltage"));
	long long maxV = battDictInt(lifetime, CFSTR("MaximumPackVoltage"));
	if (minV > 0 && out->lifetime_min_pack_mv == 0) {
		out->lifetime_min_pack_mv = minV;
	}
	if (maxV > 0 && out->lifetime_max_pack_mv == 0) {
		out->lifetime_max_pack_mv = maxV;
	}
	long long maxChg = battDictInt(lifetime, CFSTR("MaximumChargeCurrent"));
	long long maxDis = battDictInt(lifetime, CFSTR("MaximumDischargeCurrent"));
	if (maxChg != 0 && out->lifetime_max_charge_ma == 0) {
		out->lifetime_max_charge_ma = maxChg;
	}
	if (maxDis != 0 && out->lifetime_max_discharge_ma == 0) {
		out->lifetime_max_discharge_ma = maxDis;
	}
}

static void battReadBatteryDataDict(CFDictionaryRef data, battSmartBattery *out) {
	if (data == NULL) {
		return;
	}
	if (out->raw_current_capacity == 0) {
		out->raw_current_capacity = battDictInt(data, CFSTR("AppleRawCurrentCapacity"));
	}
	if (out->nominal_charge_capacity == 0) {
		out->nominal_charge_capacity = battDictInt(data, CFSTR("NominalChargeCapacity"));
	}
	if (out->pack_reserve_mah == 0) {
		out->pack_reserve_mah = battDictInt(data, CFSTR("PackReserve"));
	}
	if (out->daily_min_soc == 0) {
		out->daily_min_soc = battDictInt(data, CFSTR("DailyMinSoc"));
	}
	if (out->daily_max_soc == 0) {
		out->daily_max_soc = battDictInt(data, CFSTR("DailyMaxSoc"));
	}
	if (out->permanent_failure_status == 0) {
		out->permanent_failure_status = battDictInt(data, CFSTR("PermanentFailureStatus"));
	}
	if (out->cell_disconnect_count == 0) {
		out->cell_disconnect_count = battDictInt(data, CFSTR("BatteryCellDisconnectCount"));
	}
	// On macOS 14–15, CellVoltage may be an array directly inside BatteryData.
	if (out->cell_count == 0) {
		CFTypeRef cvRef = CFDictionaryGetValue(data, CFSTR("CellVoltage"));
		if (cvRef != NULL && CFGetTypeID(cvRef) == CFArrayGetTypeID()) {
			CFArrayRef arr = (CFArrayRef)cvRef;
			CFIndex n = CFArrayGetCount(arr);
			for (CFIndex i = 0; i < n && out->cell_count < BATT_MAX_CELLS; i++) {
				long long mv = battNumber(CFArrayGetValueAtIndex(arr, i));
				if (mv > 0) {
					out->cell_voltages_mv[out->cell_count++] = mv;
				}
			}
		}
	}
	CFTypeRef lifetime = CFDictionaryGetValue(data, CFSTR("LifetimeData"));
	if (lifetime != NULL && CFGetTypeID(lifetime) == CFDictionaryGetTypeID()) {
		battReadLifetimeDict((CFDictionaryRef)lifetime, out);
	}
}

static void battReadBankEntry(io_registry_entry_t bank, battSmartBattery *out) {
	CFDictionaryRef data = battEntryDict(bank, CFSTR("BatteryData"));
	if (data == NULL) {
		return;
	}
	long long mv = battDictInt(data, CFSTR("CellVoltage"));
	if (mv > 0 && out->cell_count < BATT_MAX_CELLS) {
		out->cell_voltages_mv[out->cell_count++] = mv;
	}
	long long ra = battDictInt(data, CFSTR("WeightedRa"));
	if (ra > 0) {
		out->weighted_ra_sum += ra;
		out->ra_count++;
	}
	CFRelease(data);
}

static void battReadChildEntries(io_registry_entry_t battery, battSmartBattery *out) {
	io_iterator_t iter = IO_OBJECT_NULL;
	if (IORegistryEntryGetChildIterator(battery, kIOServicePlane, &iter) != KERN_SUCCESS) {
		return;
	}
	io_registry_entry_t child = IO_OBJECT_NULL;
	while ((child = IOIteratorNext(iter)) != IO_OBJECT_NULL) {
		if (IOObjectConformsTo(child, "AppleSmartBatteryPack")) {
			CFDictionaryRef packData = battEntryDict(child, CFSTR("BatteryData"));
			if (packData != NULL) {
				battReadBatteryDataDict(packData, out);
				CFRelease(packData);
			}
			// Walk AppleSmartBatteryBank children for per-cell voltage and WeightedRa.
			io_iterator_t bankIter = IO_OBJECT_NULL;
			if (IORegistryEntryGetChildIterator(child, kIOServicePlane, &bankIter) == KERN_SUCCESS) {
				io_registry_entry_t bank = IO_OBJECT_NULL;
				while ((bank = IOIteratorNext(bankIter)) != IO_OBJECT_NULL) {
					if (IOObjectConformsTo(bank, "AppleSmartBatteryBank")) {
						battReadBankEntry(bank, out);
					}
					IOObjectRelease(bank);
				}
				IOObjectRelease(bankIter);
			}
		} else if (IOObjectConformsTo(child, "AppleChargerData")) {
			CFDictionaryRef charger = battEntryDict(child, CFSTR("ChargerData"));
			if (charger != NULL) {
				if (out->charging_voltage_mv == 0) {
					out->charging_voltage_mv = battDictInt(charger, CFSTR("ChargingVoltage"));
				}
				if (out->charger_id == 0) {
					out->charger_id = battDictInt(charger, CFSTR("ChargerID"));
				}
				if (out->pmu_configured_ma == 0) {
					out->pmu_configured_ma = battDictInt(charger, CFSTR("PMUConfigured"));
				}
				if (out->time_thermally_limited_sec == 0) {
					out->time_thermally_limited_sec = battDictInt(charger, CFSTR("TimeChargingThermallyLimited"));
				}
				if (out->slow_charging_reason == 0) {
					out->slow_charging_reason = battDictInt(charger, CFSTR("SlowChargingReason"));
				}
				if (out->not_charging_reason == 0) {
					out->not_charging_reason = battDictInt(charger, CFSTR("NotChargingReason"));
				}
				CFRelease(charger);
			}
		}
		IOObjectRelease(child);
	}
	IOObjectRelease(iter);
}

// battReadSmartBattery reads the properties of the AppleSmartBattery entry
// that batt uses. It returns 0 on success and 1 when there is no
// AppleSmartBattery.
static int battReadSmartBattery(
	battSmartBattery *out,
	char *adapter_name, size_t adapter_name_size,
	char *device_name, size_t device_name_size,
	char *serial, size_t serial_size,
	unsigned char *mfg_data, size_t mfg_data_size, int *mfg_data_len
) {
	memset(out, 0, sizeof(*out));
	out->active_pd_index = -1;
	*mfg_data_len = 0;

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
	out->design_cycle_count = battEntryInt(battery, CFSTR("DesignCycleCount9C"));
	out->design_capacity = battEntryInt(battery, CFSTR("DesignCapacity"));
	out->raw_max_capacity = battEntryInt(battery, CFSTR("AppleRawMaxCapacity"));
	out->current_capacity = battEntryInt(battery, CFSTR("CurrentCapacity"));
	out->temperature = battEntryInt(battery, CFSTR("Temperature"));
	out->time_remaining = battEntryInt(battery, CFSTR("TimeRemaining"));
	out->avg_time_to_empty = battEntryInt(battery, CFSTR("AvgTimeToEmpty"));
	out->avg_time_to_full = battEntryInt(battery, CFSTR("AvgTimeToFull"));
	out->raw_current_capacity = battEntryInt(battery, CFSTR("AppleRawCurrentCapacity"));
	out->nominal_charge_capacity = battEntryInt(battery, CFSTR("NominalChargeCapacity"));

	battEntryString(battery, CFSTR("DeviceName"), device_name, device_name_size);
	battEntryString(battery, CFSTR("Serial"), serial, serial_size);
	*mfg_data_len = battEntryData(battery, CFSTR("ManufacturerData"), mfg_data, mfg_data_size);

	CFDictionaryRef data = battEntryDict(battery, CFSTR("BatteryData"));
	if (data != NULL) {
		battReadBatteryDataDict(data, out);
		CFRelease(data);
	}

	CFDictionaryRef charger = battEntryDict(battery, CFSTR("ChargerData"));
	if (charger != NULL) {
		out->pmu_configured_ma = battDictInt(charger, CFSTR("PMUConfigured"));
		out->slow_charging_reason = battDictInt(charger, CFSTR("SlowChargingReason"));
		out->not_charging_reason = battDictInt(charger, CFSTR("NotChargingReason"));
		out->time_thermally_limited_sec = battDictInt(charger, CFSTR("TimeChargingThermallyLimited"));
		CFRelease(charger);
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
		if (battDictHasKey(adapter, CFSTR("UsbHvcHvcIndex"))) {
			out->active_pd_index = (int)battDictInt(adapter, CFSTR("UsbHvcHvcIndex"));
		}
		CFTypeRef menuRef = CFDictionaryGetValue(adapter, CFSTR("UsbHvcMenu"));
		if (menuRef != NULL && CFGetTypeID(menuRef) == CFArrayGetTypeID()) {
			CFArrayRef menu = (CFArrayRef)menuRef;
			CFIndex count = CFArrayGetCount(menu);
			for (CFIndex i = 0; i < count && out->pd_count < BATT_MAX_PDO; i++) {
				CFTypeRef item = CFArrayGetValueAtIndex(menu, i);
				if (item != NULL && CFGetTypeID(item) == CFDictionaryGetTypeID()) {
					CFDictionaryRef d = (CFDictionaryRef)item;
					long long mv = battDictInt(d, CFSTR("MaxVoltage"));
					long long ma = battDictInt(d, CFSTR("MaxCurrent"));
					if (mv > 0 && ma > 0) {
						out->pd_profiles[out->pd_count].index = battDictInt(d, CFSTR("Index"));
						out->pd_profiles[out->pd_count].max_voltage_mv = mv;
						out->pd_profiles[out->pd_count].max_current_ma = ma;
						out->pd_count++;
					}
				}
			}
		}
		CFRelease(adapter);
	}

	CFDictionaryRef telemetry = battEntryDict(battery, CFSTR("PowerTelemetryData"));
	if (telemetry != NULL) {
		out->system_voltage_in = battDictInt(telemetry, CFSTR("SystemVoltageIn"));
		out->system_current_in = battDictInt(telemetry, CFSTR("SystemCurrentIn"));
		if (battDictHasKey(telemetry, CFSTR("AdapterEfficiencyLoss"))) {
			out->has_efficiency_loss = 1;
			out->adapter_efficiency_loss_mw = battDictInt(telemetry, CFSTR("AdapterEfficiencyLoss"));
		}
		CFRelease(telemetry);
	}

	// Read AppleSmartBatteryPack / AppleSmartBatteryBank / AppleChargerData children.
	battReadChildEntries(battery, out);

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

import (
	"bytes"
	"errors"
	"math"

	"github.com/charlie0129/batt/pkg/powerinfo"
)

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
	DesignCycleCount  int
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
	SystemVoltageIn         int
	SystemCurrentIn         int
	AdapterEfficiencyLossMW int
	HasEfficiencyLoss       bool
	// Adapter* come from the AdapterDetails dictionary: what the attached
	// power adapter is rated for, in W, mV and mA.
	AdapterWatts       int
	AdapterVoltage     int
	AdapterCurrent     int
	AdapterName        string
	AdapterIsWireless  bool
	PDProfiles         []powerinfo.PDProfile
	ActivePDIndex      int
	PMUConfiguredMA    int
	ChargerID          int
	SlowChargingReason int
	NotChargingReason  int
	// Extended battery hardware & cell forensics.
	DeviceName                      string
	Manufacturer                    string
	Serial                          string
	CellVoltagesMV                  []int
	InternalResistanceMOhm          int
	PermanentFailureStatus          int
	CellDisconnectCount             int
	PackReserveMAh                  int
	DailyMinSoc                     int
	DailyMaxSoc                     int
	ChargingVoltageMV               int
	TimeChargingThermallyLimitedSec int
	LifetimeOperatingMinutes        int
	HasLifetimeTemp                 bool
	LifetimeMinTempC                float64
	LifetimeAvgTempC                float64
	LifetimeMaxTempC                float64
	LifetimeMinPackMV               int
	LifetimeMaxPackMV               int
	LifetimeMaxChargeMA             int
	LifetimeMaxDischargeMA          int
}

// readSmartBattery reads the AppleSmartBattery IORegistry entry.
func readSmartBattery() (smartBattery, error) {
	var raw C.battSmartBattery
	var adapterName [128]C.char
	var deviceName [64]C.char
	var serial [64]C.char
	var mfgBuf [128]C.uchar
	var mfgLen C.int
	if C.battReadSmartBattery(
		&raw,
		&adapterName[0], C.size_t(len(adapterName)),
		&deviceName[0], C.size_t(len(deviceName)),
		&serial[0], C.size_t(len(serial)),
		&mfgBuf[0], C.size_t(len(mfgBuf)), &mfgLen,
	) != 0 {
		return smartBattery{}, errNoSmartBattery
	}

	mfgBytes := make([]byte, int(mfgLen))
	for i := 0; i < int(mfgLen); i++ {
		mfgBytes[i] = byte(mfgBuf[i])
	}

	var cells []int
	if raw.cell_count > 0 {
		cells = make([]int, 0, int(raw.cell_count))
		for i := 0; i < int(raw.cell_count); i++ {
			cells = append(cells, int(raw.cell_voltages_mv[i]))
		}
	}

	avgRa := 0
	if raw.ra_count > 0 {
		avgRa = int(math.Round(float64(raw.weighted_ra_sum) / float64(raw.ra_count)))
	}

	var pdProfiles []powerinfo.PDProfile
	activeIdx := int(raw.active_pd_index)
	if raw.pd_count > 0 {
		pdProfiles = make([]powerinfo.PDProfile, 0, int(raw.pd_count))
		for i := 0; i < int(raw.pd_count); i++ {
			p := raw.pd_profiles[i]
			v := float64(p.max_voltage_mv) / 1000.0
			a := float64(p.max_current_ma) / 1000.0
			pdProfiles = append(pdProfiles, powerinfo.PDProfile{
				VoltageV:    v,
				MaxCurrentA: a,
				Watts:       int(math.Round(v * a)),
				Active:      activeIdx >= 0 && int(p.index) == activeIdx,
			})
		}
	}

	return smartBattery{
		IsCharging:                      raw.is_charging != 0,
		FullyCharged:                    raw.fully_charged != 0,
		ExternalConnected:               raw.external_connected != 0,
		Voltage:                         int(raw.voltage),
		Amperage:                        int(raw.amperage),
		CycleCount:                      int(raw.cycle_count),
		DesignCycleCount:                int(raw.design_cycle_count),
		DesignCapacity:                  int(raw.design_capacity),
		MaxCapacity:                     int(raw.raw_max_capacity),
		CurrentCapacity:                 int(raw.current_capacity),
		RawCurrentCapacity:              int(raw.raw_current_capacity),
		NominalChargeCapacity:           int(raw.nominal_charge_capacity),
		Temperature:                     int(raw.temperature),
		TimeRemaining:                   int(raw.time_remaining),
		AvgTimeToEmpty:                  int(raw.avg_time_to_empty),
		AvgTimeToFull:                   int(raw.avg_time_to_full),
		SystemVoltageIn:                 int(raw.system_voltage_in),
		SystemCurrentIn:                 int(raw.system_current_in),
		AdapterEfficiencyLossMW:         int(raw.adapter_efficiency_loss_mw),
		HasEfficiencyLoss:               raw.has_efficiency_loss != 0,
		AdapterWatts:                    int(raw.adapter_watts),
		AdapterVoltage:                  int(raw.adapter_voltage),
		AdapterCurrent:                  int(raw.adapter_current),
		AdapterName:                     C.GoString(&adapterName[0]),
		AdapterIsWireless:               raw.adapter_is_wireless != 0,
		PDProfiles:                      pdProfiles,
		ActivePDIndex:                   activeIdx,
		PMUConfiguredMA:                 int(raw.pmu_configured_ma),
		ChargerID:                       int(raw.charger_id),
		SlowChargingReason:              int(raw.slow_charging_reason),
		NotChargingReason:               int(raw.not_charging_reason),
		DeviceName:                      C.GoString(&deviceName[0]),
		Manufacturer:                    parseBatteryManufacturer(mfgBytes),
		Serial:                          C.GoString(&serial[0]),
		CellVoltagesMV:                  cells,
		InternalResistanceMOhm:          avgRa,
		PermanentFailureStatus:          int(raw.permanent_failure_status),
		CellDisconnectCount:             int(raw.cell_disconnect_count),
		PackReserveMAh:                  int(raw.pack_reserve_mah),
		DailyMinSoc:                     int(raw.daily_min_soc),
		DailyMaxSoc:                     int(raw.daily_max_soc),
		ChargingVoltageMV:               int(raw.charging_voltage_mv),
		TimeChargingThermallyLimitedSec: int(raw.time_thermally_limited_sec),
		LifetimeOperatingMinutes:        int(raw.lifetime_operating_min),
		HasLifetimeTemp:                 raw.has_lifetime_temp != 0,
		LifetimeMinTempC:                float64(raw.lifetime_min_temp),
		LifetimeAvgTempC:                float64(raw.lifetime_avg_temp_tenths) / 10.0,
		LifetimeMaxTempC:                float64(raw.lifetime_max_temp),
		LifetimeMinPackMV:               int(raw.lifetime_min_pack_mv),
		LifetimeMaxPackMV:               int(raw.lifetime_max_pack_mv),
		LifetimeMaxChargeMA:             int(raw.lifetime_max_charge_ma),
		LifetimeMaxDischargeMA:          int(raw.lifetime_max_discharge_ma),
	}, nil
}

// parseBatteryManufacturer extracts the known Apple battery cell/pack maker
// from the raw ManufacturerData byte blob (e.g. "ATL", "Sunwoda", "Simplo").
func parseBatteryManufacturer(data []byte) string {
	if len(data) == 0 {
		return ""
	}
	known := []struct {
		needle string
		label  string
	}{
		{"ATL", "ATL"},
		{"Sunwoda", "Sunwoda"},
		{"SWD", "Sunwoda"},
		{"Simplo", "Simplo"},
		{"SMP", "Simplo"},
		{"Desay", "Desay"},
		{"DSY", "Desay"},
		{"Dynapack", "Dynapack"},
		{"DPK", "Dynapack"},
		{"COSMX", "CosMX"},
		{"BYD", "BYD"},
		{"SDI", "Samsung SDI"},
		{"LGC", "LG Chem"},
		{"Murata", "Murata"},
	}
	for _, k := range known {
		if bytes.Contains(data, []byte(k.needle)) {
			return k.label
		}
	}
	return ""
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
