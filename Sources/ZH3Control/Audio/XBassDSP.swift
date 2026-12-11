import Foundation
import os

public enum XBassProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case zenAir = "zenAir"
    case trueBass = "trueBass"
    case zenCan = "zenCan"
    case custom = "custom"

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .zenAir: return "Air +10dB"
        case .trueBass: return "TrueBass"
        case .zenCan: return "CAN Tight"
        case .custom: return "Custom"
        }
    }

    public var displayName: String {
        switch self {
        case .zenAir: return "iFi ZEN Air XBass+"
        case .trueBass: return "iFi ZEN DAC TrueBass"
        case .zenCan: return "iFi ZEN CAN XBass"
        case .custom: return "Custom Analog Curve"
        }
    }

    public var subtitle: String {
        switch self {
        case .zenAir: return "Deep +10 dB @ 20 Hz sub-bass shelf, ultra-clean >150 Hz"
        case .trueBass: return "Rich +10.4 dB @ 20 Hz & +6.6 dB @ 60 Hz warm analog punch"
        case .zenCan: return "Ultra-deep +11.5 dB @ 20 Hz with tight 47 Hz mid-bass sculpt"
        case .custom: return "Sculpt your own sub-bass lift, chest slam, mid-bass & subsonic HPF"
        }
    }
}

public struct XBassCustomCurve: Codable, Equatable, Sendable {
    public var subBassDB: Double
    public var punchDB: Double
    public var upperBassDB: Double
    public var shelfCutoffHz: Double
    public var subsonicHz: Double

    public init(
        subBassDB: Double = 9.5,
        punchDB: Double = 3.0,
        upperBassDB: Double = -1.0,
        shelfCutoffHz: Double = 65.0,
        subsonicHz: Double = 12.0
    ) {
        self.subBassDB = min(14.0, max(-6.0, subBassDB))
        self.punchDB = min(12.0, max(-6.0, punchDB))
        self.upperBassDB = min(6.0, max(-6.0, upperBassDB))
        self.shelfCutoffHz = min(140.0, max(40.0, shelfCutoffHz))
        self.subsonicHz = min(35.0, max(10.0, subsonicHz))
    }

    public func clamped() -> XBassCustomCurve {
        XBassCustomCurve(
            subBassDB: subBassDB,
            punchDB: punchDB,
            upperBassDB: upperBassDB,
            shelfCutoffHz: shelfCutoffHz,
            subsonicHz: subsonicHz
        )
    }
}

public struct AutoEqParameters: Equatable, Sendable {
    public var enabled: Bool
    public var strength: Double
    public var profile: AutoEqProfile?
    public var sampleRate: Double

    public init(
        enabled: Bool = false,
        strength: Double = 1.0,
        profile: AutoEqProfile? = nil,
        sampleRate: Double = 48000.0
    ) {
        self.enabled = enabled
        self.strength = min(1.5, max(0.0, strength))
        self.profile = profile
        self.sampleRate = max(8000.0, sampleRate)
    }

    public var isActive: Bool {
        enabled && profile != nil && strength > 0.001
    }
}

/// Independent, full-chain sound profile storing AutoEQ, Spatial, and XBass+ states separately
/// so profiles can be created, loaded, and toggled with or without XBass+.
public struct SavedProfile: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String

    public var autoEqEnabled: Bool
    public var autoEqStrength: Double
    public var autoEqProfile: AutoEqProfile?

    public var xbassEnabled: Bool
    public var profile: XBassProfile
    public var intensity: Double
    public var analogDrive: Double
    public var autoHeadroom: Bool
    public var customCurve: XBassCustomCurve

    public var spatial: RoomSpatialParameters

    enum CodingKeys: String, CodingKey {
        case id, name
        case autoEqEnabled, autoEqStrength, autoEqProfile
        case xbassEnabled, profile, intensity, analogDrive, autoHeadroom, customCurve
        case spatial
    }

    public init(
        id: UUID = UUID(),
        name: String,
        autoEqEnabled: Bool = false,
        autoEqStrength: Double = 1.0,
        autoEqProfile: AutoEqProfile? = nil,
        xbassEnabled: Bool = false,
        profile: XBassProfile = .zenAir,
        intensity: Double = 1.0,
        analogDrive: Double = 0.35,
        autoHeadroom: Bool = false,
        customCurve: XBassCustomCurve = XBassCustomCurve(),
        spatial: RoomSpatialParameters = RoomSpatialParameters()
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.autoEqEnabled = autoEqEnabled
        self.autoEqStrength = min(1.5, max(0.0, autoEqStrength))
        self.autoEqProfile = autoEqProfile
        self.xbassEnabled = xbassEnabled
        self.profile = profile
        self.intensity = min(1.50, max(0.25, intensity))
        self.analogDrive = min(1.0, max(0.0, analogDrive))
        self.autoHeadroom = autoHeadroom
        self.customCurve = customCurve.clamped()
        self.spatial = spatial.clamped()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name).trimmingCharacters(in: .whitespacesAndNewlines)
        autoEqProfile = try c.decodeIfPresent(AutoEqProfile.self, forKey: .autoEqProfile)
        autoEqEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoEqEnabled) ?? (autoEqProfile != nil)
        autoEqStrength = min(1.5, max(0.0, try c.decodeIfPresent(Double.self, forKey: .autoEqStrength) ?? 1.0))
        xbassEnabled = try c.decodeIfPresent(Bool.self, forKey: .xbassEnabled) ?? false
        profile = try c.decodeIfPresent(XBassProfile.self, forKey: .profile) ?? .zenAir
        intensity = min(1.50, max(0.25, try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 1.0))
        analogDrive = min(1.0, max(0.0, try c.decodeIfPresent(Double.self, forKey: .analogDrive) ?? 0.35))
        autoHeadroom = try c.decodeIfPresent(Bool.self, forKey: .autoHeadroom) ?? false
        customCurve = (try c.decodeIfPresent(XBassCustomCurve.self, forKey: .customCurve) ?? XBassCustomCurve()).clamped()
        spatial = (try c.decodeIfPresent(RoomSpatialParameters.self, forKey: .spatial) ?? RoomSpatialParameters()).clamped()
    }
}

