//go:build android

package bridge

import (
	"context"
	"net/netip"
	"os"
	"sync"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/control"
	"github.com/sagernet/sing/common/logger"
	"github.com/sagernet/sing/common/x/list"
)

// defaultPlatformInterface returns a safe non-netlink Android fallback so sing-box
// never attempts to open Linux netlink sockets (banned on Android API 30+) even if
// a caller starts the core before registering the full VpnService bridge.
func defaultPlatformInterface() adapter.PlatformInterface {
	return &androidFallbackPlatform{}
}

type androidFallbackPlatform struct{}

var _ adapter.PlatformInterface = (*androidFallbackPlatform)(nil)

func (*androidFallbackPlatform) Initialize(adapter.NetworkManager) error { return nil }
func (*androidFallbackPlatform) UsePlatformAutoDetectInterfaceControl() bool {
	return true
}
func (*androidFallbackPlatform) AutoDetectInterfaceControl(int) error { return nil }
func (*androidFallbackPlatform) UsePlatformInterface() bool           { return false }
func (*androidFallbackPlatform) OpenInterface(*tun.Options, option.TunPlatformOptions) (tun.Tun, error) {
	return nil, os.ErrInvalid
}
func (*androidFallbackPlatform) ProcessPlatformOptions(option.TunPlatformOptions) error {
	return nil
}
func (*androidFallbackPlatform) UsePlatformDefaultInterfaceMonitor() bool { return true }
func (*androidFallbackPlatform) CreateDefaultInterfaceMonitor(logger.Logger) tun.DefaultInterfaceMonitor {
	return &noopInterfaceMonitor{}
}
func (*androidFallbackPlatform) UsePlatformNetworkInterfaces() bool { return true }
func (*androidFallbackPlatform) NetworkInterfaces() ([]adapter.NetworkInterface, error) {
	return nil, nil
}
func (*androidFallbackPlatform) UnderNetworkExtension() bool                { return false }
func (*androidFallbackPlatform) NetworkExtensionIncludeAllNetworks() bool   { return false }
func (*androidFallbackPlatform) ClearDNSCache()                             {}
func (*androidFallbackPlatform) RequestPermissionForWIFIState() error       { return nil }
func (*androidFallbackPlatform) ReadWIFIState(context.Context) adapter.WIFIState {
	return adapter.WIFIState{}
}
func (*androidFallbackPlatform) UsePlatformConnectionOwnerFinder() bool { return false }
func (*androidFallbackPlatform) FindConnectionOwner(*adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	return nil, os.ErrInvalid
}
func (*androidFallbackPlatform) UsePlatformWIFIMonitor() bool { return true }
func (*androidFallbackPlatform) UsePlatformNotification() bool {
	return false
}
func (*androidFallbackPlatform) SendNotification(*adapter.Notification) error { return nil }
func (*androidFallbackPlatform) CancelNotification(string, int32) error       { return nil }
func (*androidFallbackPlatform) MyInterfaceAddress() []netip.Addr             { return nil }
func (*androidFallbackPlatform) UsePlatformNeighborResolver() bool            { return false }
func (*androidFallbackPlatform) StartNeighborMonitor(adapter.NeighborUpdateListener) error {
	return os.ErrInvalid
}
func (*androidFallbackPlatform) CloseNeighborMonitor(adapter.NeighborUpdateListener) error {
	return nil
}
func (*androidFallbackPlatform) UsePlatformShell() bool    { return false }
func (*androidFallbackPlatform) CheckPlatformShell() error { return nil }
func (*androidFallbackPlatform) OpenShellSession(*adapter.PlatformUser, string, []string, string, int32, int32) (adapter.ShellSession, error) {
	return nil, os.ErrInvalid
}
func (*androidFallbackPlatform) LookupUser(string) (*adapter.PlatformUser, error) {
	return nil, os.ErrInvalid
}
func (*androidFallbackPlatform) LookupSFTPServer() (string, error)    { return "", os.ErrInvalid }
func (*androidFallbackPlatform) ReadSystemSSHHostKey() ([]byte, error) { return nil, os.ErrInvalid }
func (*androidFallbackPlatform) TailscaleHostname() string            { return "" }
func (*androidFallbackPlatform) UsePlatformBridge() bool              { return false }
func (*androidFallbackPlatform) CreateBridge(adapter.BridgeOptions) (adapter.BridgeSession, error) {
	return nil, os.ErrInvalid
}

type noopInterfaceMonitor struct {
	mu           sync.Mutex
	myInterfaces []string
}

var _ tun.DefaultInterfaceMonitor = (*noopInterfaceMonitor)(nil)

func (*noopInterfaceMonitor) Start() error                     { return nil }
func (*noopInterfaceMonitor) Close() error                     { return nil }
func (*noopInterfaceMonitor) DefaultInterface() *control.Interface { return nil }
func (*noopInterfaceMonitor) OverrideAndroidVPN() bool         { return false }
func (*noopInterfaceMonitor) AndroidVPNEnabled() bool          { return false }
func (*noopInterfaceMonitor) RegisterCallback(tun.DefaultInterfaceUpdateCallback) *list.Element[tun.DefaultInterfaceUpdateCallback] {
	return nil
}
func (*noopInterfaceMonitor) UnregisterCallback(*list.Element[tun.DefaultInterfaceUpdateCallback]) {}
func (m *noopInterfaceMonitor) RegisterMyInterface(name string) {
	m.mu.Lock()
	m.myInterfaces = append(m.myInterfaces, name)
	m.mu.Unlock()
}
func (m *noopInterfaceMonitor) MyInterfaces() []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]string, len(m.myInterfaces))
	copy(out, m.myInterfaces)
	return out
}
