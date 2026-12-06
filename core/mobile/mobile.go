package boxmobile

import (
	"dev.meridian.singbox/core/bridge"
)

// Version returns the embedded sing-box core version.
func Version() string {
	return bridge.VersionString()
}

// CheckConfig validates a sing-box JSON configuration without starting services.
func CheckConfig(configJSON string) error {
	return bridge.Default().CheckConfig(configJSON)
}

// Start launches the embedded sing-box instance inside the mobile VPN extension.
func Start(configJSON string, workDir string) error {
	return bridge.Default().Start(configJSON, workDir)
}

// Reload hot-restarts the embedded sing-box instance with a new configuration.
func Reload(configJSON string, workDir string) error {
	return bridge.Default().Reload(configJSON, workDir)
}

// Stop shuts down the active sing-box instance and releases OS memory.
func Stop() error {
	return bridge.Default().Stop()
}

// StatusJSON returns runtime status as JSON (running, version, uptimeSec, memoryBytes, clashApi).
func StatusJSON() string {
	return bridge.Default().StatusJSON()
}

// ReadLogsJSON returns buffered log lines with sequence > sinceSeq.
func ReadLogsJSON(sinceSeq int64) string {
	return bridge.Default().ReadLogsJSON(sinceSeq)
}
