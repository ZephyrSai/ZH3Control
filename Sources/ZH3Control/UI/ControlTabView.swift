import SwiftUI
import CoreAudio

struct XBassCurveChart: View {
    let parameters: XBassParameters
    var autoEq: AutoEqParameters = AutoEqParameters()
    let isActive: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let minFreq: Double = 15.0
            let maxFreq: Double = 20000.0
            let points = XBassCurveModel.responsePoints(
                parameters: parameters,
                autoEq: autoEq,
                minFreq: minFreq,
                maxFreq: maxFreq,
                count: 64
            )
            let rawMin = points.map(\.db).min() ?? -10.0
            let rawMax = points.map(\.db).max() ?? 14.0
            let minDB: Double = min(-11.0, rawMin - 1.5)
            let maxDB: Double = max(15.0, rawMax + 1.5)

            let zeroY = yPos(db: 0.0, height: h, minDB: minDB, maxDB: maxDB)

            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.04))

                // Grid frequency lines: 20Hz, 100Hz, 1kHz, 10kHz
                ForEach([20.0, 100.0, 1000.0, 10000.0], id: \.self) { f in
                    let x = xPos(freq: f, width: w, minFreq: minFreq, maxFreq: maxFreq)
                    Path { p in
                        p.move(to: CGPoint(x: x, y: 4))
                        p.addLine(to: CGPoint(x: x, y: h - 12))
                    }
                    .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
                }

                // 0 dB reference line
                Path { p in
                    p.move(to: CGPoint(x: 0, y: zeroY))
                    p.addLine(to: CGPoint(x: w, y: zeroY))
                }
                .stroke(Color.primary.opacity(0.16), lineWidth: 0.8)

                // Shaded area relative to 0 dB line
                Path { p in
                    guard !points.isEmpty else { return }
                    p.move(to: CGPoint(x: 0, y: zeroY))
                    for pt in points {
                        let x = xPos(freq: pt.frequency, width: w, minFreq: minFreq, maxFreq: maxFreq)
                        let y = yPos(db: pt.db, height: h, minDB: minDB, maxDB: maxDB)
                        p.addLine(to: CGPoint(x: x, y: y))
                    }
                    let lastX = xPos(freq: points.last?.frequency ?? maxFreq, width: w, minFreq: minFreq, maxFreq: maxFreq)
                    p.addLine(to: CGPoint(x: lastX, y: zeroY))
                    p.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [
                            (isActive ? Color.accentColor : Color.secondary).opacity(0.25),
                            (isActive ? Color.accentColor : Color.secondary).opacity(0.03)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // Combined response stroke
                Path { p in
                    for (idx, pt) in points.enumerated() {
                        let x = xPos(freq: pt.frequency, width: w, minFreq: minFreq, maxFreq: maxFreq)
                        let y = yPos(db: pt.db, height: h, minDB: minDB, maxDB: maxDB)
                        if idx == 0 {
                            p.move(to: CGPoint(x: x, y: y))
                        } else {
                            p.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(isActive ? Color.accentColor : Color.secondary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))

                // Axis labels
                VStack {
                    Spacer()
                    HStack {
                        Text("20Hz")
                        Spacer()
                        Text("100Hz")
                        Spacer()
                        Text("1kHz")
                        Spacer()
                        Text("10kHz")
                    }
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)
                }
            }
        }
    }

    private func xPos(freq: Double, width: CGFloat, minFreq: Double, maxFreq: Double) -> CGFloat {
        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)
        let t = (log10(max(minFreq, freq)) - logMin) / (logMax - logMin)
        return CGFloat(t) * width
    }

    private func yPos(db: Double, height: CGFloat, minDB: Double, maxDB: Double) -> CGFloat {
        let plotTop: CGFloat = 5
        let plotBottom: CGFloat = height - 13
        let t = (db - minDB) / (maxDB - minDB)
        let clamped = min(1.0, max(0.0, t))
        return plotBottom - CGFloat(clamped) * (plotBottom - plotTop)
    }
}

struct DriverInstallBanner: View {
    @ObservedObject var controller: ZH3Controller

    var body: some View {
        if !controller.isHALDriverInstalled || controller.needsHALDriverUpdate {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: controller.needsHALDriverUpdate ? "arrow.triangle.2.circlepath.circle.fill" : "shield.checkmark")
                        .font(.system(size: 12))
                        .foregroundStyle(controller.needsHALDriverUpdate ? Color.orange : Color.accentColor)
                        .padding(.top, 1)
                    Text(promptMessage)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    controller.installHALDriver()
                } label: {
                    HStack(spacing: 6) {
                        if controller.isInstallingHALDriver {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.down.circle.fill")
                        }
                        Text(buttonTitle)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(controller.isInstallingHALDriver)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.orange.opacity(0.08))
            )
        }
    }

    private var promptMessage: String {
        if controller.needsHALDriverUpdate {
            let installed = controller.installedDriverVersion ?? "?"
            let bundled = controller.bundledDriverVersion ?? "new"
            return "Updated ZH3 Audio driver v\(bundled) is ready (v\(installed) installed). Update and reload CoreAudio for clean DSP routing."
        }
        if controller.isHALDriverFilePresent {
            return "The previous driver copy wasn't signed for macOS CoreAudio. Click below to reinstall the signed mic-free driver."
        }
        return "DSP features (AutoEQ, XBass+, Spatial Room) use the mic-free ZH3Audio output driver so macOS sends audio through DSP directly to your ZH3."
    }

    private var buttonTitle: String {
        if controller.isInstallingHALDriver {
            return "Installing & Reloading CoreAudio…"
        }
        if controller.needsHALDriverUpdate {
            return "Update ZH3 Audio Driver (v\(controller.bundledDriverVersion ?? "4"))…"
        }
        if controller.isHALDriverFilePresent {
            return "Reinstall Signed ZH3 Audio Driver…"
        }
        return "Install Mic-Free ZH3 Audio Driver…"
    }
}

struct SectionHeader: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
        }
    }
}
