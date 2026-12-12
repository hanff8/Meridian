package boxmobile

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"os"
	"strings"
	"sync"

	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/option"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/control"
	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/common/logger"
	"github.com/sagernet/sing/common/x/list"
)

// InterfaceUpdateListener receives default-network updates from Android ConnectivityManager
// (or iOS NWPathMonitor) and forwards them into sing-box's NetworkManager.
type InterfaceUpdateListener interface {
	UpdateDefaultInterface(interfaceName string, interfaceIndex int32, isExpensive bool, isConstrained bool)
}

// PlatformBridge is implemented by the mobile host (Android BoxVpnService) via gomobile.
type PlatformBridge interface {
	ProtectSocket(fd int32) bool
	OpenTun(optionsJSON string) (int32, error)
	StartDefaultInterfaceMonitor(listener InterfaceUpdateListener) error
	CloseDefaultInterfaceMonitor() error
	GetInterfacesJSON() (string, error)
	ClearDNSCache()
}

type tunOpenPayload struct {
	MTU                      uint32   `json:"mtu"`
	AutoRoute                bool     `json:"autoRoute"`
	StrictRoute              bool     `json:"strictRoute"`
	Inet4Address             []string `json:"inet4Address,omitempty"`
	Inet6Address             []string `json:"inet6Address,omitempty"`
	Inet4RouteAddress        []string `json:"inet4RouteAddress,omitempty"`
	Inet6RouteAddress        []string `json:"inet6RouteAddress,omitempty"`
	Inet4RouteExcludeAddress []string `json:"inet4RouteExcludeAddress,omitempty"`
	Inet6RouteExcludeAddress []string `json:"inet6RouteExcludeAddress,omitempty"`
	HTTPProxyServer          string   `json:"httpProxyServer,omitempty"`
	HTTPProxyPort            int      `json:"httpProxyPort,omitempty"`
}

type hostNetworkInterface struct {
	Index      int      `json:"index"`
	MTU        int      `json:"mtu"`
	Name       string   `json:"name"`
	Addresses  []string `json:"addresses"`
	Flags      uint32   `json:"flags"`
	Type       int      `json:"type"`
	DNSServers []string `json:"dnsServers"`
	Gateways   []string `json:"gateways"`
	Metered    bool     `json:"metered"`
}

var _ adapter.PlatformInterface = (*platformAdapter)(nil)

type platformAdapter struct {
	host                   PlatformBridge
	networkManager         adapter.NetworkManager
	myTunName              string
	myTunAddress           []netip.Addr
	defaultInterfaceAccess sync.Mutex
	defaultInterface       *control.Interface
	isExpensive            bool
	isConstrained          bool
}

func newPlatformAdapter(host PlatformBridge) *platformAdapter {
	return &platformAdapter{host: host}
}

func (w *platformAdapter) Initialize(networkManager adapter.NetworkManager) error {
	w.networkManager = networkManager
	return nil
}

func (w *platformAdapter) UsePlatformAutoDetectInterfaceControl() bool {
	return true
}

func (w *platformAdapter) AutoDetectInterfaceControl(fd int) error {
	if !w.host.ProtectSocket(int32(fd)) {
		return errors.New("platform protect socket failed")
	}
	return nil
}

func (w *platformAdapter) UsePlatformInterface() bool {
	return true
}

