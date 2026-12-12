// Command tunhelper runs sing-box in a separate, privileged process.
//
// On macOS the GUI cannot create a utun interface from an unprivileged process,
// so this binary is installed setuid-root and launched as the normal user. On
// Windows the GUI cannot create a WinTun adapter without Administrator rights,
// so the binary is launched through a UAC elevation prompt instead.
//
// In both cases the GUI stays unprivileged and keeps controlling the core
// through the Clash API exposed by this process. Windows additionally talks to
// the helper through control files (stop / reload / ready / err) because the
// shell does not hand the GUI a process handle for an elevated process — that
// is what lets Stop and Reload work without a second UAC prompt.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"sync"
	"syscall"
	"time"

	"dev.meridian.singbox/core/bridge"
)

// options 收集所有命令行开关。
//
// -config / -workdir / -parent-pid 是 macOS 与 Windows 共用的核心参数；
// -stop-file / -reload-file / -ready-file / -err-file / -log-file / -pid-file
// 是 Windows 的控制文件协议。macOS 不传这些开关，行为与之前完全一致。
type options struct {
	configPath string
	workDir    string
	parentPid  int
	stopFile   string
	reloadFile string
	readyFile  string
	errFile    string
	logFile    string
	pidFile    string
}

// shutdownOnce 保证 manager.Stop 只执行一次：信号、父进程消失、停止哨兵
// 三条路径可能同时触发收尾。
var shutdownOnce sync.Once

func main() {
	var opts options
	flag.StringVar(&opts.configPath, "config", "", "absolute path to the sing-box JSON config")
	flag.StringVar(&opts.workDir, "workdir", "", "absolute runtime working directory")
	flag.IntVar(&opts.parentPid, "parent-pid", 0, "exit when this process disappears (0 = disabled)")
	flag.StringVar(&opts.stopFile, "stop-file", "", "stop sentinel file watched while running")
	flag.StringVar(&opts.reloadFile, "reload-file", "", "reload sentinel file watched while running")
	flag.StringVar(&opts.readyFile, "ready-file", "", "file written once sing-box is running")
	flag.StringVar(&opts.errFile, "err-file", "", "file written when startup fails")
	flag.StringVar(&opts.logFile, "log-file", "", "append helper output to this file instead of the console")
	flag.StringVar(&opts.pidFile, "pid-file", "", "pid file (defaults to <workdir>/tun-helper.pid)")
	flag.Parse()

	closeLog := setupLogging(opts.logFile)
	defer closeLog()

	if err := validatePrivilegedEnv(opts.configPath, opts.workDir); err != nil {
		reportStartupError(opts, "tunhelper: %v", err)
		os.Exit(2)
	}

	data, err := os.ReadFile(opts.configPath)
	if err != nil {
		reportStartupError(opts, "tunhelper: read config: %v", err)
		os.Exit(1)
	}

	manager := bridge.Default()
	if err := manager.Start(string(data), opts.workDir); err != nil {
		reportStartupError(opts, "tunhelper: start sing-box: %v", err)
		os.Exit(1)
	}

	pidFile := opts.pidFile
	if pidFile == "" {
		pidFile = filepath.Join(opts.workDir, "tun-helper.pid")
	}
	if err := writeFileAtomic(pidFile, strconv.Itoa(os.Getpid())); err != nil {
		errorf("tunhelper: write pid file: %v", err)
	}
	if opts.readyFile != "" {
		if err := writeFileAtomic(opts.readyFile, "ok"); err != nil {
			errorf("tunhelper: write ready file: %v", err)
		}
	}
	logf("tunhelper: sing-box %s started in privileged mode (pid=%d)", bridge.VersionString(), os.Getpid())

	shutdown := func() {
		shutdownOnce.Do(func() {
			if err := manager.Stop(); err != nil {
				errorf("tunhelper: stop sing-box: %v", err)
			}
			// 停止/就绪/pid 文件都清理掉，GUI 才能确认进程已干净退出。
			for _, path := range []string{opts.stopFile, pidFile, opts.readyFile} {
				if path != "" {
					_ = os.Remove(path)
				}
			}
			logf("tunhelper: stopped")
		})
	}

	// 父进程监视：GUI 崩溃或被强杀时不会有人来通知我们，留下的特权进程
	// 会一直持有虚拟网卡与控制端口，表现为整机断网且无法用 GUI 恢复。
	if opts.parentPid > 0 {
		go watchParent(opts.parentPid, func() {
			errorf("tunhelper: parent process exited, shutting down")
			shutdown()
			os.Exit(0)
		})
	}

	// 控制文件：Windows 上 GUI 拿不到提权进程的句柄，停止与热重载只能靠
	// 用户在共享运行目录里放哨兵文件。macOS 不传这些开关，不会进入轮询。
	if opts.stopFile != "" || opts.reloadFile != "" {
		go watchControlFiles(opts, manager, func() {
			shutdown()
			os.Exit(0)
		})
	}

	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGTERM, syscall.SIGINT)
	<-signals

	shutdown()
}

// validatePrivilegedEnv 在读取配置前做一次最小安全校验。
//
// 这个进程以高权限运行，配置文件却由非特权的 GUI 写入。若配置路径是
// 符号链接、或工作目录不是常规目录，攻击者就能在 GUI 写完与特权进程读取
// 之间替换内容，或把特权进程的日志/pid 写入引到别处。路径必须是绝对路径、
// 常规文件（配置）与常规目录（工作目录），且不得是符号链接。
func validatePrivilegedEnv(configPath, workDir string) error {
	if err := validateElevation(); err != nil {
		return err
	}
	return validatePaths(configPath, workDir)
}

