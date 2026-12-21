import Foundation
import AVFoundation
import CoreHaptics

/// 负责产生随机震动：
/// - 连续震动：时长 0.1~10 秒随机，间隔 0.1~3 秒随机，力度随机且过程中连续变化
/// - 叠加的短促强震动：约 0.1 秒、最大力度，2~5 个连成“哒哒哒”，簇间隔 0.1~3 秒随机
final class HapticController {

    private var engine: CHHapticEngine?
    private var player: (any CHHapticPatternPlayer)?
    private var currentPattern: CHHapticPattern?
    private var runToken: UUID?

    /// 一个长周期包含多少次连续震动；播完自动用新随机参数重建周期。
    private let burstCount = 24

    /// 后台保活用的无声音频播放器。
    private var silencePlayer: AVAudioPlayer?
    private var backgroundVibrationEnabled = true

    var isSupported: Bool {
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    init() {
        guard isSupported else { return }

        let session = AVAudioSession.sharedInstance()
        let newEngine: CHHapticEngine
        do {
            newEngine = try CHHapticEngine(audioSession: session)
        } catch {
            return
        }

        newEngine.playsHapticsOnly = true

        // 外部原因（系统中断、切后台等）导致引擎停止时，仅在用户仍要求震动时恢复。
        newEngine.stoppedHandler = { [weak self] _ in
            guard let self, self.runToken != nil else { return }
            try? self.engine?.start()
            self.restartCurrentPattern()
        }

        newEngine.resetHandler = { [weak self] in
            guard let self, self.runToken != nil else { return }
            try? self.engine?.start()
            self.restartCurrentPattern()
        }

        self.engine = newEngine
    }

    /// 切换“退出后台是否仍然震动”。
    func setBackgroundVibrationEnabled(_ enabled: Bool) {
        backgroundVibrationEnabled = enabled
        if !enabled {
            stopSilentAudio()
            return
        }
        guard runToken != nil else { return }
        startSilentAudio()
    }

    /// 开始震动。返回 false 表示设备不支持或引擎启动失败。
    func start() -> Bool {
        guard isSupported, let engine else { return false }
        stop()

        if backgroundVibrationEnabled {
            startSilentAudio()
        }

        let token = UUID()
        runToken = token
        do {
            try engine.start()
            try playNextCycle(token: token)
            return true
        } catch {
            runToken = nil
            stopSilentAudio()
            return false
        }
    }

    /// 立即停止一切震动。
    func stop() {
        runToken = nil
        currentPattern = nil
        try? player?.stop(atTime: CHHapticTimeImmediate)
        player = nil
        try? engine?.stop()
        stopSilentAudio()
    }

    private func playNextCycle(token: UUID) throws {
        guard runToken == token else { return }

        let (pattern, totalDuration) = try makePattern()
        currentPattern = pattern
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
                self.stopSilentAudio()
            }
        }
    }

    private func restartCurrentPattern() {
        guard let pattern = currentPattern, let engine else { return }
        let nextPlayer = try? engine.makePlayer(with: pattern)
        player = nextPlayer
        try? nextPlayer?.start(atTime: 0)
    }

    /// 生成一个包含多次连续震动和短促强震动的模式。
    private func makePattern() throws -> (CHHapticPattern, TimeInterval) {
        var events: [CHHapticEvent] = []
        var curves: [CHHapticParameterCurve] = []
        var cursor: TimeInterval = 0
        var lastTapTime: TimeInterval = 0

        for _ in 0..<burstCount {
            let duration = Double.random(in: 0.1...10.0)
            let baseIntensity = Float.random(in: 0.3...1.0)
            let sharpness = Float.random(in: 0.0...1.0)

            events.append(
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: baseIntensity),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                    ],
                    relativeTime: cursor,
                    duration: duration
                )
            )

            var points: [CHHapticParameterCurve.ControlPoint] = []
            var t: TimeInterval = 0
            while t < duration {
                points.append(
                    CHHapticParameterCurve.ControlPoint(
                        relativeTime: t,
                        value: Float.random(in: 0.15...1.0)
                    )
                )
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

            // 约 0.1 秒、最大力度的单点“嗒”，连续 2~5 个，间隔 0.1~3 秒随机。
            let tapCount = Int.random(in: 2...5)
            var tapTime = cursor + Double.random(in: 0.1...3.0)
            for _ in 0..<tapCount {
                events.append(
                    CHHapticEvent(
                        eventType: .hapticTransient,
                        parameters: [
                            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                            CHHapticEventParameter(parameterID: .hapticSharpness, value: 1.0)
                        ],
                        relativeTime: tapTime
                    )
                )
                lastTapTime = max(lastTapTime, tapTime)
                tapTime += Double.random(in: 0.1...3.0)
            }

            cursor += duration
            cursor += Double.random(in: 0.1...3.0)
        }

        // 让总时长覆盖最后一组短震动，避免下一周期提前打断。
        let total = max(cursor, lastTapTime)
        let pattern = try CHHapticPattern(events: events, parameterCurves: curves)
        return (pattern, total + 0.2)
    }

    private func startSilentAudio() {
        guard let url = Bundle.main.url(forResource: "silence", withExtension: "wav") else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        guard silencePlayer == nil else {
            if !(silencePlayer?.isPlaying ?? false) { silencePlayer?.play() }
            return
        }
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.numberOfLoops = -1
        player.volume = 0
        player.prepareToPlay()
        player.play()
        silencePlayer = player
    }

    private func stopSilentAudio() {
        silencePlayer?.stop()
        silencePlayer = nil
    }
}