public typealias XBassSavedProfile = SavedProfile

public struct XBassParameters: Equatable, Sendable {
    public var enabled: Bool
    public var profile: XBassProfile
    public var intensity: Double
    public var analogDrive: Double
    public var autoHeadroom: Bool
    public var sampleRate: Double
    public var customCurve: XBassCustomCurve

    public init(
        enabled: Bool = false,
        profile: XBassProfile = .zenAir,
        intensity: Double = 1.0,
        analogDrive: Double = 0.35,
        autoHeadroom: Bool = false,
        sampleRate: Double = 48000.0,
        customCurve: XBassCustomCurve = XBassCustomCurve()
    ) {
        self.enabled = enabled
        self.profile = profile
        self.intensity = min(1.50, max(0.25, intensity))
        self.analogDrive = min(1.0, max(0.0, analogDrive))
        self.autoHeadroom = autoHeadroom
        self.sampleRate = max(8000.0, sampleRate)
        self.customCurve = customCurve.clamped()
    }
}

public struct BiquadCoefficients: Equatable, Sendable {
    public var b0: Double
    public var b1: Double
    public var b2: Double
    public var a1: Double
    public var a2: Double

    public static let identity = BiquadCoefficients(b0: 1.0, b1: 0.0, b2: 0.0, a1: 0.0, a2: 0.0)

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    public static func highPass(frequency: Double, q: Double = 0.7071067811865475, sampleRate: Double) -> BiquadCoefficients {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.48 else { return .identity }
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        let alpha = sinw / (2.0 * q)

        let b0 = (1.0 + cosw) * 0.5
        let b1 = -(1.0 + cosw)
        let b2 = (1.0 + cosw) * 0.5
        let a0 = 1.0 + alpha
        let a1 = -2.0 * cosw
        let a2 = 1.0 - alpha

        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func lowPass(frequency: Double, q: Double = 0.7071067811865475, sampleRate: Double) -> BiquadCoefficients {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.48 else { return .identity }
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        let alpha = sinw / (2.0 * q)

        let b0 = (1.0 - cosw) * 0.5
        let b1 = 1.0 - cosw
        let b2 = (1.0 - cosw) * 0.5
        let a0 = 1.0 + alpha
        let a1 = -2.0 * cosw
        let a2 = 1.0 - alpha

        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func lowShelf(frequency: Double, gainDB: Double, q: Double = 0.7071067811865475, sampleRate: Double) -> BiquadCoefficients {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.48, abs(gainDB) > 1e-6 else {
            return .identity
        }
        let a = pow(10.0, gainDB / 40.0)
        let sqA = sqrt(a)
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        let alpha = sinw / (2.0 * q)

        let b0 = a * ((a + 1.0) - (a - 1.0) * cosw + 2.0 * sqA * alpha)
        let b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosw)
        let b2 = a * ((a + 1.0) - (a - 1.0) * cosw - 2.0 * sqA * alpha)
        let a0 = (a + 1.0) + (a - 1.0) * cosw + 2.0 * sqA * alpha
        let a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosw)
        let a2 = (a + 1.0) + (a - 1.0) * cosw - 2.0 * sqA * alpha

        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func highShelf(frequency: Double, gainDB: Double, q: Double = 0.7071067811865475, sampleRate: Double) -> BiquadCoefficients {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.48, abs(gainDB) > 1e-6 else {
            return .identity
        }
        let a = pow(10.0, gainDB / 40.0)
        let sqA = sqrt(a)
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        let alpha = sinw / (2.0 * q)

        let b0 = a * ((a + 1.0) + (a - 1.0) * cosw + 2.0 * sqA * alpha)
        let b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosw)
        let b2 = a * ((a + 1.0) + (a - 1.0) * cosw - 2.0 * sqA * alpha)
        let a0 = (a + 1.0) - (a - 1.0) * cosw + 2.0 * sqA * alpha
        let a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosw)
        let a2 = (a + 1.0) - (a - 1.0) * cosw - 2.0 * sqA * alpha

        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func peaking(frequency: Double, gainDB: Double, q: Double, sampleRate: Double) -> BiquadCoefficients {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.48, abs(gainDB) > 1e-6 else {
            return .identity
        }
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        let alpha = sinw / (2.0 * q)

        let b0 = 1.0 + alpha * a
        let b1 = -2.0 * cosw
        let b2 = 1.0 - alpha * a
        let a0 = 1.0 + alpha / a
        let a1 = -2.0 * cosw
        let a2 = 1.0 - alpha / a

        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func from(autoEqFilter filter: AutoEqFilter, strength: Double, sampleRate: Double) -> BiquadCoefficients {
        guard filter.enabled else { return .identity }
        let scaledGain = filter.gainDB * strength
        switch filter.type {
        case .pk:
            return peaking(frequency: filter.frequency, gainDB: scaledGain, q: filter.q, sampleRate: sampleRate)
        case .lsc:
            return lowShelf(frequency: filter.frequency, gainDB: scaledGain, q: filter.q, sampleRate: sampleRate)
        case .hsc:
            return highShelf(frequency: filter.frequency, gainDB: scaledGain, q: filter.q, sampleRate: sampleRate)
        case .lp:
            return lowPass(frequency: filter.frequency, q: filter.q, sampleRate: sampleRate)
        case .hp:
            return highPass(frequency: filter.frequency, q: filter.q, sampleRate: sampleRate)
        }
    }

    public func magnitudeSquared(at frequency: Double, sampleRate: Double) -> Double {
        guard sampleRate > 0 else { return 1.0 }
        let w = 2.0 * Double.pi * frequency / sampleRate
        let cos1 = cos(w)
        let sin1 = sin(w)
        let cos2 = cos(2.0 * w)
        let sin2 = sin(2.0 * w)

        let numRe = b0 + b1 * cos1 + b2 * cos2
        let numIm = -b1 * sin1 - b2 * sin2
        let denRe = 1.0 + a1 * cos1 + a2 * cos2
        let denIm = -a1 * sin1 - a2 * sin2

        let numMag2 = numRe * numRe + numIm * numIm
        let denMag2 = max(1e-24, denRe * denRe + denIm * denIm)
        return numMag2 / denMag2
    }
}

private struct StereoBiquadState {
    var z1L: Double = 0.0
    var z2L: Double = 0.0
    var z1R: Double = 0.0
    var z2R: Double = 0.0

