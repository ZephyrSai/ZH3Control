import SwiftUI

struct ToneEQTabView: View {
    @ObservedObject var controller: ZH3Controller
    @State private var isShowingSaveProfileField: Bool = false
    @State private var profileDraftName: String = ""
    @State private var isBrowsingAutoEq: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DriverInstallBanner(controller: controller)
            savedProfilesCard
            combinedResponseCard
            autoEqSection
            xbassSection
        }
        .onAppear {
            if controller.activeAutoEqProfile == nil || isBrowsingAutoEq {
                controller.ensureAutoEqCatalogLoaded()
            }
        }
    }

    // MARK: - 1. Independent Saved Sound Profiles
    private var savedProfilesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Menu {
                    if controller.savedProfiles.isEmpty {
                        Text("No saved profiles yet")
                    } else {
                        ForEach(controller.savedProfiles) { saved in
                            Button {
                                controller.applySavedProfile(saved)
                            } label: {
                                if saved.id == controller.activeSavedProfileID {
                                    Label(profileMenuRowLabel(saved), systemImage: "checkmark")
                                } else {
                                    Text(profileMenuRowLabel(saved))
                                }
                            }
                        }

                        Divider()

                        Menu("Delete Profile") {
                            ForEach(controller.savedProfiles) { saved in
                                Button(role: .destructive) {
                                    controller.deleteSavedProfile(id: saved.id)
                                } label: {
                                    Text(saved.name)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 10))
                        Text(activeProfileMenuTitle)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)

                Spacer(minLength: 4)

                if controller.isActiveSavedProfileModified {
                    Button("Update") {
                        controller.updateActiveSavedProfile()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    if !isShowingSaveProfileField {
                        profileDraftName = controller.activeSavedProfile?.name ?? ""
                    }
                    isShowingSaveProfileField.toggle()
                } label: {
                    Label("Save Profile", systemImage: "plus")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if isShowingSaveProfileField {
                HStack(spacing: 6) {
                    TextField("Name (e.g. HD 650 Reference)…", text: $profileDraftName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .controlSize(.small)
                        .onSubmit { commitSaveProfile() }

                    Button("Save") { commitSaveProfile() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(profileDraftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("Cancel") {
                        isShowingSaveProfileField = false
                        profileDraftName = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func profileMenuRowLabel(_ saved: SavedProfile) -> String {
        var tags: [String] = []
        if saved.autoEqEnabled, let eq = saved.autoEqProfile { tags.append(eq.name) }
        if saved.xbassEnabled { tags.append("XBass+") }
        if saved.spatial.roomEnabled && saved.spatial.roomMix > 0.001 { tags.append(saved.spatial.roomPreset.title) }
        return tags.isEmpty ? "\(saved.name) (Flat)" : "\(saved.name) · \(tags.joined(separator: " + "))"
    }

    private var activeProfileMenuTitle: String {
        if let active = controller.activeSavedProfile {
            return controller.isActiveSavedProfileModified ? "\(active.name) *" : active.name
        }
        let count = controller.savedProfiles.count
        return count == 0 ? "Saved Profiles" : "Saved Profiles (\(count))"
    }

    private func commitSaveProfile() {
        let trimmed = profileDraftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        controller.saveCurrentProfile(named: trimmed)
        isShowingSaveProfileField = false
        profileDraftName = ""
    }

    // MARK: - 2. Combined Frequency Response Visualizer (Independent of XBass+)
    private var combinedResponseCard: some View {
        let isToneActive = controller.xbassEnabled || controller.autoEqParameters.isActive
        let combined20Hz = XBassCurveModel.combinedMagnitudeDB(
            at: 20.0,
            xbass: controller.xbassParameters,
            autoEq: controller.autoEqParameters
        )
        let combined1kHz = XBassCurveModel.combinedMagnitudeDB(
            at: 1000.0,
            xbass: controller.xbassParameters,
            autoEq: controller.autoEqParameters
        )

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                SectionHeader(title: "Active EQ Response", icon: "waveform.path")
                Spacer()
                Text(String(format: "20Hz %+.1f dB · 1kHz %+.1f dB", combined20Hz, combined1kHz))
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(isToneActive ? Color.accentColor : .secondary)
            }

            XBassCurveChart(
                parameters: controller.xbassParameters,
                autoEq: controller.autoEqParameters,
                isActive: isToneActive
            )
            .frame(height: 68)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    // MARK: - 3. Live AutoEQ Headphone Target Lookup
    private var autoEqSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                SectionHeader(title: "AutoEQ Headphone Profile", icon: "headphones.circle")
                Text(controller.hasLiveAutoEqCatalog ? "\(controller.autoEqCatalogCount)+ LIVE" : "LIVE")
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.green.opacity(0.14)))
                    .foregroundStyle(.green)

                if controller.isSyncingAutoEqCatalog || controller.isFetchingAutoEqProfile {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Button {
                        Task {
                            await controller.syncAutoEqCatalog(force: true)
                            if controller.activeAutoEqProfile != nil {
                                await controller.refreshActiveAutoEqProfileLive()
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Fetch latest AutoEQ catalog & profile live from GitHub")
                }

                Spacer()

                if controller.activeAutoEqProfile != nil {
                    Toggle("", isOn: Binding(
                        get: { controller.autoEqEnabled },
                        set: { controller.setAutoEqEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .disabled(!controller.isHALDriverInstalled)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if let profile = controller.activeAutoEqProfile {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(profile.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .lineLimit(1)
                                Text(profile.formFactor)
                                    .font(.system(size: 9, weight: .medium))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                                    .foregroundStyle(.secondary)
                            }
                            Text("\(profile.source) · \(profile.filters.count) PEQ bands")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button(isBrowsingAutoEq ? "Done" : "Change") {
                            isBrowsingAutoEq.toggle()
                            if isBrowsingAutoEq {
                                controller.ensureAutoEqCatalogLoaded()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            controller.clearAutoEqProfile()
                            isBrowsingAutoEq = true
                            controller.ensureAutoEqCatalogLoaded()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Remove AutoEQ headset profile")
                    }

                    VStack(spacing: 3) {
                        HStack {
                            Text("Target Correction Strength")
                                .font(.system(size: 10.5))
                            Spacer()
                            Text("\(Int((controller.autoEqStrength * 100).rounded()))%")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { controller.autoEqStrength },
                                set: { controller.setAutoEqStrength($0) }
                            ),
                            in: 0.0...1.50,
                            step: 0.05
                        )
                        .controlSize(.mini)
                    }
                }

                if controller.activeAutoEqProfile == nil || isBrowsingAutoEq {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField(
                            "Search live AutoEQ (HD 650, Sundara, Aria)…",
                            text: Binding(
                                get: { controller.autoEqSearchQuery },
                                set: { controller.updateAutoEqSearchQuery($0) }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))

                        if !controller.autoEqSearchQuery.isEmpty {
                            Button {
                                controller.updateAutoEqSearchQuery("")
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )

                    if let eqErr = controller.autoEqError {
                        Text(eqErr)
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                    }

                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 3) {
                            ForEach(controller.autoEqSearchResults) { entry in
                                let isCurrent = controller.activeAutoEqProfile?.relativePath == entry.relativePath
                                Button {
                                    controller.selectAutoEqEntry(entry)
                                    isBrowsingAutoEq = false
                                } label: {
                                    HStack(spacing: 6) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(entry.name)
                                                .font(.system(size: 11, weight: isCurrent ? .semibold : .regular))
                                                .lineLimit(1)
                                            Text("\(entry.source) · \(entry.formFactor)")
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        if isCurrent {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 11))
                                                .foregroundStyle(Color.accentColor)
                                        } else {
                                            Text("Load Live")
                                                .font(.system(size: 9.5, weight: .medium))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(isCurrent ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 145)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(controller.autoEqEnabled && controller.activeAutoEqProfile != nil
                          ? Color.accentColor.opacity(0.07)
                          : Color.primary.opacity(0.04))
            )
        }
    }

    // MARK: - 4. iFi XBass+ Analog Lift & Custom Curve
    private var xbassSection: some View {
        let params = controller.xbassParameters
        let trimDB = XBassCurveModel.headroomTrimDB(for: params)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                SectionHeader(title: "iFi XBass+ Analog Lift", icon: "waveform.path.ecg")
                Text("DSP")
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { controller.xbassEnabled },
                    set: { controller.setXBassEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(!controller.isHALDriverInstalled)
            }

            VStack(alignment: .leading, spacing: 9) {
                Picker("XBass+ Profile", selection: Binding(
                    get: { controller.xbassProfile },
                    set: { controller.setXBassProfile($0) }
                )) {
                    ForEach(XBassProfile.allCases) { profile in
                        Text(profile.shortTitle).tag(profile)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                Text(controller.xbassProfile.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 6) {
                    HStack {
                        Text("Sub-Bass Slam")
                            .font(.system(size: 11))
                        Spacer()
                        Text("\(Int((controller.xbassIntensity * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { controller.xbassIntensity },
                            set: { controller.setXBassIntensity($0) }
                        ),
                        in: 0.25...1.50,
                        step: 0.05
                    )
                    .controlSize(.mini)

                    HStack {
                        Text("Analog Warmth (<110 Hz)")
                            .font(.system(size: 11))
                        Spacer()
                        Text("\(Int((controller.xbassAnalogDrive * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { controller.xbassAnalogDrive },
                            set: { controller.setXBassAnalogDrive($0) }
                        ),
                        in: 0.0...1.0,
                        step: 0.05
                    )
                    .controlSize(.mini)
                }

                if controller.xbassProfile == .custom {
                    customCurveEditor
                }

                Toggle(
                    controller.xbassAutoHeadroom
                        ? String(format: "Static Headroom Pad (%.1f dB + Limiter)", trimDB)
                        : "Unity Volume · Lookahead Anti-Clip",
                    isOn: Binding(
                        get: { controller.xbassAutoHeadroom },
                        set: { controller.setXBassAutoHeadroom($0) }
                    )
                )
                .font(.system(size: 10.5))
                .toggleStyle(.switch)
                .controlSize(.mini)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(controller.isXBassBridgeActive ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(controller.isXBassBridgeActive ? Color.accentColor.opacity(0.28) : Color.clear, lineWidth: 1)
                    )
            )
        }
    }

    private var customCurveEditor: some View {
        let curve = controller.xbassCustomCurve
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("CUSTOM CURVE SHAPE")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Reset") {
                    controller.resetCustomCurveToDefault()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.accentColor)
            }

            customSliderRow(
                title: "Sub-Bass Lift",
                valueText: String(format: "%+.1f dB", curve.subBassDB),
                value: Binding(
                    get: { controller.xbassCustomCurve.subBassDB },
                    set: {
                        var next = controller.xbassCustomCurve
                        next.subBassDB = $0
                        controller.setXBassCustomCurve(next)
                    }
                ),
                range: -6.0...14.0,
                step: 0.5
            )

            customSliderRow(
                title: "Chest Punch (\(Int(curve.shelfCutoffHz)) Hz)",
                valueText: String(format: "%+.1f dB", curve.punchDB),
                value: Binding(
                    get: { controller.xbassCustomCurve.punchDB },
                    set: {
                        var next = controller.xbassCustomCurve
                        next.punchDB = $0
                        controller.setXBassCustomCurve(next)
                    }
                ),
                range: -6.0...12.0,
                step: 0.5
            )

            customSliderRow(
                title: "Upper-Bass Sculpt",
                valueText: String(format: "%+.1f dB", curve.upperBassDB),
                value: Binding(
                    get: { controller.xbassCustomCurve.upperBassDB },
                    set: {
                        var next = controller.xbassCustomCurve
                        next.upperBassDB = $0
                        controller.setXBassCustomCurve(next)
                    }
                ),
                range: -6.0...6.0,
                step: 0.5
            )

            customSliderRow(
                title: "Bass Crossover",
                valueText: "\(Int(curve.shelfCutoffHz.rounded())) Hz",
                value: Binding(
                    get: { controller.xbassCustomCurve.shelfCutoffHz },
                    set: {
                        var next = controller.xbassCustomCurve
                        next.shelfCutoffHz = $0
                        controller.setXBassCustomCurve(next)
                    }
                ),
                range: 40.0...140.0,
                step: 5.0
            )

            customSliderRow(
                title: "Subsonic HPF",
                valueText: "\(Int(curve.subsonicHz.rounded())) Hz",
                value: Binding(
                    get: { controller.xbassCustomCurve.subsonicHz },
                    set: {
                        var next = controller.xbassCustomCurve
                        next.subsonicHz = $0
                        controller.setXBassCustomCurve(next)
                    }
                ),
                range: 10.0...35.0,
                step: 1.0
            )
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    private func customSliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 10.5))
                Spacer()
                Text(valueText)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.mini)
        }
    }
}
