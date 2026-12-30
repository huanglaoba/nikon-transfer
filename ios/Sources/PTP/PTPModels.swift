import Foundation

struct CameraDeviceInfo {
    var manufacturer = ""
    var model = ""
    var firmware = ""
    var serial = ""
    var operationCount = 0
}

struct CameraObject: Identifiable, Hashable {
    let handle: UInt32
    let filename: String
    let size: UInt32
    let format: UInt16
    let captureDate: String
    let isFolder: Bool

    var id: UInt32 { handle }

    var fileExtension: String {
        (filename as NSString).pathExtension.lowercased()
    }

    var isMedia: Bool {
        !isFolder && size > 0
    }

    var displayDate: String {
        let s = captureDate
        guard s.count >= 15 else { return captureDate }
        let c = Array(s)
        let p = { (a: Int, b: Int) -> String in String(c[a..<b]) }
        return "\(p(0, 4))-\(p(4, 6))-\(p(6, 8)) \(p(9, 11)):\(p(11, 13)):\(p(13, 15))"
    }

    enum Kind {
        case jpg
        case raw
        case video
        case other
    }

    var kind: Kind {
        switch fileExtension {
        case "jpg", "jpeg", "heic", "heif": return .jpg
        case "nef", "dng", "cr2", "cr3", "arw", "raf", "orf", "rw2": return .raw
        case "mov", "mp4", "m4v", "avi": return .video
        default:
            if format == 0x3812 || format == 0x3811 { return .raw }
            return .other
        }
    }

    var kindLabel: String {
        switch kind {
        case .jpg: return "JPG"
        case .raw: return "RAW"
        case .video: return "视频"
        case .other:
            return fileExtension.isEmpty ? String(format: "0x%04X", format) : fileExtension.uppercased()
        }
    }

    var sizeText: String {
        let n = Double(size)
        if n < 1024 { return "\(size) B" }
        if n < 1024 * 1024 { return String(format: "%.1f KB", n / 1024) }
        if n < 1024 * 1024 * 1024 { return String(format: "%.1f MB", n / 1024 / 1024) }
        return String(format: "%.2f GB", n / 1024 / 1024 / 1024)
    }
}

// MARK: - PTP 数据集解析（含两处尼康 Z30 实测方言）

/// 解析 GetDeviceInfo。
/// 尼康方言：后面五个列表（操作/事件/属性/拍摄格式/图像格式）的计数是 u32，但元素是 u16
/// （标准 PTP 是 u32）。这里先按 u16 试，解析不出型号再退回 u32。
func parseDeviceInfo(_ data: Data) -> CameraDeviceInfo {
    let b = [UInt8](data)
    for esize in [2, 4] {
        if let info = parseDeviceInfoBytes(b, elementSize: esize), !info.model.isEmpty {
            return info
        }
    }
    return CameraDeviceInfo()
}

private func parseDeviceInfoBytes(_ b: [UInt8], elementSize: Int) -> CameraDeviceInfo? {
    var o = 0
    guard b.count > 16 else { return nil }
    o += 2          // StandardVersion
    o += 4          // VendorExtensionID
    o += 2          // VendorExtensionVersion
    let (_, o1) = ptpString(b, o)
    o = o1
    guard o + 2 <= b.count else { return nil }
    o += 2          // FunctionalMode

    var arraysParsed = 0
    while arraysParsed < 5 {
        guard o + 4 <= b.count else { return nil }
        let cnt = Int(le32(b, o))
        o += 4
        guard cnt >= 0, cnt <= 2048, o + cnt * elementSize <= b.count else { return nil }
        o += cnt * elementSize
        arraysParsed += 1
    }

    var info = CameraDeviceInfo()
    let r1 = ptpString(b, o); info.manufacturer = r1.0; o = r1.1
    let r2 = ptpString(b, o); info.model = r2.0; o = r2.1
    let r3 = ptpString(b, o); info.firmware = r3.0; o = r3.1
    let r4 = ptpString(b, o); info.serial = r4.0; o = r4.1
    return info
}

/// 解析 GetObjectInfo。
/// 尼康方言：数据集省略了开头的 ObjectHandle 字段（直接以 StorageID 开始，比标准短 4 字节）。
/// 用"首 4 字节是否等于请求的句柄"自动识别：不等于就把句柄补回开头，再按标准偏移解析。
func parseObjectInfo(_ data: Data, handleHint: UInt32) -> CameraObject {
    var b = [UInt8](data)
    if b.count >= 4 && le32(b, 0) != handleHint {
        b = [UInt8(handleHint & 0xFF),
             UInt8((handleHint >> 8) & 0xFF),
             UInt8((handleHint >> 16) & 0xFF),
             UInt8((handleHint >> 24) & 0xFF)] + b
    }
    // 规范偏移：ObjectHandle(0) StorageID(4) Format(8) Protection(10) Size(12) ...
    // 固定部分 56 字节，其后依次是 Filename / CaptureDate / ModDate 三个 PTP 字符串
    let format = le16(b, 8)
    let size = le32(b, 12)
    let r1 = ptpString(b, 56)
    let r2 = ptpString(b, r1.1)

    let rawExt = (r1.0 as NSString).pathExtension.lowercased()
    let folder = (format == 0x3001) || rawExt.isEmpty
    let name = r1.0.isEmpty ? String(format: "对象 0x%08X", handleHint) : r1.0

    return CameraObject(handle: handleHint,
                        filename: name,
                        size: size,
                        format: format,
                        captureDate: r2.0,
                        isFolder: folder)
}
