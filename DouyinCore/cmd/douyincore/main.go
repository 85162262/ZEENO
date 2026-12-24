package main

/*
#include <stdint.h>
*/
import "C"

import (
	"sync"

	"zeeno/douyincore/core"
)

var stateMu sync.Mutex

// DouyinCoreStart starts the in-process loopback HTTP resolver and returns the
// actual bound port (> 0) or a negative value on failure.
//
// preferredPort > 0 is tried first; zero falls back to 8000 and then to an
// ephemeral port. dataDir is created if non-empty and reserved for core data.
//
//export DouyinCoreStart
func DouyinCoreStart(preferredPort C.int32_t, dataDir *C.char) C.int32_t {
	stateMu.Lock()
	defer stateMu.Unlock()
	dir := ""
	if dataDir != nil {
		dir = C.GoString(dataDir)
	}
	port, err := core.Start(int(preferredPort), dir)
	if err != nil {
		return -1
	}
	return C.int32_t(port)
}

// DouyinCoreStop stops the loopback HTTP resolver.
//
//export DouyinCoreStop
func DouyinCoreStop() {
	stateMu.Lock()
	defer stateMu.Unlock()
	core.Stop()
}

func main() {}