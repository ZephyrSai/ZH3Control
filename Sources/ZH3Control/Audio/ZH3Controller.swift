import Foundation
import CoreAudio
import AppKit
import Combine
import ServiceManagement

@MainActor
public final class ZH3Controller: ObservableObject {
    // MARK: - Published Device & Hardware State
    @Published public private(set) var usbInfo: ZH3USBInfo = .disconnected
    @Published public private(set) var zh3Device: AudioDeviceInfo?
    @Published public private(set) var zh3AudioDriverDevice: AudioDeviceInfo?
    @Published public private(set) var outputDevices: [AudioDeviceInfo] = []
    @Published public private(set) var defaultOutputDeviceID: AudioDeviceID = kAudioObjectUnknown

    @Published public private(set) var currentSampleRate: Double = 44100
    @Published public private(set) var availableSampleRates: [Double] = []
    @Published public private(set) var currentBitDepth: UInt32 = 24
    @Published public private(set) var availableBitDepths: [UInt32] = [24, 32]
    @Published public private(set) var isCurrentNonMixable: Bool = false
    @Published public private(set) var clockSourceName: String = "Fosi Internal Clock"
    @Published public private(set) var isZH3ActiveStream: Bool = false

    @Published public private(set) var isHALDriverInstalled: Bool = false
    @Published public private(set) var isHALDriverFilePresent: Bool = false
    @Published public private(set) var isInstallingHALDriver: Bool = false
    @Published public private(set) var installedDriverVersion: String?
    @Published public private(set) var bundledDriverVersion: String?
    @Published public private(set) var needsHALDriverUpdate: Bool = false

    // MARK: - Hardware Behavior Preferences (All Persisted)
    @Published public private(set) var preferIntegerFormat: Bool
    @Published public private(set) var autoSwitchOnConnect: Bool
    @Published public private(set) var keepAliveEnabled: Bool
    @Published public private(set) var menuBarStyle: MenuBarDisplayStyle
    @Published public private(set) var launchAtLogin: Bool = false
    @Published public private(set) var selectedTabRawValue: String
    @Published public var statusMessage: String?

    // MARK: - Independent DSP Modules (Zero-Mic Output Bridge)
    @Published public private(set) var xbassEnabled: Bool
    @Published public private(set) var xbassProfile: XBassProfile
    @Published public private(set) var xbassIntensity: Double
    @Published public private(set) var xbassAnalogDrive: Double
    @Published public private(set) var xbassAutoHeadroom: Bool
    @Published public private(set) var xbassCustomCurve: XBassCustomCurve

    @Published public private(set) var savedProfiles: [SavedProfile]
    @Published public private(set) var activeSavedProfileID: UUID?

    @Published public private(set) var autoEqEnabled: Bool
    @Published public private(set) var autoEqStrength: Double
    @Published public private(set) var activeAutoEqProfile: AutoEqProfile?
    @Published public var autoEqSearchQuery: String = ""
    @Published public private(set) var autoEqCatalogCount: Int = AutoEqService.starterCatalog.count
    @Published public private(set) var hasLiveAutoEqCatalog: Bool = false
    @Published public private(set) var autoEqSearchResults: [AutoEqIndexEntry] = AutoEqService.starterCatalog
    @Published public private(set) var isSyncingAutoEqCatalog: Bool = false
    @Published public private(set) var isFetchingAutoEqProfile: Bool = false
    @Published public var autoEqError: String?

    @Published public private(set) var spatialParameters: RoomSpatialParameters

    public var savedXBassProfiles: [SavedProfile] { savedProfiles }

    public var activeSavedProfile: SavedProfile? {
        guard let activeSavedProfileID else { return nil }
        return savedProfiles.first(where: { $0.id == activeSavedProfileID })
    }

    public var isActiveSavedProfileModified: Bool {
        guard let saved = activeSavedProfile else { return false }
        if saved.autoEqEnabled != autoEqEnabled { return true }
        if abs(saved.autoEqStrength - autoEqStrength) > 0.001 { return true }
        if saved.autoEqProfile != activeAutoEqProfile { return true }
        if saved.xbassEnabled != xbassEnabled { return true }
        if saved.profile != xbassProfile ||
            abs(saved.intensity - xbassIntensity) > 0.001 ||
            abs(saved.analogDrive - xbassAnalogDrive) > 0.001 ||
            saved.autoHeadroom != xbassAutoHeadroom ||
            saved.customCurve != xbassCustomCurve {
            return true
        }
        if saved.spatial != spatialParameters { return true }
        return false
    }

    public var isZH3Connected: Bool { zh3Device != nil || usbInfo.isConnected }

    public var isAnyDSPEnabled: Bool {
        xbassEnabled || (autoEqEnabled && activeAutoEqProfile != nil) || spatialParameters.isAnyEffectActive
    }

    public var isDSPBridgeActive: Bool {
        guard isAnyDSPEnabled,
              let drvID = zh3AudioDriverDevice?.id,
              defaultOutputDeviceID == drvID else { return false }
        if isPreviewMode { return true }
        if case .xbassBridge = audioEngine.mode {
            return true
        }
        return false
    }

    public var isXBassBridgeActive: Bool {
        isDSPBridgeActive && xbassEnabled
    }

    public var activeDSPBadges: [String] {
        var badges: [String] = []
        if autoEqEnabled, let eq = activeAutoEqProfile {
            badges.append(eq.name)
        }
        if xbassEnabled {
            badges.append("XBass+")
        }
        if spatialParameters.roomEnabled && spatialParameters.roomMix > 0.001 {
            badges.append(spatialParameters.roomPreset.title)
        }
        if spatialParameters.crossfeedAmount > 0.001 {
            badges.append("Crossfeed")
        }
        if abs(spatialParameters.stereoWidth - 1.0) > 0.01 {
            badges.append("Width \(Int((spatialParameters.stereoWidth * 100).rounded()))%")
        }
        return badges
    }

    public var isZH3RoutedAsOutput: Bool {
        if let zh3ID = zh3Device?.id, defaultOutputDeviceID == zh3ID {
            return true
        }
        return isDSPBridgeActive
    }

    public var activeOutputDisplayName: String {
        if let zh3 = zh3Device, defaultOutputDeviceID == zh3.id {
            return "\(zh3.name) (Direct)"
        }
        if let drv = zh3AudioDriverDevice, defaultOutputDeviceID == drv.id {
            if isDSPBridgeActive {
                return xbassEnabled ? "Fosi Audio ZH3 (DSP · XBass+)" : "Fosi Audio ZH3 (DSP)"
            }
            return drv.name
        }
        if let match = outputDevices.first(where: { $0.id == defaultOutputDeviceID }) {
            return match.name
        }
        if let fallback = CoreAudioHelper.deviceInfo(for: defaultOutputDeviceID) {
            return fallback.name
        }
        return "No Active Output"
    }