    mutating func reset() {
        z1L = 0.0; z2L = 0.0; z1R = 0.0; z2R = 0.0
    }

    @inline(__always)
    mutating func process(left: Double, right: Double, coeffs: BiquadCoefficients) -> (Double, Double) {
        let outL = coeffs.b0 * left + z1L
        var nz1L = coeffs.b1 * left - coeffs.a1 * outL + z2L
        var nz2L = coeffs.b2 * left - coeffs.a2 * outL
        if abs(nz1L) < 1e-18 { nz1L = 0.0 }
        if abs(nz2L) < 1e-18 { nz2L = 0.0 }
        z1L = nz1L
        z2L = nz2L

        let outR = coeffs.b0 * right + z1R
        var nz1R = coeffs.b1 * right - coeffs.a1 * outR + z2R
        var nz2R = coeffs.b2 * right - coeffs.a2 * outR
        if abs(nz1R) < 1e-18 { nz1R = 0.0 }
        if abs(nz2R) < 1e-18 { nz2R = 0.0 }
        z1R = nz1R
        z2R = nz2R

        return (outL, outR)
    }
}

public enum XBassCurveModel {
    public static func stageCoefficients(for parameters: XBassParameters) -> [BiquadCoefficients] {
        let fs = parameters.sampleRate
        let k = min(1.50, max(0.25, parameters.intensity))

        switch parameters.profile {
        case .zenAir:
            return [
                BiquadCoefficients.highPass(frequency: 10.0, q: 0.7071067811865475, sampleRate: fs),
                BiquadCoefficients.lowShelf(frequency: 58.0, gainDB: 9.2 * k, q: 0.58, sampleRate: fs),
                BiquadCoefficients.lowShelf(frequency: 30.0, gainDB: 2.0 * k, q: 0.7071, sampleRate: fs)
            ]
        case .trueBass:
            return [
                BiquadCoefficients.highPass(frequency: 10.0, q: 0.7071067811865475, sampleRate: fs),
                BiquadCoefficients.lowShelf(frequency: 68.0, gainDB: 11.8 * k, q: 0.48, sampleRate: fs)
            ]
        case .zenCan:
            return [
                BiquadCoefficients.highPass(frequency: 10.0, q: 0.7071067811865475, sampleRate: fs),
                BiquadCoefficients.peaking(frequency: 36.0, gainDB: 1.4 * k, q: 2.0, sampleRate: fs),
                BiquadCoefficients.peaking(frequency: 47.0, gainDB: -3.6 * k, q: 1.4, sampleRate: fs),
                BiquadCoefficients.lowShelf(frequency: 52.0, gainDB: 6.5 * k, q: 0.71, sampleRate: fs),
                BiquadCoefficients.lowShelf(frequency: 80.0, gainDB: 5.8 * k, q: 0.58, sampleRate: fs)
            ]
        case .custom:
            let c = parameters.customCurve.clamped()
            let subFreq = max(18.0, c.shelfCutoffHz * 0.55)
            let upperFreq = max(110.0, c.shelfCutoffHz * 2.1)
            return [
                BiquadCoefficients.highPass(frequency: c.subsonicHz, q: 0.7071067811865475, sampleRate: fs),
                BiquadCoefficients.lowShelf(frequency: subFreq, gainDB: c.subBassDB * k, q: 0.65, sampleRate: fs),
                BiquadCoefficients.peaking(frequency: c.shelfCutoffHz, gainDB: c.punchDB * k, q: 0.72, sampleRate: fs),
                BiquadCoefficients.peaking(frequency: upperFreq, gainDB: c.upperBassDB * k, q: 0.90, sampleRate: fs)
            ]
        }
    }

