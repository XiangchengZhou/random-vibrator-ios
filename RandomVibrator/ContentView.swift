import SwiftUI

struct ContentView: View {
    @State private var haptics = HapticController()
    @State private var isVibrating = false
    @AppStorage("backgroundVibrationEnabled") private var backgroundVibrationEnabled = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 32) {
            if isVibrating {
                Text("滑动过半以停止")
                    .font(.headline)

                StopSlider {
                    stop()
                }
            } else {
                Button("开始") {
                    start()
                }
                .font(.title)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    backgroundVibrationEnabled.toggle()
                } label: {
                    Text(backgroundVibrationEnabled ? "退出后台：仍然震动" : "退出后台：不震动")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)

                if !haptics.isSupported {
                    Text("当前设备不支持触感反馈")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .onAppear {
            haptics.setBackgroundVibrationEnabled(backgroundVibrationEnabled)
        }
        .onChange(of: backgroundVibrationEnabled) { value in
            haptics.setBackgroundVibrationEnabled(value)
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .background && !backgroundVibrationEnabled {
                stop()
            }
        }
        .onDisappear {
            haptics.stop()
        }
    }

    private func start() {
        haptics.setBackgroundVibrationEnabled(backgroundVibrationEnabled)
        if haptics.start() {
            isVibrating = true
        }
    }

    private func stop() {
        guard isVibrating else { return }
        isVibrating = false
        haptics.stop()
    }
}

/// 拖动至少一半距离才停止，避免震动过程中误触。
private struct StopSlider: View {
    let onStop: () -> Void
    @State private var offset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let travel = max(0, geo.size.width - 44)
            let clamped = min(max(offset, 0), travel)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.18))
                    .frame(height: 44)

                Capsule()
                    .fill(Color.accentColor.opacity(0.75))
                    .frame(width: 44 + clamped, height: 44)

                Circle()
                    .fill(Color.white)
                    .frame(width: 40, height: 40)
                    .shadow(radius: 2)
                    .offset(x: 2 + clamped)
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                offset = value.translation.width
                            }
                            .onEnded { value in
                                if value.translation.width >= travel / 2 {
                                    onStop()
                                } else {
                                    withAnimation {
                                        offset = 0
                                    }
                                }
                            }
                    )
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 40)
    }
}