    public var xbassParameters: XBassParameters {
        XBassParameters(
            enabled: xbassEnabled,
            profile: xbassProfile,
            intensity: xbassIntensity,
            analogDrive: xbassAnalogDrive,
            autoHeadroom: xbassAutoHeadroom,
            sampleRate: currentSampleRate,
            customCurve: xbassCustomCurve
        )
    }

    public var autoEqParameters: AutoEqParameters {
        AutoEqParameters(
            enabled: autoEqEnabled,
            strength: autoEqStrength,
            profile: activeAutoEqProfile,
            sampleRate: currentSampleRate
        )
    }

    public var menuBarTitle: String? {
        switch menuBarStyle {
        case .iconOnly:
            return nil
        case .iconAndRate:
            guard isZH3Connected else { return nil }
            let rate = CoreAudioHelper.formatCompactRateLabel(currentSampleRate)
            if isXBassBridgeActive {
                return "\(rate) XB+"
            }
            if isDSPBridgeActive {
                return "\(rate) DSP"
            }
            return rate
        }
    }

    // MARK: - Private Internals
    private let settings: AppSettings
    private let isPreviewMode: Bool
    private let usbMonitor = ZH3USBMonitor()
    private let autoEqService = AutoEqService()
    private var autoEqCatalog: [AutoEqIndexEntry] = AutoEqService.starterCatalog
    private let audioEngine: ZH3AudioEngine

    private var fallbackOutputDeviceUID: String?
    private var previousZH3Connected: Bool = false
    private var isApplyingInternalRouting: Bool = false

    private var systemDevicesListener: AudioObjectPropertyListenerBlock?
    private var defaultOutListener: AudioObjectPropertyListenerBlock?
    private var zh3ListenerDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var zh3RateListener: AudioObjectPropertyListenerBlock?
    private var zh3RunningListener: AudioObjectPropertyListenerBlock?
    private var zh3StreamID: AudioStreamID = kAudioObjectUnknown
    private var zh3FormatListener: AudioObjectPropertyListenerBlock?

    public init(settings: AppSettings = AppSettings(), previewOnly: Bool = false) {
        self.settings = settings
        self.isPreviewMode = previewOnly
        self.preferIntegerFormat = settings.preferIntegerFormat
        self.autoSwitchOnConnect = settings.autoSwitchOnConnect
        self.keepAliveEnabled = settings.keepAlive
        self.menuBarStyle = settings.menuBarStyle
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        self.selectedTabRawValue = settings.selectedTabRawValue

        self.xbassEnabled = settings.xbassEnabled
        self.xbassProfile = settings.xbassProfile
        self.xbassIntensity = settings.xbassIntensity
        self.xbassAnalogDrive = settings.xbassAnalogDrive
        self.xbassAutoHeadroom = settings.xbassAutoHeadroom
        self.xbassCustomCurve = settings.xbassCustomCurve
        self.savedProfiles = settings.savedProfiles
        self.activeSavedProfileID = settings.activeSavedProfileID

        self.autoEqEnabled = settings.autoEqEnabled
        self.autoEqStrength = settings.autoEqStrength
        self.activeAutoEqProfile = settings.autoEqProfile
        self.spatialParameters = settings.spatialParameters

        let initialParams = XBassParameters(
            enabled: settings.xbassEnabled,
            profile: settings.xbassProfile,
            intensity: settings.xbassIntensity,
            analogDrive: settings.xbassAnalogDrive,
            autoHeadroom: settings.xbassAutoHeadroom,
            sampleRate: settings.preferredSampleRate ?? 48000.0,
            customCurve: settings.xbassCustomCurve
        )
        let initialAutoEq = AutoEqParameters(
            enabled: settings.autoEqEnabled,
            strength: settings.autoEqStrength,
            profile: settings.autoEqProfile,
            sampleRate: settings.preferredSampleRate ?? 48000.0
        )
        let processor = XBassDSPProcessor(
            parameters: initialParams,
            autoEq: initialAutoEq,
            spatial: settings.spatialParameters
        )
        self.audioEngine = ZH3AudioEngine(dspProcessor: processor)

        if previewOnly { return }

        installSystemListeners()
        refreshAudioDevices(isInitialScan: true)

        usbMonitor.start { [weak self] info in
            guard let self else { return }
            if self.usbInfo != info {
                self.usbInfo = info
            }
            self.refreshAudioDevices()
        }

        if let zh3 = zh3Device {
            // Re-apply persisted hardware format preferences immediately on launch
            if let rate = settings.preferredSampleRate, abs(currentSampleRate - rate) > 0.5 {
                setSampleRate(rate, targetDeviceID: zh3.id)
            }
            if let bits = settings.preferredBitDepth, currentBitDepth != bits {
                setBitDepth(bits, targetDeviceID: zh3.id)
            } else {
                let rate = CoreAudioHelper.nominalSampleRate(zh3.id) ?? currentSampleRate
                applyBitDepthToStream(currentBitDepth, zh3ID: zh3.id, rate: rate, allowNonMixable: !isAnyDSPEnabled && preferIntegerFormat)
            }

            if isAnyDSPEnabled {
                if let drv = zh3AudioDriverDevice,
                   (defaultOutputDeviceID == zh3.id || defaultOutputDeviceID == drv.id || autoSwitchOnConnect) {
                    activateXBassBridge(zh3: zh3, driver: drv)
                }
            } else if autoSwitchOnConnect && defaultOutputDeviceID != zh3.id {
                routeDirectToZH3()
            } else if keepAliveEnabled && defaultOutputDeviceID == zh3.id {
                audioEngine.startKeepAlive(zh3ID: zh3.id)
            }
        }

        // Silently verify/refresh active AutoEQ headphone curve live from GitHub on startup
        if activeAutoEqProfile != nil {
            Task { [weak self] in
                await self?.refreshActiveAutoEqProfileLive()
            }
        }
    }

