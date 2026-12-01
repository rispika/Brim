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
		Name              string `json:"Name,omitempty"`
		IsWireless        bool   `json:"IsWireless,omitempty"`
		ExternalConnected bool   `json:"ExternalConnected,omitempty"`
	} `json:"Adapter"`
	Battery struct {
		CycleCount int `json:"CycleCount"`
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
	} `json:"Battery"`
	Calculations struct {
		ACPower             float64 `json:"ACPower"`
		BatteryPower        float64 `json:"BatteryPower"`
		SystemPower         float64 `json:"SystemPower"`
		HealthByMaxCapacity int     `json:"HealthByMaxCapacity"`
		// HealthByNominalCapacity is the same health computed from the nominal
		// charge capacity, the figure macOS itself shows.
		HealthByNominalCapacity int `json:"HealthByNominalCapacity,omitempty"`
	} `json:"Calculations"`
}