// validatePaths 只做路径校验，不检查提权状态。
//
// 拆出来是为了让单元测试能在非提权环境里验证路径规则。
func validatePaths(configPath, workDir string) error {
	if configPath == "" {
		return errors.New("-config is required")
	}
	if workDir == "" {
		return errors.New("-workdir is required")
	}
	if !filepath.IsAbs(configPath) {
		return fmt.Errorf("-config must be an absolute path, got %q", configPath)
	}
	if !filepath.IsAbs(workDir) {
		return fmt.Errorf("-workdir must be an absolute path, got %q", workDir)
	}

	configInfo, err := os.Lstat(configPath)
	if err != nil {
		return fmt.Errorf("stat config: %w", err)
	}
	if configInfo.Mode()&os.ModeSymlink != 0 {
		return fmt.Errorf("config path is a symlink, refusing: %s", configPath)
	}
	if !configInfo.Mode().IsRegular() {
		return fmt.Errorf("config path is not a regular file: %s", configPath)
	}

	workInfo, err := os.Lstat(workDir)
	if err != nil {
		return fmt.Errorf("stat workdir: %w", err)
	}
	if workInfo.Mode()&os.ModeSymlink != 0 {
		return fmt.Errorf("workdir is a symlink, refusing: %s", workDir)
	}
	if !workInfo.IsDir() {
		return fmt.Errorf("workdir is not a directory: %s", workDir)
	}
	return nil
}

// watchControlFiles 轮询控制文件。
//
// stop 哨兵出现即收尾退出；reload 哨兵出现则重新读取 -config 并热重载，
// 结果写到 <reload-file>.result（ok / err:<msg>）后删除哨兵。轮询周期取
// 250ms：对用户操作足够跟手，也不会让空闲进程占用 CPU。
func watchControlFiles(opts options, manager *bridge.Manager, exit func()) {
	ticker := time.NewTicker(250 * time.Millisecond)
	defer ticker.Stop()
	for range ticker.C {
		if opts.stopFile != "" && fileExists(opts.stopFile) {
			logf("tunhelper: stop requested by control file")
			_ = os.Remove(opts.stopFile)
			exit()
			return
		}
		if opts.reloadFile != "" && fileExists(opts.reloadFile) {
			handleReload(opts, manager)
		}
	}
}

// handleReload 读取新配置并热重载，结果写入 <reload-file>.result。
//
// 先读配置再删哨兵：GUI 侧只在看到 result 文件后才继续，所以顺序不能反。
func handleReload(opts options, manager *bridge.Manager) {
	var err error
	// GUI 可以在写入与助手读取之间替换路径；每次 reload 都重新做一次
	// 常规文件 / 非符号链接校验，不能只信启动时那一次。
	err = validatePaths(opts.configPath, opts.workDir)
	if err == nil {
		var data []byte
		data, err = os.ReadFile(opts.configPath)
		if err == nil {
			err = manager.Reload(string(data), opts.workDir)
		}
	}
	if writeErr := writeFileAtomic(opts.reloadFile+".result", reloadResult(err)); writeErr != nil {
		errorf("tunhelper: write reload result: %v", writeErr)
	}
	if err != nil {
		errorf("tunhelper: reload failed: %v", err)
	} else {
		logf("tunhelper: configuration reloaded from %s", opts.configPath)
	}
	_ = os.Remove(opts.reloadFile)
}

// reloadResult 是控制文件协议的一部分，GUI 按 "ok" / "err:<msg>" 解析。
func reloadResult(err error) string {
	if err == nil {
		return "ok"
	}
	return "err:" + err.Error()
}

// reportStartupError 把启动失败原因写到日志与 -err-file，让 GUI 能读到。
func reportStartupError(opts options, format string, args ...any) {
	message := fmt.Sprintf(format, args...)
	errorf("%s", message)
	if opts.errFile != "" {
		_ = writeFileAtomic(opts.errFile, message)
	}
}

var (
	logMu  sync.Mutex
	logOut io.Writer // nil 表示按调用方选择 stdout / stderr
)

// setupLogging 把输出重定向到 -log-file。
//
// Windows 的 GUI 子系统没有控制台，stdout/stderr 无处可去；GUI 通过
// -log-file 读取启动失败原因。macOS 不传该开关，输出仍走原生的
// stdout/stderr，由 Dart 侧收集。
func setupLogging(path string) func() {
	if path == "" {
		return func() {}
	}
	file, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		errorf("tunhelper: open log file: %v", err)
		return func() {}
	}
	logMu.Lock()
	logOut = file
	logMu.Unlock()
	return func() {
		logMu.Lock()
		logOut = nil
		logMu.Unlock()
		_ = file.Close()
	}
}

func logf(format string, args ...any) {
	writeLog(os.Stdout, format, args...)
}

func errorf(format string, args ...any) {
	writeLog(os.Stderr, format, args...)
}

func writeLog(fallback io.Writer, format string, args ...any) {
	logMu.Lock()
	defer logMu.Unlock()
	writer := logOut
	if writer == nil {
		writer = fallback
	}
	fmt.Fprintf(writer, format+"\n", args...)
}

// writeFileAtomic 用「临时文件 + rename」写小文件，避免 GUI 读到半截内容。
func writeFileAtomic(path, content string) error {
	dir := filepath.Dir(path)
	tmp, err := os.CreateTemp(dir, ".tunhelper-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if _, err := tmp.WriteString(content); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmpName, path); err != nil {
		return err
	}
	// setuid-root 助手创建的控制文件默认属于 root:0600，非特权 GUI 读不到。
	// 写完后把属主还给真实 uid/gid（Windows 上是 no-op）。
	return adjustControlFileOwner(path)
}

func fileExists(path string) bool {
	info, err := os.Stat(path)
	return err == nil && !info.IsDir()
}
