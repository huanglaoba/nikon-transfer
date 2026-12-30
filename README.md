# 尼康 Z30 传图（iOS）

把尼康 Z30 机内的照片、RAW、视频，经 **Wi-Fi（PTP/IP）** 或 **USB（ImageCaptureCore）** 传到 iPhone 的 App：连上相机 → 看缩略图列表 → 勾选 → 下载 → 存相册。

当前版本 **v0.5**：Wi-Fi + USB 双通道；3 列大缩略图网格、点开大图预览（双指缩放）、按 JPG / RAW / 视频 分类筛选；下载后 JPEG/HEIC/RAW(NEF)/MOV 都存相册。需要 iOS 18+。

## 目录

```
nikon_probe.py            Windows 上的协议探针（已验证 Z30 的 Wi-Fi PTP/IP 细节）
ios/
  project.yml             XcodeGen 工程描述（生成 NikonTransfer.xcodeproj）
  Sources/
    App/                  SwiftUI 入口
    PTP/                  协议层：TCPSocket / PTPIPClient / 数据集解析
    Camera/               WiFiCamera（PTP/IP 门面）+ USBCameraController（ImageCaptureCore）+ CameraViewModel
    Views/                连接页 / 文件列表页
.github/workflows/ios.yml 云端 macOS 构建出未签名 IPA
```

## 已验证的 Z30 协议细节（都写在代码注释里）

- PTP/IP：TCP 15740，双连接（命令 + 事件）；握手用固定 GUID `00112233…EEFF`、UTF-16LE 主机名、版本 `0x00010000`；所有字段小端；包头是"长度在前、类型在后"。
- 设备信息（GetDeviceInfo）：五个列表是 **u16 元素**（标准 PTP 是 u32）→ `PTPModels.swift` 先按 u16 试再退回 u32。
- 对象信息（GetObjectInfo）：**省略了开头的 ObjectHandle 字段** → 首 4 字节不等于请求句柄时自动补回。
- 取图：`GetThumb` 给 160×120 内嵌 JPEG（约 8KB）；`GetPartialObject(handle, offset, n)` 按 1MiB 分块，实测约 1.1 MB/s。
- 相机行为：客户端一断开，Z30 就退出"建立 Wi-Fi 连接"页面并关热点，下次要重新进该页面。

## 界面截图（CI 自动生成）

每次 push 后 `ui-screenshots` 工作流会在 macOS 模拟器里用演示数据启动 App（环境变量 `DEMO_STEP=connect|library|library2|raw|preview`），
把 5 张真实界面截图提交到仓库的 `screenshots/` 目录。正常启动 App 时 `DEMO_STEP` 不存在，演示数据不会生效。

## 构建（无 Mac，用 GitHub Actions）

1. 在 GitHub 新建一个仓库（Public 或 Private 都行）。
2. 在本目录推送（首次会弹浏览器登录 GitHub）：

   ```
   cd /d E:\work\2026-12-29-21-08-49
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```

3. 打开仓库的 **Actions** 页 → 等 `ios-unsigned-ipa` 跑完（约 3~6 分钟）→ 点进这次运行 → 页面底部 **Artifacts** 下载 `NikonTransfer-unsigned-ipa`（是个 zip）→ 解压出 `NikonTransfer-unsigned.ipa`。
4. 编译失败时下载 `build-log` artifact，把里面最后几十行贴给助手。

> 说明：每次 push 到 main 都会自动重新出包，也可以在 Actions 页点 "Run workflow" 手动触发。

## 安装到 iPhone（Windows，免费 Apple ID 即可）

1. 装 [Sideloadly](https://sideloadly.io)（或 AltStore + AltServer）。Windows 还需装微软商店版 iTunes / iCloud（提供驱动）。
2. 数据线连 iPhone（USB-C 线也行），信任电脑。
3. Sideloadly 里拖入 `NikonTransfer-unsigned.ipa`，Apple ID 填你的免费账号，点 Start；首次需要在 iPhone「设置 → 通用 → VPN与设备管理」里信任该开发者证书。
4. 免费 Apple ID 签名的 App **7 天后失效**，到期重跑一次 Sideloadly 覆盖安装即可（App 内文件不丢；已存相册的照片当然在）。

## 使用

1. Z30：`网络 → 连接至智能设备 → Wi-Fi 连接 → 建立 Wi-Fi 连接`，停在显示 SSID/密码 的页面。
2. iPhone「设置 → 无线局域网」连上 `NIKON_Z30_xxxx`。
3. 打开 App → 点「连接相机（192.168.1.1）」。首次会弹「本地网络」权限，点允许。
4. 列表里点条目勾选（文件夹行不可选）→ 底部点「下载所选（n）」。
5. 下载完成的 JPEG/HEIC/MOV/MP4 自动存进系统相册；NEF 留在 App 的「文件 → 尼康传图 → NikonTransfer」里（可经"文件"App 导出）。

## USB 连接（v0.2，待真机验证）

1. Z30：`设置菜单 → USB → 选 MTP/PTP`（选 `iPhone` 会关掉相机 Wi-Fi，别选）。
2. 用能传数据的 USB-C 线把 Z30 直接连到 iPhone 16。
3. App 连接页点「USB 连接相机」，iOS 弹「允许访问有线配件」时点允许。
4. 之后列表、勾选、下载和 Wi-Fi 一样。

## 已知限制（v0.3）

- USB 列表来自 ImageCaptureCore 的目录枚举，文件很多时需要等目录跑完（状态栏会显示进度）。
- 大图预览用的是相机内嵌的大缩略图（约 1600×1200），不是原图。
- 相机列表是整张卡顺序枚举 + 顺序预取缩略图，卡里文件很多时连接后要等一会儿。
- 不接管热点（需手动在系统设置里连相机 Wi-Fi），所以 iOS 弹"无互联网"提示时选"保持 Wi-Fi"。
- 一次只能传一个客户端；断开后相机关热点，需要重新进页面。
