// Command tunhelper runs sing-box in a separate, privileged process so that
// macOS can create a utun interface. The GUI stays unprivileged and keeps
// controlling the core through the Clash API exposed by this process.
package main

import (
	"errors"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"dev.meridian.singbox/core/bridge"
)

func main() {
	configPath := flag.String("config", "", "absolute path to the sing-box JSON config")
	workDir := flag.String("workdir", "", "absolute runtime working directory")
	parentPid := flag.Int("parent-pid", 0, "exit when this process disappears (0 = disabled)")
	flag.Parse()

	if err := validatePrivilegedEnv(*configPath, *workDir); err != nil {
		fmt.Fprintf(os.Stderr, "tunhelper: %v\n", err)
		os.Exit(2)
	}

	data, err := os.ReadFile(*configPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "tunhelper: read config: %v\n", err)
		os.Exit(1)
	}

	manager := bridge.Default()
	if err := manager.Start(string(data), *workDir); err != nil {
		fmt.Fprintf(os.Stderr, "tunhelper: start sing-box: %v\n", err)
		os.Exit(1)
	}
	fmt.Printf("tunhelper: sing-box %s started in privileged mode (pid=%d)\n", bridge.VersionString(), os.Getpid())

	// 父进程监视：GUI 崩溃或被强杀时不会有人来 kill 我们，留下的 root 进程
	// 会一直持有 utun 与控制端口，表现为整机断网且无法用 GUI 恢复。轮询
	// 父 pid 是否还存在，消失就自行收尾退出。
	if *parentPid > 0 {
		go watchParent(*parentPid, manager)
	}

	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGTERM, syscall.SIGINT)
	<-signals

	if err := manager.Stop(); err != nil {
		fmt.Fprintf(os.Stderr, "tunhelper: stop sing-box: %v\n", err)
	}
	fmt.Println("tunhelper: stopped")
}

// validatePrivilegedEnv 在读取配置前做一次最小安全校验。
//
// 这个进程以 euid 0 运行，配置文件却由非特权的 GUI 写入。若配置路径是
// 符号链接、或工作目录不是常规目录，攻击者就能在 GUI 写完与 root 读取之间
// 替换内容，或把 root 的日志/pid 写入引到别处。路径必须是绝对路径、常规
// 文件（配置）与常规目录（工作目录），且不得是符号链接。
func validatePrivilegedEnv(configPath, workDir string) error {
	if os.Geteuid() != 0 {
		return fmt.Errorf("must run with setuid root (euid=%d); reinstall the helper through the app", os.Geteuid())
	}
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

// watchParent 每隔两秒检查父进程是否仍然存在，不存在则停止内核并退出。
func watchParent(pid int, manager *bridge.Manager) {
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for range ticker.C {
		// signal 0 只做存在性检查，不真正发信号。
		err := syscall.Kill(pid, 0)
		if err != nil && errors.Is(err, syscall.ESRCH) {
			fmt.Fprintln(os.Stderr, "tunhelper: parent process exited, shutting down")
			if stopErr := manager.Stop(); stopErr != nil {
				fmt.Fprintf(os.Stderr, "tunhelper: stop sing-box: %v\n", stopErr)
			}
			os.Exit(0)
		}
	}
}
