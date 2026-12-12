package bridge

import (
	"context"
	stdjson "encoding/json"
	"os"
	"runtime"
	"runtime/debug"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	singjson "github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
)

const maxRingLogs = 600

type LogRecord struct {
	Seq       int64  `json:"seq"`
	Timestamp int64  `json:"timestamp"`
	Level     string `json:"level"`
	Message   string `json:"message"`
}

type StatusPayload struct {
	Ok          bool   `json:"ok"`
	Running     bool   `json:"running"`
	Version     string `json:"version"`
	StartedAt   int64  `json:"startedAt"`
	UptimeSec   int64  `json:"uptimeSec"`
	ClashAPI    string `json:"clashApi"`
	MemoryBytes uint64 `json:"memoryBytes"`
	LastError   string `json:"lastError,omitempty"`
}

type ActionResult struct {
	Ok      bool   `json:"ok"`
	Version string `json:"version,omitempty"`
	Message string `json:"message,omitempty"`
	Error   string `json:"error,omitempty"`
}

type LogsResult struct {
	Ok      bool        `json:"ok"`
	NextSeq int64       `json:"nextSeq"`
	Logs    []LogRecord `json:"logs"`
}

type ringLogger struct {
	mu       sync.Mutex
	seq      atomic.Int64
	// sing-box log.Level 数值越小越严重：
	// Panic(0) < Fatal(1) < Error(2) < Warn(3) < Info(4) < Debug(5) < Trace(6)。
	// 只保留 level <= maxLevel 的日志。
	maxLevel atomic.Uint32
	records  []LogRecord
}

func newRingLogger() *ringLogger {
	r := &ringLogger{
		records: make([]LogRecord, 0, maxRingLogs),
	}
	r.maxLevel.Store(uint32(log.LevelInfo))
	return r
}

func parseConfiguredLevel(raw string) log.Level {
	trimmed := strings.ToLower(strings.TrimSpace(raw))
	if trimmed == "" {
		return log.LevelInfo
	}
	lvl, err := log.ParseLevel(trimmed)
	if err != nil {
		return log.LevelInfo
	}
	return lvl
}

func (r *ringLogger) SetLevel(level log.Level) {
	r.maxLevel.Store(uint32(level))
}

func (r *ringLogger) Level() log.Level {
	return log.Level(r.maxLevel.Load())
}

func (r *ringLogger) allows(level log.Level) bool {
	return level <= r.Level()
}

func (r *ringLogger) appendRecord(level string, message string) {
	next := r.seq.Add(1)
	rec := LogRecord{
		Seq:       next,
		Timestamp: time.Now().UnixMilli(),
		Level:     level,
		Message:   message,
	}
	r.mu.Lock()
	if len(r.records) >= maxRingLogs {
		copy(r.records, r.records[1:])
		r.records[len(r.records)-1] = rec
	} else {
		r.records = append(r.records, rec)
	}
	r.mu.Unlock()
}

func (r *ringLogger) WriteMessage(level log.Level, message string) {
	// sing-box v1.14 的 observableLogger 仅对控制台/文件输出按 factory.level 过滤，
	// 对 PlatformWriter 会无条件派发全部级别（含 debug/trace）。这里按配置阈值裁剪，
	// 防止低级别日志刷满环形缓冲并泄漏到前端。
	if !r.allows(level) {
		return
	}
	clean := strings.TrimRight(message, "\r\n")
	if clean == "" {
		return
	}
	r.appendRecord(log.FormatLevel(level), clean)
}

func (r *ringLogger) AppendInternal(level string, message string) {
	clean := strings.TrimRight(message, "\r\n")
	if clean == "" {
		return
	}
	parsed := parseConfiguredLevel(level)
	if !r.allows(parsed) {
		return
	}
	r.appendRecord(log.FormatLevel(parsed), clean)
}

func (r *ringLogger) ReadSince(sinceSeq int64) ([]LogRecord, int64) {
	r.mu.Lock()
	defer r.mu.Unlock()
	maxLevel := r.Level()
	out := make([]LogRecord, 0, len(r.records))
	latest := sinceSeq
	for _, item := range r.records {
		if item.Seq > latest {
			latest = item.Seq
		}
		if item.Seq > sinceSeq && parseConfiguredLevel(item.Level) <= maxLevel {
			out = append(out, item)
		}
	}
	return out, latest
}

type Manager struct {
	mu        sync.Mutex
	instance  *box.Box
	cancel    context.CancelFunc
	startedAt time.Time
	clashAPI  string
	lastError string
	logger    *ringLogger
	platform  adapter.PlatformInterface
}

// SetPlatformInterface registers an OS-specific platform bridge (Android VpnService /
// iOS NetworkExtension) used when initializing sing-box instances.
func (m *Manager) SetPlatformInterface(platform adapter.PlatformInterface) {
	m.mu.Lock()
	m.platform = platform
	m.mu.Unlock()
}

func (m *Manager) effectivePlatform() adapter.PlatformInterface {
	if m.platform != nil {
		return m.platform
	}
	return defaultPlatformInterface()
}

var defaultManager = &Manager{
	logger: newRingLogger(),
}

func Default() *Manager {
	return defaultManager
}

func VersionString() string {
	if C.Version != "" && C.Version != "unknown" {
		return C.Version
	}
	return "1.14.6"
}

func baseContext() context.Context {
	return include.Context(context.Background())
}

func ParseAndValidate(configJSON string) (option.Options, context.Context, error) {
	ctx := baseContext()
	opts, err := singjson.UnmarshalExtendedContext[option.Options](ctx, []byte(configJSON))
	if err != nil {
		return option.Options{}, nil, err
	}
	return opts, ctx, nil
}

