package schedule

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"os"
	"path/filepath"
)

// storeFileMode is the permission used for the schedules file. Rules contain
// no secrets, but they live next to the daemon state, so keep them private.
const storeFileMode os.FileMode = 0o600

// storeDirMode is the permission used when the state directory must be
// created. It matches the daemon's state directory expectations.
const storeDirMode os.FileMode = 0o755

// StoreVersion is the current on-disk schema version.
const StoreVersion = 1

// Envelope is the on-disk representation. The version field keeps the format
// forward compatible: a future reader can refuse files it does not understand
// instead of misinterpreting them.
type Envelope struct {
	Version int    `json:"version"`
	Rules   []Rule `json:"rules"`
}

// LoadRules reads rules from path. A missing file yields an empty slice and no
// error, so a fresh install needs no bootstrap step. An empty or whitespace
// only file is treated the same way.
func LoadRules(path string) ([]Rule, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, fs.ErrNotExist) {
			return []Rule{}, nil
		}
		return nil, fmt.Errorf("schedule: read %s: %w", path, err)
	}

	trimmed := bytes.TrimSpace(data)
	if len(trimmed) == 0 {
		return []Rule{}, nil
	}

	if trimmed[0] == '[' {
		// A bare array: handy for hand-written files and older prototypes.
		var rules []Rule
		if err := json.Unmarshal(trimmed, &rules); err != nil {
			return nil, fmt.Errorf("schedule: parse %s: %w", path, err)
		}
		return normalizeRules(rules), nil
	}

	var env Envelope
	if err := json.Unmarshal(trimmed, &env); err != nil {
		return nil, fmt.Errorf("schedule: parse %s: %w", path, err)
	}
	return normalizeRules(env.Rules), nil
}

func normalizeRules(rules []Rule) []Rule {
	if rules == nil {
		return []Rule{}
	}
	out := make([]Rule, 0, len(rules))
	for _, r := range rules {
		c := r.clone()
		// NextRunAt is always derived from Cron, never restored from disk.
		c.NextRunAt = nil
		out = append(out, c)
	}
	return out
}

// SaveRules atomically writes rules to path.
//
// The write goes to a temporary file in the destination directory, is fsynced,
// renamed over the target, and finally the parent directory is fsynced so the
// rename itself survives a crash. A reader therefore always sees either the
// previous complete file or the new one, never a truncated one.
func SaveRules(path string, rules []Rule) error {
	if rules == nil {
		rules = []Rule{}
	}

	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, storeDirMode); err != nil {
		return fmt.Errorf("schedule: create state dir %s: %w", dir, err)
	}

	// The Envelope type is the read-side twin of this write; keep them in sync.
	data, err := json.MarshalIndent(Envelope{Version: StoreVersion, Rules: rules}, "", "  ")
	if err != nil {
		return fmt.Errorf("schedule: marshal rules: %w", err)
	}
	data = append(data, '\n')

	if err := writeFileAtomic(path, data, storeFileMode); err != nil {
		return fmt.Errorf("schedule: write %s: %w", path, err)
	}
	return nil
}

// writeFileAtomic writes data to path via a temp file in the same directory.
func writeFileAtomic(path string, data []byte, mode os.FileMode) (err error) {
	dir := filepath.Dir(path)

	tmp, err := os.CreateTemp(dir, ".schedules-*.tmp")
	if err != nil {
		return fmt.Errorf("create temp file in %s: %w", dir, err)
	}
	tmpName := tmp.Name()

	// Never leave the temp file behind on any error path.
	defer func() {
		if err != nil {
			_ = os.Remove(tmpName)
		}
	}()

	if _, err = tmp.Write(data); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("write %s: %w", tmpName, err)
	}
	if err = tmp.Chmod(mode); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("chmod %s: %w", tmpName, err)
	}
	if err = tmp.Sync(); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("fsync %s: %w", tmpName, err)
	}
	if err = tmp.Close(); err != nil {
		return fmt.Errorf("close %s: %w", tmpName, err)
	}
	if err = os.Rename(tmpName, path); err != nil {
		return fmt.Errorf("rename %s to %s: %w", tmpName, path, err)
	}

	// fsync the directory so the rename is durable, not just the contents.
	// Failure here is not fatal: the data is already visible to readers.
	if d, openErr := os.Open(dir); openErr == nil {
		if syncErr := d.Sync(); syncErr != nil {
			slog.Debug("schedule: fsync state dir failed", "dir", dir, "error", syncErr)
		}
		_ = d.Close()
	} else {
		slog.Debug("schedule: open state dir for fsync failed", "dir", dir, "error", openErr)
	}

	return nil
}
