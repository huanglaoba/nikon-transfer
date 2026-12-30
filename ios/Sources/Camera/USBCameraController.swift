import Foundation
import ImageCaptureCore
import UIKit

/// 通过 USB（ImageCaptureCore 公开 API）访问用 USB-C 线直连的尼康 Z30。
///
/// 职责：发现相机（ICDeviceBrowser）→ 开会话 → 列文件（mediaFiles + 增量 didAdd）→
///       取缩略图（requestThumbnail）→ 下载原文件（iOS 18+ 的 requestDownload(options:completion:)）。
/// 所有入口都在主线程调用；回调也回主线程。
final class USBCameraController: NSObject {
    var onStatus: ((String) -> Void)?
    var onReady: ((String) -> Void)?
    var onItems: (([CameraObject]) -> Void)?
    var onThumbnail: ((UInt32, UIImage) -> Void)?
    var onError: ((String) -> Void)?

    private var browser: ICDeviceBrowser?
    private var camera: ICCameraDevice?
    private var files: [UInt32: ICCameraFile] = [:]
    private var knownHandles: Set<UInt32> = []
    private var readyAnnounced = false
    // Z30 走 ImageCaptureCore 时 ptpObjectHandle 会对多个文件返回同一个值（实测），不能拿它当 ID。
    // 这里自己给每个 ICCameraItem 分配一个稳定句柄。
    private var handleByItem: [ObjectIdentifier: UInt32] = [:]
    private var nextHandle: UInt32 = 1

    private func handle(for item: ICCameraItem) -> UInt32 {
        let key = ObjectIdentifier(item)
        if let h = handleByItem[key] { return h }
        let h = nextHandle
        nextHandle &+= 1
        handleByItem[key] = h
        return h
    }

    // MARK: 生命周期

    func start() {
        stop()
        let b = ICDeviceBrowser()
        b.delegate = self
        b.browsedDeviceTypeMask = ICDeviceTypeMask.camera
        browser = b

        // iOS 18 起 ImageCaptureCore 要先有"相机内容访问"授权才会回调发现设备；
        // 未决定时 requestContentsAuthorization 会弹系统授权框（已授权则直接回调可立即 start）。
        let st = b.contentsAuthorizationStatus
        if st == .authorized {
            b.start()
        } else if st == .notDetermined {
            onStatus?("等待「访问外接相机内容」的系统授权…")
            b.requestContentsAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    if status == .authorized {
                        b.start()
                    } else {
                        self?.onError?("没有拿到访问外接相机的授权（当前状态：\(USBCameraController.describe(status))）。请到 设置 → 隐私与安全性 里允许后重试。")
                    }
                }
            }
        } else {
            onStatus?("相机内容访问权限状态：\(USBCameraController.describe(st))，仍尝试启动扫描…")
            b.start()
        }
        onStatus?("正在等待 USB 相机…（Z30 的 USB 需为 MTP/PTP，已用数据线连上 iPhone）")
    }

    private static func describe(_ s: ICAuthorizationStatus) -> String {
        if s == .authorized { return "已授权" }
        if s == .denied { return "已拒绝" }
        if s == .restricted { return "受限" }
        if s == .notDetermined { return "未决定" }
        return "未知"
    }

    func stop() {
        if let cam = camera {
            cam.delegate = nil
            cam.requestCloseSession()
            camera = nil
        }
        browser?.delegate = nil
        browser?.stop()
        browser = nil
        files = [:]
        knownHandles = []
        handleByItem = [:]
        nextHandle = 1
        readyAnnounced = false
    }

    private func attach(_ cam: ICCameraDevice) {
        if camera === cam { return }
        camera = cam
        cam.delegate = self
        onStatus?("发现相机：\(cam.name ?? "未知相机")，正在打开会话…")
        cam.requestOpenSession()
    }

    // MARK: 文件列表

    private func ingest(items: [ICCameraItem]) {
        var fresh: [CameraObject] = []
        for it in items {
            guard let f = it as? ICCameraFile else { continue }
            let handle = handle(for: f)
            files[handle] = f
            if knownHandles.contains(handle) { continue }
            knownHandles.insert(handle)

            let name = f.name ?? "未命名"
            let ext = (name as NSString).pathExtension.lowercased()
            var format: UInt16 = 0
            switch ext {
            case "jpg", "jpeg": format = 0x3801
            case "nef": format = 0x3812
            case "heic", "heif": format = 0x380D
            case "mov": format = 0x300B
            case "mp4": format = 0x380B
            case "dng": format = 0x3811
            default: format = 0
            }
            var created = ""
            if let d = f.creationDate {
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.dateFormat = "yyyyMMdd'T'HHmmss"
                created = df.string(from: d)
            }
            fresh.append(CameraObject(handle: handle,
                                      filename: name,
                                      size: UInt32(clamping: f.fileSize),
                                      format: format,
                                      captureDate: created,
                                      isFolder: false))
        }
        if !fresh.isEmpty {
            onItems?(fresh)
            for o in fresh {
                guard let f = files[o.handle] else { continue }
                if let lg = f.largeThumbnailIfAvailable {
                    onThumbnail?(o.handle, UIImage(cgImage: lg))
                } else if let sm = f.thumbnailIfAvailable {
                    onThumbnail?(o.handle, UIImage(cgImage: sm))
                } else {
                    f.requestThumbnail()
                }
            }
        }
    }

    // MARK: 下载

    /// 下载一个文件到 url（先写到 url 所在目录，文件名 url.lastPathComponent，再统一落到 url）。
    /// progress 在下载进行中持续回调（0...1），completion(nil) 表示成功且文件已在 url。
    func download(handle: UInt32, to url: URL, progress: @escaping (Double) -> Void, completion: @escaping (Error?) -> Void) {
        guard let file = files[handle] else {
            completion(NSError(domain: "NikonTransfer", code: 1,
                               userInfo: [NSLocalizedDescriptionKey: "找不到这个文件（句柄 0x\(String(format: "%08X", handle))）"]))
            return
        }
        let dir = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        try? FileManager.default.removeItem(at: url)

        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: dir,
            .saveAsFilename: name,
            .overwrite: true
        ]
        var timer: Timer?
        let prog = file.requestDownload(options: options) { savedPath, error in
            timer?.invalidate()
            DispatchQueue.main.async {
                if let error = error {
                    completion(error)
                    return
                }
                let fm = FileManager.default
                var finalURL = url
                if !fm.fileExists(atPath: url.path), let sp = savedPath, !sp.isEmpty {
                    let cand = dir.appendingPathComponent((sp as NSString).lastPathComponent)
                    if fm.fileExists(atPath: cand.path) { finalURL = cand }
                }
                if finalURL != url {
                    try? fm.removeItem(at: url)
                    try? fm.moveItem(at: finalURL, to: url)
                }
                if fm.fileExists(atPath: url.path) {
                    progress(1.0)
                    completion(nil)
                } else {
                    completion(NSError(domain: "NikonTransfer", code: 2,
                                       userInfo: [NSLocalizedDescriptionKey: "下载完成但找不到保存的文件（savedPath=\(savedPath ?? "nil")）"]))
                }
            }
        }
        if let p = prog {
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
                progress(p.fractionCompleted)
            }
        }
    }
}

