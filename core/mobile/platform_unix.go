//go:build unix

package boxmobile

import "syscall"

func dupFD(fd int) (int, error) {
	return syscall.Dup(fd)
}