    public static func autoEqCoefficients(for parameters: AutoEqParameters) -> [BiquadCoefficients] {
        guard parameters.isActive, let profile = parameters.profile else { return [] }
        return profile.filters.prefix(12).map {
            BiquadCoefficients.from(autoEqFilter: $0, strength: parameters.strength, sampleRate: parameters.sampleRate)
        }
    }

    public static func magnitudeDB(at frequency: Double, parameters: XBassParameters) -> Double {
        let stages = stageCoefficients(for: parameters)
        var mag2 = 1.0
        for stage in stages {
            mag2 *= stage.magnitudeSquared(at: frequency, sampleRate: parameters.sampleRate)
        }
        return 10.0 * log10(max(1e-24, mag2))
    }

    public static func combinedMagnitudeDB(
        at frequency: Double,
        xbass: XBassParameters,
        autoEq: AutoEqParameters
    ) -> Double {
        var mag2 = 1.0
        if xbass.enabled {
            for stage in stageCoefficients(for: xbass) {
                mag2 *= stage.magnitudeSquared(at: frequency, sampleRate: xbass.sampleRate)
            }
        }
        if autoEq.isActive {
            for stage in autoEqCoefficients(for: autoEq) {
                mag2 *= stage.magnitudeSquared(at: frequency, sampleRate: autoEq.sampleRate)
            }
        }
        return 10.0 * log10(max(1e-24, mag2))
    }

    public static func peakBoostDB(parameters: XBassParameters) -> Double {
        let probeFreqs: [Double] = [15, 20, 25, 30, 40, 50, 60, 80, 100, 140]
        var maxDB = 0.0
        for f in probeFreqs {
            maxDB = max(maxDB, magnitudeDB(at: f, parameters: parameters))
        }
        return maxDB
    }

    public static func headroomTrimDB(for parameters: XBassParameters) -> Double {
        guard parameters.autoHeadroom else { return 0.0 }
        let peak = peakBoostDB(parameters: parameters)
        return -min(5.0, max(0.0, peak * 0.32))
    }

    public static func responsePoints(
        parameters: XBassParameters,
        autoEq: AutoEqParameters = AutoEqParameters(),
        minFreq: Double = 15.0,
        maxFreq: Double = 20000.0,
        count: Int = 64
    ) -> [(frequency: Double, db: Double)] {
        guard count > 1 else { return [] }
        let xStages = parameters.enabled ? stageCoefficients(for: parameters) : []
        let eqStages = autoEq.isActive ? autoEqCoefficients(for: autoEq) : []
        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)
        return (0..<count).map { i in
            let t = Double(i) / Double(count - 1)
            let freq = pow(10.0, logMin + t * (logMax - logMin))
            var mag2 = 1.0
            for s in xStages { mag2 *= s.magnitudeSquared(at: freq, sampleRate: parameters.sampleRate) }
            for s in eqStages { mag2 *= s.magnitudeSquared(at: freq, sampleRate: autoEq.sampleRate) }
            return (freq, 10.0 * log10(max(1e-24, mag2)))
        }
    }
}

/// Lock-free / allocation-free real-time stereo DSP processor uniting:
/// 1. 12-band AutoEQ Headphone Parametric EQ (`AutoEqProfile`)
/// 2. iFi XBass+ / TrueBass / Custom analog lift + <110 Hz harmonic enrichment
/// 3. eqMac-style 4-channel Hadamard FDN Room/Hall Reverb + Crossfeed + Width + Balance
/// 4. Phase-aligned 2.0 ms Lookahead Stereo-Linked Limiter + C1 Soft Ceiling (`< 0.988`)
public final class XBassDSPProcessor {
    private static let delayCapacity = 2048
    private static let delayMask = delayCapacity - 1
    private static let maxAutoEqStages = 12

    private var lock = os_unfair_lock_s()
    private var pendingParameters: XBassParameters
    private var pendingAutoEq: AutoEqParameters
    private var pendingSpatial: RoomSpatialParameters
    private var pendingVersion: UInt64 = 0

    // Audio-thread owned state (zero heap allocations during processing)
    private var activeParameters: XBassParameters
    private var activeAutoEq: AutoEqParameters
    private var activeSpatial: RoomSpatialParameters
    private var appliedVersion: UInt64 = 0

    // AutoEQ 12-band PEQ cascade in contiguous unmanaged buffers (zero bounds checks / CoW)
    private let autoEqCoeffs: UnsafeMutablePointer<BiquadCoefficients>
    private let autoEqStates: UnsafeMutablePointer<StereoBiquadState>
    private var activeAutoEqStageCount: Int = 0
    private var autoEqPreampGain: Double = 1.0
    private var autoEqMix: Double = 0.0