func (m *Manager) CheckConfig(configJSON string) error {
	_, _, err := ParseAndValidate(configJSON)
	return err
}

func (m *Manager) Start(configJSON string, workDir string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.startLocked(configJSON, workDir)
}

func (m *Manager) Reload(configJSON string, workDir string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.startLocked(configJSON, workDir)
}

func (m *Manager) startLocked(configJSON string, workDir string) error {
	// 先校验新配置，再停旧实例。check config 不校验悬空引用，但 JSON 语法、
	// 未知字段与 Clash API 暴露面必须在这里挡下：无效配置不能把正在运行的
	// 隧道打掉。
	opts, baseCtx, err := ParseAndValidate(configJSON)
	if err != nil {
		m.lastError = err.Error()
		m.logger.AppendInternal("error", "配置校验失败: "+err.Error())
		return err
	}

	// 启动前立即同步环形日志器的过滤阈值（默认 info），让后续内部提示与
	// sing-box PlatformLogWriter 的全部日志都遵循 opts.Log.Level。
	configuredLevel := log.LevelInfo
	if opts.Log != nil {
		configuredLevel = parseConfiguredLevel(opts.Log.Level)
	}
	m.logger.SetLevel(configuredLevel)

	// check config 不校验控制面暴露面，这里做 start 前的最后一道闸：
	// 拒绝空 secret 与非回环监听，并收紧默认放开为 "*" 的 CORS。
	if err := validateClashAPI(&opts); err != nil {
		m.lastError = err.Error()
		m.logger.AppendInternal("error", "拒绝不安全的 Clash API 配置: "+err.Error())
		return err
	}
	applyClashAPIHardening(&opts)
	m.logger.AppendInternal("info", describeClashAPI(&opts))

	if m.instance != nil {
		_ = m.stopLocked()
	}

	if strings.TrimSpace(workDir) != "" {
		_ = os.MkdirAll(workDir, 0o755)
		_ = os.Chdir(workDir)
	}

	if opts.Log == nil {
		opts.Log = &option.LogOptions{}
	}
	opts.Log.DisableColor = true

	clashAddr := ""
	if opts.Experimental != nil && opts.Experimental.ClashAPI != nil {
		clashAddr = opts.Experimental.ClashAPI.ExternalController
	}

	ctx, cancel := context.WithCancel(service.ExtendContext(baseCtx))
	if platform := m.effectivePlatform(); platform != nil {
		ctx = service.ContextWith[adapter.PlatformInterface](ctx, platform)
	}
	instance, err := box.New(box.Options{
		Context:           ctx,
		Options:           opts,
		PlatformLogWriter: m.logger,
	})
	if err != nil {
		cancel()
		m.lastError = err.Error()
		m.logger.AppendInternal("error", "创建 sing-box 实例失败: "+err.Error())
		return err
	}

	if err := instance.Start(); err != nil {
		cancel()
		_ = instance.Close()
		m.lastError = err.Error()
		m.logger.AppendInternal("error", "启动 sing-box 服务失败: "+err.Error())
		return err
	}

	m.instance = instance
	m.cancel = cancel
	m.startedAt = time.Now()
	m.clashAPI = clashAddr
	m.lastError = ""
	m.logger.AppendInternal("info", "sing-box "+VersionString()+" 核心已启动")
	debug.FreeOSMemory()
	return nil
}

func (m *Manager) Stop() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.stopLocked()
}

func (m *Manager) stopLocked() error {
	if m.instance == nil {
		return nil
	}
	if m.cancel != nil {
		m.cancel()
	}
	inst := m.instance
	m.instance = nil
	m.cancel = nil
	m.clashAPI = ""
	err := inst.Close()
	m.logger.AppendInternal("info", "sing-box 核心已停止")
	debug.FreeOSMemory()
	if err != nil {
		m.lastError = err.Error()
		return err
	}
	return nil
}

func (m *Manager) Status() StatusPayload {
	m.mu.Lock()
	running := m.instance != nil
	started := m.startedAt
	clashAddr := m.clashAPI
	lastErr := m.lastError
	m.mu.Unlock()

	var mem runtime.MemStats
	runtime.ReadMemStats(&mem)

	var startedMillis int64
	var uptimeSec int64
	if running && !started.IsZero() {
		startedMillis = started.UnixMilli()
		uptimeSec = int64(time.Since(started).Seconds())
	}

	return StatusPayload{
		Ok:          true,
		Running:     running,
		Version:     VersionString(),
		StartedAt:   startedMillis,
		UptimeSec:   uptimeSec,
		ClashAPI:    clashAddr,
		MemoryBytes: mem.Alloc,
		LastError:   lastErr,
	}
}

func (m *Manager) StatusJSON() string {
	data, _ := stdjson.Marshal(m.Status())
	return string(data)
}

func (m *Manager) ReadLogsJSON(sinceSeq int64) string {
	logs, nextSeq := m.logger.ReadSince(sinceSeq)
	data, _ := stdjson.Marshal(LogsResult{
		Ok:      true,
		NextSeq: nextSeq,
		Logs:    logs,
	})
	return string(data)
}

func MarshalAction(err error, msg string) string {
	res := ActionResult{
		Ok:      err == nil,
		Version: VersionString(),
		Message: msg,
	}
	if err != nil {
		res.Error = err.Error()
	}
	data, _ := stdjson.Marshal(res)
	return string(data)
}
