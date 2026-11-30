import Foundation
import AVFoundation

/// Transcodes audio the iPod can't play (e.g. FLAC) into AAC `.m4a` using
/// AVFoundation, with an `afconvert` fallback for hi-res or edge-case files.
/// Best-effort: returns nil if the source can't be decoded.
public enum AudioConverter {
    /// Extensions that aren't iPod-playable (or need remuxing) but can be converted.
    public static let convertibleExtensions: Set<String> = [
        "flac", "ogg", "oga", "opus", "wma", "ape", "wv", "mka", "m4p", "alac"
    ]

    public static func toM4A(_ src: URL) async -> URL? {
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("minpod-\(UUID().uuidString).m4a")
        let asset = AVURLAsset(url: src)
        // Try AVAssetExportSession first (preserves common tags well).
        if let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
           let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) {
            export.outputURL = out
            export.outputFileType = .m4a
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                export.exportAsynchronously { cont.resume() }
            }
            if export.status == .completed, FileManager.default.fileExists(atPath: out.path) {
                return out
            }
            try? FileManager.default.removeItem(at: out)
        }
        // Fallback to CoreAudio's afconvert (handles 24-bit/96kHz FLAC & exotic PCM).
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        p.arguments = ["-f", "m4af", "-d", "aac@44100", "-b", "256000", src.path, out.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus == 0, FileManager.default.fileExists(atPath: out.path) {
                return out
            }
        } catch {}
        try? FileManager.default.removeItem(at: out)
        return nil
    }
}
