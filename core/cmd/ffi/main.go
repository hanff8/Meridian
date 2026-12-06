package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"unsafe"

	"dev.meridian.singbox/core/bridge"
)

//export BoxVersion
func BoxVersion() *C.char {
	return C.CString(bridge.MarshalAction(nil, bridge.VersionString()))
}

//export BoxCheckConfig
func BoxCheckConfig(configJSON *C.char) *C.char {
	cfg := C.GoString(configJSON)
	err := bridge.Default().CheckConfig(cfg)
	return C.CString(bridge.MarshalAction(err, "config valid"))
}

//export BoxStart
func BoxStart(configJSON *C.char, workDir *C.char) *C.char {
	cfg := C.GoString(configJSON)
	dir := C.GoString(workDir)
	err := bridge.Default().Start(cfg, dir)
	return C.CString(bridge.MarshalAction(err, "started"))
}

//export BoxReload
func BoxReload(configJSON *C.char, workDir *C.char) *C.char {
	cfg := C.GoString(configJSON)
	dir := C.GoString(workDir)
	err := bridge.Default().Reload(cfg, dir)
	return C.CString(bridge.MarshalAction(err, "reloaded"))
}

//export BoxStop
func BoxStop() *C.char {
	err := bridge.Default().Stop()
	return C.CString(bridge.MarshalAction(err, "stopped"))
}

//export BoxStatus
func BoxStatus() *C.char {
	return C.CString(bridge.Default().StatusJSON())
}

//export BoxReadLogs
func BoxReadLogs(sinceSeq C.longlong) *C.char {
	return C.CString(bridge.Default().ReadLogsJSON(int64(sinceSeq)))
}

//export BoxFreeString
func BoxFreeString(ptr *C.char) {
	if ptr != nil {
		C.free(unsafe.Pointer(ptr))
	}
}

func main() {}
