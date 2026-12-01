package hack

import _ "embed"

var (
	//go:embed dev.brim.daemon.plist
	LaunchDaemonPlistTemplate string
)
