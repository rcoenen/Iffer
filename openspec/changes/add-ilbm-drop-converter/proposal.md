# Change: Add ILBM Drag-and-Drop Converter (macOS)

## Why
We want a small, offline macOS utility that converts common image formats (PNG/JPEG) into Amiga IFF ILBM (`FORM` type `ILBM`) `.iff` files that load correctly in Deluxe Paint and common Amiga emulators/viewers.

## What Changes
- Add a SwiftUI macOS app with a drag-and-drop UI to accept image files.
- Add a conversion core that:
  - Decodes input images via ImageIO.
  - Quantizes to an indexed palette (2..256 colors).
  - Emits a standards-compliant `FORM ILBM` `.iff` with `BMHD`, `CMAP`, and `BODY` chunks.
- Add user-visible options for compatibility and output:
  - "Deluxe Paint compatible" toggle (default ON).
  - Palette size picker (powers of two).
  - Dithering toggle.
  - Output destination (same folder or chosen folder).

## Out of Scope (v1)
- Alpha/mask support (e.g., `MASK`/`MSK`); input alpha is ignored.
- HAM/EHB, AGA/RTG, or writing `ANNO`, `AUTH`, etc.
- Lossless color preservation (quantization is expected).
- Compression (ByteRun1/RLE) unless added as a later option.

## Impact
- Affected specs (new):
  - `image-to-ilbm`
  - `macos-ui`
- Affected code (new):
  - `IfferCore` module (converter + ILBM writer)
  - `IfferApp` macOS SwiftUI target (drop UI + file I/O)

