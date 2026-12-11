import Foundation

public enum MenuBarDisplayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case iconAndRate = "iconAndRate"
    case iconOnly = "iconOnly"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .iconAndRate: return "Icon + Sample Rate"
        case .iconOnly: return "Icon Only"
        }
    }
}

public final class AppSettings {
    private enum Keys {
        static let preferIntegerFormat = "zh3.preferIntegerFormat"
        static let autoSwitchOnConnect = "zh3.autoSwitchOnConnect"
        static let keepAlive = "zh3.keepAlive"
        static let menuBarStyle = "zh3.menuBarStyle"
        static let preferredSampleRate = "zh3.preferredSampleRate"
        static let preferredBitDepth = "zh3.preferredBitDepth"
        static let selectedTab = "zh3.ui.selectedTab"

        static let xbassEnabled = "zh3.xbass.enabled"
        static let xbassProfile = "zh3.xbass.profile"
        static let xbassIntensity = "zh3.xbass.intensity"
        static let xbassAnalogDrive = "zh3.xbass.analogDrive"
        static let xbassAutoHeadroom = "zh3.xbass.autoHeadroom"
        static let xbassCustomCurve = "zh3.xbass.customCurve"

        static let savedProfiles = "zh3.profiles.saved"
        static let activeSavedProfileID = "zh3.profiles.activeID"
        static let legacyXBassSavedProfiles = "zh3.xbass.savedProfiles"
        static let legacyXBassActiveSavedProfileID = "zh3.xbass.activeSavedProfileID"

        static let autoEqEnabled = "zh3.autoeq.enabled"
        static let autoEqStrength = "zh3.autoeq.strength"
        static let autoEqProfile = "zh3.autoeq.profile"

        static let spatialParameters = "zh3.spatial.parameters"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func synchronize() {
        defaults.synchronize()
    }

    public var selectedTabRawValue: String {
        get { defaults.string(forKey: Keys.selectedTab) ?? "Output" }
        set { defaults.set(newValue, forKey: Keys.selectedTab) }
    }

    public var preferIntegerFormat: Bool {
        get { defaults.bool(forKey: Keys.preferIntegerFormat) }
        set { defaults.set(newValue, forKey: Keys.preferIntegerFormat) }
    }

    public var autoSwitchOnConnect: Bool {
        get { defaults.object(forKey: Keys.autoSwitchOnConnect) != nil ? defaults.bool(forKey: Keys.autoSwitchOnConnect) : true }
        set { defaults.set(newValue, forKey: Keys.autoSwitchOnConnect) }
    }

    public var keepAlive: Bool {
        get { defaults.bool(forKey: Keys.keepAlive) }
        set { defaults.set(newValue, forKey: Keys.keepAlive) }
    }

    public var menuBarStyle: MenuBarDisplayStyle {
        get { MenuBarDisplayStyle(rawValue: defaults.string(forKey: Keys.menuBarStyle) ?? "") ?? .iconAndRate }
        set { defaults.set(newValue.rawValue, forKey: Keys.menuBarStyle) }
    }

