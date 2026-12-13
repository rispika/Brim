package main

/*
#cgo LDFLAGS: -framework CoreFoundation
#include <CoreFoundation/CoreFoundation.h>
static CFDataRef readAlerts(void) {
 CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("dev.brim.pref.notifications"), CFSTR("dev.brim.app"));
 if (!value || CFGetTypeID(value)==CFDataGetTypeID()) return value;
 CFRelease(value);
 return NULL;
}
static int writeAlerts(const UInt8 *bytes, int length) {
 CFDataRef data = CFDataCreate(NULL,bytes,length);
 CFPreferencesSetAppValue(CFSTR("dev.brim.pref.notifications"),data,CFSTR("dev.brim.app"));
 CFRelease(data);
 return CFPreferencesAppSynchronize(CFSTR("dev.brim.app"));
}
*/
import "C"

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"reflect"
	"strconv"
	"unsafe"

	"github.com/spf13/cobra"
)

const bundlePath = "/config/bundle"

func alerts() map[string]bool {
	prefs := map[string]bool{"enabled": true, "onTopUpComplete": true, "onHeatProtection": true, "onCalibration": true, "onSchedule": false, "onDaemonDisconnect": true}
	if data := C.readAlerts(); data != 0 {
		defer C.CFRelease(C.CFTypeRef(data))
		raw := C.GoBytes(unsafe.Pointer(C.CFDataGetBytePtr(data)), C.int(C.CFDataGetLength(data)))
		var saved map[string]bool
		if json.Unmarshal(raw, &saved) == nil {
			for k := range prefs {
				if v, ok := saved[k]; ok {
					prefs[k] = v
				}
			}
		}
	}
	return prefs
}

func newConfigCommand() *cobra.Command {
	root := &cobra.Command{Use: "config", Short: "Manage portable settings", GroupID: gBasic}
	var output string
	var dry bool
	export := &cobra.Command{Use: "export", Short: "Export settings as JSON", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, _ []string) error {
		body, err := apiClient.Get(bundlePath)
		if err != nil {
			return err
		}
		var b map[string]json.RawMessage
		if err = json.Unmarshal([]byte(body), &b); err != nil {
			return err
		}
		b["notifications"], _ = json.Marshal(alerts())
		data, err := json.MarshalIndent(b, "", "  ")
		if err != nil {
			return err
		}
		if output == "" {
			cmd.Println(string(data))
			return nil
		}
		return os.WriteFile(output, append(data, '\n'), 0600)
	}}
	load := &cobra.Command{Use: "import <path>", Short: "Validate and import settings", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		err := importSettings(cmd, args[0], dry)
		if err != nil && !errors.Is(err, errInvalidPreview) {
			result, _ := json.Marshal(map[string]any{"valid": false, "error": err.Error(), "dryRun": dry})
			cmd.Println(string(result))
		}
		return err
	}}
	export.Flags().StringVar(&output, "output", "", "Write JSON to this file")
	load.Flags().BoolVar(&dry, "dry-run", false, "Preview changes without applying")
	root.AddCommand(export, load)
	return root
}

var errInvalidPreview = errors.New("configuration conflicts with an active temporary action")

func importSettings(cmd *cobra.Command, path string, dry bool) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer func() { _ = f.Close() }()
	data, err := io.ReadAll(io.LimitReader(f, 1<<20+1))
	if err != nil {
		return err
	}
	if len(data) > 1<<20 {
		return errors.New(cliText("Configuration exceeds 1 MiB"))
	}
	response, err := apiClient.Put(bundlePath+"?dryRun="+strconv.FormatBool(dry), string(data))
	if err != nil {
		return err
	}
	return printImportResult(cmd, response, dry)
}

func printImportResult(cmd *cobra.Command, response string, dry bool) error {
	var result struct {
		TemporaryActionConflict bool            `json:"temporaryActionConflict"`
		Valid                   bool            `json:"valid"`
		DryRun                  bool            `json:"dryRun"`
		Changed                 []string        `json:"changed"`
		Notifications           map[string]bool `json:"notifications,omitempty"`
	}
	if err := json.Unmarshal([]byte(response), &result); err != nil {
		return err
	}
	if !reflect.DeepEqual(alerts(), result.Notifications) {
		result.Changed = append(result.Changed, "notifications")
		raw, _ := json.Marshal(result.Notifications)
		if result.Valid && !dry && C.writeAlerts((*C.UInt8)(unsafe.Pointer(&raw[0])), C.int(len(raw))) == 0 {
			return fmt.Errorf("%s", cliText("Settings applied but notifications could not be saved"))
		}
	}
	result.Notifications = nil
	if err := json.NewEncoder(cmd.OutOrStdout()).Encode(result); err != nil {
		return err
	}
	if !result.Valid {
		return errInvalidPreview
	}
	return nil
}