func (w *platformAdapter) OpenInterface(options *tun.Options, platformOptions option.TunPlatformOptions) (tun.Tun, error) {
	if len(options.IncludeUID) > 0 || len(options.ExcludeUID) > 0 {
		return nil, E.New("platform: unsupported uid options")
	}
	if len(options.IncludeAndroidUser) > 0 {
		return nil, E.New("platform: unsupported android_user option")
	}
	routeRanges, err := options.BuildAutoRouteRanges(true)
	if err != nil {
		return nil, err
	}
	payload := tunOpenPayload{
		MTU:         options.MTU,
		AutoRoute:   options.AutoRoute,
		StrictRoute: options.StrictRoute,
	}
	for _, p := range options.Inet4Address {
		payload.Inet4Address = append(payload.Inet4Address, p.String())
	}
	for _, p := range options.Inet6Address {
		payload.Inet6Address = append(payload.Inet6Address, p.String())
	}
	for _, p := range routeRanges {
		if p.Addr().Is4() {
			payload.Inet4RouteAddress = append(payload.Inet4RouteAddress, p.String())
		} else {
			payload.Inet6RouteAddress = append(payload.Inet6RouteAddress, p.String())
		}
	}
	for _, p := range options.Inet4RouteExcludeAddress {
		payload.Inet4RouteExcludeAddress = append(payload.Inet4RouteExcludeAddress, p.String())
	}
	for _, p := range options.Inet6RouteExcludeAddress {
		payload.Inet6RouteExcludeAddress = append(payload.Inet6RouteExcludeAddress, p.String())
	}
	if platformOptions.HTTPProxy != nil && platformOptions.HTTPProxy.Enabled {
		payload.HTTPProxyServer = platformOptions.HTTPProxy.Server
		payload.HTTPProxyPort = int(platformOptions.HTTPProxy.ServerPort)
	}

	rawOptions, err := json.Marshal(payload)
	if err != nil {
		return nil, E.Cause(err, "encode tun options")
	}
	tunFd, err := w.host.OpenTun(string(rawOptions))
	if err != nil {
		return nil, err
	}
	if tunFd < 0 {
		return nil, E.New("platform OpenTun returned invalid file descriptor")
	}

	name, nameErr := getTunnelName(tunFd)
	if nameErr != nil || strings.TrimSpace(name) == "" {
		name = "tun0"
	}
	options.Name = name
	if options.InterfaceMonitor != nil {
		options.InterfaceMonitor.RegisterMyInterface(name)
	}

	dupFd, err := dupFD(int(tunFd))
	if err != nil {
		return nil, E.Cause(err, "dup tun file descriptor")
	}
	options.FileDescriptor = dupFd

	addrs := make([]netip.Addr, 0, len(options.Inet4Address)+len(options.Inet6Address))
	for _, p := range options.Inet4Address {
		addrs = append(addrs, p.Addr())
	}
	for _, p := range options.Inet6Address {
		addrs = append(addrs, p.Addr())
	}
	w.myTunName = name
	w.myTunAddress = addrs

	return tun.New(*options)
}

func (w *platformAdapter) ProcessPlatformOptions(option.TunPlatformOptions) error {
	return nil
}

func (w *platformAdapter) MyInterfaceAddress() []netip.Addr {
	return w.myTunAddress
}

func (w *platformAdapter) UsePlatformDefaultInterfaceMonitor() bool {
	return true
}

func (w *platformAdapter) CreateDefaultInterfaceMonitor(log logger.Logger) tun.DefaultInterfaceMonitor {
	return &mobileInterfaceMonitor{
		platformAdapter: w,
		logger:          log,
	}
}

func (w *platformAdapter) UsePlatformNetworkInterfaces() bool {
	return true
}

func (w *platformAdapter) NetworkInterfaces() ([]adapter.NetworkInterface, error) {
	raw, err := w.host.GetInterfacesJSON()
	if err != nil {
		return nil, err
	}
	raw = strings.TrimSpace(raw)
	if raw == "" || raw == "[]" {
		return nil, nil
	}
	var decoded []hostNetworkInterface
	if err := json.Unmarshal([]byte(raw), &decoded); err != nil {
		return nil, E.Cause(err, "decode host network interfaces")
	}
	interfaces := make([]adapter.NetworkInterface, 0, len(decoded))
	for _, item := range decoded {
		name := strings.TrimSpace(item.Name)
		if name == "" {
			continue
		}
		var prefixes []netip.Prefix
		for _, rawAddr := range item.Addresses {
			if prefix, parseErr := netip.ParsePrefix(strings.TrimSpace(rawAddr)); parseErr == nil {
				prefixes = append(prefixes, prefix)
			}
		}
		var gateways []netip.Addr
		for _, rawGw := range item.Gateways {
			if gw, parseErr := netip.ParseAddr(strings.TrimSpace(rawGw)); parseErr == nil {
				gateways = append(gateways, gw.Unmap().WithZone(""))
			}
		}
		w.defaultInterfaceAccess.Lock()
		isDefault := name != w.myTunName && w.defaultInterface != nil && item.Index == w.defaultInterface.Index
		isExpensive := item.Metered || (isDefault && w.isExpensive)
		isConstrained := isDefault && w.isConstrained
		w.defaultInterfaceAccess.Unlock()

		interfaces = append(interfaces, adapter.NetworkInterface{
			Interface: control.Interface{
				Index:     item.Index,
				MTU:       item.MTU,
				Name:      name,
				Addresses: prefixes,
				Flags:     decodeNetFlags(item.Flags),
			},
			Type:        C.InterfaceType(item.Type),
			DNSServers:  item.DNSServers,
			Gateways:    gateways,
			Expensive:   isExpensive,
			Constrained: isConstrained,
		})
	}
	return common.UniqBy(interfaces, func(it adapter.NetworkInterface) string {
		return it.Name
	}), nil
}

