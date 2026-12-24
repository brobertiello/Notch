import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Image formats the Shelf converts between.
enum ShelfImageFormat: String, CaseIterable, Sendable {
    case png, jpeg, heic

    var label: String { rawValue.uppercased() }
    var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    var type: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }

    /// The format a file already is, if it's one of these.
    init?(fileName: String) {
        let type = UTType(filenameExtension: (fileName as NSString).pathExtension)
        guard let match = Self.allCases.first(where: { type?.conforms(to: $0.type) == true }) else { return nil }
        self = match
    }
}

/// How small to make an image.
enum ShelfResize: Hashable, Sendable {
    /// Fraction of the original size (0.5 = half).
    case scale(Double)
    /// Longest side, in pixels.
    case longestSide(Int)

    static let choices: [ShelfResize] = [.scale(0.5), .scale(0.25), .longestSide(2048), .longestSide(1024)]

    var label: String {
        switch self {
        case .scale(let fraction): "\(Int((fraction * 100).rounded()))%"
        case .longestSide(let pixels): "\(pixels) px"
        }
    }

    /// The longest side for an image of `size` pixels; nil when it's already that small.
    /// Pure — tested.
    func longestSide(for size: CGSize) -> Int? {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let target: Double = switch self {
        case .scale(let fraction): longest * fraction
        case .longestSide(let pixels): Double(pixels)
        }
        let pixels = Int(target.rounded())
        return pixels >= Int(longest) || pixels < 1 ? nil : pixels
    }

    /// Name suffix for the new file ("photo 50%.png", "photo 1024px.png").
    var suffix: String {
        switch self {
        case .scale(let fraction): "\(Int((fraction * 100).rounded()))%"
        case .longestSide(let pixels): "\(pixels)px"
        }
    }
}

/// Video compression presets: smaller HEVC, or H.264 that plays everywhere.
enum ShelfVideoPreset: String, CaseIterable, Sendable {
    case hevc1080, h264720

    var label: String {
        switch self {
        case .hevc1080: "Compress · HEVC 1080p"
        case .h264720: "Compress · H.264 720p (plays anywhere)"
        }
    }

    var exportPreset: String {
        switch self {
        case .hevc1080: AVAssetExportPresetHEVC1920x1080
        case .h264720: AVAssetExportPreset1280x720
        }
    }
}

enum ShelfConversionError: LocalizedError {
    case unreadable, unwritable, alreadySmall, exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: "the file couldn't be read"
        case .unwritable: "the result couldn't be written"
        case .alreadySmall: "it's already that small"
        case .exportFailed(let reason): reason
        }
    }
}

/// The work behind the Shelf's convert / resize / compress / zip actions. Each writes a new
/// file into a fresh temporary folder; the store then moves it onto the Shelf. Runs off the
/// main actor.
enum ShelfConversions {
    /// "photo.heic" + "jpg" → "photo.jpg"; with a suffix, "photo 1024px.jpg".
    static func outputName(for fileName: String, extension ext: String, suffix: String? = nil) -> String {
        let base = (fileName as NSString).deletingPathExtension
        let name = suffix.map { "\(base) \($0)" } ?? base
        return ext.isEmpty ? name : "\(name).\(ext)"
    }

