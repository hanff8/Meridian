//go:build windows

package main

import (
	"errors"
	"fmt"
	"syscall"
	"time"
	"unsafe"
)

// processQueryLimitedInformation 允许查询任意同用户进程的基本信息，
// 比 PROCESS_QUERY_INFORMATION 的权限要求更低。
const processQueryLimitedInformation = 0x1000

// validateElevation 在 Windows 上要求进程令牌处于提权状态。
//
// 只有通过 UAC 提升后才可能创建 WinTun 网卡；普通权限下应当由 GUI 重新
// 拉起本程序，而不是静默继续到 sing-box 报 "Access is denied"。
func validateElevation() error {
	elevated, err := isElevated()
	if err != nil {
		return fmt.Errorf("check administrator privileges: %w", err)
	}
	if !elevated {
		return errors.New("must run elevated (Administrator); launch the helper through the app's UAC prompt")
	}
	return nil
}

// adjustControlFileOwner 在 Windows 上是 no-op：控制文件本来就由提权进程
// 创建在用户可访问的运行时目录，ACL 继承自父目录，不需要 chown。
func adjustControlFileOwner(string) error { return nil }

// isElevated 读取当前进程令牌的 TokenElevation 标志。
func isElevated() (bool, error) {
	process, err := syscall.GetCurrentProcess()
	if err != nil {
		return false, err
	}
	var token syscall.Token
	if err := syscall.OpenProcessToken(process, syscall.TOKEN_QUERY, &token); err != nil {
		return false, err
	}
	defer token.Close()

	var elevation struct {
		TokenIsElevated uint32
	}
	var returned uint32
	err = syscall.GetTokenInformation(
		token,
		uint32(syscall.TokenElevation),
		(*byte)(unsafe.Pointer(&elevation)),
		uint32(unsafe.Sizeof(elevation)),
		&returned,
	)
	if err != nil {
		return false, err
	}
	return elevation.TokenIsElevated != 0, nil
}

// watchParent 等待父进程句柄变为有信号状态。
//
// 先用 OpenProcess 拿到父进程句柄再阻塞等待：这样即使父进程先退出、PID
// 随后被复用，我们盯的仍是原来那个进程对象，不会误判成「父进程还在」。
// 拿不到句柄时退回轮询 GetExitCodeProcess。
func watchParent(pid int, onExit func()) {
	handle, err := syscall.OpenProcess(syscall.SYNCHRONIZE, false, uint32(pid))
	if err == nil {
		defer syscall.CloseHandle(handle)
		if _, waitErr := syscall.WaitForSingleObject(handle, syscall.INFINITE); waitErr != nil {
			errorf("tunhelper: wait for parent: %v", waitErr)
		}
		onExit()
		return
	}

	errorf("tunhelper: cannot open parent handle (%v); falling back to polling", err)
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for range ticker.C {
		if !processAlive(uint32(pid)) {
			onExit()
			return
		}
	}
}

// processAlive 判断 PID 对应的进程是否仍在运行。
func processAlive(pid uint32) bool {
	handle, err := syscall.OpenProcess(processQueryLimitedInformation, false, pid)
	if err != nil {
		// ERROR_INVALID_PARAMETER 表示 PID 已不存在；其他错误（如拒绝访问）
		// 发生在进程仍存活时，保守地当作存活，避免误杀正在运行的助手。
		return !errors.Is(err, syscall.Errno(87))
	}
	defer syscall.CloseHandle(handle)

	var exitCode uint32
	if err := syscall.GetExitCodeProcess(handle, &exitCode); err != nil {
		return true
	}
	const stillActive = 259 // STILL_ACTIVE
	return exitCode == stillActive
}
