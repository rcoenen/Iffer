# Design Notes: ILBM Conversion And macOS UI

## Modules
- `IfferCore` (pure Swift, testable):
  - Decode image -> RGBA8
  - Quantize -> indexed pixels + palette
  - Pack -> ILBM planar `BODY`
  - Write -> IFF `FORM ILBM`
- `IfferApp` (SwiftUI):
  - Drag/drop
  - Options + output destination
  - Progress/status

## ILBM Encoding Decisions (v1)
- Output format: IFF `FORM` with form type `ILBM`.
- Chunks written (in this order):
  1. `BMHD`
  2. `CMAP`
  3. `BODY`
- Compression: none (`BMHD.compression = 0`) to minimize complexity and maximize early compatibility.
- Masking/alpha: none (`BMHD.masking = 0`), input alpha is ignored by compositing onto a black background.

### Word Alignment And Planar Packing
- ILBM stores data in bitplanes; for each scanline, each plane is padded to a 16-bit boundary.
- Define:
  - `bytesPerPlaneRow = ((width + 15) / 16) * 2`
- `BODY` layout for each `y`:
  - write plane 0 row bytes (MSB-first bit order within each byte)
  - write plane 1 row bytes
  - ...
  - write plane `nPlanes-1` row bytes

### Palette And Depth
- Supported palette sizes: `2^n` where `n` is 1..8.
- `nPlanes = log2(paletteSize)`.
- Deluxe Paint compatibility requires `CMAP` length to be exactly `3 * (1 << nPlanes)` bytes. If quantization produces fewer unique colors than the selected palette size, remaining entries are padded (zeros or repeated last color).

## Quantization
- Required outputs:
  - `palette`: `[RGB]` length = `paletteSize`
  - `indices`: `width * height` bytes, each value in `0..<paletteSize`
- Dithering option:
  - Floyd–Steinberg error diffusion in RGB space (sRGB bytes are acceptable for v1).
- Determinism:
  - Given identical input pixels and options, the produced palette and indices should be deterministic.

## UI/UX
- Single window.
- Drop zone covers the main content area; accepts files only.
- Options:
  - "Deluxe Paint compatible" toggle (default ON).
  - Palette size picker (2..256, powers of two).
  - Dithering toggle.
  - Output location: same directory as input OR user-selected folder.
- Feedback:
  - Show filename and conversion status.
  - On success: show output path and provide a "Reveal in Finder" action.

