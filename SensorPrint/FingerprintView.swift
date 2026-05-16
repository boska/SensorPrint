import SwiftUI
import CoreMotion

struct FingerprintView: View {
    @StateObject private var sampler = SensorSampler()
    @State private var duration: Double = 5.0
    @State private var showExport = false
    @State private var csvText = ""

    var body: some View {
        NavigationStack {
            List {
                // Status
                Section("Device") {
                    LabeledContent("Model", value: UIDevice.current.model)
                    LabeledContent("iOS", value: UIDevice.current.systemVersion)
                    LabeledContent("Sensors", value: sampler.isAvailable ? "Available" : "Unavailable")
                    if sampler.isSimulator {
                        Label("Running on Simulator — bias values will be 0", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                    }
                }

                // Record
                Section("Record") {
                    HStack {
                        Text("Duration")
                        Spacer()
                        Picker("", selection: $duration) {
                            Text("3s").tag(3.0)
                            Text("5s").tag(5.0)
                            Text("10s").tag(10.0)
                            Text("30s").tag(30.0)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 200)
                    }

                    Button {
                        sampler.startRecording(duration: duration)
                    } label: {
                        HStack {
                            if sampler.countdown > 0 {
                                Text("🤚 放下設備... \(sampler.countdown)")
                                    .monospacedDigit()
                            } else if sampler.isRecording {
                                ProgressView().padding(.trailing, 4)
                                if sampler.batchTotal > 0 {
                                    Text("Run \(sampler.batchProgress)/\(sampler.batchTotal) — \(sampler.sampleCount) samples")
                                } else {
                                    Text("Recording... (\(sampler.sampleCount) samples)")
                                }
                            } else {
                                Image(systemName: "waveform")
                                Text("Start Recording")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(sampler.isRecording || sampler.countdown > 0 || !sampler.isAvailable)

                    Button {
                        sampler.startBatch(runs: 5, duration: duration)
                    } label: {
                        HStack {
                            Image(systemName: "repeat.circle")
                            Text(sampler.batchTotal > 0 ? "Running \(sampler.batchProgress)/\(sampler.batchTotal)..." : "Auto 5 Runs")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(sampler.isRecording || sampler.countdown > 0 || !sampler.isAvailable)
                }

                // Latest result
                if let m = sampler.lastMeasurement {
                    Section("Latest Bias Vector") {
                        BiasRow(label: "Accel X", value: m.accelBias.x, unit: "m/s²")
                        BiasRow(label: "Accel Y", value: m.accelBias.y, unit: "m/s²")
                        BiasRow(label: "Accel Z", value: m.accelBias.z, unit: "m/s²")
                        BiasRow(label: "Gyro X",  value: m.gyroBias.x,  unit: "rad/s")
                        BiasRow(label: "Gyro Y",  value: m.gyroBias.y,  unit: "rad/s")
                        BiasRow(label: "Gyro Z",  value: m.gyroBias.z,  unit: "rad/s")

                        LabeledContent("Samples", value: "\(m.sampleCount) @ ~100Hz")

                        // Fingerprint hash
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Fingerprint string")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(m.fingerprint)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 2)
                    }
                }

                // History
                if !sampler.allMeasurements.isEmpty {
                    Section("History (\(sampler.allMeasurements.count) runs)") {
                        ForEach(sampler.allMeasurements) { m in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.timestamp, style: .time)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(m.fingerprint)
                                    .font(.system(.caption2, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.vertical, 2)
                        }

                        // Stability check
                        if sampler.allMeasurements.count >= 2 {
                            StabilityView(measurements: sampler.allMeasurements)
                        }
                    }

                    Section {
                        Button("Export CSV") {
                            csvText = sampler.exportCSV()
                            showExport = true
                        }
                        Button {
                            UIPasteboard.general.string = sampler.exportCSV()
                        } label: {
                            Label("Copy to Clipboard", systemImage: "doc.on.clipboard")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle("SensorPrint")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showExport) {
                ExportSheet(csv: csvText)
            }
        }
    }
}

struct BiasRow: View {
    let label: String
    let value: Double
    let unit: String

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                Text(String(format: "%.7f", value))
                    .font(.system(.body, design: .monospaced))
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct StabilityView: View {
    let measurements: [BiasMeasurement]

    var maxDrift: Double {
        let axVals = measurements.map { $0.accelBias.x }
        return (axVals.max() ?? 0) - (axVals.min() ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Stability (Accel X drift across \(measurements.count) runs)")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Image(systemName: maxDrift < 0.001 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(maxDrift < 0.001 ? .green : .orange)
                Text(String(format: "±%.7f m/s²", maxDrift))
                    .font(.system(.caption, design: .monospaced))
            }
        }
        .padding(.vertical, 2)
    }
}

struct ExportSheet: View {
    let csv: String
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(csv)
                    .font(.system(.caption, design: .monospaced))
                    .padding()
                    .textSelection(.enabled)
            }
            .navigationTitle("CSV Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: csv, subject: Text("SensorPrint data"))
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    FingerprintView()
}
