import Foundation
import CoreAudio

public struct AudioDeviceInfo: Identifiable, Hashable, Sendable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let manufacturer: String
    public let transportType: UInt32
    public let hasOutput: Bool
    public let hasInput: Bool
    public let supportsVolume: Bool
    public let supportsMute: Bool

    public var isUSB: Bool { transportType == kAudioDeviceTransportTypeUSB }
    public var isVirtual: Bool { transportType == kAudioDeviceTransportTypeVirtual }
    public var isBuiltIn: Bool { transportType == kAudioDeviceTransportTypeBuiltIn }
    public var isDisplayPort: Bool { transportType == kAudioDeviceTransportTypeDisplayPort || transportType == kAudioDeviceTransportTypeHDMI }

    public var isFosiZH3: Bool {
        name.localizedCaseInsensitiveContains("Fosi Audio ZH3") ||
        uid.localizedCaseInsensitiveContains("Fosi Audio ZH3")
    }

    public var isZH3AudioDriver: Bool {
        uid == "ZH3Audio_UID" || name == "ZH3 Audio"
    }

    public var isBlackHole: Bool {
        name.localizedCaseInsensitiveContains("BlackHole") ||
        uid.localizedCaseInsensitiveContains("BlackHole")
    }
}

public struct AudioFormatOption: Identifiable, Hashable, Sendable {
    public let id: String
    public let sampleRate: Double
    public let bitsPerChannel: UInt32
    public let isNonMixable: Bool
    public let asbd: AudioStreamBasicDescription

    public init(asbd: AudioStreamBasicDescription) {
        self.asbd = asbd
        self.sampleRate = asbd.mSampleRate
        self.bitsPerChannel = asbd.mBitsPerChannel
        self.isNonMixable = (asbd.mFormatFlags & kAudioFormatFlagIsNonMixable) != 0
        self.id = "\(Int(asbd.mSampleRate))-\(asbd.mBitsPerChannel)-\(self.isNonMixable ? "int" : "mix")"
    }

    public static func == (lhs: AudioFormatOption, rhs: AudioFormatOption) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public static func selectPreferred(
        from options: [AudioFormatOption],
        sampleRate: Double,
        bitsPerChannel: UInt32,
        preferNonMixable: Bool
    ) -> AudioFormatOption? {
        options.first(where: {
            abs($0.sampleRate - sampleRate) < 1.0 &&
            $0.bitsPerChannel == bitsPerChannel &&
            $0.isNonMixable == preferNonMixable
        }) ?? options.first(where: {
            abs($0.sampleRate - sampleRate) < 1.0 &&
            $0.bitsPerChannel == bitsPerChannel &&
            !$0.isNonMixable
        }) ?? options.first(where: {
            abs($0.sampleRate - sampleRate) < 1.0 &&
            $0.bitsPerChannel == bitsPerChannel
        })
    }
}

