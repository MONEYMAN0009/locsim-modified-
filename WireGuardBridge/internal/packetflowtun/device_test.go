package packetflowtun

import (
	"bytes"
	"testing"
	"time"

	"golang.org/x/sys/unix"
)

func socketPair(t *testing.T, socketType int) (int, int) {
	t.Helper()
	fds, err := unix.Socketpair(unix.AF_UNIX, socketType, 0)
	if err != nil {
		t.Fatalf("create socketpair: %v", err)
	}
	t.Cleanup(func() {
		_ = unix.Close(fds[0])
		_ = unix.Close(fds[1])
	})
	return fds[0], fds[1]
}

func TestReadAndWritePreservePacketBoundaries(t *testing.T) {
	goFD, swiftFD := socketPair(t, unix.SOCK_DGRAM)
	device, err := New(goFD, 1280)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	defer device.Close()

	outbound := []byte{0x45, 0, 0, 20, 1, 2, 3, 4}
	if _, err := unix.Write(swiftFD, outbound); err != nil {
		t.Fatalf("write Swift endpoint: %v", err)
	}

	buffer := make([]byte, 64)
	n, err := device.Read(buffer, 8)
	if err != nil {
		t.Fatalf("Read: %v", err)
	}
	if !bytes.Equal(buffer[8:8+n], outbound) {
		t.Fatalf("Read packet = %v, want %v", buffer[8:8+n], outbound)
	}

	inbound := []byte{0x60, 0, 0, 0, 0, 8, 17, 64, 9, 8, 7}
	n, err = device.Write(append([]byte{0, 0, 0, 0}, inbound...), 4)
	if err != nil {
		t.Fatalf("Write: %v", err)
	}
	if n != len(inbound) {
		t.Fatalf("Write count = %d, want %d", n, len(inbound))
	}

	received := make([]byte, 64)
	n, err = unix.Read(swiftFD, received)
	if err != nil {
		t.Fatalf("read Swift endpoint: %v", err)
	}
	if !bytes.Equal(received[:n], inbound) {
		t.Fatalf("returned packet = %v, want %v", received[:n], inbound)
	}
}

func TestPacketsRemainSeparateDatagrams(t *testing.T) {
	goFD, swiftFD := socketPair(t, unix.SOCK_DGRAM)
	device, err := New(goFD, 1280)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	defer device.Close()

	packets := [][]byte{{0x45, 1}, {0x60, 2, 3}, {0x45, 4, 5, 6}}
	for _, packet := range packets {
		if _, err := unix.Write(swiftFD, packet); err != nil {
			t.Fatalf("write packet: %v", err)
		}
	}

	buffer := make([]byte, 32)
	for index, expected := range packets {
		n, err := device.Read(buffer, 0)
		if err != nil {
			t.Fatalf("Read packet %d: %v", index, err)
		}
		if !bytes.Equal(buffer[:n], expected) {
			t.Fatalf("packet %d = %v, want %v", index, buffer[:n], expected)
		}
	}
}

func TestWriteRejectsPacketsLargerThanMTU(t *testing.T) {
	goFD, _ := socketPair(t, unix.SOCK_DGRAM)
	device, err := New(goFD, 8)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	defer device.Close()

	if _, err := device.Write(make([]byte, 9), 0); err == nil {
		t.Fatal("expected oversized packet to be rejected")
	}
}

func TestNewRejectsInvalidArgumentsAndSocketTypes(t *testing.T) {
	if _, err := New(-1, 1280); err == nil {
		t.Fatal("expected invalid descriptor to be rejected")
	}
	if _, err := New(0, 0); err == nil {
		t.Fatal("expected zero MTU to be rejected")
	}
	if _, err := New(0, MaximumMTU+1); err == nil {
		t.Fatal("expected oversized MTU to be rejected")
	}

	streamFD, _ := socketPair(t, unix.SOCK_STREAM)
	if _, err := New(streamFD, 1280); err == nil {
		t.Fatal("expected SOCK_STREAM to be rejected")
	}
}

func TestCloseUnblocksReadAndClosesEvents(t *testing.T) {
	goFD, _ := socketPair(t, unix.SOCK_DGRAM)
	device, err := New(goFD, 1280)
	if err != nil {
		t.Fatalf("New: %v", err)
	}

	readDone := make(chan error, 1)
	go func() {
		_, err := device.Read(make([]byte, 64), 0)
		readDone <- err
	}()

	if err := device.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	if err := device.Close(); err != nil {
		t.Fatalf("second Close: %v", err)
	}
	select {
	case _, ok := <-device.Events():
		if ok {
			t.Fatal("unexpected TUN event")
		}
	case <-time.After(time.Second):
		t.Fatal("Events channel did not close")
	}
	select {
	case err := <-readDone:
		if err == nil {
			t.Fatal("Read unexpectedly succeeded after Close")
		}
	case <-time.After(time.Second):
		t.Fatal("Close did not unblock pending Read")
	}
}
