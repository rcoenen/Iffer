# Capability: Image To ILBM (.iff)

## ADDED Requirements

### Requirement: Convert PNG/JPEG To IFF ILBM
The system SHALL accept a single input image file (PNG or JPEG) and produce an output file that is an IFF `FORM` of type `ILBM`, saved with a `.iff` extension.

#### Scenario: Successful conversion produces a `.iff` file
- **GIVEN** a valid `.png` input file
- **WHEN** the user runs conversion with default options
- **THEN** a `.iff` file is written
- **AND** the file begins with `FORM` and form type `ILBM`
- **AND** the file includes `BMHD`, `CMAP`, and `BODY` chunks

### Requirement: Decode Inputs Using ImageIO
The system SHALL decode image inputs using macOS ImageIO so that common PNG and JPEG variants are supported.

#### Scenario: Non-image inputs are rejected
- **GIVEN** a dropped file that cannot be decoded as an image
- **WHEN** conversion is attempted
- **THEN** the system reports an unsupported/invalid image error
- **AND** no output file is written

### Requirement: Output Is Indexed Color ILBM (1..8 Planes)
The system SHALL emit an indexed-color ILBM with bit depth between 1 and 8 inclusive (2..256 colors).

#### Scenario: Palette size determines bit depth
- **GIVEN** a user-selected palette size of 16 colors
- **WHEN** conversion completes
- **THEN** the output `BMHD.nPlanes` is 4
- **AND** every pixel index in the output is within `0..15`

### Requirement: Word-Aligned Planar Packing
The system SHALL pack pixels into ILBM planar bitplanes with 16-bit word alignment per plane per scanline, using:
`bytesPerPlaneRow = ((width + 15) / 16) * 2`.

#### Scenario: Odd widths use word-aligned rows
- **GIVEN** an input image of width 17 pixels and palette size 2
- **WHEN** conversion completes
- **THEN** each plane row in `BODY` uses 4 bytes (`((17+15)/16)*2 = 4`)

### Requirement: IFF Chunk Encoding Rules
The system SHALL encode IFF chunks using big-endian 32-bit lengths and SHALL pad each chunk's data to an even byte count.

#### Scenario: Odd-length chunk data is padded
- **GIVEN** an output file whose `CMAP` data length is odd
- **WHEN** the file is written
- **THEN** a single pad byte is added after the `CMAP` data
- **AND** the next chunk begins on an even offset

### Requirement: Deluxe Paint Compatibility Mode
The system SHALL provide a “Deluxe Paint compatible” mode that constrains output to maximize compatibility with Deluxe Paint and common Amiga emulators/viewers.

Compatibility mode behavior SHALL include:
- `BMHD.masking = 0` (no mask)
- `BMHD.compression = 0` (uncompressed)
- `CMAP` length exactly `3 * (1<<nPlanes)` bytes

#### Scenario: Compatibility mode pads `CMAP` to full size
- **GIVEN** palette size 32 (nPlanes=5)
- **AND** the quantizer produces fewer than 32 distinct colors
- **WHEN** the file is written in compatibility mode
- **THEN** the `CMAP` chunk contains exactly 96 bytes of palette data

### Requirement: Alpha Is Ignored
The system SHALL ignore input alpha; if the input contains transparency, the system SHALL composite pixels against an opaque black background before quantization.

#### Scenario: Transparent PNG becomes black-backed
- **GIVEN** a PNG with transparent regions
- **WHEN** conversion is performed
- **THEN** the output contains no transparency or mask
- **AND** formerly-transparent areas appear as black (subject to quantization)

### Requirement: Output Path And Collision Handling
The system SHALL write output files either next to the input (default) or into a user-selected output directory. If the target filename already exists, the system SHALL avoid overwriting by adding a numeric suffix.

#### Scenario: Existing output file is not overwritten
- **GIVEN** `photo.iff` already exists in the output directory
- **WHEN** converting `photo.png`
- **THEN** the system writes `photo-1.iff` (or next available suffix)