// MARK: - 高清预览

extension USBCameraController {
    /// 预览用高清图：优先用相机给的大缩略图；没有再直接把原图读到临时文件解码（USB 传输很快）。
    /// 注意：NEF 等 RAW 若系统解码不了会回调 nil，界面继续显示小缩略图。
    func loadPreviewImage(handle: UInt32, completion: @escaping (UIImage?) -> Void) {
        guard let file = files[handle] else { completion(nil); return }
        if let lg = file.largeThumbnailIfAvailable {
            completion(UIImage(cgImage: lg))
            return
        }
        let name = file.name ?? "preview"
        let ext = (name as NSString).pathExtension.lowercased()
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview_\(handle).\(ext.isEmpty ? "jpg" : ext)")
        download(handle: handle, to: tmp, progress: { _ in }, completion: { error in
            if error == nil, let img = UIImage(contentsOfFile: tmp.path) {
                completion(img)
            } else {
                completion(nil)
            }
        })
    }
}

// MARK: - ICDeviceBrowserDelegate

extension USBCameraController: ICDeviceBrowserDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        if let cam = device as? ICCameraDevice {
            attach(cam)
        }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        dropCameraIfMatching(device)
    }
}

// MARK: - ICDeviceDelegate（iOS 18 SDK 里这些方法是必选的，全部要实现）

extension USBCameraController: ICDeviceDelegate {
    func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        if let error = error {
            onError?("打开相机会话失败：\(error.localizedDescription)")
            return
        }
        onStatus?("USB 会话已打开，等待相机就绪…")
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {
        // 正常关闭，无需处理
    }

    func device(_ device: ICDevice, didEncounterError error: (any Error)?) {
        if let error = error {
            onStatus?("相机报告：\(error.localizedDescription)")
        }
    }

    func deviceDidBecomeReady(_ device: ICDevice) {
        if let cam = device as? ICCameraDevice {
            cameraReady(cam, complete: false)
        }
    }

    func didRemove(_ device: ICDevice) {
        dropCameraIfMatching(device)
    }
}

// MARK: - ICCameraDeviceDelegate

extension USBCameraController: ICCameraDeviceDelegate {
    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        ingest(items: items)
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        for it in items {
            let key = ObjectIdentifier(it)
            if let h = handleByItem[key] {
                knownHandles.remove(h)
                files.removeValue(forKey: h)
                handleByItem.removeValue(forKey: key)
            }
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {
        // 重命名不换句柄，缩略图缓存仍有效
    }

    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: (any Error)?) {
        guard let cg = thumbnail, let f = item as? ICCameraFile else { return }
        onThumbnail?(handle(for: f), UIImage(cgImage: cg))
    }

    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: (any Error)?) {
        // 暂不需要完整 EXIF 元数据
    }

    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {
        // 暂无需要处理的 PTP 事件
    }

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        cameraReady(device, complete: true)
    }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
    }

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
    }
}

// MARK: - 内部工具

extension USBCameraController {
    private func dropCameraIfMatching(_ device: ICDevice) {
        if let cam = device as? ICCameraDevice, cam === camera {
            camera = nil
            onStatus?("相机已从 USB 断开")
        }
    }

    private func cameraReady(_ cam: ICCameraDevice, complete: Bool) {
        if !readyAnnounced {
            readyAnnounced = true
            onReady?(cam.name ?? "USB 相机")
        }
        let before = knownHandles.count
        ingest(items: cam.mediaFiles ?? [])
        if complete {
            onStatus?("目录读取完成：\(knownHandles.count) 个文件（本次新增 \(knownHandles.count - before) 个，枚举 \(cam.contentCatalogPercentCompleted)%）")
        } else {
            onStatus?("相机就绪，先读到 \(knownHandles.count) 个文件，等待目录枚举完…")
        }
    }
}
