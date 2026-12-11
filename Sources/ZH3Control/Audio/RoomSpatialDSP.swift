import Foundation
import os

public enum SpatialRoomPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case smallRoom = "smallRoom"
    case mediumRoom = "mediumRoom"
    case largeRoom = "largeRoom"
    case mediumHall = "mediumHall"
    case largeHall = "largeHall"
    case plate = "plate"
    case mediumChamber = "mediumChamber"
    case largeChamber = "largeChamber"
    case cathedral = "cathedral"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .smallRoom: return "Small Room"
        case .mediumRoom: return "Medium Room"
        case .largeRoom: return "Large Room"
        case .mediumHall: return "Medium Hall"
        case .largeHall: return "Large Hall"
        case .plate: return "Plate"
        case .mediumChamber: return "Med Chamber"
        case .largeChamber: return "Large Chamber"
        case .cathedral: return "Cathedral"
        }
    }

    public var rt60Seconds: Double {
        switch self {
        case .smallRoom: return 0.36
        case .mediumRoom: return 0.65
        case .largeRoom: return 1.05
        case .mediumHall: return 1.50
        case .largeHall: return 2.25
        case .plate: return 1.38
        case .mediumChamber: return 1.12
        case .largeChamber: return 1.78
        case .cathedral: return 3.25
        }
    }

    public var preDelayMs: Double {
        switch self {
        case .smallRoom: return 4.0
        case .mediumRoom: return 9.0
        case .largeRoom: return 15.0
        case .mediumHall: return 20.0
        case .largeHall: return 28.0
        case .plate: return 2.5
        case .mediumChamber: return 11.0
        case .largeChamber: return 18.0
        case .cathedral: return 34.0
        }
    }

    /// Delay times in milliseconds for the 4-channel Hadamard FDN (mutually prime ratios).
    public var fdnDelaysMs: (Double, Double, Double, Double) {
        switch self {
        case .smallRoom: return (19.3, 24.7, 30.1, 36.7)
        case .mediumRoom: return (26.3, 33.1, 41.9, 49.7)
        case .largeRoom: return (33.7, 42.1, 52.3, 62.9)
        case .mediumHall: return (40.9, 50.3, 61.7, 73.1)
        case .largeHall: return (48.7, 60.1, 74.3, 88.7)
        case .plate: return (22.9, 28.3, 35.9, 43.3)
        case .mediumChamber: return (31.3, 38.9, 46.7, 56.3)
        case .largeChamber: return (43.1, 53.7, 65.9, 77.3)
        case .cathedral: return (52.1, 64.7, 79.3, 93.1)
        }
    }

    public var baseDampingHz: Double {
        switch self {
        case .smallRoom: return 7200.0
        case .mediumRoom: return 5800.0
        case .largeRoom: return 5200.0
        case .mediumHall: return 5500.0
        case .largeHall: return 4600.0
        case .plate: return 9600.0
        case .mediumChamber: return 6400.0
        case .largeChamber: return 5400.0
        case .cathedral: return 3900.0
        }
    }

    public var earlyRatio: Double {
        switch self {
        case .smallRoom, .mediumRoom, .largeRoom: return 0.48
        case .plate: return 0.18
        case .mediumChamber, .largeChamber: return 0.35
        case .mediumHall, .largeHall, .cathedral: return 0.30
        }
    }
}

public struct RoomSpatialParameters: Codable, Equatable, Sendable {
    public var roomEnabled: Bool
    public var roomPreset: SpatialRoomPreset
    public var roomMix: Double
    public var roomDamping: Double
    public var crossfeedAmount: Double
    public var stereoWidth: Double
    public var balance: Double
    public var monoEnabled: Bool
    public var outputTrimDB: Double

