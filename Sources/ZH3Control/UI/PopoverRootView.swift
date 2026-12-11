import SwiftUI
import AppKit

enum PopoverTab: String, CaseIterable, Identifiable {
    case output = "Output"
    case tone = "Tone & EQ"
    case spatial = "Spatial"
    case hardware = "Hardware"

    var id: String { rawValue }
}

private struct PopoverBodyHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct PopoverRootView: View {
    @ObservedObject var controller: ZH3Controller
    let maxBodyHeight: CGFloat?

    @State private var selectedTab: PopoverTab
    @State private var bodyContentHeight: CGFloat = 520

    init(controller: ZH3Controller, maxBodyHeight: CGFloat? = nil) {
        self.controller = controller
        self.maxBodyHeight = maxBodyHeight
        let saved = PopoverTab(rawValue: controller.selectedTabRawValue) ?? .output
        _selectedTab = State(initialValue: saved)
    }

    private var effectiveMaxBodyHeight: CGFloat {
        if let maxBodyHeight { return max(360, maxBodyHeight) }
        let visibleH = NSScreen.main?.visibleFrame.height ?? 900
        return min(860, max(500, visibleH - 180))
    }

    var body: some View {
        let limit = effectiveMaxBodyHeight
        let targetHeight = min(max(320, bodyContentHeight), limit)
        let needsScroll = bodyContentHeight > limit + 1

        VStack(spacing: 0) {
            headerView
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 9)

            Picker("Tab", selection: Binding(
                get: { selectedTab },
                set: {
                    selectedTab = $0
                    controller.setSelectedTab($0.rawValue)
                }
            )) {
                ForEach(PopoverTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Divider()

            ScrollView(.vertical, showsIndicators: needsScroll) {
                Group {
                    switch selectedTab {
                    case .output:
                        OutputTabView(controller: controller, switchToTab: {
                            selectedTab = $0
                            controller.setSelectedTab($0.rawValue)
                        })
                    case .tone:
                        ToneEQTabView(controller: controller)
                    case .spatial:
                        SpatialTabView(controller: controller)
                    case .hardware:
                        HardwareGuideView(controller: controller)
                    }
                }
                .padding(14)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: PopoverBodyHeightKey.self, value: proxy.size.height)
                    }
                )
            }
            .frame(height: targetHeight)
            .onPreferenceChange(PopoverBodyHeightKey.self) { measured in
                if measured > 10 && abs(bodyContentHeight - measured) > 0.5 {
                    bodyContentHeight = measured
                }
            }

            Divider()

            footerView
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
        }
        .frame(width: 424)
        .onAppear {
            controller.refreshAudioDevices()
        }
    }

    private var headerView: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(controller.isZH3Connected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: controller.isZH3Connected ? "hifispeaker.fill" : "cable.connector.slash")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(controller.isZH3Connected ? Color.accentColor : .secondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Fosi Audio ZH3")
                        .font(.system(size: 13.5, weight: .semibold))
                    if controller.isZH3Connected {
                        Text(controller.usbInfo.firmwareVersion)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(controller.isZH3Connected ? Color.green : Color.orange)
                        .frame(width: 6.5, height: 6.5)

                    if controller.isZH3Connected {
                        Text("\(CoreAudioHelper.formatSampleRateLabel(controller.currentSampleRate)) · \(controller.currentBitDepth)-bit")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(controller.isZH3ActiveStream ? "· Active" : "· Idle")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(controller.isZH3ActiveStream ? Color.accentColor : .secondary)
                    } else {
                        Text("Waiting for USB-C connection…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                if controller.isDSPBridgeActive && !controller.activeDSPBadges.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(controller.activeDSPBadges.prefix(3), id: \.self) { badge in
                            Text(badge)
                                .font(.system(size: 9, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }

            Spacer()

            Button {
                controller.refreshAudioDevices()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .help("Refresh USB & CoreAudio Devices")
        }
    }

    private var footerView: some View {
        HStack(spacing: 8) {
            if let msg = controller.statusMessage {
                Text(msg)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else if controller.isDSPBridgeActive {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                    Text("DSP Chain → ZH3 (Zero Mic)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
            } else {
                Text(controller.isZH3RoutedAsOutput ? "Direct Bit-Perfect USB" : "Standby")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if controller.isAnyDSPEnabled {
                Button("Bypass All") {
                    controller.routeBitPerfectBypass()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Button("Quit") {
                controller.shutdown()
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
        }
    }
}
