import Foundation
import CoreHaptics

/// 负责产生随机震动：时长随机、间隔随机、力度随机且单次震动中力度持续变化。
/// iPhone 上的"震动"由 Taptic Engine 的触感反馈实现，Core Haptics 是唯一能控制力度的系统 API。
final class HapticController {

    private var engine: CHHapticEngine?
    private var player: CHHapticPatternPlayer?
    /// 每次启动生成一次令牌，停止后旧计划无法再继续播放。
    private var runToken: UUID?

    /// 一个周期内含多少次震动；播完自动用新的随机参数重建下一个周期。
    private let burstCount = 24

    var isSupported: Bool {
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    init() {
        guard isSupported else { return }

        let newEngine: CHHapticEngine
        do {
            newEngine = try CHHapticEngine()
        } catch {
            return
        }

        // 系统中断导致引擎停止时不做自动恢复，避免用户已停止后又震动。
        newEngine.stoppedHandler = { _ in }

        // 被其它系统声音打断后，如果用户仍在震动中则恢复引擎。
        newEngine.resetHandler = { [weak self] in
            guard let self, self.runToken != nil else { return }
            try? self.engine?.start()
        }

        self.engine = newEngine
    }

    /// 开始震动。返回 false 表示设备不支持或引擎启动失败。
    func start() -> Bool {
        guard isSupported, let engine else { return false }
        stop()

        let token = UUID()
        runToken = token
        do {
            try engine.start()
            try playNextCycle(token: token)
            return true
        } catch {
            runToken = nil
            return false
        }
    }

    /// 立即停止一切震动。
    func stop() {
        runToken = nil
        try? player?.stop(atTime: CHHapticTimeImmediate)
        player = nil
        try? engine?.stop()
    }

    private func playNextCycle(token: UUID) throws {
        guard runToken == token else { return }

        let (pattern, totalDuration) = try makePattern()
        let nextPlayer = try engine?.makePlayer(with: pattern)
        player = nextPlayer
        try nextPlayer?.start(atTime: 0)

        // 本周期结束后，用全新随机参数重建下一周期；令牌变化时自动作废。
        DispatchQueue.main.asyncAfter(deadline: .now() + totalDuration) { [weak self] in
            guard let self, self.runToken == token else { return }
            do {
                try self.playNextCycle(token: token)
            } catch {
                self.runToken = nil
            }
        }
    }

    /// 生成一个包含多次震动的模式：
    /// - 每次震动时长 0.1~10 秒随机
    /// - 两次震动间隔 0.1~3 秒随机
    /// - 每次震动的基准力度随机，并通过参数曲线在震动过程中持续随机变化
    private func makePattern() throws -> (CHHapticPattern, TimeInterval) {
        var events: [CHHapticEvent] = []
        var curves: [CHHapticParameterCurve] = []
        var cursor: TimeInterval = 0

        for _ in 0..<burstCount {
            let duration = Double.random(in: 0.1...10.0)
            let baseIntensity = Float.random(in: 0.3...1.0)
            let sharpness = Float.random(in: 0.0...1.0)

            let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: baseIntensity)
            let sharp = CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
            events.append(
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [intensity, sharp],
                    relativeTime: cursor,
                    duration: duration
                )
            )

            var points: [CHHapticParameterCurve.ControlPoint] = []
            var t: TimeInterval = 0
            while t < duration {
                let value = Float.random(in: 0.15...1.0)
                points.append(CHHapticParameterCurve.ControlPoint(relativeTime: t, value: value))
                t += Double.random(in: 0.15...0.5)
            }
            points.append(
                CHHapticParameterCurve.ControlPoint(
                    relativeTime: duration,
                    value: Float.random(in: 0.15...1.0)
                )
            )
            curves.append(
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: points,
                    relativeTime: cursor
                )
            )

            cursor += duration
            cursor += Double.random(in: 0.1...3.0)
        }

        let pattern = try CHHapticPattern(events: events, parameterCurves: curves)
        return (pattern, cursor)
    }
}
