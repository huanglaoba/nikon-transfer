import SwiftUI
import UIKit

/// 文件列表页：玻璃胶囊分类栏 + 3 列大缩略图网格 + 下载进度动画 + 全屏左右滑动看大图。
struct LibraryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case jpg = "JPG"
        case raw = "RAW"
        case video = "视频"
        var id: String { rawValue }
    }

    @ObservedObject var vm: CameraViewModel
    @State private var filter: Filter = .all
    @State private var previewCtx: PreviewContext?
    @State private var showLog = false

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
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
                _previewCtx = State(initialValue: PreviewContext(items: items, startIndex: 1))
            }
        }
    }

    private var mediaObjects: [CameraObject] { vm.objects.filter { $0.isMedia } }

    private var filtered: [CameraObject] {
        mediaObjects.filter { o in
            switch filter {
            case .all: return true
            case .jpg: return o.kind == .jpg
            case .raw: return o.kind == .raw
            case .video: return o.kind == .video
            }
        }
    }

    private func count(of f: Filter) -> Int {
        switch f {
        case .all: return mediaObjects.count
        case .jpg: return mediaObjects.filter { $0.kind == .jpg }.count
        case .raw: return mediaObjects.filter { $0.kind == .raw }.count
        case .video: return mediaObjects.filter { $0.kind == .video }.count
        }
    }

    private var allSelectedInFilter: Bool {
        !filtered.isEmpty && filtered.allSatisfy { vm.selected.contains($0.handle) }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if filtered.isEmpty {
                emptyView
            } else {
                grid
            }
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .overlay(alignment: .top) { toastView }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: vm.toast)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("断开") { vm.disconnect() }
            }
        }
        .fullScreenCover(item: $previewCtx) { ctx in
            PreviewView(vm: vm, items: ctx.items, startIndex: ctx.startIndex)
        }
    }

    // MARK: 顶部分类 + 状态

    private var topBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases) { f in
                        FilterChip(title: f.rawValue, count: count(of: f), selected: filter == f) {
                            withAnimation(.easeInOut(duration: 0.15)) { filter = f }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 6) {
                Text(vm.statusLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if !vm.logLines.isEmpty {
                    Button {
                        showLog.toggle()
                    } label: {
                        Text(showLog ? "收起日志" : "日志")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    // MARK: 网格

    private var grid: some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(filtered) { obj in
                    GridCell(obj: obj,
                             thumb: vm.thumbnails[obj.handle],
                             selected: vm.selected.contains(obj.handle),
                             downloaded: vm.downloadedHandles.contains(obj.handle),
                             progress: vm.downloadingHandle == obj.handle ? vm.downloadProgress : nil,
                             onOpen: { openPreview(obj) },
                             onToggle: { vm.toggleSelection(obj.handle) })
                }
            }
            .padding(.horizontal, 2)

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
        previewCtx = PreviewContext(items: list, startIndex: idx)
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
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: 底部悬浮操作栏

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if vm.isDownloading {
                HStack(spacing: 10) {
                    ProgressView().tint(.yellow)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("正在下载 \(min(vm.downloadDone + 1, vm.downloadTotal))/\(vm.downloadTotal) · \(vm.currentDownloadName)")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.12))
                                Capsule()
                                    .fill(LinearGradient(colors: [Color.yellow, Color(red: 1.0, green: 0.58, blue: 0.20)],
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
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                .padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(spacing: 10) {
                Button {
                    vm.toggleSelectAll(filtered)
                } label: {
                    Text(allSelectedInFilter ? "取消全选" : "全选")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .disabled(vm.isDownloading || filtered.isEmpty)
                .opacity(vm.isDownloading || filtered.isEmpty ? 0.5 : 1)

                Spacer()

                Button {
                    vm.downloadSelected()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.to.line")
                        Text("下载所选（\(vm.selected.count)）")
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color(red: 1.0, green: 0.85, blue: 0.0), in: Capsule())
                    .shadow(color: Color.yellow.opacity(0.35), radius: 12, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(vm.selected.isEmpty || vm.isDownloading)
                .opacity(vm.selected.isEmpty || vm.isDownloading ? 0.45 : 1)
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 6)
        .animation(.easeInOut(duration: 0.22), value: vm.isDownloading)
    }
}

// MARK: - 分类胶囊

struct FilterChip: View {
    let title: String
    let count: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.footnote.weight(selected ? .bold : .medium))
                Text("\(count)")
                    .font(.caption2.weight(.semibold))
                    .opacity(selected ? 0.7 : 0.55)
            }
            .foregroundStyle(selected ? Color.black : Color.white.opacity(0.82))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(selected ? Color(red: 1.0, green: 0.85, blue: 0.0) : Color.white.opacity(0.08)))
            .overlay(Capsule().stroke(Color.white.opacity(selected ? 0 : 0.08), lineWidth: 0.5))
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

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) {
                Rectangle()
                    .fill(Color.white.opacity(0.07))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let t = thumb {
                            Image(uiImage: t)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ProgressView().tint(.secondary)
                        }
                    }
                    .overlay {
                        if let p = progress {
                            ZStack {
                                Color.black.opacity(0.55)
                                ZStack {
                                    Circle().stroke(Color.white.opacity(0.25), lineWidth: 3)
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
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Text(obj.kindLabel)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(5)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if downloaded {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.green, Color.black.opacity(0.75))
                                .padding(5)
                        }
                    }
            }
            .buttonStyle(.plain)

            Button(action: onToggle) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(selected ? Color.yellow : Color.white)
                    .shadow(color: .black.opacity(0.7), radius: 2)
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 全屏预览（左右滑动切换 + 缩放）

struct PreviewContext: Identifiable {
    let id = UUID()
    let items: [CameraObject]
    let startIndex: Int
}

struct PreviewView: View {
    @ObservedObject var vm: CameraViewModel
    let items: [CameraObject]
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss

    init(vm: CameraViewModel, items: [CameraObject], startIndex: Int) {
        self.vm = vm
        self.items = items
        self._index = State(initialValue: max(0, min(startIndex, max(0, items.count - 1))))
    }

    private var current: CameraObject {
        items[min(max(index, 0), max(0, items.count - 1))]
    }

    private var isSelected: Bool { vm.selected.contains(current.handle) }
    private var largeLoaded: Bool { vm.previewImages[current.handle] != nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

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

                if !largeLoaded && !vm.isUSBMode {
                    Text("当前是小缩略图，正在向相机加载大图（约 1600×1200）…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                }

                HStack(spacing: 12) {
                    Button {
                        vm.toggleSelection(current.handle)
                    } label: {
                        Label(isSelected ? "已选择" : "选择此张",
                              systemImage: isSelected ? "checkmark.circle.fill" : "plus.circle")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(.yellow)

                    Button {
                        vm.downloadSingle(current)
                    } label: {
                        Label("下载这张", systemImage: "arrow.down.circle")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.yellow)
                    .foregroundStyle(.black)
                    .disabled(vm.isDownloading)
                }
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
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.12), in: Circle())
            }

            VStack(spacing: 2) {
                Text(current.filename)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(index + 1) / \(items.count) · \(current.kindLabel) · \(current.sizeText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)

            Color.clear.frame(width: 34, height: 34)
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
            Color.black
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
                ProgressView().tint(.yellow)
            }
        }
    }
}
