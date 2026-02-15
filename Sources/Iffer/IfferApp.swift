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
                .frame(minWidth: 520, minHeight: 340)
        }
        .windowStyle(.titleBar)
    }
}

private struct ContentView: View {
    @State private var isTargeted = false
    @State private var statusTitle = "Drop a PNG or JPEG"
    @State private var statusDetail = "Nothing selected"
    @State private var deluxePaintCompatible = true
    @State private var dither = false
    @State private var paletteSize = 256
    @State private var chipset: AmigaChipset = .aga
    @State private var displayMode: AmigaDisplayMode = .lores
    @State private var writeCAMG = true
    @State private var isConverting = false
    @State private var progress = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Iffer")
                .font(.system(size: 28, weight: .semibold))

            Text("Hello world UI: drag a .png/.jpg/.jpeg file into the drop zone.")
                .foregroundStyle(.secondary)

            DropZone(isTargeted: $isTargeted) { url in
                handleDrop(url: url)
            }
            .frame(maxWidth: .infinity, minHeight: 180)

            HStack(spacing: 16) {
                Toggle("Deluxe Paint compatible", isOn: $deluxePaintCompatible)
                Toggle("Dither (todo)", isOn: $dither)
                Picker("Palette", selection: $paletteSize) {
                    ForEach(availablePaletteSizes, id: \.self) { n in
                        Text("\(n) colors").tag(n)
                    }
                }
                .frame(width: 140)
            }

            HStack(spacing: 16) {
                Picker("Chipset", selection: $chipset) {
                    ForEach(AmigaChipset.allCases, id: \.self) { c in
                        Text(c.rawValue).tag(c)
                    }
                }
                .frame(width: 140)

                Picker("Screen", selection: $displayMode) {
                    ForEach(AmigaDisplayMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .frame(width: 200)

                Toggle("Write CAMG", isOn: $writeCAMG)
            }
            .onChange(of: chipset) { _ in clampPaletteToMode() }
            .onChange(of: displayMode) { _ in clampPaletteToMode() }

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

    private func handleDrop(url: URL) {
        guard url.isFileURL else {
            statusTitle = "Not a file URL"
            statusDetail = url.absoluteString
            return
        }

        let ext = url.pathExtension.lowercased()
        let okExt = (ext == "png" || ext == "jpg" || ext == "jpeg")
        guard okExt else {
            statusTitle = "Unsupported file type"
            statusDetail = "Expected .png/.jpg/.jpeg, got .\(ext.isEmpty ? "(none)" : ext)\n\(url.path)"
            return
        }

        isConverting = true
        progress = 0.0
        statusTitle = "Converting..."
        statusDetail = url.path

        let opts = ILBMOptions(
            paletteSize: paletteSize,
            dither: dither,
            deluxePaintCompatible: deluxePaintCompatible,
            chipset: chipset,
            displayMode: displayMode,
            writeCAMG: writeCAMG
        )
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

    private var availablePaletteSizes: [Int] {
        let maxColors = chipset.maxPaletteSize(for: displayMode)
        return [2, 4, 8, 16, 32, 64, 128, 256].filter { $0 <= maxColors }
    }

    private func clampPaletteToMode() {
        let maxColors = chipset.maxPaletteSize(for: displayMode)
        if paletteSize > maxColors {
            paletteSize = maxColors
        }
    }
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