    public var preferredSampleRate: Double? {
        get {
            let v = defaults.double(forKey: Keys.preferredSampleRate)
            return v > 0 ? v : nil
        }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Keys.preferredSampleRate)
            } else {
                defaults.removeObject(forKey: Keys.preferredSampleRate)
            }
        }
    }

    public var preferredBitDepth: UInt32? {
        get {
            let v = defaults.integer(forKey: Keys.preferredBitDepth)
            return v > 0 ? UInt32(v) : nil
        }
        set {
            if let newValue {
                defaults.set(Int(newValue), forKey: Keys.preferredBitDepth)
            } else {
                defaults.removeObject(forKey: Keys.preferredBitDepth)
            }
        }
    }

    public var xbassEnabled: Bool {
        get { defaults.bool(forKey: Keys.xbassEnabled) }
        set { defaults.set(newValue, forKey: Keys.xbassEnabled) }
    }

    public var xbassProfile: XBassProfile {
        get { XBassProfile(rawValue: defaults.string(forKey: Keys.xbassProfile) ?? "") ?? .zenAir }
        set { defaults.set(newValue.rawValue, forKey: Keys.xbassProfile) }
    }

    public var xbassIntensity: Double {
        get {
            guard defaults.object(forKey: Keys.xbassIntensity) != nil else { return 1.0 }
            return min(1.50, max(0.25, defaults.double(forKey: Keys.xbassIntensity)))
        }
        set {
            defaults.set(min(1.50, max(0.25, newValue)), forKey: Keys.xbassIntensity)
        }
    }

    public var xbassAnalogDrive: Double {
        get {
            guard defaults.object(forKey: Keys.xbassAnalogDrive) != nil else { return 0.35 }
            return min(1.0, max(0.0, defaults.double(forKey: Keys.xbassAnalogDrive)))
        }
        set {
            defaults.set(min(1.0, max(0.0, newValue)), forKey: Keys.xbassAnalogDrive)
        }
    }

    public var xbassAutoHeadroom: Bool {
        get { defaults.object(forKey: Keys.xbassAutoHeadroom) != nil ? defaults.bool(forKey: Keys.xbassAutoHeadroom) : false }
        set { defaults.set(newValue, forKey: Keys.xbassAutoHeadroom) }
    }

    public var xbassCustomCurve: XBassCustomCurve {
        get {
            guard let data = defaults.data(forKey: Keys.xbassCustomCurve),
                  let decoded = try? JSONDecoder().decode(XBassCustomCurve.self, from: data) else {
                return XBassCustomCurve()
            }
            return decoded.clamped()
        }
        set {
            if let data = try? JSONEncoder().encode(newValue.clamped()) {
                defaults.set(data, forKey: Keys.xbassCustomCurve)
            }
        }
    }

    public var savedProfiles: [SavedProfile] {
        get {
            if let data = defaults.data(forKey: Keys.savedProfiles),
               let decoded = try? JSONDecoder().decode([SavedProfile].self, from: data) {
                return decoded
            }
            if let legacyData = defaults.data(forKey: Keys.legacyXBassSavedProfiles),
               let decoded = try? JSONDecoder().decode([SavedProfile].self, from: legacyData) {
                return decoded
            }
            return []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.savedProfiles)
            }
        }
    }

    public var activeSavedProfileID: UUID? {
        get {
            let str = defaults.string(forKey: Keys.activeSavedProfileID)
                ?? defaults.string(forKey: Keys.legacyXBassActiveSavedProfileID)
            guard let str else { return nil }
            return UUID(uuidString: str)
        }
        set {
            if let newValue {
                defaults.set(newValue.uuidString, forKey: Keys.activeSavedProfileID)
            } else {
                defaults.removeObject(forKey: Keys.activeSavedProfileID)
                defaults.removeObject(forKey: Keys.legacyXBassActiveSavedProfileID)
            }
        }
    }

    public var xbassSavedProfiles: [SavedProfile] {
        get { savedProfiles }
        set { savedProfiles = newValue }
    }

    public var xbassActiveSavedProfileID: UUID? {
        get { activeSavedProfileID }
        set { activeSavedProfileID = newValue }
    }

    public var autoEqEnabled: Bool {
        get { defaults.bool(forKey: Keys.autoEqEnabled) }
        set { defaults.set(newValue, forKey: Keys.autoEqEnabled) }
    }

    public var autoEqStrength: Double {
        get {
            guard defaults.object(forKey: Keys.autoEqStrength) != nil else { return 1.0 }
            return min(1.5, max(0.0, defaults.double(forKey: Keys.autoEqStrength)))
        }
        set {
            defaults.set(min(1.5, max(0.0, newValue)), forKey: Keys.autoEqStrength)
        }
    }

    public var autoEqProfile: AutoEqProfile? {
        get {
            guard let data = defaults.data(forKey: Keys.autoEqProfile),
                  let decoded = try? JSONDecoder().decode(AutoEqProfile.self, from: data) else {
                return nil
            }
            return decoded
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.autoEqProfile)
            } else {
                defaults.removeObject(forKey: Keys.autoEqProfile)
            }
        }
    }

    public var spatialParameters: RoomSpatialParameters {
        get {
            guard let data = defaults.data(forKey: Keys.spatialParameters),
                  let decoded = try? JSONDecoder().decode(RoomSpatialParameters.self, from: data) else {
                return RoomSpatialParameters()
            }
            return decoded.clamped()
        }
        set {
            if let data = try? JSONEncoder().encode(newValue.clamped()) {
                defaults.set(data, forKey: Keys.spatialParameters)
            }
        }
    }
}
