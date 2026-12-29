import Foundation
import UIKit
import Photos

/// 界面状态 + 所有相机操作的调度。
/// 相机是单客户端、单命令通道：所有 PTP 调用都排进同一个串行队列 `queue`，结果回主线程更新 @Published。
final class CameraViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case connected
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published var device = CameraDeviceInfo()
    @Published var objects: [CameraObject] = []
    @Published var thumbnails: [UInt32: UIImage] = [:]
    @Published var selected: Set<UInt32> = []
    @Published var statusLine = ""
    @Published var isDownloading = false
    @Published var downloadProgress: Double = 0
    @Published var downloadDone = 0
    @Published var downloadTotal = 0
    @Published var logLines: [String] = []

    private let camera = WiFiCamera()
    private let queue = DispatchQueue(label: "nikon.camera.io")
    private let workDir: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        workDir = docs.appendingPathComponent("NikonTransfer", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    // MARK: 连接

    func connect() {
        if phase == .connecting { return }
        phase = .connecting
        statusLine = "正在连接 192.168.1.1:15740 ..."
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                try self.camera.connect()
                let objs = try self.camera.loadObjects()
                let dev = self.camera.device
                self.log("已连接 \(dev.model) 固件 \(dev.firmware)，共 \(objs.count) 个对象")
                DispatchQueue.main.async {
                    self.device = dev
                    self.objects = objs
                    self.phase = .connected
                    self.statusLine = "已连接：\(dev.model)（固件 \(dev.firmware)）· \(objs.filter { $0.isMedia }.count) 个文件"
                }
                // 顺序预取缩略图（小图，160x120 左右）
                for o in objs where o.isMedia {
                    if let data = try? self.camera.thumbnail(for: o.handle), let img = UIImage(data: data) {
                        DispatchQueue.main.async { self.thumbnails[o.handle] = img }
                    }
                }
            } catch {
                self.log("连接失败：\(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.phase = .failed(error.localizedDescription)
                    self.statusLine = ""
                }
            }
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            self?.camera.disconnect()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.phase = .idle
                self.objects = []
                self.thumbnails = [:]
                self.selected = []
                self.statusLine = ""
                self.log("已断开")
            }
        }
    }

    // MARK: 选择

    func toggleSelection(_ handle: UInt32) {
        if selected.contains(handle) {
            selected.remove(handle)
        } else {
            selected.insert(handle)
        }
    }

    func toggleSelectAll() {
        let all = Set(objects.filter { $0.isMedia }.map { $0.handle })
        if !all.isEmpty && selected == all {
            selected.removeAll()
        } else {
            selected = all
        }
    }

    // MARK: 下载

    func downloadSelected() {
        let list = objects.filter { selected.contains($0.handle) && $0.isMedia }
        if list.isEmpty || isDownloading { return }
        isDownloading = true
        downloadDone = 0
        downloadTotal = list.count
        downloadProgress = 0
        selected.removeAll()
        log("开始下载 \(list.count) 个文件")
        queue.async { [weak self] in
            guard let self = self else { return }
            for obj in list {
                let url = self.workDir.appendingPathComponent(obj.filename)
                do {
                    var lastTick = Date.distantPast
                    try self.camera.download(obj, to: url) { done, total in
                        let p = total > 0 ? Double(done) / Double(total) : 1
                        let now = Date()
                        if now.timeIntervalSince(lastTick) > 0.12 || done >= total {
                            lastTick = now
                            DispatchQueue.main.async { self.downloadProgress = p }
                        }
                    }
                    let saved = self.saveToPhotos(url: url, ext: obj.fileExtension)
                    self.log("完成 \(obj.filename)（\(obj.sizeText)）\(saved ? " → 已存相册" : " → 存在 App 文件里")")
                    DispatchQueue.main.async { self.downloadDone += 1 }
                } catch {
                    self.log("失败 \(obj.filename)：\(error.localizedDescription)")
                    DispatchQueue.main.async { self.downloadDone += 1 }
                }
            }
            DispatchQueue.main.async {
                self.isDownloading = false
                self.downloadProgress = 1
                self.log("队列结束（完成 \(self.downloadDone)/\(self.downloadTotal)）")
            }
        }
    }

    /// 把已下载的文件存进系统相册。JPEG/HEIC/MOV/MP4 才存（NEF 暂留在 App 的"文件"里）。
    private func saveToPhotos(url: URL, ext: String) -> Bool {
        let type: PHAssetResourceType?
        switch ext {
        case "jpg", "jpeg", "heic", "heif": type = .photo
        case "mov", "mp4", "m4v": type = .video
        default: type = nil
        }
        guard let resourceType = type else { return false }

        let sem = DispatchSemaphore(value: 0)
        var ok = false
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                sem.signal()
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: resourceType, fileURL: url, options: nil)
            }, completionHandler: { success, _ in
                ok = success
                sem.signal()
            })
        }
        _ = sem.wait(timeout: .now() + 60)
        return ok
    }

    // MARK: 日志

    private func log(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let line = "[\(f.string(from: Date()))] \(text)"
        DispatchQueue.main.async {
            self.logLines.append(line)
            if self.logLines.count > 200 {
                self.logLines.removeFirst(self.logLines.count - 200)
            }
        }
    }
}
