//go:build darwin

package boxmobile

import "golang.org/x/sys/unix"

func getTunnelName(fd int32) (string, error) {
	return unix.GetsockoptString(
		int(fd),
		2, // SYSPROTO_CONTROL
		2, // UTUN_OPT_IFNAME
	)
}
