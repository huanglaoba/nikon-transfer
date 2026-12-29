import SwiftUI
import UIKit

struct LibraryView: View {
    @ObservedObject var vm: CameraViewModel

    private var mediaCount: Int {
        vm.objects.filter { $0.isMedia }.count
    }

    var body: some View {
        List {
            Section {
                ForEach(vm.objects) { obj in
                    if obj.isFolder {
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.yellow)
                            Text(obj.filename)
                                .font(.subheadline)
                            Spacer()
                            Text(obj.displayDate)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ObjectRow(obj: obj,
                                  thumb: vm.thumbnails[obj.handle],
                                  selected: vm.selected.contains(obj.handle)) {
                            vm.toggleSelection(obj.handle)
                        }
                    }
                }
            } header: {
                Text("\(vm.device.model) · \(mediaCount) 个文件")
            } footer: {
                Text(vm.statusLine)
                    .font(.caption)
            }

            if !vm.logLines.isEmpty {
                Section("日志") {
                    ForEach(Array(vm.logLines.suffix(8).reversed()), id: \.self) { line in
                        Text(line)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("断开") {
                    vm.disconnect()
                }
            }
        }
    }

    private var allSelected: Bool {
        let media = vm.objects.filter { $0.isMedia }
        return !media.isEmpty && vm.selected.count == media.count
    }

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
                Button(allSelected ? "取消全选" : "全选") {
                    vm.toggleSelectAll()
                }
                .buttonStyle(.bordered)
                .disabled(vm.isDownloading || mediaCount == 0)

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

struct ObjectRow: View {
    let obj: CameraObject
    let thumb: UIImage?
    let selected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(0.08))
                    if let t = thumb {
                        Image(uiImage: t)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 72, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 3) {
                    Text(obj.filename)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Text("\(obj.kindLabel) · \(obj.sizeText) · \(obj.displayDate)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.yellow : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
