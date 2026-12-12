package boxmobile

import (
	"fmt"
	"net"
	"os"
	"testing"

	"dev.meridian.singbox/core/bridge"
	"github.com/sagernet/sing/common/control"
)

type fakePlatformBridge struct {
	protectedFds   []int32
	monitorStarted bool
	monitorClosed  bool
	listener       InterfaceUpdateListener
	interfacesJSON string
}

func (f *fakePlatformBridge) ProtectSocket(fd int32) bool {
	f.protectedFds = append(f.protectedFds, fd)
	return true
}

func (f *fakePlatformBridge) OpenTun(string) (int32, error) {
	return -1, fmt.Errorf("not used in non-tun test")
}

func (f *fakePlatformBridge) StartDefaultInterfaceMonitor(listener InterfaceUpdateListener) error {
	f.monitorStarted = true
	f.listener = listener
	if listener != nil {
		listener.UpdateDefaultInterface("wlan0", 7, false, false)
	}
	return nil
}

func (f *fakePlatformBridge) CloseDefaultInterfaceMonitor() error {
	f.monitorClosed = true
	return nil
}

func (f *fakePlatformBridge) GetInterfacesJSON() (string, error) {
	return f.interfacesJSON, nil
}

func (f *fakePlatformBridge) ClearDNSCache() {}

func TestRegisterPlatformBridgeInjectsNonNetlinkMonitorAndInterfaces(t *testing.T) {
	fake := &fakePlatformBridge{
		interfacesJSON: `[{"index":7,"mtu":1500,"name":"wlan0","addresses":["192.168.1.50/24"],"flags":35,"type":0,"dnsServers":["223.5.5.5"],"gateways":["192.168.1.1"],"metered":false}]`,
	}
	origDir, _ := os.Getwd()
	workDir := t.TempDir()
	RegisterPlatformBridge(fake)
	t.Cleanup(func() {
		_ = Stop()
		RegisterPlatformBridge(nil)
		if origDir != "" {
			_ = os.Chdir(origDir)
		}
	})

	// Minimal sing-box config with auto_detect_interface=true; with PlatformBridge registered,
	// sing-box must use StartDefaultInterfaceMonitor & GetInterfacesJSON rather than Linux netlink.
	cfg := `{
		"log": {"level": "info"},
		"inbounds": [
			{"type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 0}
		],
		"outbounds": [
			{"type": "direct", "tag": "direct"}
		],
		"route": {
			"auto_detect_interface": true,
			"final": "direct"
		},
		"experimental": {
			"clash_api": {
				"external_controller": "127.0.0.1:0",
				"secret": "test-secret"
			}
		}
	}`

	if err := Start(cfg, workDir); err != nil {
		t.Fatalf("Start with PlatformBridge failed: %v", err)
	}
	if !fake.monitorStarted {
		t.Fatalf("expected StartDefaultInterfaceMonitor to be called")
	}

	adapter := newPlatformAdapter(fake)
	ifaces, err := adapter.NetworkInterfaces()
	if err != nil {
		t.Fatalf("NetworkInterfaces failed: %v", err)
	}
	if len(ifaces) != 1 || ifaces[0].Name != "wlan0" || ifaces[0].Index != 7 {
		t.Fatalf("unexpected interfaces: %+v", ifaces)
	}
	if ifaces[0].Flags&net.FlagUp == 0 || ifaces[0].Flags&net.FlagRunning == 0 {
		t.Fatalf("expected FlagUp|FlagRunning, got %v", ifaces[0].Flags)
	}

	if err := Stop(); err != nil {
		t.Fatalf("Stop failed: %v", err)
	}
	if !fake.monitorClosed {
		t.Fatalf("expected CloseDefaultInterfaceMonitor to be called on Stop")
	}

	// Verify RegisterPlatformBridge(nil) resets cleanly without panicking.
	RegisterPlatformBridge(nil)
	_ = bridge.Default().Status()
	_ = control.Interface{}
}