    public static func makeShowcasePreview(autoEqProfile: AutoEqProfile? = nil) -> ZH3Controller {
        let suiteName = "com.fosizh3.preview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        let settings = AppSettings(defaults: defaults)
        let controller = ZH3Controller(settings: settings, previewOnly: true)

        let zh3 = AudioDeviceInfo(
            id: 101,
            uid: "Fosi Audio ZH3",
            name: "Fosi Audio ZH3",
            manufacturer: "Fosi Audio",
            transportType: kAudioDeviceTransportTypeUSB,
            hasOutput: true,
            hasInput: false,
            supportsVolume: false,
            supportsMute: false
        )
        let speakers = AudioDeviceInfo(
            id: 103,
            uid: "BuiltInSpeakerDevice",
            name: "MacBook Pro Speakers",
            manufacturer: "Apple Inc.",
            transportType: kAudioDeviceTransportTypeBuiltIn,
            hasOutput: true,
            hasInput: false,
            supportsVolume: true,
            supportsMute: true
        )
        let drv = AudioDeviceInfo(
            id: 102,
            uid: "ZH3Audio_UID",
            name: "ZH3 Audio",
            manufacturer: "Fosi ZH3",
            transportType: kAudioDeviceTransportTypeVirtual,
            hasOutput: true,
            hasInput: false,
            supportsVolume: false,
            supportsMute: false
        )

        controller.usbInfo = ZH3USBInfo(
            isConnected: true,
            vendorID: 0x152A,
            productID: 0x889B,
            firmwareVersion: "v1.15",
            linkSpeedMbps: 480,
            locationID: 0x01100000
        )
        controller.zh3Device = zh3
        controller.zh3AudioDriverDevice = drv
        controller.outputDevices = [zh3, speakers]
        controller.defaultOutputDeviceID = drv.id
        controller.currentSampleRate = 96000
        controller.availableSampleRates = [44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000, 705600, 768000]
        controller.currentBitDepth = 32
        controller.availableBitDepths = [24, 32]
        controller.isCurrentNonMixable = false
        controller.clockSourceName = "Fosi Internal Clock"
        controller.isZH3ActiveStream = true
        controller.isHALDriverInstalled = true
        controller.isHALDriverFilePresent = true
        controller.installedDriverVersion = "4"
        controller.bundledDriverVersion = "4"
        controller.needsHALDriverUpdate = false
        controller.preferIntegerFormat = true
        controller.autoSwitchOnConnect = true
        controller.keepAliveEnabled = false

        controller.activeAutoEqProfile = autoEqProfile
        controller.autoEqEnabled = (autoEqProfile != nil)
        controller.autoEqStrength = 1.0
        controller.autoEqCatalogCount = 8852
        controller.hasLiveAutoEqCatalog = true
        controller.xbassEnabled = true
        controller.xbassProfile = .zenAir
        controller.xbassIntensity = 1.0
        controller.xbassAnalogDrive = 0.25
        controller.xbassAutoHeadroom = true

        var sp = RoomSpatialParameters()
        sp.roomEnabled = true
        sp.roomPreset = .largeRoom
        sp.roomMix = 0.24
        sp.roomDamping = 0.35
        sp.crossfeedAmount = 0.35
        sp.stereoWidth = 1.15
        controller.spatialParameters = sp

        let profile1 = SavedProfile(
            name: "HD 650 Late Night",
            autoEqEnabled: autoEqProfile != nil,
            autoEqStrength: 1.0,
            autoEqProfile: autoEqProfile,
            xbassEnabled: true,
            profile: .zenAir,
            intensity: 1.0,
            analogDrive: 0.25,
            autoHeadroom: true,
            customCurve: XBassCustomCurve(),
            spatial: sp
        )
        let profile2 = SavedProfile(
            name: "Neutral Studio",
            autoEqEnabled: autoEqProfile != nil,
            autoEqStrength: 1.0,
            autoEqProfile: autoEqProfile,
            xbassEnabled: false,
            profile: .zenAir,
            intensity: 1.0,
            analogDrive: 0.0,
            autoHeadroom: true,
            customCurve: XBassCustomCurve(),
            spatial: RoomSpatialParameters()
        )
        controller.savedProfiles = [profile1, profile2]
        controller.activeSavedProfileID = profile1.id
        return controller
    }

    public func shutdown() {
        settings.synchronize()
        let currentDefault = CoreAudioHelper.defaultOutputDeviceID()
        let driverID = zh3AudioDriverDevice?.id
        audioEngine.stop()

        // Never leave macOS DefaultOutput pointing at the virtual bridge when ZH3Control exits.
        if let driverID, currentDefault == driverID {
            isApplyingInternalRouting = true
            if let zh3 = zh3Device {
                CoreAudioHelper.setDefaultOutputDevice(zh3.id, includeSystem: true)
            } else {
                restoreFallbackOrSpeakers()
            }
            isApplyingInternalRouting = false
        }

        removeAllListeners()
        usbMonitor.stop()
    }

    public func setSelectedTab(_ rawValue: String) {
        if selectedTabRawValue != rawValue {
            selectedTabRawValue = rawValue
        }
        settings.selectedTabRawValue = rawValue
    }

    /// Reclaims transient AutoEQ catalog search memory when the popover closes, keeping idle footprint tiny.
    public func trimIdleMemory() {
        autoEqSearchQuery = ""
        autoEqSearchResults = AutoEqService.starterCatalog
        if hasLiveAutoEqCatalog {
            autoEqCatalog = AutoEqService.starterCatalog
            hasLiveAutoEqCatalog = false
        }
    }

