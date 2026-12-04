#!/usr/bin/env python3
"""
Bit-exact model of src/fpga/pocket/filters/audio_lpf.sv (the "Audio Smoothing" option).

2nd-order Butterworth low-pass (RBJ cookbook, Q = 1/sqrt(2)) at fs = 48 kHz, direct form I,
evaluated sequentially in hardware with one multiplier.

Fixed point
  x        16-bit signed samples, used as x << F (24 bits)
  y state  24-bit signed, y * 2^F
  coeffs   18-bit signed Q2.16 (c * 65536); stored as b0, b1, b2, -a1, -a2
  acc      sum of coeff * operand, scale 2^(16+F); y_new = (acc + 2^15) >> 16, saturated to 24 bits
  out      (y_new + 2^(F-1)) >> F, saturated to 16 bits

Usage:
  lpf_model.py coeffs              print the coefficient table for the SystemVerilog source
  lpf_model.py wav in.wav out.wav mode    filter a 48 kHz 16-bit stereo WAV
"""
import math
import sys
import wave

F = 8
FS = 48000.0
MODES = {1: 11000.0, 2: 8000.0, 3: 6000.0}   # Light / Medium / Strong cut-off


def design(fc, fs=FS):
    w0 = 2 * math.pi * fc / fs
    alpha = math.sin(w0) / (2 / math.sqrt(2))
    a0 = 1 + alpha
    b0 = (1 - math.cos(w0)) / 2 / a0
    b1 = (1 - math.cos(w0)) / a0
    b2 = b0
    a1 = -2 * math.cos(w0) / a0
    a2 = (1 - alpha) / a0
    return b0, b1, b2, a1, a2


def quant(fc):
    b0, b1, b2, a1, a2 = design(fc)
    q = [round(c * 65536) for c in (b0, b1, b2, -a1, -a2)]
    for c in q:
        assert -(1 << 17) <= c < (1 << 17), c
    return q


def sat(v, bits):
    lo, hi = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
    return lo if v < lo else hi if v > hi else v


class Biquad:
    def __init__(self, mode):
        self.mode = mode
        self.c = quant(MODES[mode]) if mode else None
        self.x1 = self.x2 = 0
        self.y1 = self.y2 = 0

    def step(self, x):
        if not self.mode:
            return x
        c = self.c
        acc = c[0] * (x << F) + c[1] * (self.x1 << F) + c[2] * (self.x2 << F) + c[3] * self.y1 + c[4] * self.y2
        y = sat((acc + (1 << 15)) >> 16, 24)
        self.x2, self.x1 = self.x1, x
        self.y2, self.y1 = self.y1, y
        return sat((y + (1 << (F - 1))) >> F, 16)


def filter_wav(src, dst, mode):
    w = wave.open(src, "rb")
    assert w.getframerate() == 48000 and w.getsampwidth() == 2 and w.getnchannels() == 2
    raw = w.readframes(w.getnframes())
    import array
    a = array.array("h")
    a.frombytes(raw)
    L, R = Biquad(mode), Biquad(mode)
    out = array.array("h", [0]) * len(a)
    for i in range(0, len(a), 2):
        out[i] = L.step(a[i])
        out[i + 1] = R.step(a[i + 1])
    o = wave.open(dst, "wb")
    o.setnchannels(2)
    o.setsampwidth(2)
    o.setframerate(48000)
    o.writeframes(out.tobytes())
    o.close()


if __name__ == "__main__":
    if sys.argv[1] == "coeffs":
        for m, fc in MODES.items():
            q = quant(fc)
            dc = (q[0] + q[1] + q[2]) / (65536 - q[3] - q[4])
            print("mode %d fc %5.0f Hz: b0 %6d b1 %6d b2 %6d -a1 %7d -a2 %7d  (dc gain %.6f)" % (m, fc, *q, dc))
    elif sys.argv[1] == "wav":
        filter_wav(sys.argv[2], sys.argv[3], int(sys.argv[4]))
