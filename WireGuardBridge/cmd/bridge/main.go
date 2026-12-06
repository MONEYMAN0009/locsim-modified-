package main

/*
#include <stdint.h>
*/
import "C"

import (
	"sync"

	"golang.org/x/sys/unix"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"

	"github.com/MONEYMAN0009/locsim-modified-/WireGuardBridge/internal/packetflowtun"
)

const (
	startInvalidArguments = -1
	startInvalidSocket    = -2
	startInvalidConfig    = -3
	startDeviceUpFailed   = -4
)

type runningTunnel struct {
	device *device.Device
}

var (
	tunnelsMu sync.Mutex
	tunnels   = make(map[int32]runningTunnel)
	nextID    int32
)

// locsimWGStart receives a connected SOCK_DGRAM socket descriptor owned by the Swift side.
// settings is WireGuard's UAPI text. Do not log it: it contains the private key.
//
//export locsimWGStart
func locsimWGStart(settings *C.char, socketFD C.int, mtu C.int) C.int32_t {
	if settings == nil || socketFD < 0 || mtu <= 0 {
		return C.int32_t(startInvalidArguments)
	}

	tunDevice, err := packetflowtun.New(int(socketFD), int(mtu))
	if err != nil {
		return C.int32_t(startInvalidSocket)
	}

	logger := &device.Logger{
		Verbosef: device.DiscardLogf,
		Errorf:   device.DiscardLogf,
	}
	wgDevice := device.NewDevice(tunDevice, conn.NewStdNetBind(), logger)
	if err := wgDevice.IpcSet(C.GoString(settings)); err != nil {
		wgDevice.Close()
		return C.int32_t(startInvalidConfig)
	}
	if err := wgDevice.Up(); err != nil {
		wgDevice.Close()
		return C.int32_t(startDeviceUpFailed)
	}

	tunnelsMu.Lock()
	nextID++
	if nextID <= 0 {
		nextID = 1
	}
	id := nextID
	for tunnels[id].device != nil {
		nextID++
		if nextID <= 0 {
			nextID = 1
		}
		id = nextID
	}
	tunnels[id] = runningTunnel{device: wgDevice}
	tunnelsMu.Unlock()

	return C.int32_t(id)
}

// locsimWGStop stops a bridge started by locsimWGStart. It is safe to call for an unknown ID.
//
//export locsimWGStop
func locsimWGStop(identifier C.int32_t) {
	id := int32(identifier)
	tunnelsMu.Lock()
	tunnel, exists := tunnels[id]
	delete(tunnels, id)
	tunnelsMu.Unlock()
	if exists {
		tunnel.device.Close()
	}
}

// locsimWGLastErrorCode documents the negative error codes returned by locsimWGStart.
//
//export locsimWGLastErrorCode
func locsimWGLastErrorCode() C.int32_t {
	return -5
}

func main() {
	// The binary is built as a C archive and loaded by the iOS Network Extension.
}

// Keep the imported unix package referenced in c-archive builds so the socket bridge and
// the Go runtime use the same supported Darwin syscall package in the iOS target.
var _ = unix.EBADF
