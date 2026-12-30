import UIKit

/// 演示模式：只有设置了环境变量 DEMO_STEP 时才生效（CI 模拟器自动截图 / 本地预览界面用）。
/// 正常使用 App 时 DEMO_STEP 不存在，这里返回 nil，不影响任何功能。
enum DemoSupport {
    static var step: String? {
        let v = ProcessInfo.processInfo.environment["DEMO_STEP"] ?? ""
        return v.isEmpty ? nil : v
    }

    /// 9 个假文件（JPG × 5、NEF × 3、MOV × 1），缩略图用包里自带的 Z30 真实小图 demo_thumb.jpg。
    static func makeObjects() -> [(CameraObject, UIImage)] {
        let specs: [(UInt32, String, UInt32, UInt16, String)] = [
            (101, "DSC_1552.JPG", 7_188_520, 0x3801, "20261229T212756"),
            (102, "DSC_1553.JPG", 7_154_285, 0x3801, "20261229T212758"),
            (103, "DSC_1554.NEF", 24_883_200, 0x3812, "20261229T213005"),
            (104, "DSC_1555.JPG", 6_982_110, 0x3801, "20261229T213012"),
            (105, "DSC_1556.NEF", 24_960_000, 0x3812, "20261229T213019"),
            (106, "DSC_1557.JPG", 7_012_345, 0x3801, "20261229T213101"),
            (107, "DSC_1558.MOV", 88_123_456, 0x300B, "20261229T213330"),
            (108, "DSC_1559.JPG", 7_201_009, 0x3801, "20261229T213402"),
            (109, "DSC_1560.NEF", 25_100_000, 0x3812, "20261229T213410")
        ]
        let image = UIImage(named: "demo_thumb") ?? placeholderImage()
        var out: [(CameraObject, UIImage)] = []
        for s in specs {
            let obj = CameraObject(handle: s.0, filename: s.1, size: s.2, format: s.3, captureDate: s.4, isFolder: false)
            out.append((obj, image))
        }
        return out
    }

    private static func placeholderImage() -> UIImage {
        let size = CGSize(width: 320, height: 240)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor(red: 0.22, green: 0.26, blue: 0.32, alpha: 1).setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
        }
    }
}
