import Foundation
import UIKit
import Photos

/// 界面状态 + 所有相机操作的调度。
/// Wi-Fi 侧：相机是单客户端、单命令通道，所有 PTP 调用都排进同一个串行队列 `queue`；
/// USB 侧：ImageCaptureCore 的调用/回调都在主线程。
/// 两条路填同一套 @Published（objects / thumbnails / selected），界面不区分来源。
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
    @Published var previewImages: [UInt32: UIImage] = [:]
    @Published var selected: Set<UInt32> = []
    @Published var statusLine = ""
    @Published var isDownloading = false
    @Published var downloadProgress: Double = 0
    @Published var downloadDone = 0
    @Published var downloadTotal = 0
    @Published var downloadingHandle: UInt32?
    /// 已下载到本机（相册或 App 文件）的文件签名集合，持久化到 UserDefaults，重启 App 仍然有效。
    @Published var downloadedKeys: Set<String> = []
    @Published var currentDownloadName = ""
    @Published var toast: String?
    @Published var logLines: [String] = []

    private let camera = WiFiCamera()
    private let queue = DispatchQueue(label: "nikon.camera.io")
    private let workDir: URL
    private var usbCamera: USBCameraController?
    private var usbPending: [CameraObject] = []
    private var usbItemStart = Date()

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        workDir = docs.appendingPathComponent("NikonTransfer", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        downloadedKeys = Set(UserDefaults.standard.stringArray(forKey: Self.downloadKeyStore) ?? [])
    }

    // MARK: 已下载记录

    static let downloadKeyStore = "nikon.downloadedKeys.v1"

    /// 用"文件名 + 字节大小"当签名：同名的不同文件不会被误判。
    static func downloadKey(for obj: CameraObject) -> String {
        "\(obj.filename)|\(obj.size)"
    }

    func isDownloaded(_ obj: CameraObject) -> Bool {
        downloadedKeys.contains(Self.downloadKey(for: obj))
    }

    private func markDownloaded(_ obj: CameraObject) {
        downloadedKeys.insert(Self.downloadKey(for: obj))
        UserDefaults.standard.set(Array(downloadedKeys), forKey: Self.downloadKeyStore)
    }

    // MARK: 连接（Wi-Fi）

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

    // MARK: 连接（USB）

    func connectUSB() {
        if phase == .connecting { return }
        phase = .connecting
        statusLine = "USB：等待相机接入…"
        log("USB：开始扫描（ImageCaptureCore）")

        let usb = USBCameraController()
        usb.onStatus = { [weak self] s in
            guard let self = self else { return }
            self.statusLine = s
            self.log("USB：\(s)")
        }
        usb.onError = { [weak self] s in
            guard let self = self else { return }
            self.log("USB 错误：\(s)")
            if self.phase == .connecting {
                self.phase = .failed(s)
                self.statusLine = ""
            }
        }
        usb.onReady = { [weak self] name in
            guard let self = self else { return }
            self.device = CameraDeviceInfo(manufacturer: "Nikon", model: name, firmware: "USB", serial: "")
            self.phase = .connected
            self.statusLine = "USB 已连接：\(name)"
        }
        usb.onItems = { [weak self] items in
            guard let self = self else { return }
            let existing = Set(self.objects.map { $0.handle })
            let fresh = items.filter { !existing.contains($0.handle) }
            self.objects.append(contentsOf: fresh)
            let media = self.objects.filter { $0.isMedia }.count
            self.statusLine = "USB：已读取 \(media) 个文件"
        }
        usb.onThumbnail = { [weak self] handle, image in
            self?.thumbnails[handle] = image
        }
        usbCamera = usb
        usb.start()
    }

    func disconnect() {
        if let usb = usbCamera {
            usb.stop()
            usbCamera = nil
            resetState()
            log("已断开（USB）")
            return
        }
        queue.async { [weak self] in
            self?.camera.disconnect()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.resetState()
                self.log("已断开（Wi-Fi）")
            }
        }
    }

    private func resetState() {
        phase = .idle
        objects = []
        thumbnails = [:]
        previewImages = [:]
        selected = []
        statusLine = ""
        isDownloading = false
        downloadProgress = 0
        downloadDone = 0
        downloadTotal = 0
        downloadingHandle = nil
        currentDownloadName = ""
        toast = nil
        usbPending = []
    }

    var isUSBMode: Bool { usbCamera != nil }

    var connectionSubtitle: String {
        isUSBMode ? "USB · ImageCaptureCore" : "192.168.1.1:15740 · PTP/IP"
    }

    // MARK: 选择

    func toggleSelection(_ handle: UInt32) {
        if selected.contains(handle) {
            selected.remove(handle)
        } else {
            selected.insert(handle)
        }
    }

    /// 针对"当前分类里显示的这些文件"做全选 / 取消全选。
    func toggleSelectAll(_ list: [CameraObject]) {
        let all = Set(list.filter { $0.isMedia }.map { $0.handle })
        if all.isEmpty { return }
        if all.isSubset(of: selected) {
            selected.subtract(all)
        } else {
            selected.formUnion(all)
        }
    }

    // MARK: 下载

    func downloadSelected() {
        let list = objects.filter { selected.contains($0.handle) && $0.isMedia }
        downloadObjects(list, clearSelection: true)
    }

    /// 预览页的"下载这张"：只下这一张，不动已勾选的集合。
    func downloadSingle(_ obj: CameraObject) {
        downloadObjects([obj], clearSelection: false)
    }

    private func downloadObjects(_ list: [CameraObject], clearSelection: Bool) {
        if list.isEmpty || isDownloading { return }

        // 已经下载过的（相册或 App 文件里已有）不再重复传
        var skip = 0
        var todo: [CameraObject] = []
        for o in list {
            if isDownloaded(o) { skip += 1 } else { todo.append(o) }
        }
        if clearSelection { selected.removeAll() }
        if skip > 0 { log("跳过 \(skip) 个已下载的文件") }
        guard !todo.isEmpty else {
            showToast("所选照片都已下载过，无需重复传输")
            return
        }

        isDownloading = true
        downloadDone = 0
        downloadTotal = todo.count
        downloadProgress = 0
        BackgroundKeeper.shared.begin()   // 切后台/锁屏也能继续传

        if usbCamera != nil {
            usbPending = todo
            log("开始（USB）下载 \(todo.count) 个文件")
            nextUSBDownload()
            return
        }

        log("开始（Wi-Fi）下载 \(todo.count) 个文件")
        queue.async { [weak self] in
            guard let self = self else { return }
            for obj in todo {
                let url = self.workDir.appendingPathComponent(obj.filename)
                do {
                    DispatchQueue.main.async {
                        self.downloadingHandle = obj.handle
                        self.currentDownloadName = obj.filename
                    }
                    let startedAt = Date()
                    var lastTick = Date.distantPast
                    try self.camera.download(obj, to: url) { done, total in
                        let p = total > 0 ? Double(done) / Double(total) : 1
                        let now = Date()
                        if now.timeIntervalSince(lastTick) > 0.12 || done >= total {
                            lastTick = now
                            DispatchQueue.main.async { self.downloadProgress = p }
                        }
                    }
                    let res = self.saveToPhotos(url: url, ext: obj.fileExtension)
                    self.log("完成 \(obj.filename)（\(self.speedText(obj, since: startedAt))）\(self.savedText(res))")
                    DispatchQueue.main.async {
                        self.downloadDone += 1
                        self.finishItem(obj, saved: res.saved, reason: res.reason)
                    }
                } catch {
                    self.log("失败 \(obj.filename)：\(error.localizedDescription)")
                    DispatchQueue.main.async {
                        self.downloadDone += 1
                        self.finishItem(obj, saved: false, reason: error.localizedDescription)
                    }
                }
            }
            DispatchQueue.main.async {
                self.isDownloading = false
                self.downloadingHandle = nil
                self.downloadProgress = 1
                BackgroundKeeper.shared.end()
                self.log("队列结束（完成 \(self.downloadDone)/\(self.downloadTotal)）")
            }
        }
    }

    /// 主线程调用：单个文件结束后的 UI 状态 + toast。
    private func finishItem(_ obj: CameraObject, saved: Bool, reason: String) {
        downloadingHandle = nil
        if saved {
            markDownloaded(obj)
            showToast("已存相册 · \(obj.filename)")
        } else {
            showToast("\(obj.filename) 未存相册：\(reason)")
        }
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.toast == text { self?.toast = nil }
        }
    }

    /// "大小，耗时 x.xs，y.yy MB/s"
    private func speedText(_ obj: CameraObject, since start: Date) -> String {
        let dt = max(0.05, Date().timeIntervalSince(start))
        let mb = Double(obj.size) / 1_048_576.0
        return String(format: "%@，%.1fs，%.2f MB/s", obj.sizeText, dt, mb / dt)
    }

    private func savedText(_ res: (saved: Bool, reason: String)) -> String {
        if res.saved { return " → 已存相册" }
        return " → 未存相册（\(res.reason)），文件留在 App 的「文件」里"
    }

    // MARK: 大图预览

    /// 点开大图时调用：WiFi 下按需向相机要 0x90C4 大缩略图（约 1600x1200）；
    /// USB 下直接用 ImageCaptureCore 给的缩略图。结果放进 previewImages。
    func loadPreview(for obj: CameraObject) {
        if previewImages[obj.handle] != nil { return }
        if let usb = usbCamera {
            // USB：有系统大缩略图就用；否则读一张原图解码（快，清晰）
            usb.loadPreviewImage(handle: obj.handle) { [weak self] img in
                if let img = img { self?.previewImages[obj.handle] = img }
            }
            return
        }
        queue.async { [weak self] in
            guard let self = self, let data = try? self.camera.largeThumb(for: obj.handle),
                  let img = UIImage(data: data) else { return }
            DispatchQueue.main.async { self.previewImages[obj.handle] = img }
        }
    }

    // MARK: 下载（USB，主线程逐个串行）

    private func nextUSBDownload() {
        if usbPending.isEmpty {
            isDownloading = false
            downloadingHandle = nil
            downloadProgress = 1
            BackgroundKeeper.shared.end()
            log("队列结束（完成 \(downloadDone)/\(downloadTotal)）")
            return
        }
        guard let usb = usbCamera else {
            isDownloading = false
            BackgroundKeeper.shared.end()
            return
        }
        usbItemStart = Date()
        let obj = usbPending.removeFirst()
        let url = workDir.appendingPathComponent(obj.filename)
        downloadProgress = 0
        downloadingHandle = obj.handle
        currentDownloadName = obj.filename
        usb.download(handle: obj.handle, to: url, progress: { [weak self] p in
            self?.downloadProgress = p
        }, completion: { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.log("失败 \(obj.filename)：\(error.localizedDescription)")
                self.downloadDone += 1
                self.finishItem(obj, saved: false, reason: error.localizedDescription)
                self.nextUSBDownload()
                return
            }
            self.queue.async {
                let res = self.saveToPhotos(url: url, ext: obj.fileExtension)
                DispatchQueue.main.async {
                    self.log("完成 \(obj.filename)（\(self.speedText(obj, since: self.usbItemStart))）\(self.savedText(res))")
                    self.downloadDone += 1
                    self.finishItem(obj, saved: res.saved, reason: res.reason)
                    self.nextUSBDownload()
                }
            }
        })
    }

    /// 把已下载的文件存进系统相册（JPEG / HEIC / RAW(NEF 等) / MOV / MP4）。
    /// RAW 也按 .photo 资源存，iOS 的 RAW 引擎能直接显示 NEF。
    private func saveToPhotos(url: URL, ext: String) -> (saved: Bool, reason: String) {
        let type: PHAssetResourceType?
        switch ext {
        case "jpg", "jpeg", "heic", "heif", "tif", "tiff", "dng",
             "nef", "cr2", "cr3", "arw", "raf", "orf", "rw2":
            type = .photo
        case "mov", "mp4", "m4v":
            type = .video
        default:
            type = nil
        }
        guard let resourceType = type else {
            return (false, "这种格式不存相册")
        }
        let sem = DispatchSemaphore(value: 0)
        var saved = false
        var reason = ""
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                reason = "相册写入权限未开启"
                sem.signal()
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: resourceType, fileURL: url, options: nil)
            }, completionHandler: { success, error in
                saved = success
                if let error = error { reason = error.localizedDescription }
                sem.signal()
            })
        }
        _ = sem.wait(timeout: .now() + 90)
        return (saved, reason)
    }

    // MARK: 演示模式（仅 DEMO_STEP 环境变量存在时由界面调用，正常使用不走这里）

    func setupDemo(step: String) {
        guard step != "connect" else { return }
        let demo = DemoSupport.makeObjects()
        objects = demo.map { $0.0 }
        thumbnails = [:]
        previewImages = [:]
        for (o, img) in demo {
            thumbnails[o.handle] = img
            previewImages[o.handle] = img
        }
        device = CameraDeviceInfo(manufacturer: "Nikon", model: "Z 30", firmware: "V1.20", serial: "")
        selected = []
        // 演示"已下载"状态（正常使用中这些来自真实的下载记录）
        downloadedKeys = [Self.downloadKey(for: demo[0].0), Self.downloadKey(for: demo[5].0)]
        switch step {
        case "library":
            selected = [demo[1].0.handle, demo[2].0.handle]
        case "library2":
            isDownloading = true
            downloadingHandle = demo[3].0.handle
            downloadProgress = 0.42
            downloadDone = 1
            downloadTotal = 3
            currentDownloadName = demo[3].0.filename
            selected = [demo[4].0.handle]
        case "raw":
            downloadedKeys = [Self.downloadKey(for: demo[2].0)]
        case "preview":
            downloadedKeys = [Self.downloadKey(for: demo[0].0), Self.downloadKey(for: demo[1].0)]
        case "toast":
            toast = "已存相册 · DSC_1553.JPG"
        default:
            break
        }
        statusLine = "已连接：Z 30（固件 V1.20）· \(objects.count) 个文件"
        phase = .connected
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
