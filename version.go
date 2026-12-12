// Package brim embeds the source release for builds without linker flags.
package brim

import (
	_ "embed"
	"strings"
)

//go:embed VERSION
var release string

// Version returns the CLI and daemon version with its tag prefix.
func Version() string { return "v" + strings.TrimSpace(release) }