    // MARK: - Device Refresh & Hot-Plug
    public func refreshAudioDevices(isInitialScan: Bool = false) {
        if isPreviewMode { return }
        let all = CoreAudioHelper.allDevices()
        let foundDriver = all.first { $0.isZH3AudioDriver && $0.hasOutput }
        if zh3AudioDriverDevice != foundDriver {
            self.zh3AudioDriverDevice = foundDriver
        }
        let installedPath = "/Library/Audio/Plug-Ins/HAL/ZH3Audio.driver"
        let filePresent = FileManager.default.fileExists(atPath: installedPath)
        if isHALDriverFilePresent != filePresent {
            self.isHALDriverFilePresent = filePresent
        }
        let driverInstalled = (foundDriver != nil)
        if isHALDriverInstalled != driverInstalled {
            self.isHALDriverInstalled = driverInstalled
        }
        let installedVer = filePresent ? Self.readDriverBundleVersion(at: installedPath) : nil
        let bundledVer = resolveBundledDriverPath().flatMap { Self.readDriverBundleVersion(at: $0) }
        if installedDriverVersion != installedVer { self.installedDriverVersion = installedVer }
        if bundledDriverVersion != bundledVer { self.bundledDriverVersion = bundledVer }
        let updateNeeded: Bool
        if let bStr = bundledVer, let bNum = Int(bStr) {
            let iNum = installedVer.flatMap(Int.init) ?? 0
            updateNeeded = filePresent && (iNum < bNum)
        } else {
            updateNeeded = false
        }
        if needsHALDriverUpdate != updateNeeded {
            self.needsHALDriverUpdate = updateNeeded
        }

        let visibleOutputs = all.filter { $0.hasOutput && !$0.isZH3AudioDriver && !$0.isBlackHole }
        let sortedVisible = Self.sortedOutputDevices(visibleOutputs)
        if outputDevices != sortedVisible {
            self.outputDevices = sortedVisible
        }

        let foundZH3 = all.first { $0.isFosiZH3 && $0.hasOutput }
        let wasConnected = self.zh3Device != nil
        if zh3Device != foundZH3 {
            self.zh3Device = foundZH3
        }
        let currentDefOut = CoreAudioHelper.defaultOutputDeviceID()
        if defaultOutputDeviceID != currentDefOut {
            self.defaultOutputDeviceID = currentDefOut
        }

        if let cur = all.first(where: { $0.id == currentDefOut }),
           !cur.isFosiZH3,
           !cur.isZH3AudioDriver,
           !cur.isBlackHole {
            fallbackOutputDeviceUID = cur.uid
        } else if fallbackOutputDeviceUID == nil {
            fallbackOutputDeviceUID = visibleOutputs.first(where: { $0.isBuiltIn })?.uid
                ?? visibleOutputs.first(where: { !$0.isFosiZH3 && !$0.isVirtual })?.uid
                ?? visibleOutputs.first(where: { !$0.isFosiZH3 })?.uid
        }

        if let zh3 = foundZH3 {
            updateZH3Listeners(deviceID: zh3.id)
            refreshZH3HardwareState(zh3.id)
        } else {
            updateZH3Listeners(deviceID: kAudioObjectUnknown)
        }

        let nowConnected = foundZH3 != nil
        if !isInitialScan && nowConnected && !wasConnected && previousZH3Connected == false {
            if let rate = settings.preferredSampleRate, let zh3 = foundZH3 {
                setSampleRate(rate, targetDeviceID: zh3.id)
            }
            if let bits = settings.preferredBitDepth, let zh3 = foundZH3 {
                setBitDepth(bits, targetDeviceID: zh3.id)
            }
            if autoSwitchOnConnect, let zh3 = foundZH3 {
                if isAnyDSPEnabled, let drv = foundDriver {
                    activateXBassBridge(zh3: zh3, driver: drv)
                } else {
                    routeDirectToZH3()
                }
            }
        } else if !nowConnected && wasConnected {
            audioEngine.stop()
            if currentDefOut == kAudioObjectUnknown || currentDefOut == foundDriver?.id {
                restoreFallbackOrSpeakers()
            }
            statusMessage = "Fosi Audio ZH3 disconnected"
        }

        // Manage bridge / keepAlive state WITHOUT wiping persisted DSP preferences
        if !isApplyingInternalRouting, let zh3 = foundZH3 {
            if isAnyDSPEnabled, let drv = foundDriver, currentDefOut == drv.id {
                if case .xbassBridge = audioEngine.mode {
                    // Already bridging
                } else {
                    activateXBassBridge(zh3: zh3, driver: drv)
                }
            } else if currentDefOut == zh3.id {
                if keepAliveEnabled && !isAnyDSPEnabled {
                    audioEngine.startKeepAlive(zh3ID: zh3.id)
                } else if !isAnyDSPEnabled {
                    audioEngine.stop()
                }
            } else if !isInitialScan && currentDefOut != kAudioObjectUnknown && currentDefOut != foundDriver?.id {
                // User switched macOS output to another device (e.g. Speakers / AirPods); pause bridge while keeping DSP settings intact
                audioEngine.stop()
            }
        }

        previousZH3Connected = nowConnected
    }

    public static func sortedOutputDevices(_ devices: [AudioDeviceInfo]) -> [AudioDeviceInfo] {
        devices.sorted { lhs, rhs in
            let r1 = sortRank(lhs)
            let r2 = sortRank(rhs)
            if r1 != r2 { return r1 < r2 }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func sortRank(_ device: AudioDeviceInfo) -> Int {
        if device.isFosiZH3 { return 0 }
        if device.isBuiltIn { return 1 }
        if device.isUSB { return 2 }
        if device.isDisplayPort { return 3 }
        return 4
    }

    private func refreshZH3HardwareState(_ zh3ID: AudioDeviceID) {
        let rate = CoreAudioHelper.nominalSampleRate(zh3ID) ?? 44100
        let rateChanged = abs(currentSampleRate - rate) > 0.5
        if rateChanged { self.currentSampleRate = rate }

        let availRates = CoreAudioHelper.availableSampleRates(zh3ID)
        if availableSampleRates != availRates { self.availableSampleRates = availRates }

        let clockName = CoreAudioHelper.clockSourceName(zh3ID) ?? "Fosi Internal Clock"
        if clockSourceName != clockName { self.clockSourceName = clockName }

        let running = CoreAudioHelper.isDeviceRunningSomewhere(zh3ID)
        if isZH3ActiveStream != running { self.isZH3ActiveStream = running }

        if let stream = CoreAudioHelper.outputStreams(zh3ID).first {
            if let fmt = CoreAudioHelper.currentPhysicalFormat(for: stream) {
                if currentBitDepth != fmt.mBitsPerChannel {
                    self.currentBitDepth = fmt.mBitsPerChannel
                }
                let nonMix = (fmt.mFormatFlags & kAudioFormatFlagIsNonMixable) != 0
                if isCurrentNonMixable != nonMix {
                    self.isCurrentNonMixable = nonMix
                }
            }
            let avail = CoreAudioHelper.availablePhysicalFormats(for: stream)
            let depths = Array(Set(avail.map { $0.bitsPerChannel })).filter { $0 > 0 }.sorted()
            if !depths.isEmpty && availableBitDepths != depths {
                self.availableBitDepths = depths
            }
        }
        if rateChanged {
            syncDSPParameters()
        }
    }

    // MARK: - Output Routing
    public func routeDirectToZH3() {
        guard let zh3 = zh3Device else {
            statusMessage = "Fosi Audio ZH3 is not connected."
            return
        }
        statusMessage = nil

        if isAnyDSPEnabled, let drv = zh3AudioDriverDevice {
            activateXBassBridge(zh3: zh3, driver: drv)
            return
        }

        switchToDirectHardwareOutput(zh3: zh3)
    }

    public func routeBitPerfectBypass() {
        disableAllDSPToggles()
        if let zh3 = zh3Device {
            switchToDirectHardwareOutput(zh3: zh3)
        }
    }

    private func switchToDirectHardwareOutput(zh3: AudioDeviceInfo) {
        isApplyingInternalRouting = true
        defer { isApplyingInternalRouting = false }

        audioEngine.stop()
        let rate = CoreAudioHelper.nominalSampleRate(zh3.id) ?? currentSampleRate
        applyBitDepthToStream(currentBitDepth, zh3ID: zh3.id, rate: rate, allowNonMixable: preferIntegerFormat)

        let status = CoreAudioHelper.setDefaultOutputDevice(zh3.id, includeSystem: true)
        self.defaultOutputDeviceID = CoreAudioHelper.defaultOutputDeviceID()
        if status != noErr {
            statusMessage = "Failed to switch output to Fosi Audio ZH3 (OSStatus \(status))."
        }

        if keepAliveEnabled {
            audioEngine.startKeepAlive(zh3ID: zh3.id)
        }
    }

    public func selectOutputDevice(_ device: AudioDeviceInfo) {
        statusMessage = nil
        if device.isFosiZH3 {
            routeDirectToZH3()
            return
        }

        isApplyingInternalRouting = true
        defer { isApplyingInternalRouting = false }

        audioEngine.stop()
        fallbackOutputDeviceUID = device.uid
        let status = CoreAudioHelper.setDefaultOutputDevice(device.id, includeSystem: true)
        self.defaultOutputDeviceID = CoreAudioHelper.defaultOutputDeviceID()
        if status != noErr {
            statusMessage = "Failed to switch output to \(device.name) (OSStatus \(status))."
        }
    }

    private func restoreFallbackOrSpeakers() {
        let all = CoreAudioHelper.allDevices()
        if let uid = fallbackOutputDeviceUID,
           let target = all.first(where: { $0.uid == uid && $0.hasOutput && !$0.isZH3AudioDriver && !$0.isBlackHole }) {
            CoreAudioHelper.setDefaultOutputDevice(target.id, includeSystem: true)
            self.defaultOutputDeviceID = CoreAudioHelper.defaultOutputDeviceID()
        } else if let builtIn = all.first(where: { $0.isBuiltIn && $0.hasOutput }) {
            CoreAudioHelper.setDefaultOutputDevice(builtIn.id, includeSystem: true)
            self.defaultOutputDeviceID = CoreAudioHelper.defaultOutputDeviceID()
        }
    }

    // MARK: - Independent DSP Modules (AutoEQ + XBass+ + Spatial)
    public func setXBassEnabled(_ enabled: Bool) {
        statusMessage = nil
        if enabled {
            guard ensureDriverReadyForDSP() else {
                xbassEnabled = false
                settings.xbassEnabled = false
                syncDSPParameters()
                return
            }
        }
        xbassEnabled = enabled
        settings.xbassEnabled = enabled
        syncDSPParameters()
        syncDSPBridgeRouting()
    }

    public func setAutoEqEnabled(_ enabled: Bool) {
        statusMessage = nil
        if enabled {
            guard ensureDriverReadyForDSP() else {
                autoEqEnabled = false
                settings.autoEqEnabled = false
                syncDSPParameters()
                return
            }
        }
        autoEqEnabled = enabled
        settings.autoEqEnabled = enabled
        syncDSPParameters()
        syncDSPBridgeRouting()
    }

    public func setAutoEqStrength(_ value: Double) {
        let clamped = min(1.5, max(0.0, value))
        autoEqStrength = clamped
        settings.autoEqStrength = clamped
        syncDSPParameters()
    }

    public func clearAutoEqProfile() {
        autoEqEnabled = false
        activeAutoEqProfile = nil
        settings.autoEqEnabled = false
        settings.autoEqProfile = nil
        syncDSPParameters()
        syncDSPBridgeRouting()
    }

    public func updateAutoEqSearchQuery(_ query: String) {
        autoEqSearchQuery = query
        autoEqSearchResults = AutoEqParser.search(autoEqCatalog, query: query, limit: 45)
    }

    public func ensureAutoEqCatalogLoaded() {
        guard !hasLiveAutoEqCatalog && !isSyncingAutoEqCatalog else { return }
        Task { [weak self] in
            await self?.syncAutoEqCatalog(force: true)
        }
    }

    public func syncAutoEqCatalog(force: Bool = true) async {
        guard !isSyncingAutoEqCatalog else { return }
        isSyncingAutoEqCatalog = true
        autoEqError = nil
        do {
            let entries = try await autoEqService.syncFullCatalog(force: force)
            self.autoEqCatalog = entries
            self.autoEqCatalogCount = entries.count
            self.hasLiveAutoEqCatalog = true
            self.autoEqSearchResults = AutoEqParser.search(entries, query: self.autoEqSearchQuery, limit: 45)
        } catch {
            self.autoEqError = error.localizedDescription
        }
        isSyncingAutoEqCatalog = false
    }

    public func selectAutoEqEntry(_ entry: AutoEqIndexEntry) {
        autoEqError = nil
        isFetchingAutoEqProfile = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let profile = try await self.autoEqService.fetchProfile(for: entry)
                self.activeAutoEqProfile = profile
                self.settings.autoEqProfile = profile
                if self.ensureDriverReadyForDSP(silent: true) {
                    self.autoEqEnabled = true
                    self.settings.autoEqEnabled = true
                }
                self.syncDSPParameters()
                self.syncDSPBridgeRouting()
            } catch {
                self.autoEqError = error.localizedDescription
            }
            self.isFetchingAutoEqProfile = false
        }
    }

