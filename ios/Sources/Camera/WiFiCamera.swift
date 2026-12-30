import Foundation

/// 面向 Z30 的 Wi-Fi 相机门面：连接、列文件、取缩略图、分块下载。
final class WiFiCamera {
    static let defaultHost = "192.168.1.1"
    static let defaultPort: UInt16 = 15740

    private let client: PTPIPClient
    private(set) var device = CameraDeviceInfo()
    private(set) var storageIDs: [UInt32] = []

    init(host: String = WiFiCamera.defaultHost, port: UInt16 = WiFiCamera.defaultPort) {
        client = PTPIPClient(host: host, port: port)
    }

    /// 握手 + OpenSession + 读设备信息。失败抛错。
    func connect() throws {
        try client.startSession()
        let resp = try client.transact(opcode: PTPOp.getDeviceInfo, dataIn: true)
        device = parseDeviceInfo(resp.data)
    }

    /// 枚举存储卡上的全部对象（文件夹 + 文件）。
    func loadObjects() throws -> [CameraObject] {
        var ids: [UInt32] = []
        if let r = try? client.transact(opcode: PTPOp.getStorageIDs, dataIn: true) {
            ids = parseU32Array(r.data)
        }
        if ids.isEmpty { ids = [0xFFFFFFFF] }
        storageIDs = ids

        var handles: [UInt32] = []
        for sid in ids {
            if let r = try? client.transact(opcode: PTPOp.getObjectHandles, params: [sid, 0, 0], dataIn: true) {
                handles += parseU32Array(r.data)
            }
        }

        var objects: [CameraObject] = []
        objects.reserveCapacity(handles.count)
        for h in handles {
            if let r = try? client.transact(opcode: PTPOp.getObjectInfo, params: [h], dataIn: true, timeout: 6) {
                objects.append(parseObjectInfo(r.data, handleHint: h))
            }
        }
        return objects
    }

    /// 小缩略图（标准 GetThumb，约 160x120）：快，用于网格。
    func thumbnail(for handle: UInt32) throws -> Data {
        if let r = try? client.transact(opcode: PTPOp.getThumb, params: [handle], dataIn: true, timeout: 6),
           !r.data.isEmpty {
            return r.data
        }
        let r = try client.transact(opcode: PTPOp.nikonGetLargeThumb, params: [handle], dataIn: true, timeout: 8)
        return r.data
    }

    /// 大缩略图（尼康厂商操作 0x90C4，约 1600x1200 内嵌 JPEG）：用于点开放大预览。
    func largeThumb(for handle: UInt32) throws -> Data {
        if let r = try? client.transact(opcode: PTPOp.nikonGetLargeThumb, params: [handle], dataIn: true, timeout: 10),
           !r.data.isEmpty {
            return r.data
        }
        let r = try client.transact(opcode: PTPOp.getThumb, params: [handle], dataIn: true, timeout: 6)
        return r.data
    }

    /// 分块下载到 url。默认 4 MiB 一块（减少"发命令→等回包"的往返次数）；
    /// 相机若不接受这么大的块（返回错误），自动减半重试同一偏移，最少 1 MiB。
    @discardableResult
    func download(_ obj: CameraObject, to url: URL, progress: (Int, Int) -> Void) throws -> Int {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        fm.createFile(atPath: url.path, contents: nil)
        let fh = try FileHandle(forWritingTo: url)
        defer { try? fh.close() }

        let minChunk: UInt32 = 1024 * 1024
        var chunk: UInt32 = 4 * 1024 * 1024
        let total = obj.size
        var offset: UInt32 = 0
        while offset < total {
            let n = min(chunk, total - offset)
            do {
                let r = try client.transact(opcode: PTPOp.getPartialObject,
                                            params: [obj.handle, offset, n],
                                            dataIn: true, timeout: 30)
                if r.data.isEmpty { break }
                try fh.write(contentsOf: r.data)
                offset += UInt32(r.data.count)
                progress(Int(offset), Int(total))
            } catch PTPError.camera(_, _) where chunk > minChunk {
                chunk = max(minChunk, chunk / 2)
            }
        }
        return Int(offset)
    }

    func disconnect() {
        client.close()
    }
}
