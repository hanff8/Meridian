//go:build !windows

package main

import (
	"errors"
	"fmt"
	"os"
	"syscall"
	"time"
)

// validateElevation 在 macOS 上要求 setuid-root：真实 uid 仍是普通用户，
// 有效 uid 为 0，才能创建 utun 网卡。
func validateElevation() error {
	if os.Geteuid() != 0 {
		return fmt.Errorf("must run with setuid root (euid=%d); reinstall the helper through the app", os.Geteuid())
	}
	return nil
}

// adjustControlFileOwner 把助手写出的控制文件交还给真实用户。
//
// setuid-root 进程创建的文件默认属主是 root；GUI 以普通用户运行时读不到
// ready/err/reload.result，会误判助手失败或热重载超时。os.Getuid/Getgid
// 返回的是真实身份（501/20），正是 GUI 需要的属主。文件权限保持 0600。
func adjustControlFileOwner(path string) error {
	if err := os.Chown(path, os.Getuid(), os.Getgid()); err != nil {
		return err
	}
	return os.Chmod(path, 0o600)
}

// watchParent 每隔两秒检查父进程是否仍然存在，不存在则停止内核并退出。
func watchParent(pid int, onExit func()) {
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for range ticker.C {
		// signal 0 只做存在性检查，不真正发信号。
		err := syscall.Kill(pid, 0)
		if err != nil && errors.Is(err, syscall.ESRCH) {
			onExit()
			return
		}
	}
}