    public init(
        roomEnabled: Bool = false,
        roomPreset: SpatialRoomPreset = .mediumRoom,
        roomMix: Double = 0.25,
        roomDamping: Double = 0.45,
        crossfeedAmount: Double = 0.0,
        stereoWidth: Double = 1.0,
        balance: Double = 0.0,
        monoEnabled: Bool = false,
        outputTrimDB: Double = 0.0
    ) {
        self.roomEnabled = roomEnabled
        self.roomPreset = roomPreset
        self.roomMix = min(1.0, max(0.0, roomMix))
        self.roomDamping = min(1.0, max(0.0, roomDamping))
        self.crossfeedAmount = min(1.0, max(0.0, crossfeedAmount))
        self.stereoWidth = min(1.60, max(0.50, stereoWidth))
        self.balance = min(1.0, max(-1.0, balance))
        self.monoEnabled = monoEnabled
        self.outputTrimDB = min(6.0, max(-12.0, outputTrimDB))
    }

    public var isAnyEffectActive: Bool {
        (roomEnabled && roomMix > 0.001) ||
        crossfeedAmount > 0.001 ||
        abs(stereoWidth - 1.0) > 0.005 ||
        abs(balance) > 0.005 ||
        monoEnabled ||
        abs(outputTrimDB) > 0.05
    }

    public func clamped() -> RoomSpatialParameters {
        RoomSpatialParameters(
            roomEnabled: roomEnabled,
            roomPreset: roomPreset,
            roomMix: roomMix,
            roomDamping: roomDamping,
            crossfeedAmount: crossfeedAmount,
            stereoWidth: stereoWidth,
            balance: balance,
            monoEnabled: monoEnabled,
            outputTrimDB: outputTrimDB
        )
    }
}

/// Real-time, zero-allocation 4-channel Hadamard FDN room reverb, Bauer headphone crossfeed,
/// stereo width, channel balance, mono foldback, and output gain processor supporting 44.1 kHz – 768 kHz.
/// Buffers are allocated lazily and sized strictly to the active sample rate so disabled features use 0 bytes.
public final class RoomSpatialProcessor {
    private static let maxLineCapacity = 131072     // Covers ~170 ms at 768 kHz
    private static let maxPreDelayCapacity = 65536
    private static let maxCrossDelayCapacity = 1024

    private var bufLock = os_unfair_lock_s()

    private var activeParameters: RoomSpatialParameters
    private var sampleRate: Double = 48000.0

    // Lazily allocated pre-delay & early reflection stereo buffers
    private var preBufL: UnsafeMutablePointer<Float>?
    private var preBufR: UnsafeMutablePointer<Float>?
    private var preCapacity: Int = 0
    private var preMask: Int = 0
    private var preWriteIdx: Int = 0
    private var preDelayFrames: Int = 432
    private var earlyTap1Frames: Int = 288
    private var earlyTap2Frames: Int = 624
    private var earlyTap3Frames: Int = 1008

    // Lazily allocated 4-channel Hadamard FDN buffers (0 bytes until room is enabled)
    private var fdn0: UnsafeMutablePointer<Float>?
    private var fdn1: UnsafeMutablePointer<Float>?
    private var fdn2: UnsafeMutablePointer<Float>?
    private var fdn3: UnsafeMutablePointer<Float>?
    private var lineCapacity: Int = 0
    private var lineMask: Int = 0
    private var fdnWriteIdx: Int = 0

    private var delay0: Int = 1260
    private var delay1: Int = 1588
    private var delay2: Int = 2010
    private var delay3: Int = 2385

    private var gain0: Double = 0.85
    private var gain1: Double = 0.85
    private var gain2: Double = 0.85
    private var gain3: Double = 0.85

    private var dampLP0: Double = 0.0
    private var dampLP1: Double = 0.0
    private var dampLP2: Double = 0.0
    private var dampLP3: Double = 0.0
    private var dampCoeff: Double = 0.45

    // Lazily allocated Bauer / Meier speaker crossfeed lines (0 bytes until crossfeed > 0)
    private var crossBufL: UnsafeMutablePointer<Float>?
    private var crossBufR: UnsafeMutablePointer<Float>?
    private var crossCapacity: Int = 0
    private var crossMask: Int = 0
    private var crossWriteIdx: Int = 0
    private var crossDelayFrames: Int = 14
    private var crossLpfL: Double = 0.0
    private var crossLpfR: Double = 0.0
    private var crossLpfCoeff: Double = 0.08

    // Parameter smoothing
    private var smoothedRoomMix: Double = 0.0
    private var targetRoomMix: Double = 0.0
    private var mixSmoothCoeff: Double = 0.002
    private var linearTrimGain: Double = 1.0

