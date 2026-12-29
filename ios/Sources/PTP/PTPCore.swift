import Foundation

// MARK: - PTP 操作码（ISO 15740 / 尼康厂商扩展）

enum PTPOp {
    static let getDeviceInfo: UInt16 = 0x1001
    static let openSession: UInt16 = 0x1002
    static let closeSession: UInt16 = 0x1003
    static let getStorageIDs: UInt16 = 0x1004
    static let getObjectHandles: UInt16 = 0x1007
    static let getObjectInfo: UInt16 = 0x1008
    static let getThumb: UInt16 = 0x100A
    static let getPartialObject: UInt16 = 0x101B
    static let nikonGetLargeThumb: UInt16 = 0x90C4
}

enum PTPError: Error, LocalizedError {
    case notConnected
    case protocolError(String)
    case camera(code: UInt16, opcode: UInt16)

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "尚未连接相机"
        case .protocolError(let msg):
            return msg
        case .camera(let code, let opcode):
            return "相机返回错误 \(PTPError.name(of: code))（操作 0x\(String(format: "%04X", opcode))）"
        }
    }

    static func name(of code: UInt16) -> String {
        switch code {
        case 0x2001: return "OK"
        case 0x2002: return "GeneralError"
        case 0x2003: return "SessionNotOpen"
        case 0x2004: return "InvalidTransactionID"
        case 0x2005: return "OperationNotSupported"
        case 0x2006: return "ParameterNotSupported"
        case 0x2008: return "InvalidStorageId"
        case 0x2009: return "InvalidObjectHandle"
        case 0x200A: return "DevicePropNotSupported"
        case 0x200F: return "AccessDenied"
        case 0x2010: return "NoThumbnailPresent"
        case 0x2019: return "DeviceBusy"
        case 0x201E: return "TransactionCancelled"
        default: return "0x\(String(format: "%04X", code))"
        }
    }
}

// MARK: - 小端字节读取工具（PTP 全部字段都是小端）

@inline(__always)
func le16(_ b: [UInt8], _ o: Int) -> UInt16 {
    guard o >= 0, o + 2 <= b.count else { return 0 }
    return UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
}

@inline(__always)
func le32(_ b: [UInt8], _ o: Int) -> UInt32 {
    guard o >= 0, o + 4 <= b.count else { return 0 }
    return UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
}

/// PTP 字符串：1 字节字符数（含结尾 NUL）+ UTF-16LE 字符。返回 (字符串, 下一个字段的偏移)。
func ptpString(_ b: [UInt8], _ start: Int) -> (String, Int) {
    guard start >= 0, start < b.count else { return ("", b.count) }
    let n = Int(b[start])
    let begin = start + 1
    let end = min(begin + n * 2, b.count)
    guard begin < end, (end - begin) >= 2 else { return ("", begin) }
    var units: [UInt16] = []
    var o = begin
    while o + 2 <= end {
        units.append(UInt16(b[o]) | (UInt16(b[o + 1]) << 8))
        o += 2
    }
    let s = String(decoding: units.filter { $0 != 0 }, as: UTF16.self)
    return (s, start + 1 + n * 2)
}

/// 解析 "count(u32) + count 个 u32" 的数组（GetStorageIDs / GetObjectHandles 的返回格式）。
func parseU32Array(_ data: Data) -> [UInt32] {
    let b = [UInt8](data)
    guard b.count >= 4 else { return [] }
    let cnt = Int(min(le32(b, 0), 2048))
    var out: [UInt32] = []
    out.reserveCapacity(cnt)
    for i in 0..<cnt where 4 + i * 4 + 4 <= b.count {
        out.append(le32(b, 4 + i * 4))
    }
    return out
}
