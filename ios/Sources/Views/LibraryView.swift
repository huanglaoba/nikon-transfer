import SwiftUI
import UIKit

/// 相机照片页（浅色）：顶部状态/设备行 + 胶囊筛选（全部/未下载/已下载/JPG/RAW/视频）
/// + 3 列圆角网格（类型角标、选择圈、已下载状态）+ 底部黑色悬浮操作条。
/// 点缩略图走 iOS 18 的 zoom 转场打开全屏预览，可左右滑动切换。
struct LibraryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case notDownloaded = "未下载"
        case downloaded = "已下载"
        case jpg = "JPG"
        case raw = "RAW"
        case video = "视频"
        var id: String { rawValue }
    }

    @ObservedObject var vm: CameraViewModel
    @State private var filter: Filter = .all
    @State private var previewCtx: PreviewContext?
    @State private var showLog = false
    @Namespace private var zoomNS

    private let ink = Color(red: 0.07, green: 0.08, blue: 0.10)
    private let bg = Color(red: 0.957, green: 0.961, blue: 0.973)

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    init(vm: CameraViewModel) {
        self._vm = ObservedObject(wrappedValue: vm)
        // 仅用于 CI 模拟器截图：DEMO_STEP=raw 直接停在 RAW 分类，DEMO_STEP=preview 直接打开大图
        let step = DemoSupport.step ?? ""
        if step == "raw" {
            _filter = State(initialValue: .raw)
        }
        if step == "preview" {
            let items = vm.objects.filter { $0.isMedia }
            if items.count > 1 {
                _previewCtx = State(initialValue: PreviewContext(items: items, startIndex: 1, sourceID: items[1].handle))
            }
        }
    }

    // MARK: 数据

    private var mediaObjects: [CameraObject] { vm.objects.filter { $0.isMedia } }

    private var filtered: [CameraObject] {
        mediaObjects.filter { o in
            switch filter {
            case .all: return true
            case .notDownloaded: return !vm.isDownloaded(o)
            case .downloaded: return vm.isDownloaded(o)
            case .jpg: return o.kind == .jpg
            case .raw: return o.kind == .raw
            case .video: return o.kind == .video
            }
        }
    }

    private func count(of f: Filter) -> Int {
        switch f {
        case .all: return mediaObjects.count
        case .notDownloaded: return mediaObjects.filter { !vm.isDownloaded($0) }.count
        case .downloaded: return mediaObjects.filter { vm.isDownloaded($0) }.count
        case .jpg: return mediaObjects.filter { $0.kind == .jpg }.count
        case .raw: return mediaObjects.filter { $0.kind == .raw }.count
        case .video: return mediaObjects.filter { $0.kind == .video }.count
        }
    }

    private var allSelectedInFilter: Bool {
        !filtered.isEmpty && filtered.allSatisfy { vm.selected.contains($0.handle) }
    }

    private var selectedObjects: [CameraObject] {
        mediaObjects.filter { vm.selected.contains($0.handle) }
    }

    private var selectedBytes: UInt64 {
        selectedObjects.reduce(UInt64(0)) { $0 + UInt64($1.size) }
    }

    private func sizeText(_ bytes: UInt64) -> String {
        let d = Double(bytes)
        if d < 1024 * 1024 { return String(format: "%.0f KB", d / 1024) }
        if d < 1024 * 1024 * 1024 { return String(format: "%.1f MB", d / 1024 / 1024) }
        return String(format: "%.2f GB", d / 1024 / 1024 / 1024)
    }

    // MARK: 视图

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            VStack(spacing: 0) {
                topSection
                if filtered.isEmpty {
                    emptyView
                } else {
                    grid
                }
            }
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .overlay(alignment: .top) { toastView }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: vm.toast)
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $previewCtx) { ctx in
            PreviewView(vm: vm, items: ctx.items, startIndex: ctx.startIndex, zoomNamespace: zoomNS)
                .navigationTransition(.zoom(sourceID: ctx.sourceID, in: zoomNS))
        }
    }

    // MARK: 顶部

    private var topSection: some View {
        VStack(spacing: 12) {
            HStack(alignment: .center) {
                Text("相机照片")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(ink)
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text(vm.isUSBMode ? "USB 已连接" : "Wi-Fi 已连接")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.13, green: 0.62, blue: 0.32))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(red: 0.90, green: 0.97, blue: 0.92), in: Capsule())
            }
            .padding(.horizontal, 18)

            deviceRow
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases) { f in
                        FilterChip(title: f.rawValue, count: count(of: f), selected: filter == f) {
                            withAnimation(.snappy(duration: 0.22)) { filter = f }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var deviceRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "camera.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(vm.device.model.isEmpty ? "相机" : vm.device.model)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(ink)
                Text(vm.connectionSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                vm.disconnect()
            } label: {
                Text("断开")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.05), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.04), radius: 10, y: 4)
    }

    // MARK: 网格

    private var grid: some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(filtered) { obj in
                    GridCell(obj: obj,
                             thumb: vm.thumbnails[obj.handle],
                             selected: vm.selected.contains(obj.handle),
                             downloaded: vm.isDownloaded(obj),
                             progress: vm.downloadingHandle == obj.handle ? vm.downloadProgress : nil,
                             onOpen: { openPreview(obj) },
                             onToggle: { vm.toggleSelection(obj.handle) })
                        .matchedTransitionSource(id: obj.handle, in: zoomNS)
                }
            }
            .padding(.horizontal, 6)

            if showLog {
                logPanel
                    .padding(.top, 14)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
    }

    private func openPreview(_ obj: CameraObject) {
        let list = filtered
        let idx = list.firstIndex(where: { $0.handle == obj.handle }) ?? 0
        previewCtx = PreviewContext(items: list, startIndex: idx, sourceID: obj.handle)
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(filter == .all ? "相机里还没有照片" : "这个分类里没有文件")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var logPanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(vm.logLines.suffix(10).reversed()), id: \.self) { line in
                Text(line)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: Color.black.opacity(0.04), radius: 8, y: 3)
    }

    // MARK: 顶部 toast

    @ViewBuilder
    private var toastView: some View {
        if let text = vm.toast {
            let ok = text.hasPrefix("已存相册")
            HStack(spacing: 8) {
                Image(systemName: ok ? "checkmark.circle.fill" : "info.circle.fill")
                    .foregroundStyle(ok ? Color.green : Color.orange)
                Text(text)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white, in: Capsule())
            .shadow(color: Color.black.opacity(0.16), radius: 14, y: 5)
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: 底部悬浮操作条（黑色胶囊）

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if vm.isDownloading {
                HStack(spacing: 10) {
                    ProgressView().tint(ink)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("正在下载 \(min(vm.downloadDone + 1, vm.downloadTotal))/\(vm.downloadTotal) · \(vm.currentDownloadName)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ink)
                            .lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.black.opacity(0.08))
                                Capsule()
                                    .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.80, blue: 0.10),
                                                                   Color(red: 1.0, green: 0.56, blue: 0.16)],
                                                         startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(8, geo.size.width * CGFloat(min(1, max(0, vm.downloadProgress)))))
                            }
                        }
                        .frame(height: 5)
                        .animation(.easeOut(duration: 0.2), value: vm.downloadProgress)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Color.black.opacity(0.08), radius: 12, y: 4)
                .padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(spacing: 10) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        vm.toggleSelectAll(filtered)
                    }
                } label: {
                    Image(systemName: allSelectedInFilter ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .buttonStyle(.plain)
                .disabled(filtered.isEmpty)
                .opacity(filtered.isEmpty ? 0.4 : 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text(vm.selected.isEmpty ? "未选择照片" : "已选 \(vm.selected.count) 张")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                    Text(vm.selected.isEmpty ? "点照片右上角圆圈勾选" : "共 \(sizeText(selectedBytes))")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                }

                Spacer(minLength: 6)

                Button {
                    vm.downloadSelected()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 13, weight: .bold))
                        Text("下载")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(ink)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(vm.selected.isEmpty || vm.isDownloading)
                .opacity(vm.selected.isEmpty || vm.isDownloading ? 0.4 : 1)
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .background(ink, in: Capsule())
            .shadow(color: Color.black.opacity(0.22), radius: 16, y: 6)
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 4)
        .animation(.easeInOut(duration: 0.22), value: vm.isDownloading)
    }
}

