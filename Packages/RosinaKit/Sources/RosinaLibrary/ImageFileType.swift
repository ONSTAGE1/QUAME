import Foundation

/// Image formats Rosina recognises on import.
///
/// Detection is by file *content* (signature bytes), not just by extension, so
/// a mis-named or truncated file is not mistaken for a photograph.
public enum ImageFileType: String, CaseIterable, Sendable {
    case cr3, cr2, nef, arw, raf, dng
    case jpeg, tiff, png, heif, psd

    public var isRaw: Bool {
        switch self {
        case .cr3, .cr2, .nef, .arw, .raf, .dng: return true
        case .jpeg, .tiff, .png, .heif, .psd: return false
        }
    }

    public var displayName: String {
        switch self {
        case .cr3: return "Canon CR3"
        case .cr2: return "Canon CR2"
        case .nef: return "Nikon NEF"
        case .arw: return "Sony ARW"
        case .raf: return "Fujifilm RAF"
        case .dng: return "DNG"
        case .jpeg: return "JPEG"
        case .tiff: return "TIFF"
        case .png: return "PNG"
        case .heif: return "HEIF"
        case .psd: return "PSD"
        }
    }

    /// The type implied by a file extension alone, if any.
    public static func fromExtension(_ ext: String) -> ImageFileType? {
        switch ext.lowercased() {
        case "cr3": return .cr3
        case "cr2": return .cr2
        case "nef": return .nef
        case "arw": return .arw
        case "raf": return .raf
        case "dng": return .dng
        case "jpg", "jpeg", "jpe": return .jpeg
        case "tif", "tiff": return .tiff
        case "png": return .png
        case "heic", "heif", "hif": return .heif
        case "psd": return .psd
        default: return nil
        }
    }

    /// Number of leading bytes `detect(header:fileExtension:)` needs.
    public static let headerLength = 32

    /// Identifies a file from its first bytes. The extension is consulted only
    /// to tell apart formats that share the TIFF container (CR2, NEF, ARW, DNG).
    public static func detect(header: Data, fileExtension: String) -> ImageFileType? {
        let bytes = [UInt8](header.prefix(headerLength))
        func has(_ signature: [UInt8], at offset: Int = 0) -> Bool {
            bytes.count >= offset + signature.count
                && Array(bytes[offset..<offset + signature.count]) == signature
        }
        func ascii(_ s: String) -> [UInt8] { Array(s.utf8) }

        if has([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if has([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if has(ascii("8BPS")) { return .psd }
        if has(ascii("FUJIFILMCCD-RAW")) { return .raf }

        // ISO base media file format: [4-byte size]["ftyp"][major brand].
        if has(ascii("ftyp"), at: 4), bytes.count >= 12 {
            let brand = String(decoding: bytes[8..<12], as: UTF8.self)
            if brand == "crx " { return .cr3 }
            if ["heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1"].contains(brand) {
                return .heif
            }
            return nil
        }

        // TIFF container, little- or big-endian.
        if has([0x49, 0x49, 0x2A, 0x00]) || has([0x4D, 0x4D, 0x00, 0x2A]) {
            if has(ascii("CR"), at: 8) { return .cr2 }
            switch fromExtension(fileExtension) {
            case .cr2: return .cr2
            case .nef: return .nef
            case .arw: return .arw
            case .dng: return .dng
            default: return .tiff
            }
        }
        return nil
    }

    /// Identifies the file at `url` by reading its header. Opens read-only.
    public static func detect(at url: URL) -> ImageFileType? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: headerLength), !header.isEmpty else { return nil }
        return detect(header: header, fileExtension: url.pathExtension)
    }
}
