package main

/*
#include <stdint.h>
#include <stdlib.h>
*/
import "C"

import (
	"strings"
	"sync"
	"unsafe"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"

	"github.com/moneyman0009/locsim-modified-/wireguardbridge/internal/packetflowtun"
)

const (
	startInvalidArguments = -1
	startInvalidSocket    = -2
	startInvalidConfig    = -3
	startDeviceUpFailed   = -4
	maxConfigBytes        = 64 * 1024
)

type runningTunnel struct {
	mu     sync.Mutex
	device *device.Device
	closed bool
}

var (
	tunnelsMu sync.Mutex
	tunnels   = make(map[int32]*runningTunnel)
	nextID    int32

	lastErrorMu sync.Mutex
	lastError   string
)

func setLastError(message string) {
	lastErrorMu.Lock()
	lastError = message
	lastErrorMu.Unlock()
}

func tunnelFor(identifier C.int32_t) (*runningTunnel, bool) {
	tunnelsMu.Lock()
	defer tunnelsMu.Unlock()
	tunnel, exists := tunnels[int32(identifier)]
	return tunnel, exists
}

// copyConfig makes a bounded copy of the caller's bytes. It rejects embedded NULs so
// C strings cannot truncate a UAPI configuration unexpectedly. The config contains secrets
// and must never be included in error messages or logs.
func copyConfig(settings *C.char, length C.size_t) (string, bool) {
	if settings == nil || length == 0 || length > maxConfigBytes {
		return "", false
	}
	value := C.GoStringN(settings, C.int(length))
	if strings.IndexByte(value, 0) >= 0 {
		return "", false
	}
	return value, true
}

// locsimWGStart receives a connected SOCK_DGRAM socket descriptor owned by the Swift side.
// settings is the WireGuard UAPI text and length is its exact byte count. Do not log it:
// it contains private-key material.
//
//export locsimWGStart
func locsimWGStart(settings *C.char, settingsLength C.size_t, socketFD C.int, mtu C.int) C.int32_t {
	setLastError("")
	config, ok := copyConfig(settings, settingsLength)
	if !ok || socketFD < 0 || mtu <= 0 {
		setLastError("invalid start arguments or configuration length")
		return C.int32_t(startInvalidArguments)
	}

	tunDevice, err := packetflowtun.New(int(socketFD), int(mtu))
	if err != nil {
		setLastError(err.Error())
		return C.int32_t(startInvalidSocket)
	}

	logger := &device.Logger{
		Verbosef: device.DiscardLogf,
		Errorf:   device.DiscardLogf,
	}
	wgDevice := device.NewDevice(tunDevice, conn.NewStdNetBind(), logger)
	if err := wgDevice.IpcSet(config); err != nil {
		wgDevice.Close()
		// The parser's error may include part of a user-provided configuration value.
		setLastError("invalid WireGuard UAPI configuration")
		return C.int32_t(startInvalidConfig)
	}
	if err := wgDevice.Up(); err != nil {
		wgDevice.Close()
		setLastError("could not start WireGuard device")
		return C.int32_t(startDeviceUpFailed)
	}

	tunnelsMu.Lock()
	nextID++
	if nextID <= 0 {
		nextID = 1
	}
	id := nextID
	for tunnels[id] != nil {
		nextID++
		if nextID <= 0 {
			nextID = 1
		}
		id = nextID
	}
	tunnels[id] = &runningTunnel{device: wgDevice}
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
	if !exists {
		return
	}

	tunnel.mu.Lock()
	defer tunnel.mu.Unlock()
	if !tunnel.closed {
		tunnel.closed = true
		tunnel.device.Close()
	}
}

// locsimWGBumpSockets refreshes WireGuard's UDP sockets after an iOS network-path change.
// The caller should invoke this from a serial/background queue, not the packetFlow read callback.
//
//export locsimWGBumpSockets
func locsimWGBumpSockets(identifier C.int32_t) C.int32_t {
	tunnel, exists := tunnelFor(identifier)
	if !exists {
		setLastError("unknown WireGuard tunnel handle")
		return -1
	}
	tunnel.mu.Lock()
	defer tunnel.mu.Unlock()
	if tunnel.closed {
		setLastError("WireGuard tunnel is stopping")
		return -1
	}
	if err := tunnel.device.BindUpdate(); err != nil {
		setLastError("WireGuard socket rebind failed")
		return -2
	}
	tunnel.device.SendKeepalivesToPeersWithCurrentKeypair()
	setLastError("")
	return 0
}

// locsimWGSetConfiguration applies a UAPI update to a running instance. It does not provide
// transactional rollback if the UAPI parser rejects a partially applied update. The settings
// bytes contain private-key material; never log or persist them.
//
//export locsimWGSetConfiguration
func locsimWGSetConfiguration(identifier C.int32_t, settings *C.char, settingsLength C.size_t) C.int32_t {
	config, ok := copyConfig(settings, settingsLength)
	if !ok {
		setLastError("invalid WireGuard configuration length")
		return -1
	}
	tunnel, exists := tunnelFor(identifier)
	if !exists {
		setLastError("unknown WireGuard tunnel handle")
		return -2
	}
	tunnel.mu.Lock()
	defer tunnel.mu.Unlock()
	if tunnel.closed {
		setLastError("WireGuard tunnel is stopping")
		return -2
	}
	if err := tunnel.device.IpcSet(config); err != nil {
		// Do not return parser errors: they may contain user-supplied configuration values.
		setLastError("invalid WireGuard UAPI update")
		return -3
	}
	setLastError("")
	return 0
}

// locsimWGCopyLastError returns a newly allocated C string owned by the caller.
//
//export locsimWGCopyLastError
func locsimWGCopyLastError() *C.char {
	lastErrorMu.Lock()
	message := lastError
	lastErrorMu.Unlock()
	return C.CString(message)
}

// locsimWGFreeString releases a string returned by locsimWGCopyLastError.
//
//export locsimWGFreeString
func locsimWGFreeString(value *C.char) {
	if value != nil {
		C.free(unsafe.Pointer(value))
	}
}

func main() {
	// The binary is built as a C archive and loaded by the iOS Network Extension.
}
