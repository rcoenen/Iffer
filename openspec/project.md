# Project Context

## Purpose
Iffer is a simple macOS utility with a minimal UI: you drag-and-drop a PNG or JPEG and it outputs an Amiga IFF image (`FORM` type `ILBM`) with a `.iff` extension.

Primary goals:
- One-step conversion: drop file -> get `.iff` next to it (or in a chosen output folder).
- Output should load correctly in Deluxe Paint and common Amiga emulators/viewers (compatibility is a first-class requirement).
- Keep the app small, offline, and dependency-light.

## Tech Stack
- Language: Swift
- UI: SwiftUI (macOS)
- Image decoding: ImageIO (`CGImageSource`) + CoreGraphics (`CGImage`)
- Project/build: Xcode project built via `xcodebuild` (no need to open Xcode UI)
- Tests: XCTest

## Project Conventions

### Code Style
- Swift API naming guidelines.
- Types: `UpperCamelCase`; methods/properties: `lowerCamelCase`.
- Prefer `struct` for value types; keep the pure conversion logic free of UI concerns.
- Avoid “magic numbers” in file-format code: define constants for chunk IDs, header sizes, and bit masks.
- Keep modules small:
  - `IfferCore`: conversion, quantization, ILBM writer (pure Swift, testable).
  - `IfferApp`: SwiftUI drag/drop UI + file system I/O glue.
- Formatting:
  - If we add a formatter, prefer `swift-format` and keep it consistent across the repo.

### Architecture Patterns
- Separate “core” (deterministic conversion) from “app” (UI + file I/O).
- Core pipeline (high-level):
  1. Decode PNG/JPEG -> RGBA8 pixel buffer.
  2. Quantize to indexed palette (2..256 colors) with optional dithering.
  3. Pack indexed pixels into ILBM planar bitplanes (word-aligned rows).
  4. Write IFF container (`FORM ILBM`) with required chunks.
- All file-format writing is explicit and byte-oriented:
  - Big-endian integer writing for IFF/ILBM fields.
  - Chunk padding to even byte lengths (IFF rule).
- UI uses async work for conversion to avoid blocking the main thread; report progress/status in a simple way.

### Testing Strategy
- Unit tests in `IfferCore` for:
  - IFF chunk writer: lengths, padding, big-endian encoding.
  - ILBM packing: planar bitplane correctness for tiny synthetic images (including odd widths, e.g. 17px).
  - Determinism: same input/options -> same output bytes (where applicable).
- Golden/fixture tests:
  - A small set of PNG/JPEG fixtures converted to `.iff`, verified via a known-good reader/tool when available.
  - Optional local verification using Netpbm tools (e.g., `ilbmtoppm`) if installed; tests should skip gracefully if missing.

### Git Workflow
- Default branch: `main`.
- Work in short-lived feature branches; when created by the assistant, use the `codex/` prefix.
- Keep commits small and coherent; commit messages should describe the behavior change (avoid “WIP”).
- Do not rewrite history unless explicitly requested.

## Domain Context
- Target output format: Amiga IFF ILBM (`FORM` type `ILBM`), saved as `.iff`.
- Required chunks for MVP output:
  - `BMHD` (bitmap header)
  - `CMAP` (palette, RGB triples)
  - `BODY` (planar bitplane pixel data)
- Compatibility requirements (Deluxe Paint / emulator friendly):
  - Indexed color only (1..8 bitplanes, max 256 colors).
  - Palette chunk should be sized to `3 * (1<<nPlanes)` bytes (pad palette with repeats/zeros if needed).
  - Masking/alpha not supported for v1 (ignore input alpha).
  - Start with `compression=0` (uncompressed `BODY`); RLE/ByteRun1 can be added later behind an option.
- Planar packing rules (critical):
  - `bytesPerPlaneRow = ((width + 15) / 16) * 2` (16-bit word aligned).
  - For each row `y`, write plane rows in order: plane 0 bytes, plane 1 bytes, ... plane N-1 bytes; repeat for next row.

## Important Constraints
- Must work offline; no cloud services.
- Must accept common raster inputs (PNG/JPEG) and fail with clear errors for unsupported files.
- Output should be readable by Deluxe Paint and typical Amiga tooling (not just “some IFF”).
- Keep v1 scope tight:
  - Ignore alpha/masks.
  - Prefer correctness and compatibility over exotic ILBM modes (HAM/EHB, etc.).

## External Dependencies
- No required external services.
- Optional developer tools for verification (not required at runtime):
  - Netpbm (`ilbmtoppm`, etc.) if present on the machine.