    public init(parameters: RoomSpatialParameters = RoomSpatialParameters(), sampleRate: Double = 48000.0) {
        self.activeParameters = parameters.clamped()
        self.sampleRate = max(8000.0, sampleRate)
        reconfigure(parameters: self.activeParameters, sampleRate: self.sampleRate, resetState: true)
    }

    deinit {
        deallocateAllBuffers()
    }

    private static func nextPowerOfTwo(_ n: Int, minimum: Int, maximum: Int) -> Int {
        let clamped = min(maximum, max(minimum, n))
        var p = 1
        while p < clamped { p <<= 1 }
        return min(maximum, p)
    }

    private func deallocateRoomBuffers() {
        preBufL?.deallocate(); preBufL = nil
        preBufR?.deallocate(); preBufR = nil
        preCapacity = 0; preMask = 0

        fdn0?.deallocate(); fdn0 = nil
        fdn1?.deallocate(); fdn1 = nil
        fdn2?.deallocate(); fdn2 = nil
        fdn3?.deallocate(); fdn3 = nil
        lineCapacity = 0; lineMask = 0
    }

    private func deallocateCrossfeedBuffers() {
        crossBufL?.deallocate(); crossBufL = nil
        crossBufR?.deallocate(); crossBufR = nil
        crossCapacity = 0; crossMask = 0
    }

    private func deallocateAllBuffers() {
        os_unfair_lock_lock(&bufLock)
        deallocateRoomBuffers()
        deallocateCrossfeedBuffers()
        os_unfair_lock_unlock(&bufLock)
    }

    /// Ensures sample-rate-appropriate buffers are ready off the real-time audio path
    /// and reclaims memory immediately when room reverb / crossfeed are disabled.
    public func prepareBuffers(for parameters: RoomSpatialParameters, sampleRate: Double) {
        let safeRate = max(8000.0, sampleRate)
        let clamped = parameters.clamped()
        let needRoom = clamped.roomEnabled && clamped.roomMix > 0.001
        let needCross = clamped.crossfeedAmount > 0.001

        os_unfair_lock_lock(&bufLock)
        if needRoom {
            let neededLine = Self.nextPowerOfTwo(Int((0.105 * safeRate).rounded()) + 32, minimum: 1024, maximum: Self.maxLineCapacity)
            let neededPre = Self.nextPowerOfTwo(Int((0.085 * safeRate).rounded()) + 32, minimum: 512, maximum: Self.maxPreDelayCapacity)

            if lineCapacity < neededLine || fdn0 == nil {
                deallocateRoomBuffers()
                lineCapacity = neededLine
                lineMask = neededLine - 1
                preCapacity = neededPre
                preMask = neededPre - 1

                preBufL = UnsafeMutablePointer<Float>.allocate(capacity: preCapacity)
                preBufR = UnsafeMutablePointer<Float>.allocate(capacity: preCapacity)
                fdn0 = UnsafeMutablePointer<Float>.allocate(capacity: lineCapacity)
                fdn1 = UnsafeMutablePointer<Float>.allocate(capacity: lineCapacity)
                fdn2 = UnsafeMutablePointer<Float>.allocate(capacity: lineCapacity)
                fdn3 = UnsafeMutablePointer<Float>.allocate(capacity: lineCapacity)
                zeroRoomBuffers()
            } else if preCapacity < neededPre {
                preBufL?.deallocate(); preBufR?.deallocate()
                preCapacity = neededPre
                preMask = neededPre - 1
                preBufL = UnsafeMutablePointer<Float>.allocate(capacity: preCapacity)
                preBufR = UnsafeMutablePointer<Float>.allocate(capacity: preCapacity)
                if let pL = preBufL, let pR = preBufR {
                    memset(pL, 0, preCapacity * MemoryLayout<Float>.size)
                    memset(pR, 0, preCapacity * MemoryLayout<Float>.size)
                }
            }
        } else if !clamped.roomEnabled && smoothedRoomMix <= 1e-5 && fdn0 != nil {
            deallocateRoomBuffers()
        }

        if needCross {
            let neededCross = Self.nextPowerOfTwo(Int((0.0005 * safeRate).rounded()) + 16, minimum: 64, maximum: Self.maxCrossDelayCapacity)
            if crossCapacity < neededCross || crossBufL == nil {
                deallocateCrossfeedBuffers()
                crossCapacity = neededCross
                crossMask = neededCross - 1
                crossBufL = UnsafeMutablePointer<Float>.allocate(capacity: crossCapacity)
                crossBufR = UnsafeMutablePointer<Float>.allocate(capacity: crossCapacity)
                zeroCrossfeedBuffers()
            }
        } else if !needCross && crossBufL != nil {
            deallocateCrossfeedBuffers()
        }
        os_unfair_lock_unlock(&bufLock)
    }

