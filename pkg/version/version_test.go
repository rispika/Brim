package version

import (
	"os"
	"regexp"
	"strings"
	"testing"
)

func TestReleaseVersion(t *testing.T) {
	data, err := os.ReadFile("../../VERSION")
	if err != nil {
		t.Fatal(err)
	}
	release := strings.TrimSuffix(string(data), "\n")
	const number = "(0|[1-9][0-9]*)"
	if !regexp.MustCompile("^" + number + "[.]" + number + "[.]" + number + "$").MatchString(release) {
		t.Fatalf("VERSION must be a stable SemVer release, got %q", release)
	}
	if Version != "v"+release {
		t.Errorf("embedded version %q does not match VERSION %q", Version, release)
	}

	log, err := os.ReadFile("../../CHANGELOG.md")
	if err != nil {
		t.Fatal(err)
	}
	headings := regexp.MustCompile("(?m)^## .+$").FindAllString(string(log), 2)
	if len(headings) != 2 || headings[0] != "## [Unreleased]" ||
		!strings.HasPrefix(headings[1], "## ["+release+"] - ") {
		t.Fatalf("expected Unreleased followed by %s, got %q", release, headings)
	}
}