    // XBass+ 6-stage biquad cascade
    private var stage0: BiquadCoefficients = .identity
    private var stage1: BiquadCoefficients = .identity
    private var stage2: BiquadCoefficients = .identity
    private var stage3: BiquadCoefficients = .identity
    private var stage4: BiquadCoefficients = .identity
    private var stage5: BiquadCoefficients = .identity
    private var activeStageCount: Int = 0

    private var state0 = StereoBiquadState()
    private var state1 = StereoBiquadState()
    private var state2 = StereoBiquadState()
    private var state3 = StereoBiquadState()
    private var state4 = StereoBiquadState()
    private var state5 = StereoBiquadState()

    // Sub-band (<110 Hz) harmonic extractor & post-harmonic (<260 Hz) smoothing filter
    private var subSplitLPF: BiquadCoefficients = .identity
    private var subSplitState = StereoBiquadState()
    private var harmonicSmoothLPF: BiquadCoefficients = .identity
    private var harmonicSmoothState = StereoBiquadState()
    private var evenDCLeft: Double = 0.0
    private var evenDCRight: Double = 0.0
    private var evenDCCoeff: Double = 0.0006

    // Gain & independent bypass ramps
    private var linearHeadroomGain: Double = 1.0
    private var bypassMix: Double = 0.0
    private var mixStepPerSample: Double = 0.0014

    // Spatial / eqMac Room DSP processor
    private let spatialProcessor: RoomSpatialProcessor

    // Stereo-linked 2.0 ms lookahead limiter & wet delay buffer
    private let delayWetL: UnsafeMutablePointer<Double>
    private let delayWetR: UnsafeMutablePointer<Double>
    private let peakDequeIdx: UnsafeMutablePointer<UInt64>
    private let peakDequeVal: UnsafeMutablePointer<Double>

    private var lookaheadFrames: Int = 96
    private var sampleClock: UInt64 = 0
    private var dqHead: Int = 0
    private var dqCount: Int = 0
    private var limiterGain: Double = 1.0
    private var limiterAttackCoeff: Double = 0.05
    private var limiterReleaseCoeff: Double = 0.00015
    private var silentFrames: Int = 0
    private var silenceHoldFrames: Int = 12000
    private var isDormant: Bool = false

    public init(
        parameters: XBassParameters = XBassParameters(),
        autoEq: AutoEqParameters = AutoEqParameters(),
        spatial: RoomSpatialParameters = RoomSpatialParameters()
    ) {
        self.pendingParameters = parameters
        self.pendingAutoEq = autoEq
        self.pendingSpatial = spatial.clamped()
        self.activeParameters = parameters
        self.activeAutoEq = autoEq
        self.activeSpatial = spatial.clamped()
        self.bypassMix = parameters.enabled ? 1.0 : 0.0
        self.autoEqMix = autoEq.isActive ? 1.0 : 0.0
        self.spatialProcessor = RoomSpatialProcessor(parameters: self.activeSpatial, sampleRate: parameters.sampleRate)

        self.autoEqCoeffs = .allocate(capacity: Self.maxAutoEqStages)
        self.autoEqStates = .allocate(capacity: Self.maxAutoEqStages)
        self.autoEqCoeffs.initialize(repeating: .identity, count: Self.maxAutoEqStages)
        self.autoEqStates.initialize(repeating: StereoBiquadState(), count: Self.maxAutoEqStages)

        self.delayWetL = .allocate(capacity: Self.delayCapacity)
        self.delayWetR = .allocate(capacity: Self.delayCapacity)
        self.peakDequeIdx = .allocate(capacity: Self.delayCapacity)
        self.peakDequeVal = .allocate(capacity: Self.delayCapacity)

        self.delayWetL.initialize(repeating: 0.0, count: Self.delayCapacity)
        self.delayWetR.initialize(repeating: 0.0, count: Self.delayCapacity)
        self.peakDequeIdx.initialize(repeating: 0, count: Self.delayCapacity)
        self.peakDequeVal.initialize(repeating: 0.0, count: Self.delayCapacity)

        rebuildCoefficients(for: parameters, autoEq: autoEq, spatial: self.activeSpatial, resetAllStates: true)
    }

    deinit {
        autoEqCoeffs.deallocate()
        autoEqStates.deallocate()
        delayWetL.deallocate()
        delayWetR.deallocate()
        peakDequeIdx.deallocate()
        peakDequeVal.deallocate()
    }

    public func updateParameters(_ parameters: XBassParameters) {
        os_unfair_lock_lock(&lock)
        pendingParameters = parameters
        pendingVersion &+= 1
        os_unfair_lock_unlock(&lock)
    }

    public func updateAutoEq(_ autoEq: AutoEqParameters) {
        os_unfair_lock_lock(&lock)
        pendingAutoEq = autoEq
        pendingVersion &+= 1
        os_unfair_lock_unlock(&lock)
    }