// MARK: - 筛选胶囊

struct FilterChip: View {
    let title: String
    let count: Int
    let selected: Bool
    let action: () -> Void

    private let ink = Color(red: 0.07, green: 0.08, blue: 0.10)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(selected ? 0.65 : 0.45)
            }
            .foregroundStyle(selected ? Color.white : ink.opacity(0.85))
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Capsule().fill(selected ? ink : Color.white))
            .overlay(Capsule().stroke(Color.black.opacity(selected ? 0 : 0.07), lineWidth: 0.8))
            .shadow(color: Color.black.opacity(selected ? 0.12 : 0.03), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 网格单元

struct GridCell: View {
    let obj: CameraObject
    let thumb: UIImage?
    let selected: Bool
    let downloaded: Bool
    let progress: Double?
    let onOpen: () -> Void
    let onToggle: () -> Void

    private let ink = Color(red: 0.07, green: 0.08, blue: 0.10)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) {
                Rectangle()
                    .fill(Color(red: 0.89, green: 0.90, blue: 0.92))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let t = thumb {
                            Image(uiImage: t)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ProgressView()
                        }
                    }
                    .overlay {
                        if let p = progress {
                            ZStack {
                                Color.black.opacity(0.45)
                                ZStack {
                                    Circle().stroke(Color.white.opacity(0.35), lineWidth: 3)
                                    Circle()
                                        .trim(from: 0, to: CGFloat(max(0.03, min(1, p))))
                                        .stroke(Color.yellow, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }
                                .frame(width: 34, height: 34)
                                .animation(.linear(duration: 0.2), value: p)
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .clipped()
                    .overlay(alignment: .topLeading) {
                        Text(obj.kindLabel)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.88), in: Capsule())
                            .padding(6)
                    }
                    .overlay(alignment: .bottomLeading) {
                        statusPill
                            .padding(6)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .fill(selected ? Color(red: 1.0, green: 0.84, blue: 0.0) : Color.white.opacity(0.94))
                    Circle()
                        .stroke(Color.black.opacity(selected ? 0 : 0.5), lineWidth: 1.6)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(ink)
                    }
                }
                .frame(width: 28, height: 28)
                .shadow(color: Color.black.opacity(0.2), radius: 2)
                .padding(9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .animation(.snappy(duration: 0.2), value: selected)
        .animation(.spring(response: 0.32, dampingFraction: 0.68), value: downloaded)
    }

    private var statusPill: some View {
        HStack(spacing: 3) {
            if downloaded {
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .heavy))
            }
            Text(downloaded ? "已下载" : "未下载")
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(downloaded ? Color(red: 0.16, green: 0.74, blue: 0.36) : Color.black.opacity(0.55), in: Capsule())
    }
}