    public func refreshActiveAutoEqProfileLive() async {
        guard let current = activeAutoEqProfile else { return }
        do {
            let latest = try await autoEqService.fetchProfile(for: current.asIndexEntry())
            if latest != activeAutoEqProfile {
                self.activeAutoEqProfile = latest
                self.settings.autoEqProfile = latest
                self.syncDSPParameters()
            }
        } catch {
            // Keep persisted AutoEQ profile if offline on startup
        }
    }

    public func setSpatialParameters(_ next: RoomSpatialParameters) {
        statusMessage = nil
        let clamped = next.clamped()
        if clamped.isAnyEffectActive && !isAnyDSPEnabled {
            guard ensureDriverReadyForDSP() else {
                var off = clamped
                off.roomEnabled = false
                off.crossfeedAmount = 0.0
                off.stereoWidth = 1.0
                off.balance = 0.0
                off.monoEnabled = false
                off.outputTrimDB = 0.0
                spatialParameters = off
                settings.spatialParameters = off
                syncDSPParameters()
                return
            }
        }
        spatialParameters = clamped
        settings.spatialParameters = clamped
        syncDSPParameters()
        syncDSPBridgeRouting()
    }

    public func resetSpatialParameters() {
        setSpatialParameters(RoomSpatialParameters())
    }

    private func ensureDriverReadyForDSP(silent: Bool = false) -> Bool {
        guard zh3Device != nil else {
            if !silent {
                statusMessage = "Connect Fosi Audio ZH3 to enable DSP."
            }
            return false
        }
        let driver = zh3AudioDriverDevice ?? CoreAudioHelper.allDevices().first { $0.isZH3AudioDriver && $0.hasOutput }
        self.zh3AudioDriverDevice = driver
        self.isHALDriverInstalled = (driver != nil)
        guard driver != nil else {
            if !silent {
                statusMessage = "Install the mic-free ZH3 Audio driver to enable DSP."
            }
            return false
        }
        return true
    }

    private func disableAllDSPToggles() {
        xbassEnabled = false
        autoEqEnabled = false
        var sp = spatialParameters
        sp.roomEnabled = false
        sp.crossfeedAmount = 0.0
        sp.stereoWidth = 1.0
        sp.balance = 0.0
        sp.monoEnabled = false
        sp.outputTrimDB = 0.0
        spatialParameters = sp

        settings.xbassEnabled = false
        settings.autoEqEnabled = false
        settings.spatialParameters = sp
        syncDSPParameters()
    }

