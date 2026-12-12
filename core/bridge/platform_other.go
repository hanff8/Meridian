//go:build !android

package bridge

import "github.com/sagernet/sing-box/adapter"

func defaultPlatformInterface() adapter.PlatformInterface {
	return nil
}
