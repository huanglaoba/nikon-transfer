import SwiftUI
import UIKit

/// 文件列表页：3 列大缩略图网格（像相册）+ 顶部 JPG / RAW / 视频 分类 + 点开大图预览。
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
    @State private var previewItem: CameraObject?
    @State private var showLog = false

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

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
            filterBar
            if filtered.isEmpty {
                emptyView
            } else {
                grid
            }
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("断开") { vm.disconnect() }
            }
        }
        .fullScreenCover(item: $previewItem) { obj in
            PreviewView(vm: vm, obj: obj)
        }
    }

    // MARK: 顶部分类

    private var filterBar: some View {
        VStack(spacing: 6) {
            Picker("分类", selection: $filter) {
                ForEach(Filter.allCases) { f in
                    Text("\(f.rawValue) \(count(of: f))").tag(f)
                }
            }
            .pickerStyle(.segmented)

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
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    // MARK: 网格

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(filtered) { obj in
                    GridCell(obj: obj,
                             thumb: vm.thumbnails[obj.handle],
                             selected: vm.selected.contains(obj.handle),
                             onOpen: { previewItem = obj },
                             onToggle: { vm.toggleSelection(obj.handle) })
                }
            }
            .padding(.horizontal, 2)

            if showLog {
                logPanel
                    .padding(.top, 14)
                    .padding(.horizontal, 12)
            }
        }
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
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: 底栏

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if vm.isDownloading {
                ProgressView(value: vm.downloadProgress)
                    .tint(.yellow)
                Text("正在下载 \(min(vm.downloadDone + 1, vm.downloadTotal))/\(vm.downloadTotal)（当前文件 \(Int(vm.downloadProgress * 100))%）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(allSelectedInFilter ? "取消全选" : "全选") {
                    vm.toggleSelectAll(filtered)
                }
                .buttonStyle(.bordered)
                .disabled(vm.isDownloading || filtered.isEmpty)

                Spacer()

                Button {
                    vm.downloadSelected()
                } label: {
                    Text("下载所选（\(vm.selected.count)）")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(.yellow)
                .foregroundStyle(.black)
                .disabled(vm.selected.isEmpty || vm.isDownloading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

// MARK: - 网格单元

struct GridCell: View {
    let obj: CameraObject
    let thumb: UIImage?
    let selected: Bool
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
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(alignment: .bottomLeading) {
                        Text(obj.kindLabel)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(5)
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

// MARK: - 大图预览

struct PreviewView: View {
    @ObservedObject var vm: CameraViewModel
    let obj: CameraObject
    @Environment(\.dismiss) private var dismiss

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1

    private var image: UIImage? {
        vm.previewImages[obj.handle] ?? vm.thumbnails[obj.handle]
    }

    private var isSelected: Bool { vm.selected.contains(obj.handle) }
    private var largeLoaded: Bool { vm.previewImages[obj.handle] != nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 18)
                    .padding(.top, 8)

                ZStack {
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                if !largeLoaded && !vm.isUSBMode {
                    Text("当前是小缩略图，正在向相机加载大图（约 1600×1200）…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)
                }

                HStack(spacing: 12) {
                    Button {
                        vm.toggleSelection(obj.handle)
                    } label: {
                        Label(isSelected ? "已选择" : "选择此张",
                              systemImage: isSelected ? "checkmark.circle.fill" : "plus.circle")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(.yellow)

                    Button {
                        vm.downloadSingle(obj)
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
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }
        }
        .onAppear {
            vm.loadPreview(for: obj)
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.12), in: Circle())
            }

            Spacer()

            VStack(spacing: 2) {
                Text(obj.filename)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(obj.kindLabel) · \(obj.sizeText) · \(obj.displayDate)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Color.clear.frame(width: 34, height: 34)
        }
    }
}
