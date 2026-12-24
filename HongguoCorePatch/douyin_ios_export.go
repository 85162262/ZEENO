package main

/*
#include <stdint.h>
*/
import "C"

import (
	"sync"

	douyincore "zeeno/douyincore/core"
)

// 与 Hongguo 核心合并编译进同一个 Go runtime / 静态库，导出给
// DouyinCoreBridge.swift 通过 dlsym 调用。两个独立的 Go c-archive 会带两份
// Go runtime，链接时产生 __cgo_topofstack / crosscall2 等 26 个重复符号，
// 因此 App 内不直接链接单独的 DouyinCore.a，而是由统一的 HongguoCore.a 提供符号。
var douyinCoreStateMu sync.Mutex

//export DouyinCoreStart
func DouyinCoreStart(preferredPort C.int32_t, dataDir *C.char) C.int32_t {
	douyinCoreStateMu.Lock()
	defer douyinCoreStateMu.Unlock()
	dir := ""
	if dataDir != nil {
		dir = C.GoString(dataDir)
	}
	port, err := douyincore.Start(int(preferredPort), dir)
	if err != nil {
		return -1
	}
	return C.int32_t(port)
}

//export DouyinCoreStop
func DouyinCoreStop() {
	douyinCoreStateMu.Lock()
	defer douyinCoreStateMu.Unlock()
	douyincore.Stop()
}