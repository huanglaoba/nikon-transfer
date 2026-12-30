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
            .navigationTitle("尼康传图")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .tint(.yellow)
        .onAppear {
            if let step = DemoSupport.step {
                vm.setupDemo(step: step)
            }
        }
    }
}

// MARK: - 连接页（深色 + 玻璃卡片，参考同类传输 App 的排版）

struct ConnectView: View {
    @ObservedObject var vm: CameraViewModel
    @State private var connectingVia: String?

    private let amber = Color(red: 1.0, green: 0.72, blue: 0.32)
    private let sky = Color(red: 0.38, green: 0.76, blue: 0.98)

    var body: some View {
        ZStack {
            Color(red: 0.055, green: 0.058, blue: 0.066).ignoresSafeArea()

            GeometryReader { geo in
                ZStack {
                    RadialGradient(colors: [amber.opacity(0.16), .clear],
                                   center: .topLeading, startRadius: 8, endRadius: geo.size.width * 1.05)
                    RadialGradient(colors: [sky.opacity(0.15), .clear],
                                   center: .topTrailing, startRadius: 8, endRadius: geo.size.width * 1.05)
                }
            }
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    header
                        .padding(.horizontal, 22)
                        .padding(.top, 6)

                    HStack(alignment: .top, spacing: 12) {
                        usbCard
                        wifiCard
                    }
                    .padding(.horizontal, 18)

                    if case .failed(let msg) = vm.phase {
                        errorCard(msg)
                            .padding(.horizontal, 18)
                    }

                    if !vm.statusLine.isEmpty {
                        HStack(spacing: 8) {
                            if vm.phase == .connecting {
                                ProgressView().tint(.white.opacity(0.6)).scaleEffect(0.8)
                            }
                            Text(vm.statusLine)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Spacer(minLength: 20)

                    footnotePill
                        .padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: vm.phase) { _, newPhase in
            if newPhase != .connecting { connectingVia = nil }
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(alignment: .center) {
            Text("Z30")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 11)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.6))

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("尼康传图")
                    .font(.headline)
                Text("Z 30 → iPhone · 本地直传")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 两张卡片

    private var usbCard: some View {
        Button {
            startUSB()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    iconTile(symbol: "cable.connector", color: amber)
                    Text("USB")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 14)

                VStack(alignment: .leading, spacing: 10) {
                    stepRow(1, "相机 USB 设置选 MTP/PTP", tint: amber)
                    stepRow(2, "相机电源开启", tint: amber)
                    stepRow(3, "用 USB-C 数据线连接相机与手机", tint: amber)
                }

                if connectingVia == "usb" {
                    HStack(spacing: 8) {
                        ProgressView().tint(amber).scaleEffect(0.8)
                        Text("正在连接…").font(.caption).foregroundStyle(amber)
                    }
                    .padding(.top, 14)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(accent: amber, active: connectingVia == "usb")
        }
        .buttonStyle(.plain)
        .disabled(vm.phase == .connecting)
        .opacity(vm.phase == .connecting && connectingVia != "usb" ? 0.55 : 1)
    }

    private var wifiCard: some View {
        Button {
            startWiFi()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    iconTile(symbol: "wifi", color: sky)
                    Text("Wi-Fi")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 10)

                HStack(spacing: 6) {
                    Text("AP 热点")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(sky)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(sky.opacity(0.16)))
                    Text("相机发热点，手机连它")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 12)

                VStack(alignment: .leading, spacing: 10) {
                    stepRow(1, "相机开「网络 → 连接至智能设备 → Wi-Fi 连接 → 建立 Wi-Fi 连接」", tint: sky)
                    stepRow(2, "手机设置里连上相机热点 NIKON_Z30_xxxx", tint: sky)
                    stepRow(3, "回到这里点这张卡片（浏览时留在 App 内）", tint: sky)
                }

                if connectingVia == "wifi" {
                    HStack(spacing: 8) {
                        ProgressView().tint(sky).scaleEffect(0.8)
                        Text("正在连接…").font(.caption).foregroundStyle(sky)
                    }
                    .padding(.top, 14)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(accent: sky, active: connectingVia == "wifi")
        }
        .buttonStyle(.plain)
        .disabled(vm.phase == .connecting)
        .opacity(vm.phase == .connecting && connectingVia != "wifi" ? 0.55 : 1)
    }

    // MARK: 小组件

    private func iconTile(symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 44, height: 44)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [color.opacity(0.34), color.opacity(0.10)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            )
    }

    private func stepRow(_ n: Int, _ text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(Circle().fill(tint.opacity(0.22)))
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(Color.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
    }

    private var footnotePill: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(sky)
            Text("纯本地直传 · 照片不经过任何服务器")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.5))
    }

    private func errorCard(_ msg: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("连接失败").font(.subheadline.weight(.semibold))
            }
            Text(msg)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("Wi-Fi：相机是否还停在「建立 Wi-Fi 连接」页面？手机连的是相机热点吗？SnapBridge 是否占着会话？\nUSB：Z30 的 USB 是否设为 MTP/PTP？线是否支持数据？手机是否点了「允许访问有线配件」？")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.red.opacity(0.25), lineWidth: 0.6))
    }

    // MARK: 动作

    private func startUSB() {
        if vm.phase == .connecting { return }
        connectingVia = "usb"
        vm.connectUSB()
    }

    private func startWiFi() {
        if vm.phase == .connecting { return }
        connectingVia = "wifi"
        vm.connect()
    }
}

// MARK: - 玻璃卡片样式

extension View {
    func glassCard(accent: Color, active: Bool = false) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(LinearGradient(colors: [accent.opacity(active ? 0.8 : 0.45), Color.white.opacity(0.07)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: accent.opacity(active ? 0.35 : 0.18), radius: 18, x: 0, y: 0)
    }
}

#Preview {
    ContentView()
}
