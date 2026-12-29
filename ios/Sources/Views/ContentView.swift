import SwiftUI

struct ContentView: View {
    @StateObject private var vm = CameraViewModel()

    var body: some View {
        NavigationStack {
            Group {
                if vm.phase == .connected {
                    LibraryView(vm: vm)
                } else {
                    ConnectView(vm: vm)
                }
            }
            .navigationTitle("尼康 Z30 传图")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .tint(.yellow)
    }
}

struct ConnectView: View {
    @ObservedObject var vm: CameraViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("用 Wi-Fi 连相机")
                    .font(.title2).bold()

                VStack(alignment: .leading, spacing: 10) {
                    StepRow(n: 1, text: "在 Z30 上打开：网络菜单 → 连接至智能设备 → Wi-Fi 连接 → 建立 Wi-Fi 连接，停在显示 SSID 和密码的页面。")
                    StepRow(n: 2, text: "在 iPhone 的「设置 → 无线局域网」里连上相机热点（名字形如 NIKON_Z30_xxxx），密码用相机屏幕上的。")
                    StepRow(n: 3, text: "回到这里点下面的按钮。浏览和下载期间保持在这个 App，别切走。")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

                if case .failed(let msg) = vm.phase {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("连接失败")
                            .font(.headline)
                            .foregroundStyle(.red)
                        Text(msg)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("排查清单：\n· Wi-Fi：相机是否还停在「建立 Wi-Fi 连接」页面？（客户端一断开相机就会退出该页并关热点，需重新进入）手机是否真的连的是相机热点？SnapBridge 是否还占着会话？\n· USB：Z30 的 USB 是否设为 MTP/PTP？是否用了能传数据的 C 口线？手机解锁并点了「允许访问有线配件」吗？\n· 第一次连接若弹出「本地网络」/外接设备权限，请点「允许」后重试。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                }

                Button {
                    vm.connect()
                } label: {
                    HStack(spacing: 8) {
                        if vm.phase == .connecting {
                            ProgressView().tint(.black)
                        }
                        Text(vm.phase == .connecting ? "正在连接…" : "连接相机（192.168.1.1）")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color(red: 1.0, green: 0.85, blue: 0.0), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.black)
                }
                .disabled(vm.phase == .connecting)

                if !vm.statusLine.isEmpty {
                    Text(vm.statusLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Text("或者用 USB 线直连（更快）")
                    .font(.title3).bold()
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 10) {
                    StepRow(n: 1, text: "Z30：设置菜单 → USB → 选 MTP/PTP（别选 iPhone，那个会关掉相机的 Wi-Fi）。")
                    StepRow(n: 2, text: "用支持数据传输的 USB-C 线把 Z30 直接连到 iPhone 16。")
                    StepRow(n: 3, text: "回到这里点下面的按钮；手机提示「允许访问有线配件」时点允许。")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

                Button {
                    vm.connectUSB()
                } label: {
                    Text(vm.phase == .connecting ? "正在等待…" : "USB 连接相机")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
                .disabled(vm.phase == .connecting)
            }
            .padding(20)
        }
    }
}

struct StepRow: View {
    let n: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n).")
                .fontWeight(.bold)
                .foregroundStyle(.yellow)
            Text(text)
                .font(.subheadline)
        }
    }
}

#Preview {
    ContentView()
}