func decodeNetFlags(bits uint32) net.Flags {
	var f net.Flags
	if bits&1 != 0 {
		f |= net.FlagUp
	}
	if bits&2 != 0 {
		f |= net.FlagBroadcast
	}
	if bits&4 != 0 {
		f |= net.FlagLoopback
	}
	if bits&8 != 0 {
		f |= net.FlagPointToPoint
	}
	if bits&16 != 0 {
		f |= net.FlagMulticast
	}
	if bits&32 != 0 {
		f |= net.FlagRunning
	}
	return f
}

func (w *platformAdapter) UnderNetworkExtension() bool                { return false }
func (w *platformAdapter) NetworkExtensionIncludeAllNetworks() bool   { return false }
func (w *platformAdapter) ClearDNSCache()                             { w.host.ClearDNSCache() }
func (w *platformAdapter) RequestPermissionForWIFIState() error       { return nil }
func (w *platformAdapter) ReadWIFIState(context.Context) adapter.WIFIState {
	return adapter.WIFIState{}
}
func (w *platformAdapter) UsePlatformConnectionOwnerFinder() bool { return false }
func (w *platformAdapter) FindConnectionOwner(*adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	return nil, os.ErrInvalid
}
func (w *platformAdapter) UsePlatformWIFIMonitor() bool           { return true }
func (w *platformAdapter) UsePlatformNotification() bool          { return false }
func (w *platformAdapter) SendNotification(*adapter.Notification) error { return nil }
func (w *platformAdapter) CancelNotification(string, int32) error { return nil }
func (w *platformAdapter) UsePlatformNeighborResolver() bool      { return false }
func (w *platformAdapter) StartNeighborMonitor(adapter.NeighborUpdateListener) error {
	return os.ErrInvalid
}
func (w *platformAdapter) CloseNeighborMonitor(adapter.NeighborUpdateListener) error {
	return nil
}
func (w *platformAdapter) UsePlatformShell() bool    { return false }
func (w *platformAdapter) CheckPlatformShell() error { return nil }
func (w *platformAdapter) OpenShellSession(*adapter.PlatformUser, string, []string, string, int32, int32) (adapter.ShellSession, error) {
	return nil, os.ErrInvalid
}
func (w *platformAdapter) LookupUser(string) (*adapter.PlatformUser, error) {
	return nil, os.ErrInvalid
}
func (w *platformAdapter) LookupSFTPServer() (string, error)    { return "", os.ErrInvalid }
func (w *platformAdapter) ReadSystemSSHHostKey() ([]byte, error) { return nil, os.ErrInvalid }
func (w *platformAdapter) TailscaleHostname() string            { return "" }
func (w *platformAdapter) UsePlatformBridge() bool              { return false }
func (w *platformAdapter) CreateBridge(adapter.BridgeOptions) (adapter.BridgeSession, error) {
	return nil, os.ErrInvalid
}

var (
	_ tun.DefaultInterfaceMonitor = (*mobileInterfaceMonitor)(nil)
	_ InterfaceUpdateListener     = (*mobileInterfaceMonitor)(nil)
)