    private func zeroRoomBuffers() {
        if let pL = preBufL { memset(pL, 0, preCapacity * MemoryLayout<Float>.size) }
        if let pR = preBufR { memset(pR, 0, preCapacity * MemoryLayout<Float>.size) }
        if let f0 = fdn0 { memset(f0, 0, lineCapacity * MemoryLayout<Float>.size) }
        if let f1 = fdn1 { memset(f1, 0, lineCapacity * MemoryLayout<Float>.size) }
        if let f2 = fdn2 { memset(f2, 0, lineCapacity * MemoryLayout<Float>.size) }
        if let f3 = fdn3 { memset(f3, 0, lineCapacity * MemoryLayout<Float>.size) }
        preWriteIdx = 0
        fdnWriteIdx = 0
        dampLP0 = 0.0; dampLP1 = 0.0; dampLP2 = 0.0; dampLP3 = 0.0
    }

    private func zeroCrossfeedBuffers() {
        if let cL = crossBufL { memset(cL, 0, crossCapacity * MemoryLayout<Float>.size) }
        if let cR = crossBufR { memset(cR, 0, crossCapacity * MemoryLayout<Float>.size) }
        crossWriteIdx = 0
        crossLpfL = 0.0; crossLpfR = 0.0
    }

    public func reconfigure(parameters: RoomSpatialParameters, sampleRate: Double, resetState: Bool) {
        let safeRate = max(8000.0, sampleRate)
        let clamped = parameters.clamped()
        let rateChanged = abs(safeRate - self.sampleRate) > 0.5
        let presetChanged = clamped.roomPreset != self.activeParameters.roomPreset

        self.activeParameters = clamped
        self.sampleRate = safeRate

        let needRoom = clamped.roomEnabled && clamped.roomMix > 0.001
        let needCross = clamped.crossfeedAmount > 0.001
        if (needRoom && (fdn0 == nil || rateChanged)) || (needCross && (crossBufL == nil || rateChanged)) {
            prepareBuffers(for: clamped, sampleRate: safeRate)
        } else if !clamped.roomEnabled && smoothedRoomMix <= 1e-5 && fdn0 != nil {
            os_unfair_lock_lock(&bufLock)
            deallocateRoomBuffers()
            os_unfair_lock_unlock(&bufLock)
        } else if !needCross && crossBufL != nil {
            os_unfair_lock_lock(&bufLock)
            deallocateCrossfeedBuffers()
            os_unfair_lock_unlock(&bufLock)
        }

        let preset = clamped.roomPreset
        let (d0Ms, d1Ms, d2Ms, d3Ms) = preset.fdnDelaysMs

        let lCap = max(32, lineCapacity)
        delay0 = min(lCap - 16, max(16, Int((d0Ms * 0.001 * safeRate).rounded())))
        delay1 = min(lCap - 16, max(16, Int((d1Ms * 0.001 * safeRate).rounded())))
        delay2 = min(lCap - 16, max(16, Int((d2Ms * 0.001 * safeRate).rounded())))
        delay3 = min(lCap - 16, max(16, Int((d3Ms * 0.001 * safeRate).rounded())))

        // Exact sample-rate-invariant RT60 feedback gains: g_i = 10^(-3 * d_i / (RT60 * fs))
        let rt60 = max(0.15, preset.rt60Seconds)
        gain0 = pow(10.0, (-3.0 * Double(delay0)) / (rt60 * safeRate))
        gain1 = pow(10.0, (-3.0 * Double(delay1)) / (rt60 * safeRate))
        gain2 = pow(10.0, (-3.0 * Double(delay2)) / (rt60 * safeRate))
        gain3 = pow(10.0, (-3.0 * Double(delay3)) / (rt60 * safeRate))

        let pCap = max(64, preCapacity)
        let preMs = preset.preDelayMs
        preDelayFrames = min(pCap - 16, max(8, Int((preMs * 0.001 * safeRate).rounded())))
        earlyTap1Frames = min(pCap - 16, max(12, Int(((preMs * 0.45 + 3.5) * 0.001 * safeRate).rounded())))
        earlyTap2Frames = min(pCap - 16, max(24, Int(((preMs * 0.85 + 7.5) * 0.001 * safeRate).rounded())))
        earlyTap3Frames = min(pCap - 16, max(36, Int(((preMs * 1.25 + 12.0) * 0.001 * safeRate).rounded())))

        // Air absorption LPF cutoff scaled from preset bright/warmth & user damping control
        let dampFactor = 1.0 - 0.65 * clamped.roomDamping
        let dampHz = min(safeRate * 0.42, max(1400.0, preset.baseDampingHz * dampFactor))
        dampCoeff = 1.0 - exp(-2.0 * Double.pi * dampHz / safeRate)

        let cCap = max(16, crossCapacity)
        crossDelayFrames = min(cCap - 8, max(2, Int((0.00028 * safeRate).rounded())))
        crossLpfCoeff = 1.0 - exp(-2.0 * Double.pi * 720.0 / safeRate)

        mixSmoothCoeff = 1.0 - exp(-1.0 / (0.015 * safeRate))
        targetRoomMix = clamped.roomEnabled ? clamped.roomMix : 0.0
        linearTrimGain = pow(10.0, clamped.outputTrimDB / 20.0)

        if resetState || rateChanged || presetChanged {
            resetBuffers()
        }
    }

