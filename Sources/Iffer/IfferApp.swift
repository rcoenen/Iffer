/*
 *  IfferApp.swift
 *
 *  SwiftUI application entry point. Presents a drop zone where the user
 *  drags in a PNG or JPEG; the file is converted to Amiga ILBM format
 *  on a background thread with a progress bar, and the .iff output is
 *  written next to the original file.
 */

import SwiftUI
import UniformTypeIdentifiers
import IfferCore
import AppKit

@main
struct IfferApp: App {
    init() {
        // When launched via `swift run`, the process can behave like a "tool" unless we explicitly
        // opt into being a foreground app. This makes it show in Cmd-Tab and the Dock.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 520, minHeight: 480)
        }
        .windowStyle(.titleBar)
    }
}

private enum OutputMode: String, CaseIterable {
    case classicAmiga = "Classic Amiga"
    case customIFF = "Custom IFF"
}

private struct ContentView: View {
    @State private var isTargeted = false
    @State private var droppedURL: URL?
    @State private var statusTitle = "Drop a PNG or JPEG"
    @State private var statusDetail = "Nothing selected"
    @State private var outputMode: OutputMode = .classicAmiga
    @State private var ditherEnabled = false
    @State private var ditherMethod: DitherMode = .floydSteinberg
    @State private var paletteSize = 256
    @State private var chipset: AmigaChipset = .aga
    @State private var screenPreset: ScreenPreset = .original
    @State private var resizeMode: AmigaResizeMode = .fit
    @State private var isConverting = false
    @State private var progress = 0.0
    @State private var previewImage: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if let logoURL = Bundle.module.url(forResource: "Amiga_Logo_1985", withExtension: "png"),
                   let nsImg = NSImage(contentsOf: logoURL) {
                    Image(nsImage: nsImg)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 36)
                        .padding(4)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                Text("Iffer")
                    .font(.system(size: 28, weight: .semibold))
            }

            Picker("Output", selection: $outputMode) {
                ForEach(OutputMode.allCases, id: \.self) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 260)

            if outputMode == .classicAmiga {
                HStack(spacing: 16) {
                    Picker("Chipset", selection: $chipset) {
                        ForEach(AmigaChipset.allCases, id: \.self) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                    .frame(width: 140)

                    Picker("Screen", selection: $screenPreset) {
                        Text(ScreenPreset.original.label).tag(ScreenPreset.original)
                        Section("PAL") {
                            ForEach(ScreenPreset.palPresets, id: \.self) { p in
                                Text(p.label).tag(p)
                            }
                        }
                        Section("NTSC") {
                            ForEach(ScreenPreset.ntscPresets, id: \.self) { p in
                                Text(p.label).tag(p)
                            }
                        }
                    }
                    .frame(width: 360)

                    Picker("Resize", selection: $resizeMode) {
                        ForEach(AmigaResizeMode.allCases, id: \.self) { r in
                            Text(r.rawValue).tag(r)
                        }
                    }
                    .frame(width: 120)
                    .disabled(screenPreset == .original)
                }
            }

            HStack(spacing: 16) {
                Picker("Palette", selection: $paletteSize) {
                    ForEach(availablePaletteSizes, id: \.self) { n in
                        // Sentinel value 0 = True Color (24-bit, no palette).
                        Text(n == 0 ? "True Color (24-bit)" : "\(n) colors").tag(n)
                    }
                }
                .frame(width: 200)

                // Dithering is only relevant for indexed color modes —
                // True Color skips quantization entirely, so there's nothing to dither.
                if !isTrueColor {
                    Toggle("Dither", isOn: $ditherEnabled)
                        .toggleStyle(.checkbox)
                        .frame(width: 80)

                    if ditherEnabled {
                        Picker("Method", selection: $ditherMethod) {
                            ForEach(DitherMode.allCases.filter({ $0 != .none }), id: \.self) { d in
                                Text(d.rawValue).tag(d)
                            }
                        }
                        .frame(width: 180)
                    }
                }
            }

            Group {}
                .onChange(of: chipset) { _ in clampPaletteToMode() }
                .onChange(of: screenPreset) { _ in clampPaletteToMode() }
                .onChange(of: outputMode) { _ in clampPaletteToMode() }

            ZStack {
                if let previewImage {
                    HStack {
                        Spacer()
                        Image(nsImage: previewImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                Button {
                                    self.previewImage = nil
                                    self.droppedURL = nil
                                    self.statusTitle = "Drop a PNG or JPEG"
                                    self.statusDetail = "Nothing selected"
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 20))
                                        .foregroundStyle(.white, .black.opacity(0.5))
                                }
                                .buttonStyle(.plain)
                                .padding(6)
                                .help("Clear image")
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        isTargeted ? Color.accentColor.opacity(0.9) : Color.clear,
                                        lineWidth: 2
                                    )
                            )
                        Spacer()
                    }
                } else {
                    DropZone(isTargeted: $isTargeted) { url in
                        acceptDrop(url: url)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 180)
            .onDrop(of: [UTType.fileURL], delegate: FileDropDelegate(isTargeted: $isTargeted, onFileURL: { url in
                acceptDrop(url: url)
            }))

            Button("Convert") {
                if let url = droppedURL {
                    startConversion(url: url)
                }
            }
            .disabled(droppedURL == nil || isConverting)
            .keyboardShortcut(.return, modifiers: [])

            VStack(alignment: .leading, spacing: 6) {
                Text(statusTitle)
                    .font(.system(size: 14, weight: .semibold))
                if isConverting {
                    HStack(spacing: 10) {
                        ProgressView(value: progress)
                            .frame(width: 220)
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Text(statusDetail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 0)
        }
        .padding(20)
    }

    private func acceptDrop(url: URL) {
        guard url.isFileURL else {
            statusTitle = "Not a file URL"
            statusDetail = url.absoluteString
            droppedURL = nil
            previewImage = nil
            return
        }

        let ext = url.pathExtension.lowercased()
        let okExt = (ext == "png" || ext == "jpg" || ext == "jpeg")
        guard okExt else {
            statusTitle = "Unsupported file type"
            statusDetail = "Expected .png/.jpg/.jpeg, got .\(ext.isEmpty ? "(none)" : ext)\n\(url.path)"
            droppedURL = nil
            previewImage = nil
            return
        }

        droppedURL = url
        previewImage = NSImage(contentsOf: url)
        statusTitle = "Ready to convert"
        statusDetail = url.lastPathComponent
    }

    private func startConversion(url: URL) {
        isConverting = true
        progress = 0.0
        statusTitle = "Converting..."
        statusDetail = url.lastPathComponent

        let opts: ILBMOptions
        switch outputMode {
        case .classicAmiga:
            opts = ILBMOptions(
                paletteSize: paletteSize,
                dither: effectiveDither,
                chipset: chipset,
                displayMode: effectiveDisplayMode,
                videoStandard: screenPreset.videoStandard,
                resizeToScreen: screenPreset != .original,
                resizeMode: resizeMode,
                useStandardPageSize: screenPreset != .original
            )
        case .customIFF:
            opts = ILBMOptions(
                paletteSize: isTrueColor ? 2 : paletteSize,  // paletteSize is unused when trueColor
                dither: effectiveDither,
                chipset: .aga,
                displayMode: .lores,
                videoStandard: .pal,
                resizeToScreen: false,
                resizeMode: .fit,
                useStandardPageSize: false,
                writeCAMG: false,
                enforcePortraitGuard: false,
                trueColor: isTrueColor
            )
        }
        Task.detached {
            do {
                let data = try IfferConverter.convertImage(at: url, options: opts, progress: { p in
                    let clamped = min(1.0, max(0.0, p))
                    DispatchQueue.main.async {
                        progress = clamped
                    }
                })
                let outURL = try makeOutputURL(forInput: url)
                DispatchQueue.main.async { progress = 0.995 }
                try data.write(to: outURL, options: [.atomic])
                await MainActor.run {
                    isConverting = false
                    progress = 1.0
                    statusTitle = "Wrote .iff"
                    statusDetail = outURL.path
                }
            } catch {
                await MainActor.run {
                    isConverting = false
                    progress = 0.0
                    statusTitle = "Error"
                    statusDetail = String(describing: error)
                }
            }
        }
    }

    private static let allPaletteSizes = [2, 4, 8, 16, 32, 64, 128, 256]

    private var availablePaletteSizes: [Int] {
        switch outputMode {
        case .classicAmiga:
            let maxColors = chipset.maxPaletteSize(for: effectiveDisplayMode)
            return Self.allPaletteSizes.filter { $0 <= maxColors }
        case .customIFF:
            // 0 is the sentinel value for "True Color (24-bit)" — no palette.
            return Self.allPaletteSizes + [0]
        }
    }

    /// True when the user has selected 24-bit True Color (sentinel paletteSize == 0).
    private var isTrueColor: Bool {
        paletteSize == 0
    }

    private func clampPaletteToMode() {
        let sizes = availablePaletteSizes
        if !sizes.contains(paletteSize), let last = sizes.last {
            paletteSize = last
        }
    }

    private var effectiveDither: DitherMode {
        ditherEnabled ? ditherMethod : .none
    }

    private var effectiveDisplayMode: AmigaDisplayMode {
        screenPreset.displayMode ?? .lores
    }
}

private enum ScreenPreset: String, CaseIterable, Hashable {
    case original       = "Keep original size"
    case loresPAL       = "Low Res 320×256 PAL"
    case loresNTSC      = "Low Res 320×200 NTSC"
    case hiresPAL       = "High Res 640×256 PAL"
    case hiresNTSC      = "High Res 640×200 NTSC"
    case hiresLacePAL   = "High Res Interlace 640×512 PAL"
    case hiresLaceNTSC  = "High Res Interlace 640×400 NTSC"

    var displayMode: AmigaDisplayMode? {
        switch self {
        case .original: return nil
        case .loresPAL, .loresNTSC: return .lores
        case .hiresPAL, .hiresNTSC: return .hires
        case .hiresLacePAL, .hiresLaceNTSC: return .hiresInterlace
        }
    }

    var videoStandard: AmigaVideoStandard {
        switch self {
        case .original, .loresPAL, .hiresPAL, .hiresLacePAL: return .pal
        case .loresNTSC, .hiresNTSC, .hiresLaceNTSC: return .ntsc
        }
    }

    var label: String { rawValue }

    static let palPresets: [ScreenPreset] = [.loresPAL, .hiresPAL, .hiresLacePAL]
    static let ntscPresets: [ScreenPreset] = [.loresNTSC, .hiresNTSC, .hiresLaceNTSC]
}

private func makeOutputURL(forInput input: URL) throws -> URL {
    let dir = input.deletingLastPathComponent()
    let base = input.deletingPathExtension().lastPathComponent

    func candidate(_ n: Int?) -> URL {
        let name = n == nil ? base : "\(base)-\(n!)"
        return dir.appendingPathComponent(name).appendingPathExtension("iff")
    }

    let fm = FileManager.default
    let first = candidate(nil)
    if !fm.fileExists(atPath: first.path) { return first }
    for i in 1...9999 {
        let c = candidate(i)
        if !fm.fileExists(atPath: c.path) { return c }
    }
    throw CocoaError(.fileWriteFileExists)
}

private struct DropZone: View {
    @Binding var isTargeted: Bool
    var onFileURL: (URL) -> Void

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isTargeted ? Color.accentColor.opacity(0.18) : Color.gray.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isTargeted ? Color.accentColor.opacity(0.9) : Color.gray.opacity(0.35),
                            style: StrokeStyle(lineWidth: 2, dash: isTargeted ? [] : [6, 6])
                        )
                )

            VStack(spacing: 10) {
                Text("Drop Image Here")
                    .font(.system(size: 18, weight: .semibold))
                Text("PNG or JPEG")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .onDrop(
            of: [UTType.fileURL],
            delegate: FileDropDelegate(isTargeted: $isTargeted, onFileURL: onFileURL)
        )
    }
}

private struct FileDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    var onFileURL: (URL) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [UTType.fileURL])
    }

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false

        guard let provider = info.itemProviders(for: [UTType.fileURL]).first else {
            return false
        }

        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL? = {
                if let url = item as? URL { return url }
                if let data = item as? Data {
                    // fileURL is commonly transferred as a bookmark-like blob; URL(dataRepresentation:) works here.
                    return URL(dataRepresentation: data, relativeTo: nil)
                }
                return nil
            }()

            guard let url else { return }
            DispatchQueue.main.async {
                onFileURL(url)
            }
        }

        return true
    }
}
