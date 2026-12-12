package daemon

import (
	"encoding/json"
	"errors"
	"path/filepath"
	"strings"
	"testing"

	"github.com/charlie0129/batt/pkg/schedule"
)

func TestPortableSettings(t *testing.T) {
	conf := chargeOnceConf(80, 75)
	f := newFixture(t, firmwareLegacy, withConfig(conf))
	dir := t.TempDir()
	f.d.smart.init(filepath.Join(dir, "smart.json"))
	f.d.smart.Profiles = []powerProfile{{Name: "Desk", SSID: "private-network", Enabled: true, Displays: -1, Limit: 80, Band: 5}}
	var err error
	f.d.ruleScheduler, err = schedule.NewEngine(filepath.Join(dir, "rules.json"), f.d.executeScheduleRule)
	if err != nil {
		t.Fatal(err)
	}
	const path = "/config/bundle"
	export := f.mustServe("GET", path, "", 200).Body.String()
	if strings.Contains(export, "private-network") || strings.Contains(export, "lastFull") {
		t.Fatal(export)
	}
	var b portableSettings
	if err = json.Unmarshal([]byte(export), &b); err != nil || b.Profiles[0].Enabled || b.Days != 30 {
		t.Fatal(export)
	}
	b.Upper = 85
	b.Rules = []schedule.Rule{{Name: "Morning", ID: "am", Action: schedule.ActionTopUp, Cron: "0 8 * * *", Enabled: true}}
	data, _ := json.Marshal(b)
	body := string(data)
	const preview = path + "?dryRun=true"
	const apply = path + "?dryRun=false"
	result := f.mustServe("PUT", preview, body, 200)
	if !strings.Contains(result.Body.String(), "upperLimit") || f.d.conf.UpperLimit() != 80 || len(f.d.ruleScheduler.List()) != 0 {
		t.Fatal(result.Body)
	}
	for _, bad := range []string{
		"{", "{}", body + "{}",
		strings.Replace(body, `"version":1`, `"version":2`, 1),
		strings.Replace(body, `"version":1`, `"version":1,"version":1`, 1),
		strings.Replace(body, `"version":1`, `"extra":true,"version":1`, 1),
		strings.Replace(body, `"upperLimit":85`, `"upperLimit":5`, 1),
		strings.Replace(body, `"noDrain":false`, `"noDrain":null`, 1),
		strings.Replace(body, "0 8 * * *", "bad", 1),
	} {
		f.mustServe("PUT", apply, bad, 400)
	}
	if f.d.conf.UpperLimit() != 80 {
		t.Fatal("invalid import mutated settings")
	}
	conf.SetChargeOnceTarget(100)
	if result := f.mustServe("PUT", preview, body, 200); !strings.Contains(result.Body.String(), `"temporaryActionConflict": true`) {
		t.Fatal(result.Body)
	}
	f.mustServe("PUT", apply, body, 409)
	conf.SetChargeOnceTarget(0)
	conf.failSave(errors.New("disk unavailable"))
	f.mustServe("PUT", apply, body, 500)
	if conf.UpperLimit() != 80 || f.d.smart.Profiles[0].SSID != "private-network" || len(f.d.ruleScheduler.List()) != 0 {
		t.Fatal("failed save was not rolled back")
	}
	conf.failSave(nil)
	f.mustServe("PUT", apply, body, 200)
	if f.d.conf.UpperLimit() != 85 || len(f.d.ruleScheduler.List()) != 1 {
		t.Fatal("import failed")
	}
	if again := f.mustServe("PUT", preview, body, 200); !strings.Contains(again.Body.String(), `"changed": []`) {
		t.Fatal(again.Body)
	}
}

func TestSailingOffFileBundle(t *testing.T) {
	for _, fw := range []firmware{firmwareLegacy, firmwareManaged} {
		t.Run(fw.name, func(t *testing.T) {
			f := newFixture(t, fw, withFileConfig())
			f.file.SetUpperLimit(80)
			dir := t.TempDir()
			f.d.smart.init(filepath.Join(dir, "smart.json"))
			var err error
			f.d.ruleScheduler, err = schedule.NewEngine(filepath.Join(dir, "rules.json"), f.d.executeScheduleRule)
			if err != nil {
				t.Fatal(err)
			}
			f.mustServe("PUT", "/lower-limit-delta", "0", 201)
			if c := f.reloadFile(); c.LowerLimit() != 80 {
				t.Fatal(c.LowerLimit())
			}
			if fw.name == firmwareManaged.name {
				if hw := f.smc.firmwareLimit(t); hw.Lower != 79 || hw.Upper != 80 {
					t.Fatalf("firmware thresholds: %+v", hw)
				}
			}
			data := f.mustServe("GET", "/config/bundle", "", 200).Body.String()
			f.mustServe("PUT", "/lower-limit-delta", "5", 201)
			f.mustServe("PUT", "/config/bundle?dryRun=false", data, 200)
			if c := f.reloadFile(); c.LowerLimit() != 80 {
				t.Fatal(c.LowerLimit())
			}
			old := f.d.portable()
			bad := old
			bad.Cron = "!invalid"
			bad.Lower = 75
			if err := f.d.commitBundle(old, bad); err == nil || f.reloadFile().LowerLimit() != 80 {
				t.Fatal("cron failure did not roll back")
			}
			next := old
			next.Below = 33
			f.d.lowPowerManualOverride = true
			if err := f.d.commitBundle(old, next); err != nil || f.d.lowPowerManualOverride {
				t.Fatal("low power override not reset", err)
			}
		})
	}
}