    static func workFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchShelf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Runs `body` with a fresh work folder. The folder is kept when `body` returns (its
    /// result lives there until the store moves it onto the Shelf) and removed when it throws.
    static func withWorkFolder<T>(_ body: (URL) throws -> T) throws -> T {
        let folder = try workFolder()
        do {
            return try body(folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// The same, for work that suspends.
    static func withWorkFolder<T>(_ body: (URL) async throws -> T) async throws -> T {
        let folder = try workFolder()
        do {
            return try await body(folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// File names made unique for one folder: a repeat gets a number before its extension
    /// ("image.png", "image 2.png"), like Finder. Case-insensitive, as the default file system is.
    static func uniqueNames(_ names: [String]) -> [String] {
        var taken = Set(names.map { $0.lowercased() })
        var seen: Set<String> = []
        return names.map { name in
            guard !seen.insert(name.lowercased()).inserted else { return name }
            let ext = (name as NSString).pathExtension
            let base = (name as NSString).deletingPathExtension
            var number = 2
            var candidate: String
            repeat {
                candidate = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
                number += 1
            } while !taken.insert(candidate.lowercased()).inserted
            seen.insert(candidate.lowercased())
            return candidate
        }
    }

    static func convertImage(_ source: URL, to format: ShelfImageFormat, resize: ShelfResize? = nil) throws -> URL {
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil) else { throw ShelfConversionError.unreadable }
        return try withWorkFolder { folder in
            let output = folder.appendingPathComponent(
                outputName(for: source.lastPathComponent, extension: format.fileExtension, suffix: resize?.suffix))
            guard let destination = CGImageDestinationCreateWithURL(output as CFURL, format.type.identifier as CFString, 1, nil) else {
                throw ShelfConversionError.unwritable
            }
            let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
            if let resize {
                let size = pixelSize(image)
                guard let longest = resize.longestSide(for: size) else { throw ShelfConversionError.alreadySmall }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: longest,
                ]
                guard let scaled = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary) else {
                    throw ShelfConversionError.unreadable
                }
                CGImageDestinationAddImage(destination, scaled, properties as CFDictionary)
            } else {
                // Keeps the metadata (orientation, color profile, capture details).
                CGImageDestinationAddImageFromSource(destination, image, 0, properties as CFDictionary)
            }
            guard CGImageDestinationFinalize(destination) else { throw ShelfConversionError.unwritable }
            return output
        }
    }

    private static func pixelSize(_ source: CGImageSource) -> CGSize {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        return CGSize(width: width, height: height)
    }

    /// Cancelling the calling task cancels the export.
    static func compressVideo(_ source: URL, preset: ShelfVideoPreset) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset.exportPreset) else {
            throw ShelfConversionError.exportFailed("this video can't be compressed with that preset")
        }
        return try await withWorkFolder { folder in
            let output = folder.appendingPathComponent(
                outputName(for: source.lastPathComponent, extension: "mp4", suffix: preset == .hevc1080 ? "HEVC" : "720p"))
            session.outputURL = output
            session.outputFileType = .mp4
            session.shouldOptimizeForNetworkUse = true
            nonisolated(unsafe) let export = session
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    export.exportAsynchronously { continuation.resume() }
                }
            } onCancel: {
                export.cancelExport()
            }
            try Task.checkCancellation()
            guard export.status == .completed else {
                throw ShelfConversionError.exportFailed(export.error?.localizedDescription ?? "the export didn't finish")
            }
            return output
        }
    }

    /// A Finder-style .zip (ditto keeps the top folder and resource forks out of the way).
    /// Sources may share a file name (Shelf items live in separate folders): inside the archive
    /// repeats are numbered.
    static func zip(_ sources: [URL], name: String) throws -> URL {
        try withWorkFolder { folder in
            let output = folder.appendingPathComponent(name.hasSuffix(".zip") ? name : name + ".zip")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            var staging: URL?
            defer { if let staging { try? FileManager.default.removeItem(at: staging) } }
            if sources.count == 1 {
                process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", sources[0].path, output.path]
            } else {
                // Several items: gather them (as clones) into one folder and zip its contents.
                let gathered = folder.appendingPathComponent((name as NSString).deletingPathExtension, isDirectory: true)
                staging = gathered
                try FileManager.default.createDirectory(at: gathered, withIntermediateDirectories: true)
                for (source, entry) in Swift.zip(sources, uniqueNames(sources.map(\.lastPathComponent))) {
                    try FileManager.default.copyItem(at: source, to: gathered.appendingPathComponent(entry))
                }
                process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", gathered.path, output.path]
            }
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw ShelfConversionError.unwritable }
            return output
        }
    }
}