    public func resetBuffers() {
        os_unfair_lock_lock(&bufLock)
        zeroRoomBuffers()
        zeroCrossfeedBuffers()
        os_unfair_lock_unlock(&bufLock)
        smoothedRoomMix = targetRoomMix
    }

    @inline(__always)
    public func processSample(left inL: Double, right inR: Double) -> (Double, Double) {
        var l = inL
        var r = inR

        // 1. Mono foldback (if enabled)
        if activeParameters.monoEnabled {
            let m = 0.5 * (l + r)
            l = m
            r = m
        }

        // 2. Stereo Width (Mid / Side matrix)
        let width = activeParameters.stereoWidth
        if abs(width - 1.0) > 0.002 {
            let mid = 0.5 * (l + r)
            let side = 0.5 * (l - r) * width
            l = mid + side
            r = mid - side
        }

        // 3. Natural Speaker Crossfeed (Bauer ITD/ILD)
        let cross = activeParameters.crossfeedAmount
        if cross > 0.001, let cBufL = crossBufL, let cBufR = crossBufR, crossCapacity > 0 {
            cBufL[crossWriteIdx] = Float(l)
            cBufR[crossWriteIdx] = Float(r)
            let readSlot = (crossWriteIdx - crossDelayFrames) & crossMask
            let delR = Double(cBufR[readSlot])
            let delL = Double(cBufL[readSlot])
            crossWriteIdx = (crossWriteIdx + 1) & crossMask

            crossLpfR += crossLpfCoeff * (delR - crossLpfR)
            crossLpfL += crossLpfCoeff * (delL - crossLpfL)

            let feedGain = 0.42 * cross
            let norm = 1.0 / (1.0 + feedGain * 0.65)
            l = (l + crossLpfR * feedGain) * norm
            r = (r + crossLpfL * feedGain) * norm
        }

        // 4. eqMac-style 4-Channel Hadamard FDN Room & Hall Reverb
        smoothedRoomMix += mixSmoothCoeff * (targetRoomMix - smoothedRoomMix)
        if smoothedRoomMix > 1e-5,
           let pBufL = preBufL, let pBufR = preBufR,
           let f0 = fdn0, let f1 = fdn1, let f2 = fdn2, let f3 = fdn3,
           lineCapacity > 0, preCapacity > 0 {
            pBufL[preWriteIdx] = Float(l)
            pBufR[preWriteIdx] = Float(r)

            let preSlotL = (preWriteIdx - preDelayFrames) & preMask
            let preSlotR = (preWriteIdx - preDelayFrames - 3) & preMask
            let preL = Double(pBufL[preSlotL])
            let preR = Double(pBufR[preSlotR])

            // Asymmetric stereo early wall reflections
            let e1L = Double(pBufL[(preWriteIdx - earlyTap1Frames) & preMask]) * 0.45
            let e2L = Double(pBufR[(preWriteIdx - earlyTap2Frames) & preMask]) * 0.32
            let e3L = Double(pBufL[(preWriteIdx - earlyTap3Frames) & preMask]) * 0.22

            let e1R = Double(pBufR[(preWriteIdx - earlyTap1Frames - 11) & preMask]) * 0.45
            let e2R = Double(pBufL[(preWriteIdx - earlyTap2Frames - 7) & preMask]) * 0.32
            let e3R = Double(pBufR[(preWriteIdx - earlyTap3Frames - 13) & preMask]) * 0.22

            let earlyL = (e1L + e2L + e3L) * 0.65
            let earlyR = (e1R + e2R + e3R) * 0.65
            preWriteIdx = (preWriteIdx + 1) & preMask

            // Read 4 FDN delay lines & apply air damping + RT60 gain
            let y0 = Double(f0[(fdnWriteIdx - delay0) & lineMask])
            let y1 = Double(f1[(fdnWriteIdx - delay1) & lineMask])
            let y2 = Double(f2[(fdnWriteIdx - delay2) & lineMask])
            let y3 = Double(f3[(fdnWriteIdx - delay3) & lineMask])

            dampLP0 += dampCoeff * (y0 - dampLP0)
            dampLP1 += dampCoeff * (y1 - dampLP1)
            dampLP2 += dampCoeff * (y2 - dampLP2)
            dampLP3 += dampCoeff * (y3 - dampLP3)

            let d0 = dampLP0 * gain0
            let d1 = dampLP1 * gain1
            let d2 = dampLP2 * gain2
            let d3 = dampLP3 * gain3

            // Orthonormal 4x4 Hadamard feedback matrix: 0.5 * H4 * d
            let h0 = 0.5 * (d0 + d1 + d2 + d3)
            let h1 = 0.5 * (d0 - d1 + d2 - d3)
            let h2 = 0.5 * (d0 + d1 - d2 - d3)
            let h3 = 0.5 * (d0 - d1 - d2 + d3)

            let inSum = 0.5 * (preL + preR)
            let inDiff = 0.5 * (preL - preR)

            f0[fdnWriteIdx] = Float(h0 + inSum * 0.55)
            f1[fdnWriteIdx] = Float(h1 + inDiff * 0.55)
            f2[fdnWriteIdx] = Float(h2 + preL * 0.45)
            f3[fdnWriteIdx] = Float(h3 - preR * 0.45)
            fdnWriteIdx = (fdnWriteIdx + 1) & lineMask

            let lateL = (y0 + y2 - y1 * 0.35 + y3 * 0.35) * 0.42
            let lateR = (y1 + y3 + y0 * 0.35 - y2 * 0.35) * 0.42

            let er = activeParameters.roomPreset.earlyRatio
            let revL = earlyL * er + lateL * (1.0 - er * 0.45)
            let revR = earlyR * er + lateR * (1.0 - er * 0.45)

            // Constant-power-friendly dry/wet blend so spatialization feels open without volume loss
            let dryGain = cos(smoothedRoomMix * Double.pi * 0.35)
            let wetGain = sin(smoothedRoomMix * Double.pi * 0.50) * 0.85
            l = l * dryGain + revL * wetGain
            r = r * dryGain + revR * wetGain
        }

        // 5. L/R Balance + Output Gain Trim
        let bal = activeParameters.balance
        if abs(bal) > 0.002 {
            let lGain = bal > 0.0 ? max(0.0, 1.0 - bal) : 1.0
            let rGain = bal < 0.0 ? max(0.0, 1.0 + bal) : 1.0
            l *= lGain
            r *= rGain
        }

        let trim = linearTrimGain
        return (l * trim, r * trim)
    }
}