public enum CoreAudioHelper {
    public static func allDevices() -> [AudioDeviceInfo] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids.compactMap { deviceInfo(for: $0) }
    }

    public static func deviceInfo(for deviceID: AudioDeviceID) -> AudioDeviceInfo? {
        guard deviceID != kAudioObjectUnknown else { return nil }
        let rawName = getStringProperty(deviceID, selector: kAudioObjectPropertyName)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let uid = getStringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID) else {
            return nil
        }
        let manufacturer = getStringProperty(deviceID, selector: kAudioObjectPropertyManufacturer)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let transport = getUInt32Property(deviceID, selector: kAudioDevicePropertyTransportType) ?? 0
        let name: String
        if !rawName.isEmpty {
            name = rawName
        } else if transport == kAudioDeviceTransportTypeDisplayPort {
            name = manufacturer.isEmpty ? "DisplayPort Audio" : "DisplayPort Audio (\(manufacturer))"
        } else if transport == kAudioDeviceTransportTypeHDMI {
            name = manufacturer.isEmpty ? "HDMI Audio" : "HDMI Audio (\(manufacturer))"
        } else {
            name = manufacturer.isEmpty ? "Audio Device #\(deviceID)" : "\(manufacturer) Audio"
        }
        let hasOut = streamCount(deviceID, scope: kAudioObjectPropertyScopeOutput) > 0
        let hasIn = streamCount(deviceID, scope: kAudioObjectPropertyScopeInput) > 0
        let supportsVol = hasSettableProperty(
            deviceID,
            selector: kAudioDevicePropertyVolumeScalar,
            scope: kAudioObjectPropertyScopeOutput,
            element: kAudioObjectPropertyElementMain
        )
        let supportsMute = hasSettableProperty(
            deviceID,
            selector: kAudioDevicePropertyMute,
            scope: kAudioObjectPropertyScopeOutput,
            element: kAudioObjectPropertyElementMain
        )
        return AudioDeviceInfo(
            id: deviceID,
            uid: uid,
            name: name,
            manufacturer: manufacturer,
            transportType: transport,
            hasOutput: hasOut,
            hasInput: hasIn,
            supportsVolume: supportsVol,
            supportsMute: supportsMute
        )
    }

    public static func defaultOutputDeviceID() -> AudioDeviceID {
        getUInt32Property(
            AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDefaultOutputDevice
        ) ?? kAudioObjectUnknown
    }

    @discardableResult
    public static func setDefaultOutputDevice(_ deviceID: AudioDeviceID, includeSystem: Bool = true) -> OSStatus {
        var dev = deviceID
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &dev
        )
        if includeSystem {
            var sysAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectSetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &sysAddr,
                0,
                nil,
                UInt32(MemoryLayout<AudioDeviceID>.size),
                &dev
            )
        }
        return status
    }

    public static func volumeScalar(_ deviceID: AudioDeviceID) -> Float32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return nil }
        var val: Float32 = 1.0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &val) == noErr else { return nil }
        return val
    }

    @discardableResult
    public static func setVolumeScalar(_ deviceID: AudioDeviceID, scalar: Float32) -> OSStatus {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return kAudioHardwareUnknownPropertyError }
        var val = min(1.0, max(0.0, scalar))
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
    }

    public static func isMuted(_ deviceID: AudioDeviceID) -> Bool {
        (getUInt32Property(deviceID, selector: kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput) ?? 0) != 0
    }

    @discardableResult
    public static func setMuted(_ deviceID: AudioDeviceID, muted: Bool) -> OSStatus {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return kAudioHardwareUnknownPropertyError }
        var val: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
    }

    public static func nominalSampleRate(_ deviceID: AudioDeviceID) -> Double? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &rate) == noErr else {
            return nil
        }
        return rate
    }

    @discardableResult
    public static func setNominalSampleRate(_ deviceID: AudioDeviceID, rate: Double) -> OSStatus {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var newRate: Float64 = rate
        return AudioObjectSetPropertyData(
            deviceID,
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<Float64>.size),
            &newRate
        )
    }

    public static func availableSampleRates(_ deviceID: AudioDeviceID) -> [Double] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: count)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &ranges) == noErr else {
            return []
        }
        return Array(Set(ranges.map { $0.mMinimum })).sorted()
    }

    public static func outputStreams(_ deviceID: AudioDeviceID) -> [AudioStreamID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioStreamID>.size
        var list = [AudioStreamID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &list) == noErr else {
            return []
        }
        return list
    }

    private static func streamCount(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr else {
            return 0
        }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    public static func currentPhysicalFormat(for streamID: AudioStreamID) -> AudioStreamBasicDescription? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyPhysicalFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(streamID, &addr, 0, nil, &size, &asbd) == noErr else {
            return nil
        }
        return asbd
    }

    public static func availablePhysicalFormats(for streamID: AudioStreamID) -> [AudioFormatOption] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyAvailablePhysicalFormats,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(streamID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioStreamRangedDescription>.size
        var ranged = [AudioStreamRangedDescription](repeating: AudioStreamRangedDescription(), count: count)
        guard AudioObjectGetPropertyData(streamID, &addr, 0, nil, &size, &ranged) == noErr else {
            return []
        }
        return ranged.map { AudioFormatOption(asbd: $0.mFormat) }
    }

    @discardableResult
    public static func setPhysicalFormat(for streamID: AudioStreamID, format: AudioStreamBasicDescription) -> OSStatus {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyPhysicalFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var fmt = format
        return AudioObjectSetPropertyData(
            streamID,
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &fmt
        )
    }

    public static func clockSourceName(_ deviceID: AudioDeviceID) -> String? {
        var ownedAddr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyOwnedObjects,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &ownedAddr, 0, nil, &size) == noErr, size > 0 else {
            return nil
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(deviceID, &ownedAddr, 0, nil, &size, &objs) == noErr else {
            return nil
        }
        for obj in objs {
            if getUInt32Property(obj, selector: kAudioObjectPropertyClass) == kAudioClockSourceControlClassID {
                var itemsAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioSelectorControlPropertyCurrentItem,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                var currentItem: UInt32 = 0
                var isz = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectGetPropertyData(obj, &itemsAddr, 0, nil, &isz, &currentItem) == noErr {
                    var itemCopy = currentItem
                    var nameAddr = AudioObjectPropertyAddress(
                        mSelector: kAudioSelectorControlPropertyItemName,
                        mScope: kAudioObjectPropertyScopeGlobal,
                        mElement: kAudioObjectPropertyElementMain
                    )
                    var cf: Unmanaged<CFString>?
                    var nsz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                    if AudioObjectGetPropertyData(
                        obj,
                        &nameAddr,
                        UInt32(MemoryLayout<UInt32>.size),
                        &itemCopy,
                        &nsz,
                        &cf
                    ) == noErr, let cf {
                        return cf.takeUnretainedValue() as String
                    }
                }
            }
        }
        return nil
    }

    public static func isDeviceRunningSomewhere(_ deviceID: AudioDeviceID) -> Bool {
        (getUInt32Property(deviceID, selector: kAudioDevicePropertyDeviceIsRunningSomewhere) ?? 0) != 0
    }

    public static func getStringProperty(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &addr) else { return nil }
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &cf) == noErr, let cf else {
            return nil
        }
        return cf.takeUnretainedValue() as String
    }

    public static func getUInt32Property(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &addr) else { return nil }
        var val: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &val) == noErr else {
            return nil
        }
        return val
    }

    public static func hasSettableProperty(
        _ objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        guard AudioObjectHasProperty(objectID, &addr) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(objectID, &addr, &settable) == noErr else { return false }
        return settable.boolValue
    }

    public static func formatSampleRateLabel(_ rate: Double) -> String {
        let khz = rate / 1000.0
        if khz.rounded() == khz {
            return "\(Int(khz)) kHz"
        }
        return String(format: "%.1f kHz", khz)
    }

    public static func formatCompactRateLabel(_ rate: Double) -> String {
        let khz = rate / 1000.0
        if khz.rounded() == khz {
            return "\(Int(khz))k"
        }
        return String(format: "%.1fk", khz)
    }
}