type mobileInterfaceMonitor struct {
	*platformAdapter
	logger                      logger.Logger
	callbacks                   list.List[tun.DefaultInterfaceUpdateCallback]
	myInterfaces                []string
	defaultInterfaceInitialized bool
}

func (m *mobileInterfaceMonitor) Start() error {
	return m.host.StartDefaultInterfaceMonitor(m)
}

func (m *mobileInterfaceMonitor) Close() error {
	return m.host.CloseDefaultInterfaceMonitor()
}

func (m *mobileInterfaceMonitor) DefaultInterface() *control.Interface {
	m.defaultInterfaceAccess.Lock()
	defer m.defaultInterfaceAccess.Unlock()
	return m.defaultInterface
}

func (m *mobileInterfaceMonitor) OverrideAndroidVPN() bool { return false }
func (m *mobileInterfaceMonitor) AndroidVPNEnabled() bool  { return false }

func (m *mobileInterfaceMonitor) RegisterCallback(callback tun.DefaultInterfaceUpdateCallback) *list.Element[tun.DefaultInterfaceUpdateCallback] {
	m.defaultInterfaceAccess.Lock()
	defer m.defaultInterfaceAccess.Unlock()
	return m.callbacks.PushBack(callback)
}

func (m *mobileInterfaceMonitor) UnregisterCallback(element *list.Element[tun.DefaultInterfaceUpdateCallback]) {
	m.defaultInterfaceAccess.Lock()
	defer m.defaultInterfaceAccess.Unlock()
	m.callbacks.Remove(element)
}

func (m *mobileInterfaceMonitor) UpdateDefaultInterface(interfaceName string, interfaceIndex32 int32, isExpensive bool, isConstrained bool) {
	m.defaultInterfaceAccess.Lock()
	m.isExpensive = isExpensive
	m.isConstrained = isConstrained
	m.defaultInterfaceAccess.Unlock()

	if m.networkManager != nil {
		if err := m.networkManager.UpdateInterfaces(); err != nil && m.logger != nil {
			m.logger.Error(E.Cause(err, "update interfaces"))
		}
	}

	m.defaultInterfaceAccess.Lock()
	if interfaceIndex32 < 0 || strings.TrimSpace(interfaceName) == "" {
		m.defaultInterface = nil
		m.defaultInterfaceInitialized = true
		callbacks := m.callbacks.Array()
		m.defaultInterfaceAccess.Unlock()
		for _, cb := range callbacks {
			cb(nil, 0)
		}
		return
	}

	var newInterface *control.Interface
	if m.networkManager != nil {
		finder := m.networkManager.InterfaceFinder()
		if found, err := finder.ByIndex(int(interfaceIndex32)); err == nil {
			newInterface = found
		} else if foundByName, errName := finder.ByName(interfaceName); errName == nil {
			newInterface = foundByName
		}
	}
	if newInterface == nil {
		newInterface = &control.Interface{
			Index: int(interfaceIndex32),
			Name:  interfaceName,
			Flags: net.FlagUp | net.FlagRunning,
		}
	}

	oldInterface := m.defaultInterface
	m.defaultInterface = newInterface
	if m.defaultInterfaceInitialized && oldInterface != nil && oldInterface.Name == newInterface.Name && oldInterface.Index == newInterface.Index {
		m.defaultInterfaceAccess.Unlock()
		return
	}
	m.defaultInterfaceInitialized = true
	callbacks := m.callbacks.Array()
	m.defaultInterfaceAccess.Unlock()
	for _, cb := range callbacks {
		cb(newInterface, 0)
	}
}

func (m *mobileInterfaceMonitor) RegisterMyInterface(interfaceName string) {
	m.defaultInterfaceAccess.Lock()
	m.myInterfaces = append(m.myInterfaces, interfaceName)
	m.defaultInterfaceAccess.Unlock()
}

func (m *mobileInterfaceMonitor) MyInterfaces() []string {
	m.defaultInterfaceAccess.Lock()
	defer m.defaultInterfaceAccess.Unlock()
	out := make([]string, len(m.myInterfaces))
	copy(out, m.myInterfaces)
	return out
}
