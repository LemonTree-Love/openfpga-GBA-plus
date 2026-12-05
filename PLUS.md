# GBA PLUS (personal build of mincer_ray's openFPGA GBA core)

Base: [mincer-ray/openfpga-GBA](https://github.com/mincer-ray/openfpga-GBA) v1.1.0 (GPL-2.0).
Everything below is added on top; nothing from other cores' source is copied.

## Added

| Menu item | Address | Values |
|---|---|---|
| Aspect Ratio | `0x94` | 0 = 3:2 native, 1 = 5:4 (DOS 320x200 art), 2 = 4:3, 3 = Fill (10:9 on the Pocket, 16:9 docked), 4 = 7x9 Pixel Fill |
| Audio Smoothing | `0x98` | 0 = Off, 1 = Light (11 kHz), 2 = Medium (8 kHz), 3 = Strong (6 kHz) |

**Aspect Ratio** — `src/fpga/core/video_adapter.sv` sends the APF end-of-line word
"Set Scaler Slot" (`rgb[23:13]` = slot, `rgb[2:0]` = 0) on the first clock after every active
line; the menu value is synchronized and changes at vertical sync. The package's `video.json`
lists five scaler modes in the same order (slot 3 has `dock_aspect` 16:9). `video_skip` is now
only asserted while `video_de` is high, as the APF bus rules require. With a Pocket LCD display
mode (e.g. Original GBA LCD) the Pocket may not fully respect the shape; CRT Trinitron does.

**7x9 Pixel Fill** (slot 4) — the only way to fill the 1600x1440 screen with whole-number
pixels: frames drop 6 columns at each side (228x160) and the slot's 133:120 aspect makes the
Pocket scale exactly 7x across and 9x down (1596x1440). Each GBA pixel is 7:9, close to the
5:6 pixel of DOS 320x200 art (6.7% narrower), so it suits DOS ports such as Chinese Paladin,
not native GBA games. The crop follows the slot word by one frame, like the scaler. Docked
there is no integer fit; the slot's `dock_aspect` 19:16 gives the TV the DOS pixel shape.

**Scaler sharpness** (1.1.0-plus.3, packaging only) — `video.json` sets `defaults.sharpness`
to 3, the sharpest setting of the Pocket's scaler when no Display Mode is on (0 = softest; the
base core leaves it unset). At 7x9 the scale is exact, so nothing is lost; at the other shapes
GBA pixels alternate 6 and 7 screen pixels wide, about 0.04 mm apart on the 615 ppi screen.
The bitstream is the same as 1.1.0-plus.2.

**Audio Smoothing** — `src/fpga/pocket/filters/audio_lpf.sv`: 2nd-order Butterworth low-pass
at 48 kHz between the DC blocker and the mixer (12.288 MHz audio clock, one multiplier,
12 clocks per sample). It removes the sample-and-hold images of low-rate GBA Direct Sound
(heard as hiss / "electric" grit). Off is a straight bypass (one sample of extra latency).

Fast-forward already mutes audio in the base core; unchanged.

## Verification

- `scripts/plus/lpf_model.py` — bit-exact Python model; `lpf_vectors.py` + `tb_audio_lpf.sv`:
  41,800 samples (music, mode switches, full-scale squares, noise) identical to the model.
- `tb_video_adapter.sv` — 11 frames against the original adapter: sync identical; full
  frames have identical DE and latched pixels 0..239; the five cropped frames latch exactly
  pixels 6..233 of each line, same values; every line end carries the expected slot word;
  requests take effect at the next vertical sync and the crop one frame later.
- Hardware: aspect menu and Audio Smoothing tested on a Pocket (1.1.0-plus.1); 7x9 and the
  sharpness default not yet.

## Build and package

Push a branch: `.github/workflows/build-branch.yml` builds with `raetro/quartus:21.1`
(a free-disk step was added for private-repo runners). Then:

```
scripts/plus/package_plus.py <downloaded package zip> <staging dir> [--pal1 <custom.PAL1 dir>]
```

writes `Cores/custom.GBAPlus/` (platform `gba`, shares ROMs and saves with the other GBA cores).
