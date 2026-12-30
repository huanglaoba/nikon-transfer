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
        .preferredColorScheme(.light)
        .tint(.black)
        .onAppear {
            if let step = DemoSupport.step {
                vm.setupDemo(step: step)
            }
        }
    }
}

// MARK: - 连接页（浅色 + 白色圆角卡片，两张卡片等高）

struct ConnectView: View {
    @ObservedObject var vm: CameraViewModel
    @State private var connectingVia: String?

    private let bg = Color(red: 0.957, green: 0.961, blue: 0.973)
    private let amber = Color(red: 0.96, green: 0.62, blue: 0.10)
    private let sky = Color(red: 0.20, green: 0.55, blue: 0.95)
    private let ink = Color(red: 0.07, green: 0.08, blue: 0.10)

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(amber.opacity(0.14))
                        .frame(width: geo.size.width * 0.9)
                        .blur(radius: 70)
                        .offset(x: -geo.size.width * 0.35, y: -geo.size.height * 0.36)
                    Circle()
                        .fill(sky.opacity(0.13))
                        .frame(width: geo.size.width * 0.9)
                        .blur(radius: 70)
                        .offset(x: geo.size.width * 0.38, y: -geo.size.height * 0.30)
                }
            }
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    header
                        .padding(.horizontal, 22)
                        .padding(.top, 18)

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
                                ProgressView().scaleEffect(0.8)
                            }
                            Text(vm.statusLine)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Spacer(minLength: 16)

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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Z30")
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text("尼康传图")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(ink)
                Spacer()
            }

            Text("相机里的照片，一目了然")
                .font(.system(size: 30, weight: .heavy))
                .foregroundStyle(ink)

            Text("选好连接方式，挑照片传到手机相册")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Capsule()
                .fill(amber)
                .frame(width: 36, height: 4)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 两张等高卡片

    private var usbCard: some View {
        Button {
            startUSB()
        } label: {
            cardBody(title: "USB",
                     symbol: "cable.connector",
                     color: amber,
                     steps: ["USB 设为 MTP/PTP", "数据线连手机", "点此卡片连接"],
                     via: "usb")
        }
        .buttonStyle(.plain)
        .disabled(vm.phase == .connecting)
        .opacity(vm.phase == .connecting && connectingVia != "usb" ? 0.5 : 1)
    }

    private var wifiCard: some View {
        Button {
            startWiFi()
        } label: {
            cardBody(title: "Wi-Fi",
                     symbol: "wifi",
                     color: sky,
                     steps: ["相机开 Wi-Fi 连接", "手机连相机热点", "点此卡片连接"],
                     via: "wifi")
        }
        .buttonStyle(.plain)
        .disabled(vm.phase == .connecting)
        .opacity(vm.phase == .connecting && connectingVia != "wifi" ? 0.5 : 1)
    }

    private func cardBody(title: String, symbol: String, color: Color, steps: [String], via: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 40, height: 40)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(ink)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(steps.enumerated()), id: \.offset) { idx, text in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(idx + 1)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(color)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(color.opacity(0.15)))
                        Text(text)
                            .font(.system(size: 13))
                            .foregroundStyle(ink.opacity(0.82))
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                }
            }

            Spacer(minLength: 0)

            if connectingVia == via {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.75)
                    Text("正在连接…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(color)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 188, maxHeight: 188, alignment: .topLeading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(color.opacity(connectingVia == via ? 0.7 : 0.0), lineWidth: 1.5)
        )
        .shadow(color: Color.black.opacity(0.06), radius: 16, x: 0, y: 8)
    }

    // MARK: 小组件

    private var footnotePill: some View {
        HStack(spacing: 7) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.green)
            Text("纯本地直传 · 照片不经过服务器")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color.white, in: Capsule())
        .shadow(color: Color.black.opacity(0.05), radius: 8, y: 3)
    }

    private func errorCard(_ msg: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("连接失败").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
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
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.red.opacity(0.18), lineWidth: 0.8))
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

#Preview {
    ContentView()
}