    public func updateSpatial(_ spatial: RoomSpatialParameters) {
        let clamped = spatial.clamped()
        os_unfair_lock_lock(&lock)
        let rate = pendingParameters.sampleRate
        os_unfair_lock_unlock(&lock)

        spatialProcessor.prepareBuffers(for: clamped, sampleRate: rate)

        os_unfair_lock_lock(&lock)
        pendingSpatial = clamped
        pendingVersion &+= 1
        os_unfair_lock_unlock(&lock)
    }

    public func updateSampleRate(_ sampleRate: Double) {
        let safeRate = max(8000.0, sampleRate)
        os_unfair_lock_lock(&lock)
        let sp = pendingSpatial
        os_unfair_lock_unlock(&lock)

        spatialProcessor.prepareBuffers(for: sp, sampleRate: safeRate)

        os_unfair_lock_lock(&lock)
        var changed = false
        if abs(pendingParameters.sampleRate - safeRate) > 0.5 {
            pendingParameters.sampleRate = safeRate
            changed = true
        }
        if abs(pendingAutoEq.sampleRate - safeRate) > 0.5 {
            pendingAutoEq.sampleRate = safeRate
            changed = true
        }
        if changed {
            pendingVersion &+= 1
        }
        os_unfair_lock_unlock(&lock)
    }

    public func currentParametersSnapshot() -> XBassParameters {
        os_unfair_lock_lock(&lock)
        let copy = pendingParameters
        os_unfair_lock_unlock(&lock)
        return copy
    }

