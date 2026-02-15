## 1. Spec And Design
- [ ] Write delta specs for `image-to-ilbm` and `macos-ui`
- [ ] Validate OpenSpec change: `openspec validate add-ilbm-drop-converter --strict`

## 2. Project Scaffolding
- [ ] Create Xcode project with targets:
  - [ ] `IfferCore` (Swift module)
  - [ ] `IfferApp` (SwiftUI macOS app)
  - [ ] `IfferCoreTests` (XCTest)
- [ ] Ensure `xcodebuild` builds from CLI (no Xcode UI required)

## 3. IFF/ILBM Writer (Core)
- [ ] Implement IFF chunk writer (IDs, big-endian lengths, even-byte padding)
- [ ] Implement `BMHD` encoder for ILBM (width/height/depth/etc.)
- [ ] Implement `CMAP` encoder with compatibility sizing rules
- [ ] Implement planar packing into `BODY` (word-aligned rows)

## 4. Quantization (Core)
- [ ] Decode input via ImageIO into RGBA8
- [ ] Implement palette quantization to N colors (N in {2,4,8,16,32,64,128,256})
- [ ] Implement optional Floyd–Steinberg dithering
- [ ] Define alpha handling: ignore alpha by compositing on black background

## 5. macOS UI (App)
- [ ] SwiftUI single-window app with:
  - [ ] Big drop target
  - [ ] Options panel:
    - [ ] Deluxe Paint compatible toggle (default ON)
    - [ ] Palette size picker
    - [ ] Dither toggle
    - [ ] Output destination picker
  - [ ] Status area (success/error, output path, reveal in Finder)
- [ ] Drag-and-drop file handling for file URLs
- [ ] Input validation and error messaging
- [ ] Output naming collision handling (`-1`, `-2`, ...)

## 6. Tests
- [ ] Unit tests for IFF padding and big-endian encoding
- [ ] Unit tests for planar packing (including odd widths like 17px)
- [ ] Determinism test for a small synthetic image/options
- [ ] Optional integration tests that use Netpbm tools if present (skip if missing)

## 7. Smoke Verification
- [ ] Manual: convert sample PNG/JPEG and open `.iff` in:
  - [ ] Deluxe Paint (or emulator environment)
  - [ ] At least one other viewer/tool

