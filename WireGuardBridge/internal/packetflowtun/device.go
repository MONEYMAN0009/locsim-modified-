// Package packetflowtun adapts a connected Unix datagram socket to WireGuard's tun.Device API.
//
// The Swift packet-tunnel provider owns NEPacketTunnelFlow. It sends selected IP packets to one
// endpoint of a SOCK_DGRAM socketpair; WireGuard reads them from this device. Decrypted packets
// written by WireGuard travel back over that same socketpair to Swift. This gives packet I/O one
// owner instead of asking WireGuard and LocSim to read the Network Extension flow concurrently.
package packetflowtun

import (
	"errors"
	"fmt"
	"io"
	"os"
	"sync"

	"golang.org/x/sys/unix"
	"golang.zx2c4.com/wireguard/tun"
)

const (
	// DefaultMTU matches the conservative iOS MTU used by WireGuardKit when no MTU is configured.
	DefaultMTU = 1280
	// MaximumMTU is bounded by the largest IP packet size represented by this bridge.
	MaximumMTU = 65535
)

// Device implements tun.Device over one endpoint of a connected SOCK_DGRAM socketpair.
type Device struct {
	file   *os.File
	mtu    int
	events chan tun.Event
	once   sync.Once
}

var _ tun.Device = (*Device)(nil)

// New duplicates fd. The caller retains ownership of the original descriptor.
// fd must be one endpoint of a connected AF_UNIX SOCK_DGRAM socketpair.
func New(fd, mtu int) (*Device, error) {
	if fd < 0 {
		return nil, fmt.Errorf("invalid socket descriptor %d", fd)
	}
	if mtu <= 0 || mtu > MaximumMTU {
		return nil, fmt.Errorf("invalid MTU %d", mtu)
	}

	socketType, err := unix.GetsockoptInt(fd, unix.SOL_SOCKET, unix.SO_TYPE)
	if err != nil {
		return nil, fmt.Errorf("inspect packet socket: %w", err)
	}
	if socketType != unix.SOCK_DGRAM {
		return nil, fmt.Errorf("packet socket must be SOCK_DGRAM, got type %d", socketType)
	}
	localAddress, err := unix.Getsockname(fd)
	if err != nil {
		return nil, fmt.Errorf("inspect local socket address: %w", err)
	}
	if _, ok := localAddress.(*unix.SockaddrUnix); !ok {
		return nil, errors.New("packet socket must use AF_UNIX")
	}
	if _, err := unix.Getpeername(fd); err != nil {
		return nil, fmt.Errorf("packet socket must be connected: %w", err)
	}

	duplicated, err := unix.Dup(fd)
	if err != nil {
		return nil, fmt.Errorf("duplicate packet socket: %w", err)
	}
	unix.CloseOnExec(duplicated)

	deviceFile := os.NewFile(uintptr(duplicated), "locsim-wireguard-packet-socket")
	if deviceFile == nil {
		_ = unix.Close(duplicated)
		return nil, errors.New("could not wrap duplicated packet socket")
	}

	return &Device{
		file:   deviceFile,
		mtu:    mtu,
		events: make(chan tun.Event),
	}, nil
}

// File returns the duplicated descriptor. Ownership remains with this Device.
func (d *Device) File() *os.File {
	return d.file
}

// Read reads one IP packet. SOCK_DGRAM preserves packet boundaries.
func (d *Device) Read(buffer []byte, offset int) (int, error) {
	if offset < 0 || offset > len(buffer) {
		return 0, fmt.Errorf("invalid read offset %d", offset)
	}
	if offset == len(buffer) {
		return 0, nil
	}
	return d.file.Read(buffer[offset:])
}

// Write sends one IP packet back to the Swift packet-flow dispatcher.
func (d *Device) Write(buffer []byte, offset int) (int, error) {
	if offset < 0 || offset > len(buffer) {
		return 0, fmt.Errorf("invalid write offset %d", offset)
	}
	packet := buffer[offset:]
	if len(packet) > d.mtu {
		return 0, fmt.Errorf("packet length %d exceeds MTU %d", len(packet), d.mtu)
	}
	written, err := d.file.Write(packet)
	if err != nil {
		return written, err
	}
	if written != len(packet) {
		return written, io.ErrShortWrite
	}
	return written, nil
}

// Flush is a no-op: each datagram write is delivered as an individual packet.
func (d *Device) Flush() error {
	return nil
}

func (d *Device) MTU() (int, error) {
	return d.mtu, nil
}

func (d *Device) Name() (string, error) {
	return "locsim-wireguard-packet-socket", nil
}

// Events is an empty event stream. The bridge explicitly calls device.Up after configuration.
func (d *Device) Events() <-chan tun.Event {
	return d.events
}

// Close unblocks a pending read and ends the event stream. It is safe to call more than once.
func (d *Device) Close() error {
	var closeErr error
	d.once.Do(func() {
		close(d.events)
		// Closing one descriptor does not wake a blocking read issued through another
		// duplicated descriptor on every Unix platform. Shutdown does; Close then releases it.
		_ = unix.Shutdown(int(d.file.Fd()), unix.SHUT_RDWR)
		closeErr = d.file.Close()
	})
	return closeErr
}
