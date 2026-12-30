import Foundation

#if canImport(Darwin)
import Darwin
#endif

// MARK: - 基于 BSD socket 的阻塞式 TCP（带超时）
// 用法上它只被相机串行队列调用：connect -> send/recvExact -> close。

enum SocketError: Error, LocalizedError {
    case syscall(String, Int32)
    case timeout(String)
    case closed
    case badAddress

    var errorDescription: String? {
        switch self {
        case .syscall(let name, let code):
            let text = String(cString: strerror(code))
            return "\(name) 失败（errno=\(code)：\(text)）"
        case .timeout(let where_):
            return "\(where_)超时：相机没有回应（确认手机还连着相机热点、相机停在 Wi-Fi 连接页面，且没有被别的 App 占用）"
        case .closed:
            return "相机断开了连接（可能相机退出了 Wi-Fi 连接页面，或另一个客户端抢占了会话）"
        case .badAddress:
            return "地址无法解析（默认应连相机网关 192.168.1.1）"
        }
    }
}

final class TCPSocket {
    private var fd: Int32 = -1

    deinit {
        close()
    }

    var isOpen: Bool { fd >= 0 }

    func connect(host: String, port: UInt16, timeout: TimeInterval) throws {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM

        var res: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, String(port), &hints, &res)
        guard rc == 0, let first = res else { throw SocketError.badAddress }
        defer { freeaddrinfo(res) }

        let s = socket(first.pointee.ai_family, first.pointee.ai_socktype, first.pointee.ai_protocol)
        guard s >= 0 else { throw SocketError.syscall("socket", errno) }

        // 非阻塞 connect + poll 等待，实现带超时的连接
        let flags = fcntl(s, F_GETFL, 0)
        _ = fcntl(s, F_SETFL, flags | O_NONBLOCK)
        let cr = Darwin.connect(s, first.pointee.ai_addr, first.pointee.ai_addrlen)
        if cr != 0 {
            if errno != EINPROGRESS {
                let e = errno
                Darwin.close(s)
                throw SocketError.syscall("connect", e)
            }
            var pfd = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
            let pr = Darwin.poll(&pfd, 1, Int32(timeout * 1000))
            if pr == 0 {
                Darwin.close(s)
                throw SocketError.timeout("连接相机 15740 端口")
            }
            if pr < 0 {
                let e = errno
                Darwin.close(s)
                throw SocketError.syscall("poll", e)
            }
            var soErr: Int32 = 0
            var soLen = socklen_t(MemoryLayout<Int32>.size)
            if getsockopt(s, SOL_SOCKET, SO_ERROR, &soErr, &soLen) != 0 || soErr != 0 {
                Darwin.close(s)
                throw SocketError.syscall("connect", soErr != 0 ? soErr : errno)
            }
        }
        _ = fcntl(s, F_SETFL, flags) // 恢复阻塞模式

        var one: Int32 = 1
        setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        var rcvBuf: Int32 = 4 * 1024 * 1024
        setsockopt(s, SOL_SOCKET, SO_RCVBUF, &rcvBuf, socklen_t(MemoryLayout<Int32>.size))
        fd = s
    }

    func send(_ data: Data) throws {
        guard fd >= 0 else { throw SocketError.closed }
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            let total = raw.count
            while sent < total {
                let n = Darwin.send(fd, base.advanced(by: sent), total - sent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw SocketError.syscall("send", errno)
                }
                if n == 0 { throw SocketError.closed }
                sent += n
            }
        }
    }

    /// 精确读取 n 字节；任何一次等待超过 timeout 秒就抛 .timeout（该超时按"每次等待"计）。
    func recvExact(_ n: Int, timeout: TimeInterval) throws -> Data {
        guard fd >= 0 else { throw SocketError.closed }
        if n <= 0 { return Data() }
        var out = Data()
        out.reserveCapacity(n)
        var remaining = n
        var buf = [UInt8](repeating: 0, count: min(65536, n))
        while remaining > 0 {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pr = Darwin.poll(&pfd, 1, Int32(timeout * 1000))
            if pr == 0 { throw SocketError.timeout("读取相机数据") }
            if pr < 0 {
                if errno == EINTR { continue }
                throw SocketError.syscall("poll", errno)
            }
            let want = min(remaining, buf.count)
            let r = buf.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) -> Int in
                Darwin.recv(fd, p.baseAddress, want, 0)
            }
            if r < 0 {
                if errno == EINTR { continue }
                throw SocketError.syscall("recv", errno)
            }
            if r == 0 { throw SocketError.closed }
            out.append(contentsOf: buf[0..<r])
            remaining -= r
        }
        return out
    }

    func close() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }
}
