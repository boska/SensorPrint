import CoreMotion
import Foundation
import UIKit

struct SensorSample {
    let timestamp: Double
    let ax: Double
    let ay: Double
    let az: Double
    let gx: Double
    let gy: Double
    let gz: Double
}

struct BiasMeasurement: Identifiable {
    let id = UUID()
    let timestamp: Date
    let accelBias: SIMD3<Double>   // static offset when device is still
    let gyroBias: SIMD3<Double>
    let sampleCount: Int
    let durationSeconds: Double

    var fingerprint: String {
        let vals = [accelBias.x, accelBias.y, accelBias.z,
                    gyroBias.x, gyroBias.y, gyroBias.z]
        let rounded = vals.map { String(format: "%.6f", $0) }
        return rounded.joined(separator: ",")
    }

    var deviceInfo: String {
        "\(UIDevice.current.model) / \(UIDevice.current.systemVersion)"
    }
}

@MainActor
class SensorSampler: ObservableObject {
    private let motion = CMMotionManager()
    private var samples: [SensorSample] = []

    @Published var isRecording = false
    @Published var countdown = 0
    @Published var sampleCount = 0
    @Published var batchProgress = 0   // 目前第幾次 (0 = 非 batch 模式)
    @Published var batchTotal = 0
    @Published var lastMeasurement: BiasMeasurement?
    @Published var allMeasurements: [BiasMeasurement] = []
    @Published var isSimulator: Bool = false

    init() {
        #if targetEnvironment(simulator)
        isSimulator = true
        #endif
    }

    var isAvailable: Bool {
        motion.isAccelerometerAvailable && motion.isGyroAvailable
    }

    func startRecording(duration: Double = 5.0) {
        guard isAvailable, !isRecording, batchProgress == 0 else { return }
        Task { await runOnce(duration: duration) }
    }

    func startBatch(runs: Int = 5, duration: Double = 5.0) {
        guard isAvailable, !isRecording, batchProgress == 0 else { return }
        batchTotal = runs
        Task { [weak self] in
            guard let self else { return }
            for i in 1...runs {
                self.batchProgress = i
                await self.runOnce(duration: duration)
                // 2 秒間隔讓感測器穩定（最後一次不需要等）
                if i < runs {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            self.batchProgress = 0
            self.batchTotal = 0
        }
    }

    private func runOnce(duration: Double) async {
        samples = []
        sampleCount = 0

        // 3 秒倒數，讓手離開設備
        for i in stride(from: 3, through: 1, by: -1) {
            countdown = i
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        countdown = 0
        isRecording = true

        motion.accelerometerUpdateInterval = 1.0 / 100.0
        motion.gyroUpdateInterval = 1.0 / 100.0

        motion.startAccelerometerUpdates(to: .main) { [weak self] _, _ in
            guard let self else { return }
            self.sampleCount += 1
        }

        motion.deviceMotionUpdateInterval = 1.0 / 100.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            self.samples.append(SensorSample(
                timestamp: data.timestamp,
                ax: data.userAcceleration.x,
                ay: data.userAcceleration.y,
                az: data.userAcceleration.z,
                gx: data.rotationRate.x,
                gy: data.rotationRate.y,
                gz: data.rotationRate.z
            ))
        }

        try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
        stopAndCompute(duration: duration)
    }

    private func stopAndCompute(duration: Double) {
        motion.stopAccelerometerUpdates()
        motion.stopDeviceMotionUpdates()
        isRecording = false

        guard samples.count > 10 else { return }

        // Compute mean bias (static offset = hardware calibration error)
        let n = Double(samples.count)
        let ax = samples.map(\.ax).reduce(0, +) / n
        let ay = samples.map(\.ay).reduce(0, +) / n
        let az = samples.map(\.az).reduce(0, +) / n
        let gx = samples.map(\.gx).reduce(0, +) / n
        let gy = samples.map(\.gy).reduce(0, +) / n
        let gz = samples.map(\.gz).reduce(0, +) / n

        let m = BiasMeasurement(
            timestamp: Date(),
            accelBias: SIMD3(ax, ay, az),
            gyroBias: SIMD3(gx, gy, gz),
            sampleCount: samples.count,
            durationSeconds: duration
        )
        lastMeasurement = m
        allMeasurements.insert(m, at: 0)
    }

    func exportCSV() -> String {
        var lines = ["timestamp,ax,ay,az,gx,gy,gz,samples,device"]
        for m in allMeasurements {
            let line = "\(m.timestamp.timeIntervalSince1970),\(m.accelBias.x),\(m.accelBias.y),\(m.accelBias.z),\(m.gyroBias.x),\(m.gyroBias.y),\(m.gyroBias.z),\(m.sampleCount),\(m.deviceInfo)"
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
