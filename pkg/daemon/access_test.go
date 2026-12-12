package daemon

import (
	"context"
	"errors"
	"net"
	"os"
	"path/filepath"
	"testing"
)

func TestPeerPolicy(t *testing.T) {
	active := func() (uint32, error) { return 501, nil }
	unknown := func() (uint32, error) { return 501, errors.New("no console") }
	if !allowedPeer(0, false, unknown) || !allowedPeer(501, true, active) || allowedPeer(502, true, active) ||
		allowedPeer(501, false, active) || allowedPeer(501, true, unknown) {
		t.Fatal("wrong console access policy")
	}
}

func TestUnixPeerCredentials(t *testing.T) {
	path := filepath.Join(t.TempDir(), "s")
	l, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	if err := secureSocket(path, false); err != nil {
		t.Fatal(err)
	}
	if st, err := os.Stat(path); err != nil || st.Mode().Perm() != 0600 {
		t.Fatal("socket must be private")
	}
	client, err := net.Dial("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	c, err := l.Accept()
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if got := peerContext(context.Background(), c).Value(peerKey{}); got != uint32(os.Geteuid()) {
		t.Fatalf("got peer %v", got)
	}
}

func TestLegacyMigration(t *testing.T) {
	old, dst := t.TempDir(), t.TempDir()
	if stateDir("/etc/brim.json") != SupportDir {
		t.Fatal("default configuration must use Application Support")
	}
	for _, name := range []string{"batt.sleep.json", "batt.state.json", "schedules.json", "history"} {
		src := filepath.Join(old, name)
		if name == "history" {
			if err := os.Mkdir(src, 0700); err != nil {
				t.Fatal(err)
			}
		} else if err := os.WriteFile(src, []byte("first"), 0600); err != nil {
			t.Fatal(err)
		}
		if got := migratePath(old, dst, name); got != filepath.Join(dst, name) {
			t.Fatal(got)
		}
		if _, err := os.Stat(src); !os.IsNotExist(err) {
			t.Fatal("old path remains")
		}
		if _, err := os.Stat(filepath.Join(dst, name)); err != nil {
			t.Fatal(err)
		}
	}
	legacy := filepath.Join(old, "schedules.json")
	if err := os.WriteFile(legacy, []byte("second"), 0600); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(migratePath(old, dst, "schedules.json"))
	if err != nil || string(data) != "first" {
		t.Fatal("new state overwritten")
	}
	if got := migratePath(old, filepath.Join(dst, "missing"), "schedules.json"); got != legacy {
		t.Fatal("missing migration fallback")
	}
}
