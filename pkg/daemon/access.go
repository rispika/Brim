package daemon

import (
	"context"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"path/filepath"

	"golang.org/x/sys/unix"
)

func prepareSupportDir(path string) error {
	if err := os.MkdirAll(path, 0700); err != nil {
		return err
	}
	var st unix.Stat_t
	if err := unix.Lstat(path, &st); err != nil {
		return err
	}
	if st.Mode&unix.S_IFMT != unix.S_IFDIR || st.Uid != 0 {
		return fmt.Errorf("expected root-owned state directory at %s", path)
	}
	return os.Chmod(path, 0700)
}

// Keep a newer destination intact. If an atomic move fails (e.g. separate
// volumes), keep using that particular legacy file until migration succeeds.
func migratePath(oldDir, newDir, name string) string {
	old, dst := filepath.Join(oldDir, name), filepath.Join(newDir, name)
	if _, err := os.Lstat(dst); !os.IsNotExist(err) {
		return dst
	}
	info, err := os.Lstat(old)
	if err != nil || info.Mode()&os.ModeSymlink != 0 {
		return dst
	}
	if err := os.Rename(old, dst); err != nil {
		slog.Warn("using legacy state", "path", old, "error", err)
		return old
	}
	return dst
}

// SleepStatePath locates the durable sleep snapshot for uninstall recovery.
func SleepStatePath(configPath string) string {
	dir := stateDir(configPath)
	if dir == SupportDir {
		if _, err := os.Lstat(filepath.Join(dir, "batt.sleep.json")); os.IsNotExist(err) {
			dir = "/etc"
		}
	}
	return filepath.Join(dir, "batt.sleep.json")
}

func secureSocket(path string, allowConsole bool) error {
	if !allowConsole {
		return os.Chmod(path, 0600)
	}
	// macOS staff (20) includes standard interactive accounts. Group
	// membership alone never grants access to a daemon request.
	if err := os.Chown(path, -1, 20); err != nil {
		return err
	}
	return os.Chmod(path, 0660)
}

type peerKey struct{}

func peerContext(ctx context.Context, c net.Conn) context.Context {
	conn, ok := c.(*net.UnixConn)
	if !ok {
		return ctx
	}
	raw, err := conn.SyscallConn()
	if err != nil {
		return ctx
	}
	var cred *unix.Xucred
	var peerErr error
	if err := raw.Control(func(fd uintptr) {
		cred, peerErr = unix.GetsockoptXucred(int(fd), unix.SOL_LOCAL, unix.LOCAL_PEERCRED)
	}); err != nil || peerErr != nil || cred == nil {
		return ctx
	}
	return context.WithValue(ctx, peerKey{}, cred.Uid)
}

func allowedPeer(uid uint32, allowConsole bool, console func() (uint32, error)) bool {
	if uid == 0 {
		return true
	}
	if !allowConsole {
		return false
	}
	active, err := console()
	return err == nil && uid == active
}

func consoleUID() (uint32, error) {
	var stat unix.Stat_t
	err := unix.Stat("/dev/console", &stat)
	return stat.Uid, err
}

func authorizeRequests(next http.Handler, allowConsole bool) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Check every request, including keep-alive after a user switch.
		uid, ok := r.Context().Value(peerKey{}).(uint32)
		if !ok || !allowedPeer(uid, allowConsole, consoleUID) {
			http.Error(w, "console user or root required", http.StatusForbidden)
			return
		}
		next.ServeHTTP(w, r)
	})
}
