import SwiftUI
import CoreAudio

struct OutputTabView: View {
    @ObservedObject var controller: ZH3Controller
    var switchToTab: (PopoverTab) -> Void = { _ in }

    private let rateColumns = [
        GridItem(.adaptive(minimum: 68), spacing: 6)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DriverInstallBanner(controller: controller)
            outputRoutingSection
            if controller.isZH3Connected {
                dspChainOverviewCard
                formatSection
            }
            preferencesSection
        }
    }

    private var outputRoutingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionHeader(title: "macOS Output Device", icon: "hifispeaker.2")
                Spacer()
                Text(controller.activeOutputDisplayName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            VStack(spacing: 4) {
                ForEach(controller.outputDevices) { device in
                    let isSelected = (controller.defaultOutputDeviceID == device.id) ||
                        (device.isFosiZH3 && controller.isDSPBridgeActive)
                    Button {
                        controller.selectOutputDevice(device)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: iconName(for: device))
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 18)
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.name)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                    .lineLimit(1)

                                if let sub = subtitle(for: device, isSelected: isSelected) {
                                    Text(sub)
                                        .font(.system(size: 10))
                                        .foregroundStyle(isSelected && device.isFosiZH3 ? Color.accentColor : .secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var dspChainOverviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionHeader(title: "Active DSP Modules", icon: "slider.horizontal.3")
                Spacer()
                if controller.isAnyDSPEnabled {
                    Button("Bypass All") {
                        controller.routeBitPerfectBypass()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                }
            }

            HStack(spacing: 6) {
                dspChip(
                    title: "AutoEQ",
                    subtitle: controller.activeAutoEqProfile?.name ?? "Pick Headset",
                    isOn: controller.autoEqEnabled && controller.activeAutoEqProfile != nil,
                    action: {
                        if controller.activeAutoEqProfile != nil {
                            controller.setAutoEqEnabled(!controller.autoEqEnabled)
                        } else {
                            switchToTab(.tone)
                        }
                    }
                )

                dspChip(
                    title: "XBass+",
                    subtitle: controller.xbassProfile.shortTitle,
                    isOn: controller.xbassEnabled,
                    action: {
                        if controller.isHALDriverInstalled {
                            controller.setXBassEnabled(!controller.xbassEnabled)
                        } else {
                            switchToTab(.tone)
                        }
                    }
                )

                dspChip(
                    title: "Room",
                    subtitle: controller.spatialParameters.roomEnabled
                        ? controller.spatialParameters.roomPreset.title
                        : "Spatial Off",
                    isOn: controller.spatialParameters.roomEnabled && controller.spatialParameters.roomMix > 0.001,
                    action: {
                        if controller.isHALDriverInstalled {
                            var next = controller.spatialParameters
                            next.roomEnabled.toggle()
                            controller.setSpatialParameters(next)
                        } else {
                            switchToTab(.spatial)
                        }
                    }
                )
            }
        }
    }

    private func dspChip(title: String, subtitle: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(isOn ? Color.accentColor : Color.secondary.opacity(0.4))
                        .frame(width: 5.5, height: 5.5)
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(isOn ? Color.accentColor.opacity(0.32) : Color.clear, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionHeader(title: "Hardware Clock & Stream Format", icon: "waveform")
                Spacer()
                Text(controller.clockSourceName)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: rateColumns, spacing: 6) {
                ForEach(controller.availableSampleRates, id: \.self) { rate in
                    let selected = abs(controller.currentSampleRate - rate) < 1.0
                    Button {
                        controller.setSampleRate(rate)
                    } label: {
                        Text(CoreAudioHelper.formatSampleRateLabel(rate))
                            .font(.system(size: 11, weight: selected ? .semibold : .regular, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                            )
                            .foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                Text("Physical Format:")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                ForEach(controller.availableBitDepths, id: \.self) { bits in
                    let selected = controller.currentBitDepth == bits
                    Button {
                        controller.setBitDepth(bits)
                    } label: {
                        Text("\(bits)-bit PCM")
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                            )
                            .foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Toggle("Prefer Non-Mixable Integer Format (Direct Mode)", isOn: Binding(
                get: { controller.preferIntegerFormat },
                set: { controller.setPreferIntegerFormat($0) }
            ))
            .font(.system(size: 11))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(controller.isAnyDSPEnabled)
        }
    }

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Behavior", icon: "gearshape")

            VStack(spacing: 6) {
                Toggle("Auto-switch output when ZH3 connects", isOn: Binding(
                    get: { controller.autoSwitchOnConnect },
                    set: { controller.setAutoSwitchOnConnect($0) }
                ))
                .font(.system(size: 11.5))
                .toggleStyle(.switch)
                .controlSize(.mini)

                Toggle("Keep XMOS USB awake (anti-truncation)", isOn: Binding(
                    get: { controller.keepAliveEnabled },
                    set: { controller.setKeepAliveEnabled($0) }
                ))
                .font(.system(size: 11.5))
                .toggleStyle(.switch)
                .controlSize(.mini)

                Toggle("Launch at Login", isOn: Binding(
                    get: { controller.launchAtLogin },
                    set: { controller.setLaunchAtLogin($0) }
                ))
                .font(.system(size: 11.5))
                .toggleStyle(.switch)
                .controlSize(.mini)

                HStack {
                    Text("Menubar Label")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker("Menubar Label", selection: Binding(
                        get: { controller.menuBarStyle },
                        set: { controller.setMenuBarStyle($0) }
                    )) {
                        ForEach(MenuBarDisplayStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 165)
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
        }
    }

    private func subtitle(for device: AudioDeviceInfo, isSelected: Bool) -> String? {
        if device.isFosiZH3 {
            let rate = CoreAudioHelper.formatSampleRateLabel(controller.currentSampleRate)
            if controller.isDSPBridgeActive {
                return "Zero-Mic DSP Bridge → USB-C · \(rate)"
            }
            if isSelected {
                let mix = controller.isCurrentNonMixable ? "Non-Mixable Int" : "Integer PCM"
                return "Direct Bit-Perfect · \(rate) · \(controller.currentBitDepth)-bit \(mix)"
            }
            return "USB-C DAC · Click to route macOS output"
        }
        if device.isBuiltIn { return "Built-in Output" }
        if device.isDisplayPort { return "DisplayPort / Monitor Audio" }
        if device.isVirtual { return "Virtual Audio Device" }
        return device.manufacturer.isEmpty ? nil : device.manufacturer
    }

    private func iconName(for device: AudioDeviceInfo) -> String {
        if device.isFosiZH3 { return "hifispeaker.fill" }
        if device.isBuiltIn { return "laptopcomputer" }
        if device.isDisplayPort { return "display" }
        if device.isUSB { return "cable.connector" }
        if device.isVirtual { return "waveform" }
        return "hifispeaker"
    }
}