    private func syncDSPBridgeRouting() {
        if isAnyDSPEnabled {
            guard let zh3 = zh3Device,
                  let drv = zh3AudioDriverDevice ?? CoreAudioHelper.allDevices().first(where: { $0.isZH3AudioDriver && $0.hasOutput }) else {
                return
            }
            self.zh3AudioDriverDevice = drv
            self.isHALDriverInstalled = true
            activateXBassBridge(zh3: zh3, driver: drv)
            return
        }

        isApplyingInternalRouting = true
        defer { isApplyingInternalRouting = false }

        let wasOnDriver = (defaultOutputDeviceID == zh3AudioDriverDevice?.id)
        audioEngine.stop()

        if let zh3 = zh3Device, (wasOnDriver || defaultOutputDeviceID == zh3.id) {
            let rate = CoreAudioHelper.nominalSampleRate(zh3.id) ?? currentSampleRate
            applyBitDepthToStream(currentBitDepth, zh3ID: zh3.id, rate: rate, allowNonMixable: preferIntegerFormat)
            CoreAudioHelper.setDefaultOutputDevice(zh3.id, includeSystem: true)
            self.defaultOutputDeviceID = CoreAudioHelper.defaultOutputDeviceID()
            if keepAliveEnabled {
                audioEngine.startKeepAlive(zh3ID: zh3.id)
            }
        }
    }

    public func setXBassProfile(_ profile: XBassProfile) {
        xbassProfile = profile
        settings.xbassProfile = profile
        syncDSPParameters()
    }

    public func setXBassIntensity(_ value: Double) {
        let clamped = min(1.50, max(0.25, value))
        xbassIntensity = clamped
        settings.xbassIntensity = clamped
        syncDSPParameters()
    }

    public func setXBassAnalogDrive(_ value: Double) {
        let clamped = min(1.0, max(0.0, value))
        xbassAnalogDrive = clamped
        settings.xbassAnalogDrive = clamped
        syncDSPParameters()
    }

    public func setXBassAutoHeadroom(_ enabled: Bool) {
        xbassAutoHeadroom = enabled
        settings.xbassAutoHeadroom = enabled
        syncDSPParameters()
    }

    public func setXBassCustomCurve(_ curve: XBassCustomCurve) {
        let clamped = curve.clamped()
        xbassCustomCurve = clamped
        settings.xbassCustomCurve = clamped
        if xbassProfile != .custom {
            xbassProfile = .custom
            settings.xbassProfile = .custom
        }
        syncDSPParameters()
    }

    public func resetCustomCurveToDefault() {
        setXBassCustomCurve(XBassCustomCurve())
    }

    // MARK: - Independent Saved Sound Profiles
    public func saveCurrentProfile(named rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var list = savedProfiles
        let saved: SavedProfile
        if let idx = list.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            saved = SavedProfile(
                id: list[idx].id,
                name: trimmed,
                autoEqEnabled: autoEqEnabled,
                autoEqStrength: autoEqStrength,
                autoEqProfile: activeAutoEqProfile,
                xbassEnabled: xbassEnabled,
                profile: xbassProfile,
                intensity: xbassIntensity,
                analogDrive: xbassAnalogDrive,
                autoHeadroom: xbassAutoHeadroom,
                customCurve: xbassCustomCurve,
                spatial: spatialParameters
            )
            list[idx] = saved
        } else {
            saved = SavedProfile(
                name: trimmed,
                autoEqEnabled: autoEqEnabled,
                autoEqStrength: autoEqStrength,
                autoEqProfile: activeAutoEqProfile,
                xbassEnabled: xbassEnabled,
                profile: xbassProfile,
                intensity: xbassIntensity,
                analogDrive: xbassAnalogDrive,
                autoHeadroom: xbassAutoHeadroom,
                customCurve: xbassCustomCurve,
                spatial: spatialParameters
            )
            list.append(saved)
        }