    /// Processes interleaved stereo Float32 samples in real time without heap allocations.
    public func processInterleavedStereo(
        input: UnsafePointer<Float>,
        output: UnsafeMutablePointer<Float>,
        frameCount: Int
    ) {
        guard frameCount > 0 else { return }

        if os_unfair_lock_trylock(&lock) {
            if pendingVersion != appliedVersion {
                let nextXBass = pendingParameters
                let nextAutoEq = pendingAutoEq
                let nextSpatial = pendingSpatial
                appliedVersion = pendingVersion
                os_unfair_lock_unlock(&lock)

                let rateChanged = abs(nextXBass.sampleRate - activeParameters.sampleRate) > 0.5
                activeParameters = nextXBass
                activeAutoEq = nextAutoEq
                activeSpatial = nextSpatial
                rebuildCoefficients(for: nextXBass, autoEq: nextAutoEq, spatial: nextSpatial, resetAllStates: rateChanged)
            } else {
                os_unfair_lock_unlock(&lock)
            }
        }

        let targetXBassMix: Double = activeParameters.enabled ? 1.0 : 0.0
        let targetAutoEqMix: Double = activeAutoEq.isActive ? 1.0 : 0.0
        let spatialActive = activeSpatial.isAnyEffectActive

        if !activeParameters.enabled && bypassMix <= 1e-6 &&
           !activeAutoEq.isActive && autoEqMix <= 1e-6 &&
           !spatialActive {
            bypassMix = 0.0
            autoEqMix = 0.0
            silentFrames = 0
            isDormant = false
            if input != UnsafePointer(output) {
                memcpy(output, input, frameCount * 2 * MemoryLayout<Float>.size)
            }
            return
        }

        // Digital silence fast-path: skip full DSP pipeline when CoreAudio feeds silent frames
        var hasSignal = false
        let sampleTotal = frameCount * 2
        for j in 0..<sampleTotal {
            let v = input[j]
            if v > 1e-7 || v < -1e-7 {
                hasSignal = true
                break
            }
        }
        if hasSignal {
            silentFrames = 0
            isDormant = false
        } else {
            silentFrames &+= frameCount
            if silentFrames >= silenceHoldFrames {
                if !isDormant {
                    resetFilterStatesOnly()
                    isDormant = true
                }
                memset(output, 0, frameCount * 2 * MemoryLayout<Float>.size)
                return
            }
        }

        let driveAmount = activeParameters.analogDrive
        let hasDrive = driveAmount > 0.001
        let harmonicDrive = 1.0 + driveAmount * 1.35
        let oddMix = 0.45 * driveAmount
        let evenMix = 0.12 * driveAmount
        let headroom = linearHeadroomGain
        let autoEqCount = activeAutoEqStageCount
        let autoEqPreamp = autoEqPreampGain
        let laFrames = lookaheadFrames
        let laFramesU64 = UInt64(laFrames)
        let limiterThreshold = 0.90

        for i in 0..<frameCount {
            let rawL = Double(input[i * 2])
            let rawR = Double(input[i * 2 + 1])

            // 0. AutoEQ 12-band Headphone Correction PEQ with smooth clickless mix
            if abs(targetAutoEqMix - autoEqMix) <= mixStepPerSample {
                autoEqMix = targetAutoEqMix
            } else {
                autoEqMix += (targetAutoEqMix > autoEqMix ? mixStepPerSample : -mixStepPerSample)
            }

            var stageInL = rawL
            var stageInR = rawR
            if autoEqMix > 1e-6 && autoEqCount > 0 {
                var eqL = rawL * autoEqPreamp
                var eqR = rawR * autoEqPreamp
                for idx in 0..<autoEqCount {
                    (eqL, eqR) = autoEqStates[idx].process(left: eqL, right: eqR, coeffs: autoEqCoeffs[idx])
                }
                stageInL = rawL + (eqL - rawL) * autoEqMix
                stageInR = rawR + (eqR - rawR) * autoEqMix
            }

            // 1. iFi XBass+ / Custom biquad cascade
            if abs(targetXBassMix - bypassMix) <= mixStepPerSample {
                bypassMix = targetXBassMix
            } else {
                bypassMix += (targetXBassMix > bypassMix ? mixStepPerSample : -mixStepPerSample)
            }

            var bassL = stageInL
            var bassR = stageInR
            if bypassMix > 1e-6 {
                var wetL = stageInL
                var wetR = stageInR
                if activeStageCount >= 1 { (wetL, wetR) = state0.process(left: wetL, right: wetR, coeffs: stage0) }
                if activeStageCount >= 2 { (wetL, wetR) = state1.process(left: wetL, right: wetR, coeffs: stage1) }
                if activeStageCount >= 3 { (wetL, wetR) = state2.process(left: wetL, right: wetR, coeffs: stage2) }
                if activeStageCount >= 4 { (wetL, wetR) = state3.process(left: wetL, right: wetR, coeffs: stage3) }
                if activeStageCount >= 5 { (wetL, wetR) = state4.process(left: wetL, right: wetR, coeffs: stage4) }
                if activeStageCount >= 6 { (wetL, wetR) = state5.process(left: wetL, right: wetR, coeffs: stage5) }

                wetL *= headroom
                wetR *= headroom

                if hasDrive {
                    let (subL, subR) = subSplitState.process(left: wetL, right: wetR, coeffs: subSplitLPF)
                    let normSubL = SoftLimiter.fastOddSat(subL * 0.75) / 0.75
                    let normSubR = SoftLimiter.fastOddSat(subR * 0.75) / 0.75

                    let oddL = (SoftLimiter.fastOddSat(harmonicDrive * normSubL) / harmonicDrive - normSubL) * oddMix
                    let oddR = (SoftLimiter.fastOddSat(harmonicDrive * normSubR) / harmonicDrive - normSubR) * oddMix

                    let sqL = normSubL * normSubL
                    evenDCLeft += evenDCCoeff * (sqL - evenDCLeft)
                    let evenL = (sqL - evenDCLeft) * evenMix

                    let sqR = normSubR * normSubR
                    evenDCRight += evenDCCoeff * (sqR - evenDCRight)
                    let evenR = (sqR - evenDCRight) * evenMix

                    let (harmL, harmR) = harmonicSmoothState.process(
                        left: oddL + evenL,
                        right: oddR + evenR,
                        coeffs: harmonicSmoothLPF
                    )
                    wetL += harmL
                    wetR += harmR
                }

                bassL = stageInL + (wetL - stageInL) * bypassMix
                bassR = stageInR + (wetR - stageInR) * bypassMix
            }

            // 2. eqMac-style Room / Hall Spatializer, Speaker Crossfeed, Width, Balance & Trim
            let (procL, procR) = spatialActive
                ? spatialProcessor.processSample(left: bassL, right: bassR)
                : (bassL, bassR)

            // 3. 2.0 ms Lookahead Stereo-Linked Limiter + C1 Smooth Soft Ceiling (< 0.988)
            let writeSlot = Int(sampleClock & UInt64(Self.delayMask))
            delayWetL[writeSlot] = procL
            delayWetR[writeSlot] = procR

            let inPeak = max(abs(procL), abs(procR))
            while dqCount > 0 {
                let backSlot = (dqHead + dqCount - 1) & Self.delayMask
                if peakDequeVal[backSlot] <= inPeak {
                    dqCount -= 1
                } else {
                    break
                }
            }
            let pushSlot = (dqHead + dqCount) & Self.delayMask
            peakDequeIdx[pushSlot] = sampleClock
            peakDequeVal[pushSlot] = inPeak
            dqCount += 1

            while dqCount > 0 && (sampleClock &- peakDequeIdx[dqHead]) > laFramesU64 {
                dqHead = (dqHead + 1) & Self.delayMask
                dqCount -= 1
            }

            let windowPeak = dqCount > 0 ? peakDequeVal[dqHead] : inPeak
            let desiredGain = windowPeak > limiterThreshold ? (limiterThreshold / windowPeak) : 1.0
            let envCoeff = desiredGain < limiterGain ? limiterAttackCoeff : limiterReleaseCoeff
            limiterGain += envCoeff * (desiredGain - limiterGain)

            let readSlot = Int((sampleClock &- laFramesU64) & UInt64(Self.delayMask))
            let outL = SoftLimiter.applyCeiling(delayWetL[readSlot] * limiterGain)
            let outR = SoftLimiter.applyCeiling(delayWetR[readSlot] * limiterGain)

            sampleClock &+= 1

            output[i * 2] = Float(outL)
            output[i * 2 + 1] = Float(outR)
        }
    }

