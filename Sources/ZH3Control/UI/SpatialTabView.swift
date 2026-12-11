import SwiftUI

struct SpatialTabView: View {
    @ObservedObject var controller: ZH3Controller

    private let roomColumns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    var body: some View {
        let sp = controller.spatialParameters

        VStack(alignment: .leading, spacing: 12) {
            DriverInstallBanner(controller: controller)

            // 1. eqMac-style Room & Hall Environment Card
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    SectionHeader(title: "Room & Surround Stage", icon: "cube.transparent")
                    Text("EQMAC")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Text(String(format: "%.2fs decay", sp.roomPreset.rt60Seconds))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Toggle("", isOn: Binding(
                        get: { sp.roomEnabled },
                        set: {
                            var next = sp
                            next.roomEnabled = $0
                            controller.setSpatialParameters(next)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .disabled(!controller.isHALDriverInstalled)
                }

                VStack(alignment: .leading, spacing: 9) {
                    LazyVGrid(columns: roomColumns, spacing: 6) {
                        ForEach(SpatialRoomPreset.allCases) { preset in
                            let selected = (sp.roomPreset == preset)
                            Button {
                                var next = sp
                                next.roomPreset = preset
                                if controller.isHALDriverInstalled && !next.roomEnabled {
                                    next.roomEnabled = true
                                }
                                controller.setSpatialParameters(next)
                            } label: {
                                Text(preset.title)
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                                    )
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    sliderRow(
                        title: "Room Mix (Wet / Dry)",
                        valueText: "\(Int((sp.roomMix * 100).rounded()))%",
                        value: Binding(
                            get: { sp.roomMix },
                            set: {
                                var next = sp
                                next.roomMix = $0
                                controller.setSpatialParameters(next)
                            }
                        ),
                        range: 0.0...1.0,
                        step: 0.02
                    )

                    sliderRow(
                        title: "Room Warmth / Air Damping",
                        valueText: "\(Int((sp.roomDamping * 100).rounded()))%",
                        value: Binding(
                            get: { sp.roomDamping },
                            set: {
                                var next = sp
                                next.roomDamping = $0
                                controller.setSpatialParameters(next)
                            }
                        ),
                        range: 0.0...1.0,
                        step: 0.05
                    )
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(sp.roomEnabled ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.04))
                )
            }

            // 2. Headphone Soundstage & Crossfeed Card
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Headphone Soundstage", icon: "headphones")

                VStack(alignment: .leading, spacing: 9) {
                    sliderRow(
                        title: "Speaker Crossfeed (Out-of-Head Stage)",
                        valueText: sp.crossfeedAmount < 0.01 ? "Off" : "\(Int((sp.crossfeedAmount * 100).rounded()))%",
                        value: Binding(
                            get: { sp.crossfeedAmount },
                            set: {
                                var next = sp
                                next.crossfeedAmount = $0
                                controller.setSpatialParameters(next)
                            }
                        ),
                        range: 0.0...1.0,
                        step: 0.05
                    )

                    sliderRow(
                        title: "Stereo Width",
                        valueText: "\(Int((sp.stereoWidth * 100).rounded()))%",
                        value: Binding(
                            get: { sp.stereoWidth },
                            set: {
                                var next = sp
                                next.stereoWidth = $0
                                controller.setSpatialParameters(next)
                            }
                        ),
                        range: 0.50...1.60,
                        step: 0.05
                    )
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }

            // 3. Balance, Mono & Gain Trim Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionHeader(title: "Balance & Channel Control", icon: "slider.horizontal.below.rectangle")
                    Spacer()
                    Button("Reset Spatial") {
                        controller.resetSpatialParameters()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 9) {
                    VStack(spacing: 3) {
                        HStack {
                            Text("L / R Balance")
                                .font(.system(size: 11))
                            Spacer()
                            Text(balanceLabel(sp.balance))
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                            if abs(sp.balance) > 0.01 {
                                Button("Center") {
                                    var next = sp
                                    next.balance = 0.0
                                    controller.setSpatialParameters(next)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                        Slider(
                            value: Binding(
                                get: { sp.balance },
                                set: {
                                    var next = sp
                                    next.balance = $0
                                    controller.setSpatialParameters(next)
                                }
                            ),
                            in: -1.0...1.0,
                            step: 0.05
                        )
                        .controlSize(.mini)
                    }

                    sliderRow(
                        title: "Master Gain Trim",
                        valueText: String(format: "%+.1f dB", sp.outputTrimDB),
                        value: Binding(
                            get: { sp.outputTrimDB },
                            set: {
                                var next = sp
                                next.outputTrimDB = $0
                                controller.setSpatialParameters(next)
                            }
                        ),
                        range: -12.0...6.0,
                        step: 0.5
                    )

                    Toggle("Mono Downmix (L + R)", isOn: Binding(
                        get: { sp.monoEnabled },
                        set: {
                            var next = sp
                            next.monoEnabled = $0
                            controller.setSpatialParameters(next)
                        }
                    ))
                    .font(.system(size: 11))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }
        }
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 11))
                Spacer()
                Text(valueText)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.mini)
        }
    }

    private func balanceLabel(_ bal: Double) -> String {
        if abs(bal) < 0.02 { return "Center" }
        let pct = Int((abs(bal) * 100).rounded())
        return bal < 0 ? "L \(pct)%" : "R \(pct)%"
    }
}
