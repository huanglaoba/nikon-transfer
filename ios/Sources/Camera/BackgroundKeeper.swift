import Foundation
import AVFoundation

/// 后台传输保活：循环播放一段静音音频，让 App 切后台 / 锁屏时不被系统挂起，传输继续进行。
/// 仅用于个人侧载使用；结束时 stop 掉，不影响正常前台行为。
final class BackgroundKeeper {
    static let shared = BackgroundKeeper()

    private var player: AVAudioPlayer?
    private var clients = 0
    private let queue = DispatchQueue(label: "nikon.bgkeepalive")

    func begin() {
        queue.async {
            self.clients += 1
            if self.clients == 1 {
                DispatchQueue.main.async { self.startAudio() }
            }
        }
    }

    func end() {
        queue.async {
            self.clients = max(0, self.clients - 1)
            if self.clients == 0 {
                DispatchQueue.main.async { self.player?.pause() }
            }
        }
    }

    private func startAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if player == nil {
                let p = try AVAudioPlayer(data: BackgroundKeeper.silentWAV())
                p.numberOfLoops = -1
                p.volume = 0
                p.prepareToPlay()
                player = p
            }
            player?.play()
        } catch {
            // 保活失败不影响前台传输
        }
    }

    /// 1 秒 16-bit 单声道 8kHz 的静音 WAV。
    private static func silentWAV() -> Data {
        let sampleRate: UInt32 = 8000
        let dataSize = sampleRate * 2 // 1 秒 × 2 字节
        var d = Data()
        func ascii(_ s: String) { d.append(contentsOf: Array(s.utf8)) }
        func le32(_ v: UInt32) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { d.append(contentsOf: $0) }
        }
        func le16(_ v: UInt16) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { d.append(contentsOf: $0) }
        }
        ascii("RIFF"); le32(36 + dataSize); ascii("WAVE")
        ascii("fmt "); le32(16); le16(1); le16(1)
        le32(sampleRate); le32(sampleRate * 2); le16(2); le16(16)
        ascii("data"); le32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }
}
