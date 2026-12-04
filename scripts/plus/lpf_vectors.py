#!/usr/bin/env python3
"""
Generate test vectors for tb_audio_lpf.sv and the expected outputs, using the same
mode-switch semantics as the hardware:
  - mode 0: output = input, filter state cleared
  - mode changed on this strobe: state cleared, output holds its previous value
  - otherwise: filter the sample
Usage: lpf_vectors.py <music.wav> <outdir>
"""
import array
import math
import os
import random
import sys
import wave

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lpf_model as M


def music(path, n):
    w = wave.open(path, "rb")
    a = array.array("h")
    a.frombytes(w.readframes(n))
    return [(a[i], a[i + 1]) for i in range(0, len(a) - 1, 2)]


def main(wav, outdir):
    random.seed(7)
    samples = []
    mus = music(wav, 30000)
    # 1) each mode on music, with bypass gaps and direct mode-to-mode switches
    schedule = [(0, 500), (1, 6000), (2, 6000), (3, 6000), (0, 300), (3, 3000), (1, 3000), (2, 5000)]
    p = 0
    for mode, cnt in schedule:
        for _ in range(cnt):
            l, r = mus[p % len(mus)]
            samples.append((mode, l, r))
            p += 1
    # 2) full-scale square waves (saturation / overshoot) and white noise, strong + light
    for mode in (3, 1):
        for i in range(3000):
            v = 32767 if (i // 37) % 2 == 0 else -32768
            samples.append((mode, v, -v - 1))
        for i in range(3000):
            samples.append((mode, random.randint(-32768, 32767), random.randint(-32768, 32767)))
    # expected
    mode_q = 0
    L = R = None
    out = (0, 0)
    exp = []
    for mode, l, r in samples:
        if mode == 0 or mode != mode_q:
            L, R = M.Biquad(mode), M.Biquad(mode)      # cleared state
            if mode == 0:
                out = (l, r)
        else:
            out = (L.step(l), R.step(r))
        mode_q = mode
        exp.append(out)
    with open(os.path.join(outdir, "lpf_in.txt"), "w") as f:
        for mode, l, r in samples:
            f.write("%d %d %d\n" % (mode, l & 0xFFFF, r & 0xFFFF))
    with open(os.path.join(outdir, "lpf_out_expected.txt"), "w") as f:
        for l, r in exp:
            f.write("%d %d\n" % (l, r))
    print("vectors:", len(samples))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