    private func rebuildCoefficients(
        for parameters: XBassParameters,
        autoEq: AutoEqParameters,
        spatial: RoomSpatialParameters,
        resetAllStates: Bool
    ) {
        let fs = max(8000.0, parameters.sampleRate)
        let coeffs = XBassCurveModel.stageCoefficients(for: parameters)
        let prevCount = activeStageCount

        stage0 = coeffs.count > 0 ? coeffs[0] : .identity
        stage1 = coeffs.count > 1 ? coeffs[1] : .identity
        stage2 = coeffs.count > 2 ? coeffs[2] : .identity
        stage3 = coeffs.count > 3 ? coeffs[3] : .identity
        stage4 = coeffs.count > 4 ? coeffs[4] : .identity
        stage5 = coeffs.count > 5 ? coeffs[5] : .identity
        activeStageCount = min(6, coeffs.count)

        let prevAutoEqCount = activeAutoEqStageCount
        let eqCoeffs = XBassCurveModel.autoEqCoefficients(for: autoEq)
        activeAutoEqStageCount = min(Self.maxAutoEqStages, eqCoeffs.count)
        for idx in 0..<Self.maxAutoEqStages {
            autoEqCoeffs[idx] = idx < activeAutoEqStageCount ? eqCoeffs[idx] : .identity
        }
        if let profile = autoEq.profile, autoEq.isActive {
            let scaledPre = min(0.0, profile.preampDB * autoEq.strength * 0.40)
            autoEqPreampGain = pow(10.0, max(-6.0, scaledPre) / 20.0)
        } else {
            autoEqPreampGain = 1.0
        }

        spatialProcessor.reconfigure(parameters: spatial, sampleRate: fs, resetState: resetAllStates)

        subSplitLPF = BiquadCoefficients.lowPass(frequency: 110.0, q: 0.7071067811865475, sampleRate: fs)
        harmonicSmoothLPF = BiquadCoefficients.lowPass(frequency: 260.0, q: 0.7071067811865475, sampleRate: fs)

        let trimDB = XBassCurveModel.headroomTrimDB(for: parameters)
        linearHeadroomGain = pow(10.0, trimDB / 20.0)

        lookaheadFrames = min(Self.delayCapacity - 8, max(32, Int((0.002 * fs).rounded())))
        evenDCCoeff = 1.0 - exp(-2.0 * Double.pi * 5.0 / fs)
        limiterAttackCoeff = 1.0 - exp(-1.0 / (0.00040 * fs))
        limiterReleaseCoeff = 1.0 - exp(-1.0 / (0.140 * fs))
        mixStepPerSample = 1.0 / max(64.0, 0.015 * fs)
        let holdSeconds = spatial.roomEnabled ? max(0.35, spatial.roomPreset.rt60Seconds * 1.25) : 0.25
        silenceHoldFrames = max(2048, Int(fs * holdSeconds))

        if resetAllStates {
            state0.reset(); state1.reset(); state2.reset()
            state3.reset(); state4.reset(); state5.reset()
            for idx in 0..<Self.maxAutoEqStages { autoEqStates[idx].reset() }
            subSplitState.reset()
            harmonicSmoothState.reset()
            evenDCLeft = 0.0
            evenDCRight = 0.0
            limiterGain = 1.0
            dqHead = 0
            dqCount = 0
            sampleClock = 0
            memset(delayWetL, 0, Self.delayCapacity * MemoryLayout<Double>.size)
            memset(delayWetR, 0, Self.delayCapacity * MemoryLayout<Double>.size)
        } else {
            if activeStageCount > prevCount {
                if prevCount < 3 && activeStageCount >= 3 { state2.reset() }
                if prevCount < 4 && activeStageCount >= 4 { state3.reset() }
                if prevCount < 5 && activeStageCount >= 5 { state4.reset() }
                if prevCount < 6 && activeStageCount >= 6 { state5.reset() }
            }
            if activeAutoEqStageCount > prevAutoEqCount {
                for idx in prevAutoEqCount..<activeAutoEqStageCount {
                    autoEqStates[idx].reset()
                }
            }
        }
    }

    private func resetFilterStatesOnly() {
        state0.reset(); state1.reset(); state2.reset()
        state3.reset(); state4.reset(); state5.reset()
        for idx in 0..<Self.maxAutoEqStages { autoEqStates[idx].reset() }
        subSplitState.reset()
        harmonicSmoothState.reset()
        evenDCLeft = 0.0
        evenDCRight = 0.0
        limiterGain = 1.0
        dqHead = 0
        dqCount = 0
        sampleClock = 0
        memset(delayWetL, 0, Self.delayCapacity * MemoryLayout<Double>.size)
        memset(delayWetR, 0, Self.delayCapacity * MemoryLayout<Double>.size)
        spatialProcessor.resetBuffers()
    }
}

private enum SoftLimiter {
    /// Branchless odd algebraic saturator (`|y| < 1`, `f'(0) = 1`) — ~10x faster than libm `tanh`.
    @inline(__always)
    static func fastOddSat(_ x: Double) -> Double {
        x / sqrt(1.0 + x * x)
    }

    /// C1-continuous asymptotic soft-knee ceiling (`|y| < 0.988` for all finite x; exact identity for `|x| <= 0.93`).
    @inline(__always)
    static func applyCeiling(_ x: Double) -> Double {
        let knee = 0.93
        let ceiling = 0.988
        let head = ceiling - knee
        let ax = abs(x)
        if ax <= knee {
            return x
        }
        let over = (ax - knee) / head
        let y = knee + head * (over / sqrt(1.0 + over * over))
        return x >= 0.0 ? y : -y
    }
}
