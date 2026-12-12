package powerinfo

// BatteryState represents the charging state of the battery.
type BatteryState int

const (
	// Discharging indicates the battery is discharging.
	Discharging BatteryState = iota
	// Charging indicates the battery is charging.
	Charging
	// Full indicates the battery is full.
	Full
)

// Battery is a minimal, backwards-compatible battery info structure
// containing the fields used by the batt client and CLI.
// Units:
// - Design: mAh
// - ChargeRate: mW (may be negative when discharging)
// - DesignVoltage: Volts
type Battery struct {
	State          BatteryState `json:"State"`
	DesignCapacity int          `json:"DesignCapacity"`
	MaxCapacity    int          `json:"MaxCapacity"`
	ChargeRate     int          `json:"ChargeRate"`
	DesignVoltage  float64      `json:"DesignVoltage"`

	// Nil when unavailable, including responses from older daemons.
	ChargingToFullOverride *bool `json:"ChargingToFullOverride,omitempty"`
	// ChargeLimitPending reports an exact native target that macOS has
	// accepted but not applied yet. It is false on battery power, where macOS
	// applies no charge limit. Nil in other modes and from older daemons.
	ChargeLimitPending *bool `json:"ChargeLimitPending,omitempty"`
}

const FullChargeOverrideNotice = "macOS full-charge override active; charge limit paused to allow charging to 100%."
const FullChargeOverrideAtFullNotice = "Battery full; charge limit paused until macOS clears the override."
const ChargeLimitPendingNotice = "macOS has not applied the limit yet and will do so once the battery level changes or charging stops, usually within a few minutes."

func (b *Battery) FullChargeOverrideActive() bool {
	return b.ChargingToFullOverride != nil && *b.ChargingToFullOverride
}

func (b *Battery) FullChargeOverrideAtFull(currentCharge int) bool {
	return b.FullChargeOverrideActive() && (b.State == Full || currentCharge >= 100)
}

func (b *Battery) ChargeLimitPendingActive() bool {
	return b.ChargeLimitPending != nil && *b.ChargeLimitPending
}

// PDProfile describes one USB-C Power Delivery voltage/current profile advertised
// by the attached adapter.
type PDProfile struct {
	VoltageV    float64 `json:"VoltageV"`
	MaxCurrentA float64 `json:"MaxCurrentA"`
	Watts       int     `json:"Watts"`
	Active      bool    `json:"Active,omitempty"`
}