// MARK: - 全屏预览（左右滑动切换 + 缩放）

struct PreviewContext: Identifiable {
    let id = UUID()
    let items: [CameraObject]
    let startIndex: Int
    let sourceID: UInt32
}

struct PreviewView: View {
    @ObservedObject var vm: CameraViewModel
    let items: [CameraObject]
    let zoomNamespace: Namespace.ID
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss

    private let ink = Color(red: 0.07, green: 0.08, blue: 0.10)
    private let bg = Color(red: 0.957, green: 0.961, blue: 0.973)
    private let greenInk = Color(red: 0.18, green: 0.66, blue: 0.34)

    init(vm: CameraViewModel, items: [CameraObject], startIndex: Int, zoomNamespace: Namespace.ID) {
        self._vm = ObservedObject(wrappedValue: vm)
        self.items = items
        self.zoomNamespace = zoomNamespace
        self._index = State(initialValue: max(0, min(startIndex, max(0, items.count - 1))))
    }

    private var current: CameraObject {
        items[min(max(index, 0), max(0, items.count - 1))]
    }

    private var isSelected: Bool { vm.selected.contains(current.handle) }
    private var largeLoaded: Bool { vm.previewImages[current.handle] != nil }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                TabView(selection: $index) {
                    ForEach(items.indices, id: \.self) { i in
                        ZoomablePage(image: vm.previewImages[items[i].handle] ?? vm.thumbnails[items[i].handle])
                            .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                if !largeLoaded {
                    Text("当前是小缩略图，正在加载高清预览…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                }

                bottomActions
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .onAppear { loadAround(index) }
        .onChange(of: index) { _, newValue in
            loadAround(newValue)
        }
    }

    /// 预取当前页和左右相邻页的大图，滑过去时基本已就位。
    private func loadAround(_ i: Int) {
        for k in [i, i - 1, i + 1] where k >= 0 && k < items.count {
            vm.loadPreview(for: items[k])
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(ink)
                    .frame(width: 36, height: 36)
                    .background(Color.white, in: Circle())
                    .shadow(color: Color.black.opacity(0.08), radius: 8, y: 3)
            }
            .buttonStyle(.plain)

            VStack(spacing: 1) {
                Text(current.filename)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                Text("\(index + 1) / \(items.count) · \(current.kindLabel) · \(current.sizeText)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)

            Button {
                vm.toggleSelection(current.handle)
            } label: {
                ZStack {
                    Circle()
                        .fill(isSelected ? Color(red: 1.0, green: 0.84, blue: 0.0) : Color.white)
                    Circle()
                        .stroke(Color.black.opacity(isSelected ? 0 : 0.25), lineWidth: 1.3)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(ink)
                    }
                }
                .frame(width: 32, height: 32)
                .shadow(color: Color.black.opacity(0.10), radius: 6, y: 2)
                .padding(6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .animation(.snappy(duration: 0.2), value: isSelected)
        }
    }

    private var bottomActions: some View {
        Group {
            if vm.isDownloaded(current) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("已下载")
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(greenInk)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color(red: 0.90, green: 0.97, blue: 0.92), in: Capsule())
            } else {
                Button {
                    vm.downloadSingle(current)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 14, weight: .bold))
                        Text(vm.isDownloading ? "下载中…" : "下载到相册")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(ink, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(vm.isDownloading)
                .opacity(vm.isDownloading ? 0.6 : 1)
            }
        }
    }
}

/// 单页可缩放图片：双指捏合 / 双击放大。
struct ZoomablePage: View {
    let image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1

    var body: some View {
        ZStack {
            Color.clear
            if let img = image {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(baseScale * value, 1), 6)
                            }
                            .onEnded { _ in
                                baseScale = scale
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if scale > 1 {
                                scale = 1
                                baseScale = 1
                            } else {
                                scale = 2.2
                                baseScale = 2.2
                            }
                        }
                    }
            } else {
                ProgressView()
            }
        }
    }
}
