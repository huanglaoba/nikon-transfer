import Foundation

/// 尼康 Z30 的 PTP/IP 客户端（Wi-Fi AP 模式下直连 192.168.1.1:15740）。
///
/// 协议要点（均经真机 Z30 实测，见 nikon_probe.py）：
///  - 包头 = 长度(u32 LE，含 8 字节头) + 类型(u32 LE)；
///  - 握手 Init_Command_Request = 固定 GUID + UTF-16LE 主机名(NUL 结尾，无长度前缀) + u32 版本 0x00010000；
///  - 握手 Ack 之后还要开一条事件连接（同一端口，发 Init_Event_Request + 连接号）；
///  - 之后所有操作走命令连接：Cmd_Request -> [Start_Data / Data... / End_Data] -> Cmd_Response。
///
/// 所有方法都是阻塞的，只能在后台串行队列里调用（WiFiCamera/ViewModel 已如此安排）。
final class PTPIPClient {
    private enum PacketType {
        static let initCmdReq: UInt32 = 1
        static let initCmdAck: UInt32 = 2
        static let initEventReq: UInt32 = 3
        static let initEventAck: UInt32 = 4
        static let initFail: UInt32 = 5
        static let cmdReq: UInt32 = 6
        static let cmdResp: UInt32 = 7
        static let event: UInt32 = 8
        static let startData: UInt32 = 9
        static let data: UInt32 = 10
        static let endData: UInt32 = 12
    }

    struct Response {
        let code: UInt16
        let params: [UInt32]
        let data: Data
    }

    let host: String
    let port: UInt16
    private let defaultTimeout: TimeInterval
    private var cmd: TCPSocket?
    private var evt: TCPSocket?
    private var txid: UInt32 = 0
    private(set) var connectionNumber: UInt32 = 0

    init(host: String = "192.168.1.1", port: UInt16 = 15740, timeout: TimeInterval = 8) {
        self.host = host
        self.port = port
        self.defaultTimeout = timeout
    }

    // MARK: 字节助手

    private static func u32le(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }

    private func sendPacket(_ sock: TCPSocket, type: UInt32, payload: [UInt8]) throws {
        var pkt = PTPIPClient.u32le(UInt32(8 + payload.count))
        pkt += PTPIPClient.u32le(type)
        pkt += payload
        try sock.send(Data(pkt))
    }

    private func readPacket(_ sock: TCPSocket, timeout: TimeInterval) throws -> (type: UInt32, payload: [UInt8]) {
        let head = try sock.recvExact(8, timeout: timeout)
        let hb = [UInt8](head)
        let length = le32(hb, 0)
        let type = le32(hb, 4)
        guard length >= 8, length <= 64 * 1024 * 1024 else {
            throw PTPError.protocolError("收到异常的包长度 \(length)（协议对不上或数据流错位）")
        }
        var payload: [UInt8] = []
        if length > 8 {
            payload = [UInt8](try sock.recvExact(Int(length) - 8, timeout: timeout))
        }
        return (type, payload)
    }

    // MARK: 连接 / 握手

    func open(hostname: String = "iPhone") throws {
        let s = TCPSocket()
        try s.connect(host: host, port: port, timeout: defaultTimeout)
        cmd = s

        var payload: [UInt8] = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
                                0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        for u in hostname.utf16 {
            payload.append(UInt8(u & 0xFF))
            payload.append(UInt8((u >> 8) & 0xFF))
        }
        payload += [0, 0]
        payload += PTPIPClient.u32le(0x00010000)
        try sendPacket(s, type: PacketType.initCmdReq, payload: payload)

        let ack = try readPacket(s, timeout: defaultTimeout)
        if ack.type == PacketType.initFail {
            throw PTPError.protocolError("相机回了 Init_Fail：会话可能被别的客户端（SnapBridge / 上次残留）占着，关掉它们等 5~10 秒再试")
        }
        guard ack.type == PacketType.initCmdAck, ack.payload.count >= 4 else {
            throw PTPError.protocolError("握手回包异常（type=\(ack.type)）")
        }
        connectionNumber = le32(ack.payload, 0)

        let e = TCPSocket()
        try e.connect(host: host, port: port, timeout: defaultTimeout)
        evt = e
        try sendPacket(e, type: PacketType.initEventReq, payload: PTPIPClient.u32le(connectionNumber))
        let eack = try readPacket(e, timeout: defaultTimeout)
        guard eack.type == PacketType.initEventAck else {
            throw PTPError.protocolError("事件通道握手失败（type=\(eack.type)）")
        }
    }

    private func dropSockets() {
        evt?.close()
        cmd?.close()
        evt = nil
        cmd = nil
    }

    /// 先握手再 OpenSession；若固件要求首个事务号非 0，自动从 1 重试。
    func startSession(hostname: String = "iPhone") throws {
        try open(hostname: hostname)
        do {
            try transact(opcode: PTPOp.openSession, params: [1])
        } catch PTPError.camera(let code, _) where code == 0x2004 {
            txid = 1
            try transact(opcode: PTPOp.openSession, params: [1])
        }
    }

    /// 关闭会话并断开两条连接（相机会在客户端断开后退出 Wi-Fi 连接页面，属正常）。
    func close() {
        if cmd != nil && cmd?.isOpen == true {
            _ = try? transact(opcode: PTPOp.closeSession, timeout: 1.5)
        }
        dropSockets()
        txid = 0
    }

    // MARK: 事务

    @discardableResult
    func transact(opcode: UInt16, params: [UInt32] = [], dataIn: Bool = false, timeout: TimeInterval? = nil) throws -> Response {
        guard let s = cmd, s.isOpen else { throw PTPError.notConnected }
        let tx = txid
        txid = txid &+ 1
        let wait = timeout ?? defaultTimeout

        var payload: [UInt8] = []
        payload += PTPIPClient.u32le(dataIn ? 2 : 0)
        payload += [UInt8(opcode & 0xFF), UInt8(opcode >> 8)]
        payload += PTPIPClient.u32le(tx)
        for p in params {
            payload += PTPIPClient.u32le(p)
        }
        try sendPacket(s, type: PacketType.cmdReq, payload: payload)

        var data: [UInt8] = []
        let deadline = Date().addingTimeInterval(wait * 3)
        while true {
            if Date() > deadline {
                throw PTPError.protocolError("等待相机响应超时（操作 0x\(String(format: "%04X", opcode))）")
            }
            let pkt = try readPacket(s, timeout: wait)
            switch pkt.type {
            case 9: // Start_Data（总长，忽略；以 End_Data 为准）
                continue
            case 10, 12: // Data / End_Data：前 4 字节是 txid
                if pkt.payload.count > 4 {
                    data.append(contentsOf: pkt.payload[4...])
                }
                continue
            case 7: // Cmd_Response
                let p = pkt.payload
                guard p.count >= 6 else { throw PTPError.protocolError("Cmd_Response 太短") }
                let code = le16(p, 0)
                var rparams: [UInt32] = []
                var o = 6
                while o + 4 <= p.count {
                    rparams.append(le32(p, o))
                    o += 4
                }
                if code != 0x2001 {
                    throw PTPError.camera(code: code, opcode: opcode)
                }
                return Response(code: code, params: rparams, data: Data(data))
            case 8: // Event（混进命令通道的，忽略）
                continue
            default:
                throw PTPError.protocolError("事务中收到未知包类型 \(pkt.type)")
            }
        }
    }
}
