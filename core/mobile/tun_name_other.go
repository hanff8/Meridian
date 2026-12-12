//go:build !(linux || darwin)

package boxmobile

func getTunnelName(int32) (string, error) {
	return "tun0", nil
}
