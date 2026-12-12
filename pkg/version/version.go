package version

import brim "github.com/charlie0129/batt"

// Version may be set with -ldflags -X by build/build.sh.
var Version string

var GitCommit = "UNKNOWN"

func init() {
	if Version == "" {
		Version = brim.Version()
	}
}
