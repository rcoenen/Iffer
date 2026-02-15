# Capability: macOS Drag-and-Drop UI

## ADDED Requirements

### Requirement: Single-Window Drag-and-Drop Conversion UI
The system SHALL provide a macOS UI with a single primary window that accepts image files via drag-and-drop and triggers conversion.

#### Scenario: Drop a file to convert
- **GIVEN** the app window is open
- **WHEN** the user drops a `.png` file onto the drop zone
- **THEN** the system starts conversion
- **AND** the UI shows a success state with the output path when finished

### Requirement: File Type Validation And Error Display
The system SHALL validate dropped items as file URLs and SHALL reject unsupported or unreadable files with a clear error message.

#### Scenario: Dropping a folder is rejected
- **GIVEN** the user drags a folder onto the drop zone
- **WHEN** the drop occurs
- **THEN** the system shows an error indicating only files are supported
- **AND** no conversion is started

### Requirement: User Options For Compatibility, Palette, And Dithering
The system SHALL expose conversion options in the UI:
- Deluxe Paint compatible (boolean, default ON)
- Palette size (2, 4, 8, 16, 32, 64, 128, 256)
- Dithering (boolean, default OFF)

#### Scenario: Options affect conversion output
- **GIVEN** the user selects palette size 256 and enables dithering
- **WHEN** conversion is performed
- **THEN** the output ILBM uses 8 planes
- **AND** dithering is applied during quantization

### Requirement: Output Destination Selection
The system SHALL allow choosing the output destination:
- Same folder as input (default)
- A user-selected folder

#### Scenario: Output is written to selected folder
- **GIVEN** the user chooses an output folder `Out/`
- **WHEN** converting `In/pic.png`
- **THEN** the `.iff` output is written under `Out/`

### Requirement: Reveal Output In Finder
After a successful conversion, the system SHALL provide a UI action to reveal the output file in Finder.

#### Scenario: Reveal action opens Finder selection
- **GIVEN** a conversion succeeded
- **WHEN** the user clicks “Reveal in Finder”
- **THEN** Finder opens and selects the `.iff` output file

### Requirement: Non-Blocking UI During Conversion
The system SHALL keep the UI responsive during conversion by performing conversion work off the main thread.

#### Scenario: UI remains responsive while converting
- **GIVEN** a large image is being converted
- **WHEN** the user interacts with window controls
- **THEN** the app remains responsive (no spinning beach ball)

