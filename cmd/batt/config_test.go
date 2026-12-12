package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestBundleCommands(t *testing.T) {
	d := newFakeDaemon(t)
	d.handle("GET", bundlePath, 200, map[string]any{"version": 1, "upperLimit": 80})
	path := filepath.Join(t.TempDir(), "brim.json")
	if _, err := runCommand(t, d, "config", "export", "--output", path); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(path)
	if err != nil || !json.Valid(raw) || !strings.Contains(string(raw), "onTopUpComplete") {
		t.Fatal(err)
	}
	d.handle("PUT", bundlePath, 200, map[string]any{"valid": true, "dryRun": true, "changed": []string{"upperLimit"}, "notifications": alerts()})
	out, err := runCommand(t, d, "config", "import", path, "--dry-run")
	if err != nil || !json.Valid([]byte(out)) || !strings.Contains(out, "upperLimit") {
		t.Fatal(err, out)
	}
	call := d.onlyMutation()
	if call.Query != "dryRun=true" || call.Body != string(raw) {
		t.Fatal(call)
	}
	d.handle("PUT", bundlePath, 400, "invalid JSON")
	out, err = runCommand(t, d, "config", "import", path, "--dry-run")
	if err == nil || !strings.Contains(out, `"valid":false`) {
		t.Fatal(err, out)
	}
}
