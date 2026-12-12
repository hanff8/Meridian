//go:build !unix

package boxmobile

import "os"

func dupFD(int) (int, error) {
	return -1, os.ErrInvalid
}
