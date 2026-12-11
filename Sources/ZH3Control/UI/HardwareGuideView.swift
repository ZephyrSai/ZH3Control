import SwiftUI
import AppKit

struct HardwareGuideView: View {
    @ObservedObject var controller: ZH3Controller

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            diagnosticsCard
            usbVsDeviceCard
            knobGesturesCard
            outputModesCard
            akmFiltersCard

            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Audio MIDI Setup.app"))
            } label: {
                Label("Open Audio MIDI Setup", systemImage: "dial.medium")
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var diagnosticsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "USB-C & CoreAudio Status", icon: "cpu")

            VStack(spacing: 6) {
                specRow("USB ID", String(format: "0x%04X : 0x%04X (XMOS XU316)", controller.usbInfo.vendorID, controller.usbInfo.productID))
                specRow("Firmware", controller.usbInfo.isConnected ? controller.usbInfo.firmwareVersion : "Disconnected")
                if let mbps = controller.usbInfo.linkSpeedMbps {
                    specRow("USB Link", "\(mbps) Mbps (UAC 2.0)")
                }
                specRow("DAC Chip", "AKM AK4493SEQ")
                specRow("Clock Source", controller.clockSourceName)
                specRow("Stream State", controller.isZH3ActiveStream ? "Active" : "Idle")
                specRow("XBass+ HAL Bridge", driverStatusLabel)
                specRow("UAC Topology", "Direct Terminal (No UAC Feature Unit)")

                Divider()
                    .padding(.vertical, 2)

                Button {
                    controller.installHALDriver()
                } label: {
                    HStack(spacing: 6) {
                        if controller.isInstallingHALDriver {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(controller.isInstallingHALDriver
                             ? "Reinstalling & Reloading CoreAudio…"
                             : (controller.needsHALDriverUpdate
                                ? "Update ZH3 Audio Driver (v\(controller.bundledDriverVersion ?? "4"))…"
                                : "Reinstall / Reload ZH3 Audio Driver…"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(controller.isInstallingHALDriver)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
        }
    }

    private var driverStatusLabel: String {
        if !controller.isHALDriverInstalled {
            return controller.isHALDriverFilePresent ? "Not Loaded (Reinstall)" : "Not Installed"
        }
        if let installed = controller.installedDriverVersion {
            return controller.needsHALDriverUpdate
                ? "v\(installed) Loaded (Update Available)"
                : "v\(installed) Active (Zero Mic)"
        }
        return "Installed (Zero Mic)"
    }

    private var usbVsDeviceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Hardware vs XBass+ DSP", icon: "info.circle")
            VStack(alignment: .leading, spacing: 5) {
                guideRow("Over USB", "Output selection, hardware clock rate (44.1–768 kHz), 24/32-bit physical format, non-mixable integer flag, USB keep-alive")
                guideRow("ZH3 Only", "OLED volume (0–99), PO/AUX/LO routing, Gain (L/M/H), hardware Bass/Treble, AKM Filters 1–6, UAC 1.0/2.0 (not exposed over USB/HID)")
                guideRow("XBass+ DSP", "Software sub-bass stage modeled on iFi ZEN Air XBass+ (+10 dB @ 20 Hz analog shelf + <110 Hz harmonic lift) via output-only ZH3Audio HAL driver; bypass = bit-perfect")
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
        }
    }

    private var knobGesturesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Front Knob & IR Remote", icon: "dial.high")
            VStack(alignment: .leading, spacing: 4) {
                guideRow("Rotate", "Hardware volume (0–99 digital / 0–32 RCA) or scroll menu")
                guideRow("1× Press", "Power on / Open submenu / Confirm")
                guideRow("2× Press", "Quick switch PO (Headphone) ↔ AUX (Preamp)")
                guideRow("Hold 2s", "Power off / Standby")
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
        }
    }

    private var outputModesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Output Modes & Gain", icon: "headphones")
            VStack(alignment: .leading, spacing: 4) {
                guideRow("PO", "4.4mm / 6.35mm Headphones · Gain (L/M/H) · Tone Bass/Treble")
                guideRow("AUX", "Rear XLR & RCA Pre-out · Variable volume")
                guideRow("LO", "Pure DAC Fixed (4V XLR / 2V RCA · Vol 99) · Submenu only")
                guideRow("UAC", "UAC 2.0 (Mac, up to 768kHz) / UAC 1.0 (PS5/Switch)")
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
        }
    }

    private var akmFiltersCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "AK4493SEQ Digital Filters (1–6)", icon: "waveform.path.ecg")
            VStack(alignment: .leading, spacing: 4) {
                guideRow("1 · PWR. DYN.", "Sharp Roll-off — Punchy, dynamic")
                guideRow("2 · NEUT. BAL.", "Slow Roll-off — Neutral, balanced")
                guideRow("3 · EXT. HIGHS", "Short Delay Sharp — Detailed, extended highs")
                guideRow("4 · WELL DEF.", "Short Delay Slow — Clear, well-defined")
                guideRow("5 · NAT. SMOOT", "Super Slow Roll-off — Natural, smooth")
                guideRow("6 · PRECIS ANALY", "Low Dispersion — Accurate, analytical")
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
        }
    }

    private func specRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .multilineTextAlignment(.trailing)
        }
    }

    private func guideRow(_ key: String, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.accentColor)
                .frame(width: 90, alignment: .leading)
            Text(desc)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