// PowerTelemetry holds a simplified snapshot used by the GUI.
// Values come from the AppleSmartBattery IORegistry entry.
//
// Every field added after the first release is optional, so a GUI can tell a
// value the daemon did not read from a real zero.
type PowerTelemetry struct {
	Adapter struct {
		InputVoltage  float64 `json:"InputVoltage"`
		InputAmperage float64 `json:"InputAmperage"`
		// Rated* describe what the attached adapter is rated for, rather than
		// what the Mac currently draws.
		RatedWatts    int     `json:"RatedWatts,omitempty"`
		RatedVoltage  float64 `json:"RatedVoltage,omitempty"`
		RatedAmperage float64 `json:"RatedAmperage,omitempty"`
		// Name is the adapter's name, or macOS's description of it, such as
		// "pd charger".
		Name               string      `json:"Name,omitempty"`
		IsWireless         bool        `json:"IsWireless,omitempty"`
		ExternalConnected  bool        `json:"ExternalConnected,omitempty"`
		PDProfiles         []PDProfile `json:"PDProfiles,omitempty"`
		ActivePDIndex      int         `json:"ActivePDIndex,omitempty"`
		PMUConfiguredMA    int         `json:"PMUConfiguredMA,omitempty"`
		ChargerID          int         `json:"ChargerID,omitempty"`
		SlowChargingReason int         `json:"SlowChargingReason,omitempty"`
		NotChargingReason  int         `json:"NotChargingReason,omitempty"`
	} `json:"Adapter"`
	Battery struct {
		CycleCount int `json:"CycleCount"`
		// DesignCycleCount is Apple's rated cycle lifespan (typically 1000).
		DesignCycleCount int `json:"DesignCycleCount,omitempty"`
		// TemperatureC is the battery temperature in degrees Celsius.
		TemperatureC float64 `json:"TemperatureC,omitempty"`
		Voltage      float64 `json:"Voltage,omitempty"`
		Amperage     float64 `json:"Amperage,omitempty"`
		// DesignCapacity is what the battery held when new, in mAh.
		DesignCapacity int `json:"DesignCapacity,omitempty"`
		// MaxCapacity is what the battery holds when full today, in mAh.
		MaxCapacity           int `json:"MaxCapacity,omitempty"`
		NominalChargeCapacity int `json:"NominalChargeCapacity,omitempty"`
		RawCurrentCapacity    int `json:"RawCurrentCapacity,omitempty"`
		// SystemChargePercent is the charge macOS displays. RawChargePercent
		// is the same charge computed from the raw mAh capacities.
		SystemChargePercent int     `json:"SystemChargePercent,omitempty"`
		RawChargePercent    float64 `json:"RawChargePercent,omitempty"`
		Charging            bool    `json:"Charging,omitempty"`
		FullyCharged        bool    `json:"FullyCharged,omitempty"`
		// TimeRemainingMinutes is macOS's estimate of the minutes to empty, or
		// to full while charging. 0 when macOS has no estimate.
		TimeRemainingMinutes int `json:"TimeRemainingMinutes,omitempty"`
		// Extended hardware & cell forensics (AlDente Pro parity).
		DeviceName                      string  `json:"DeviceName,omitempty"`
		Manufacturer                    string  `json:"Manufacturer,omitempty"`
		Serial                          string  `json:"Serial,omitempty"`
		CellCount                       int     `json:"CellCount,omitempty"`
		CellVoltagesMV                  []int   `json:"CellVoltagesMV,omitempty"`
		CellImbalanceMV                 int     `json:"CellImbalanceMV,omitempty"`
		InternalResistanceMOhm          int     `json:"InternalResistanceMOhm,omitempty"`
		PermanentFailureStatus          int     `json:"PermanentFailureStatus,omitempty"`
		CellDisconnectCount             int     `json:"CellDisconnectCount,omitempty"`
		PackReserveMAh                  int     `json:"PackReserveMAh,omitempty"`
		DailyMinSoc                     int     `json:"DailyMinSoc,omitempty"`
		DailyMaxSoc                     int     `json:"DailyMaxSoc,omitempty"`
		ChargingTargetVoltageV          float64 `json:"ChargingTargetVoltageV,omitempty"`
		TimeChargingThermallyLimitedSec int     `json:"TimeChargingThermallyLimitedSec,omitempty"`
		LifetimeOperatingMinutes        int     `json:"LifetimeOperatingMinutes,omitempty"`
		LifetimeMinTempC                float64 `json:"LifetimeMinTempC,omitempty"`
		LifetimeAvgTempC                float64 `json:"LifetimeAvgTempC,omitempty"`
		LifetimeMaxTempC                float64 `json:"LifetimeMaxTempC,omitempty"`
		LifetimeMinPackVoltageV         float64 `json:"LifetimeMinPackVoltageV,omitempty"`
		LifetimeMaxPackVoltageV         float64 `json:"LifetimeMaxPackVoltageV,omitempty"`
		LifetimeMaxChargeCurrentA       float64 `json:"LifetimeMaxChargeCurrentA,omitempty"`
		LifetimeMaxDischargeCurrentA    float64 `json:"LifetimeMaxDischargeCurrentA,omitempty"`
	} `json:"Battery"`
	Calculations struct {
		ACPower             float64 `json:"ACPower"`
		BatteryPower        float64 `json:"BatteryPower"`
		SystemPower         float64 `json:"SystemPower"`
		HealthByMaxCapacity int     `json:"HealthByMaxCapacity"`
		// HealthByNominalCapacity is the same health computed from the nominal
		// charge capacity, the figure macOS itself shows.
		HealthByNominalCapacity  int     `json:"HealthByNominalCapacity,omitempty"`
		EfficiencyLossW          float64 `json:"EfficiencyLossW,omitempty"`
		AdapterEfficiencyPercent float64 `json:"AdapterEfficiencyPercent,omitempty"`
		DesignEnergyWh           float64 `json:"DesignEnergyWh,omitempty"`
		MaxEnergyWh              float64 `json:"MaxEnergyWh,omitempty"`
		CurrentEnergyWh          float64 `json:"CurrentEnergyWh,omitempty"`
		WearPercent              float64 `json:"WearPercent,omitempty"`
		CycleUsagePercent        float64 `json:"CycleUsagePercent,omitempty"`
	} `json:"Calculations"`
}