        savedProfiles = list
        settings.savedProfiles = list
        activeSavedProfileID = saved.id
        settings.activeSavedProfileID = saved.id
    }

    public func saveCurrentXBassProfile(named rawName: String) {
        saveCurrentProfile(named: rawName)
    }

    public func updateActiveSavedProfile() {
        guard let id = activeSavedProfileID,
              let idx = savedProfiles.firstIndex(where: { $0.id == id }) else {
            return
        }
        var list = savedProfiles
        list[idx] = SavedProfile(
            id: id,
            name: list[idx].name,
            autoEqEnabled: autoEqEnabled,
            autoEqStrength: autoEqStrength,
            autoEqProfile: activeAutoEqProfile,
            xbassEnabled: xbassEnabled,
            profile: xbassProfile,
            intensity: xbassIntensity,
            analogDrive: xbassAnalogDrive,
            autoHeadroom: xbassAutoHeadroom,
            customCurve: xbassCustomCurve,
            spatial: spatialParameters
        )
        savedProfiles = list
        settings.savedProfiles = list
    }

    public func applySavedProfile(_ saved: SavedProfile) {
        let driverOK = ensureDriverReadyForDSP(silent: true)

        activeAutoEqProfile = saved.autoEqProfile
        autoEqStrength = saved.autoEqStrength
        autoEqEnabled = saved.autoEqEnabled && (saved.autoEqProfile != nil) && driverOK

        xbassProfile = saved.profile
        xbassIntensity = saved.intensity
        xbassAnalogDrive = saved.analogDrive
        xbassAutoHeadroom = saved.autoHeadroom
        xbassCustomCurve = saved.customCurve
        xbassEnabled = saved.xbassEnabled && driverOK

        var nextSpatial = saved.spatial
        if nextSpatial.isAnyEffectActive && !driverOK {
            nextSpatial.roomEnabled = false
            nextSpatial.crossfeedAmount = 0.0
            nextSpatial.stereoWidth = 1.0
            nextSpatial.balance = 0.0
            nextSpatial.monoEnabled = false
            nextSpatial.outputTrimDB = 0.0
        }
        spatialParameters = nextSpatial

        activeSavedProfileID = saved.id

        settings.autoEqProfile = activeAutoEqProfile
        settings.autoEqStrength = autoEqStrength
        settings.autoEqEnabled = autoEqEnabled
        settings.xbassEnabled = xbassEnabled
        settings.xbassProfile = xbassProfile
        settings.xbassIntensity = xbassIntensity
        settings.xbassAnalogDrive = xbassAnalogDrive
        settings.xbassAutoHeadroom = xbassAutoHeadroom
        settings.xbassCustomCurve = xbassCustomCurve
        settings.spatialParameters = spatialParameters
        settings.activeSavedProfileID = saved.id

        syncDSPParameters()
        syncDSPBridgeRouting()

        if let eq = saved.autoEqProfile, autoEqEnabled {
            Task { [weak self] in
                await self?.refreshActiveAutoEqProfileLive()
            }
            _ = eq
        }
    }

    public func applySavedXBassProfile(_ saved: SavedProfile) {
        applySavedProfile(saved)
    }

    public func deleteSavedProfile(id: UUID) {
        var list = savedProfiles
        list.removeAll { $0.id == id }
        savedProfiles = list
        settings.savedProfiles = list
        if activeSavedProfileID == id {
            activeSavedProfileID = nil
            settings.activeSavedProfileID = nil
        }
    }

    public func deleteSavedXBassProfile(id: UUID) {
        deleteSavedProfile(id: id)
    }

    private func syncDSPParameters() {
        audioEngine.dspProcessor.updateParameters(xbassParameters)
        audioEngine.dspProcessor.updateAutoEq(autoEqParameters)
        audioEngine.dspProcessor.updateSpatial(spatialParameters)
    }

    private func activateXBassBridge(zh3: AudioDeviceInfo, driver: AudioDeviceInfo) {
        isApplyingInternalRouting = true
        defer { isApplyingInternalRouting = false }

        let zh3Rate = CoreAudioHelper.nominalSampleRate(zh3.id) ?? currentSampleRate
        applyBitDepthToStream(currentBitDepth, zh3ID: zh3.id, rate: zh3Rate, allowNonMixable: false)

        if let drvRate = CoreAudioHelper.nominalSampleRate(driver.id), abs(drvRate - zh3Rate) > 0.5 {
            CoreAudioHelper.setNominalSampleRate(driver.id, rate: zh3Rate)
        }
        CoreAudioHelper.setMuted(driver.id, muted: false)
        if let vol = CoreAudioHelper.volumeScalar(driver.id), vol < 0.05 {
            CoreAudioHelper.setVolumeScalar(driver.id, scalar: 1.0)
        }

        let bridgeStatus = audioEngine.startXBassBridge(
            zh3ID: zh3.id,
            zh3AudioDriverID: driver.id,
            sampleRate: zh3Rate
        )
        if bridgeStatus != noErr {
            statusMessage = "DSP bridge error (OSStatus \(bridgeStatus))."
            return
        }

        let routeStatus = CoreAudioHelper.setDefaultOutputDevice(driver.id, includeSystem: true)
        self.defaultOutputDeviceID = CoreAudioHelper.defaultOutputDeviceID()
        if routeStatus != noErr {
            statusMessage = "Failed to route audio through ZH3 Audio driver (OSStatus \(routeStatus))."
        }
    }

    public func installHALDriver() {
        guard !isInstallingHALDriver else { return }

        guard let driverSourcePath = resolveBundledDriverPath() else {
            statusMessage = "ZH3Audio.driver bundle not found. Run scripts/build_driver.sh."
            return
        }

        isInstallingHALDriver = true
        statusMessage = "Authorizing ZH3Audio.driver install…"

        let escapedSrc = driverSourcePath.replacingOccurrences(of: "'", with: "'\\''")
        let shellCmd = """
        rm -rf '/Library/Audio/Plug-Ins/HAL/ZH3Audio.driver' && \
        cp -R '\(escapedSrc)' '/Library/Audio/Plug-Ins/HAL/ZH3Audio.driver' && \
        xattr -cr '/Library/Audio/Plug-Ins/HAL/ZH3Audio.driver' && \
        chown -R root:wheel '/Library/Audio/Plug-Ins/HAL/ZH3Audio.driver' && \
        chmod -R 755 '/Library/Audio/Plug-Ins/HAL/ZH3Audio.driver' && \
        killall -9 coreaudiod || true
        """
        let appleScriptSource = "do shell script \"\(shellCmd.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var errorInfo: NSDictionary?
            let script = NSAppleScript(source: appleScriptSource)
            let result = script?.executeAndReturnError(&errorInfo)
            let succeeded = (result != nil && errorInfo == nil)
            let errorMessage = errorInfo?[NSAppleScript.errorMessage] as? String

            DispatchQueue.main.async {
                guard let self else { return }
                if !succeeded {
                    self.isInstallingHALDriver = false
                    self.refreshAudioDevices(isInitialScan: true)
                    if let errorMessage, !errorMessage.localizedCaseInsensitiveContains("cancel") {
                        self.statusMessage = "Driver install failed: \(errorMessage)"
                    } else {
                        self.statusMessage = "Driver install cancelled."
                    }
                    return
                }

                self.statusMessage = "Reloading CoreAudio plugins…"
                self.pollForLoadedHALDriver(attempt: 0)
            }
        }
    }

    private func pollForLoadedHALDriver(attempt: Int) {
        let delays: [TimeInterval] = [1.0, 1.0, 1.5, 1.5]
        let waitTime = delays[min(attempt, delays.count - 1)]

        DispatchQueue.main.asyncAfter(deadline: .now() + waitTime) { [weak self] in
            guard let self else { return }
            self.refreshAudioDevices(isInitialScan: true)

            if self.zh3AudioDriverDevice != nil {
                self.isInstallingHALDriver = false
                self.statusMessage = nil
                self.syncDSPBridgeRouting()
            } else if attempt + 1 < delays.count {
                self.pollForLoadedHALDriver(attempt: attempt + 1)
            } else {
                self.isInstallingHALDriver = false
                self.statusMessage = "CoreAudio did not load ZH3Audio.driver (check signing)."
            }
        }
    }

    private func resolveBundledDriverPath() -> String? {
        if let resURL = Bundle.main.resourceURL {
            let bundled = resURL.appendingPathComponent("ZH3Audio.driver").path
            if FileManager.default.fileExists(atPath: bundled) {
                return bundled
            }
        }
        let devPath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("ZH3Audio.driver").path
        if FileManager.default.fileExists(atPath: devPath) {
            return devPath
        }
        let bundleParent = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("ZH3Audio.driver").path
        if FileManager.default.fileExists(atPath: bundleParent) {
            return bundleParent
        }
        return nil
    }

    private static func readDriverBundleVersion(at driverPath: String) -> String? {
        let plistPath = URL(fileURLWithPath: driverPath).appendingPathComponent("Contents/Info.plist").path
        guard let dict = NSDictionary(contentsOfFile: plistPath) else { return nil }
        return dict["CFBundleVersion"] as? String
    }

    // MARK: - Hardware Sample Rate & Bit Depth
    public func setSampleRate(_ rate: Double, targetDeviceID: AudioDeviceID? = nil) {
        guard let zh3ID = targetDeviceID ?? zh3Device?.id else { return }
        statusMessage = nil
        settings.preferredSampleRate = rate

        let prevMode = audioEngine.mode
        if audioEngine.isRunning { audioEngine.stop() }

        let status = CoreAudioHelper.setNominalSampleRate(zh3ID, rate: rate)
        if status != noErr {
            statusMessage = "Failed to set sample rate (OSStatus \(status))."
        }

        let appliedRate = CoreAudioHelper.nominalSampleRate(zh3ID) ?? rate
        applyBitDepthToStream(
            currentBitDepth,
            zh3ID: zh3ID,
            rate: appliedRate,
            allowNonMixable: !isAnyDSPEnabled && preferIntegerFormat
        )
        if isAnyDSPEnabled, let drv = zh3AudioDriverDevice {
            CoreAudioHelper.setNominalSampleRate(drv.id, rate: appliedRate)
        }
        refreshZH3HardwareState(zh3ID)

        switch prevMode {
        case .stopped:
            break
        case .keepAlive(let id):
            audioEngine.startKeepAlive(zh3ID: id)
        case .xbassBridge(let id, let drvID):
            audioEngine.startXBassBridge(zh3ID: id, zh3AudioDriverID: drvID, sampleRate: appliedRate)
        }
    }

    public func setBitDepth(_ bits: UInt32, targetDeviceID: AudioDeviceID? = nil) {
        guard let zh3ID = targetDeviceID ?? zh3Device?.id else { return }
        statusMessage = nil
        settings.preferredBitDepth = bits

        let prevMode = audioEngine.mode
        if audioEngine.isRunning { audioEngine.stop() }

        let rate = CoreAudioHelper.nominalSampleRate(zh3ID) ?? currentSampleRate
        applyBitDepthToStream(
            bits,
            zh3ID: zh3ID,
            rate: rate,
            allowNonMixable: !isAnyDSPEnabled && preferIntegerFormat
        )
        refreshZH3HardwareState(zh3ID)

        switch prevMode {
        case .stopped:
            break
        case .keepAlive(let id):
            audioEngine.startKeepAlive(zh3ID: id)
        case .xbassBridge(let id, let drvID):
            audioEngine.startXBassBridge(zh3ID: id, zh3AudioDriverID: drvID, sampleRate: rate)
        }
    }

    public func setPreferIntegerFormat(_ enabled: Bool) {
        preferIntegerFormat = enabled
        settings.preferIntegerFormat = enabled
        if let zh3ID = zh3Device?.id {
            let rate = CoreAudioHelper.nominalSampleRate(zh3ID) ?? currentSampleRate
            applyBitDepthToStream(
                currentBitDepth,
                zh3ID: zh3ID,
                rate: rate,
                allowNonMixable: !isAnyDSPEnabled && enabled
            )
            refreshZH3HardwareState(zh3ID)
        }
    }

    private func applyBitDepthToStream(
        _ bits: UInt32,
        zh3ID: AudioDeviceID,
        rate: Double,
        allowNonMixable: Bool
    ) {
        guard let stream = CoreAudioHelper.outputStreams(zh3ID).first else { return }
        let options = CoreAudioHelper.availablePhysicalFormats(for: stream)
        if let match = AudioFormatOption.selectPreferred(
            from: options,
            sampleRate: rate,
            bitsPerChannel: bits,
            preferNonMixable: allowNonMixable
        ) {
            CoreAudioHelper.setPhysicalFormat(for: stream, format: match.asbd)
        }
    }

    // MARK: - Preferences
    public func setAutoSwitchOnConnect(_ enabled: Bool) {
        autoSwitchOnConnect = enabled
        settings.autoSwitchOnConnect = enabled
    }

    public func setKeepAliveEnabled(_ enabled: Bool) {
        keepAliveEnabled = enabled
        settings.keepAlive = enabled
        if isAnyDSPEnabled { return }
        if let zh3ID = zh3Device?.id, defaultOutputDeviceID == zh3ID, enabled {
            audioEngine.startKeepAlive(zh3ID: zh3ID)
        } else {
            audioEngine.stop()
        }
    }

    public func setMenuBarStyle(_ style: MenuBarDisplayStyle) {
        menuBarStyle = style
        settings.menuBarStyle = style
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            statusMessage = "Launch at Login requires running from /Applications/ZH3Control.app."
        }
    }

    // MARK: - CoreAudio Property Listeners
    private func installSystemListeners() {
        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshAudioDevices()
            }
        }
        systemDevicesListener = devBlock
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devAddr, DispatchQueue.main, devBlock)

        var defAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshAudioDevices()
            }
        }
        defaultOutListener = defBlock
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defAddr, DispatchQueue.main, defBlock)
    }

    private func updateZH3Listeners(deviceID: AudioDeviceID) {
        let streamID = deviceID != kAudioObjectUnknown ? (CoreAudioHelper.outputStreams(deviceID).first ?? kAudioObjectUnknown) : kAudioObjectUnknown
        if zh3ListenerDeviceID == deviceID && zh3StreamID == streamID { return }

        if zh3ListenerDeviceID != kAudioObjectUnknown {
            if let block = zh3RateListener {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyNominalSampleRate,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                AudioObjectRemovePropertyListenerBlock(zh3ListenerDeviceID, &addr, DispatchQueue.main, block)
            }
            if let runBlock = zh3RunningListener {
                var runAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                AudioObjectRemovePropertyListenerBlock(zh3ListenerDeviceID, &runAddr, DispatchQueue.main, runBlock)
            }
        }
        if zh3StreamID != kAudioObjectUnknown, let fmtBlock = zh3FormatListener {
            var fmtAddr = AudioObjectPropertyAddress(
                mSelector: kAudioStreamPropertyPhysicalFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(zh3StreamID, &fmtAddr, DispatchQueue.main, fmtBlock)
        }

        zh3ListenerDeviceID = deviceID
        zh3RateListener = nil
        zh3RunningListener = nil
        zh3StreamID = streamID
        zh3FormatListener = nil

        guard deviceID != kAudioObjectUnknown else { return }

        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let id = self.zh3Device?.id else { return }
                self.refreshZH3HardwareState(id)
                if self.isAnyDSPEnabled {
                    self.audioEngine.updateOutputSampleRate(self.currentSampleRate)
                    if let drv = self.zh3AudioDriverDevice {
                        CoreAudioHelper.setNominalSampleRate(drv.id, rate: self.currentSampleRate)
                    }
                }
            }
        }
        zh3RateListener = block
        AudioObjectAddPropertyListenerBlock(deviceID, &addr, DispatchQueue.main, block)

        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let runBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let id = self.zh3Device?.id else { return }
                let running = CoreAudioHelper.isDeviceRunningSomewhere(id)
                if self.isZH3ActiveStream != running {
                    self.isZH3ActiveStream = running
                }
            }
        }
        zh3RunningListener = runBlock
        AudioObjectAddPropertyListenerBlock(deviceID, &runAddr, DispatchQueue.main, runBlock)

        if streamID != kAudioObjectUnknown {
            var fmtAddr = AudioObjectPropertyAddress(
                mSelector: kAudioStreamPropertyPhysicalFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let fmtBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, let id = self.zh3Device?.id else { return }
                    self.refreshZH3HardwareState(id)
                }
            }
            zh3FormatListener = fmtBlock
            AudioObjectAddPropertyListenerBlock(streamID, &fmtAddr, DispatchQueue.main, fmtBlock)
        }
    }

    private func removeAllListeners() {
        if let block = systemDevicesListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
            systemDevicesListener = nil
        }
        if let block = defaultOutListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
            defaultOutListener = nil
        }
        updateZH3Listeners(deviceID: kAudioObjectUnknown)
    }
}
