"""Validate the built C ABI; optionally capture briefly without saving audio."""

import argparse
import ctypes as c
import time


class Device(c.Structure):
    _fields_ = [("id", c.c_uint32), ("name", c.POINTER(c.c_uint8)), ("name_len", c.c_size_t)]


class AudioBuffer(c.Structure):
    _fields_ = [
        ("frames", c.POINTER(c.c_float)),
        ("frame_count", c.c_uint32),
        ("channels", c.c_uint32),
        ("sample_rate", c.c_uint32),
        ("timestamp_ms", c.c_double),
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", required=True)
    parser.add_argument("--capture-seconds", type=float, default=0)
    args = parser.parse_args()
    lib = c.CDLL(args.library)
    lib.ac_init.restype = c.c_bool
    lib.ac_list_devices.argtypes = [c.POINTER(Device), c.c_size_t]
    lib.ac_list_devices.restype = c.c_size_t
    lib.ac_start_capture.argtypes = [c.c_uint32] * 4
    lib.ac_start_capture.restype = c.c_bool
    lib.ac_stop_capture.restype = None
    lib.ac_last_error.argtypes = [c.POINTER(c.c_uint8), c.c_size_t]
    lib.ac_last_error.restype = c.c_size_t
    lib.ac_read_buffer.argtypes = [c.POINTER(c.c_float), c.c_uint32, c.POINTER(AudioBuffer)]
    lib.ac_read_buffer.restype = c.c_uint32

    def error():
        message = (c.c_uint8 * 4096)()
        size = lib.ac_last_error(message, len(message))
        return bytes(message[:size]).decode("utf-8", errors="replace")

    assert lib.ac_init(), error()
    assert not lib.ac_start_capture(0xFFFFFFFF, 48000, 1, 512)
    assert error(), "A failed start must provide an error message"
    devices = (Device * 64)()
    count = lib.ac_list_devices(devices, len(devices))
    assert not error(), error()
    names = [c.string_at(d.name, d.name_len).decode("utf-8") for d in devices[:count]]
    assert len(set(names)) == len(names), "Device labels must be unambiguous"
    for device, name in zip(devices[:count], names):
        print(f"device {device.id}: {name}")
    if args.capture_seconds:
        assert count, "No input devices available for the capture check"
        samples = (c.c_float * 4096)()
        metadata = AudioBuffer()
        for attempt in range(2):
            assert lib.ac_start_capture(devices[0].id, 48000, 1, 512), error()
            try:
                received = 0
                previous = -1.0
                until = time.monotonic() + args.capture_seconds
                while time.monotonic() < until:
                    frames = lib.ac_read_buffer(samples, 2048, c.byref(metadata))
                    assert not error(), error()
                    if frames:
                        assert metadata.channels == 1
                        assert metadata.sample_rate > 0
                        assert metadata.timestamp_ms > previous
                        previous = metadata.timestamp_ms
                        received += frames
                    time.sleep(0.016)
                assert received, "Capture started but no audio frames arrived"
                print(f"capture {attempt + 1}: {received} frames at {metadata.sample_rate} Hz")
            finally:
                lib.ac_stop_capture()
            assert not error(), error()
    print("Native audio smoke checks passed")


if __name__ == "__main__":
    main()
