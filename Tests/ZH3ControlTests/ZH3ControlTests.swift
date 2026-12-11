import XCTest
import CoreAudio
import CZH3Shared
@testable import ZH3Control

final class ZH3ControlTests: XCTestCase {
    func testSampleRateLabels() {
        XCTAssertEqual(CoreAudioHelper.formatSampleRateLabel(44100), "44.1 kHz")
        XCTAssertEqual(CoreAudioHelper.formatSampleRateLabel(96000), "96 kHz")
        XCTAssertEqual(CoreAudioHelper.formatSampleRateLabel(768000), "768 kHz")
        XCTAssertEqual(CoreAudioHelper.formatCompactRateLabel(176400), "176.4k")
        XCTAssertEqual(CoreAudioHelper.formatCompactRateLabel(384000), "384k")
    }

    func testPhysicalFormatSelectionRespectsBitDepthAndIntegerPreference() {
        let mix24 = AudioFormatOption(asbd: AudioStreamBasicDescription(
            mSampleRate: 96000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsAlignedHigh,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 24,
            mReserved: 0
        ))
        let int24 = AudioFormatOption(asbd: AudioStreamBasicDescription(
            mSampleRate: 96000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsAlignedHigh | kAudioFormatFlagIsNonMixable,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 24,
            mReserved: 0
        ))
        let mix32 = AudioFormatOption(asbd: AudioStreamBasicDescription(
            mSampleRate: 96000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        ))
        let int32 = AudioFormatOption(asbd: AudioStreamBasicDescription(
            mSampleRate: 96000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonMixable,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        ))

        let options = [mix24, int24, mix32, int32]

        let selectedInt32 = AudioFormatOption.selectPreferred(from: options, sampleRate: 96000, bitsPerChannel: 32, preferNonMixable: true)
        XCTAssertEqual(selectedInt32, int32)

        let selectedMix24 = AudioFormatOption.selectPreferred(from: options, sampleRate: 96000, bitsPerChannel: 24, preferNonMixable: false)
        XCTAssertEqual(selectedMix24, mix24)

        let missingRate = AudioFormatOption.selectPreferred(from: options, sampleRate: 192000, bitsPerChannel: 32, preferNonMixable: false)
        XCTAssertNil(missingRate)
    }

    func testAppSettingsPersistence() throws {
        let suiteName = "com.fosizh3.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.autoSwitchOnConnect)
        XCTAssertFalse(settings.keepAlive)
        XCTAssertFalse(settings.preferIntegerFormat)
        XCTAssertEqual(settings.menuBarStyle, .iconAndRate)
        XCTAssertFalse(settings.xbassEnabled)
        XCTAssertEqual(settings.xbassProfile, .zenAir)
        XCTAssertEqual(settings.xbassIntensity, 1.0, accuracy: 1e-6)
        XCTAssertEqual(settings.xbassAnalogDrive, 0.35, accuracy: 1e-6)
        XCTAssertFalse(settings.xbassAutoHeadroom)

        settings.autoSwitchOnConnect = false
        settings.keepAlive = true
        settings.preferIntegerFormat = true
        settings.menuBarStyle = .iconOnly
        settings.preferredSampleRate = 192000
        settings.preferredBitDepth = 32
        settings.selectedTabRawValue = "Spatial"
        settings.xbassEnabled = true
        settings.xbassProfile = .trueBass
        settings.xbassIntensity = 1.25
        settings.xbassAnalogDrive = 0.70
        settings.xbassAutoHeadroom = true
        let custom = XBassCustomCurve(subBassDB: 11.5, punchDB: 4.5, upperBassDB: -2.5, shelfCutoffHz: 75.0, subsonicHz: 15.0)
        settings.xbassCustomCurve = custom
        let eqProfile = AutoEqProfile(
            name: "Sennheiser HD 650",
            source: "by oratory1990",
            formFactor: "Over-Ear",
            relativePath: "oratory1990/over-ear/Sennheiser%20HD%20650",
            preampDB: -6.1,
            filters: [AutoEqFilter(id: 1, type: .lsc, frequency: 105.0, gainDB: 6.4, q: 0.70)]
        )
        let spatial = RoomSpatialParameters(roomEnabled: true, roomPreset: .largeHall, roomMix: 0.30, crossfeedAmount: 0.25)
        settings.autoEqEnabled = true
        settings.autoEqStrength = 0.85
        settings.autoEqProfile = eqProfile
        settings.spatialParameters = spatial

        let savedProfile = SavedProfile(
            name: "HD 650 Reference",
            autoEqEnabled: true,
            autoEqStrength: 0.85,
            autoEqProfile: eqProfile,
            xbassEnabled: false,
            profile: .custom,
            intensity: 1.25,
            analogDrive: 0.70,
            autoHeadroom: true,
            customCurve: custom,
            spatial: spatial
        )
        settings.savedProfiles = [savedProfile]
        settings.activeSavedProfileID = savedProfile.id
        settings.synchronize()

        // Simulate full app close & reopen via a fresh AppSettings instance backed by the same UserDefaults domain
        let reopened = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        XCTAssertFalse(reopened.autoSwitchOnConnect)
        XCTAssertTrue(reopened.keepAlive)
        XCTAssertTrue(reopened.preferIntegerFormat)
        XCTAssertEqual(reopened.menuBarStyle, .iconOnly)
        XCTAssertEqual(reopened.preferredSampleRate, 192000)
        XCTAssertEqual(reopened.preferredBitDepth, 32)
        XCTAssertEqual(reopened.selectedTabRawValue, "Spatial")
        XCTAssertTrue(reopened.xbassEnabled)
        XCTAssertEqual(reopened.xbassProfile, .trueBass)
        XCTAssertEqual(reopened.xbassIntensity, 1.25, accuracy: 1e-6)
        XCTAssertEqual(reopened.xbassAnalogDrive, 0.70, accuracy: 1e-6)
        XCTAssertTrue(reopened.xbassAutoHeadroom)
        XCTAssertEqual(reopened.xbassCustomCurve, custom)
        XCTAssertTrue(reopened.autoEqEnabled)
        XCTAssertEqual(reopened.autoEqStrength, 0.85, accuracy: 1e-6)
        XCTAssertEqual(reopened.autoEqProfile, eqProfile)
        XCTAssertEqual(reopened.spatialParameters, spatial)
        XCTAssertEqual(reopened.savedProfiles, [savedProfile])
        XCTAssertEqual(reopened.savedProfiles.first?.xbassEnabled, false)
        XCTAssertEqual(reopened.activeSavedProfileID, savedProfile.id)
    }

    func testSavedProfileIndependenceAndLegacyMigration() throws {
        // Legacy JSON missing `xbassEnabled` / `autoEqEnabled` / `spatial` must still decode cleanly
        let legacyJSON = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "name": "Legacy Bass",
            "profile": "zenAir",
            "intensity": 1.1,
            "analogDrive": 0.4,
            "autoHeadroom": false,
            "customCurve": {
              "subBassDB": 9.5,
              "punchDB": 3.0,
              "upperBassDB": -1.0,
              "shelfCutoffHz": 65.0,
              "subsonicHz": 12.0
            }
          }
        ]
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode([SavedProfile].self, from: legacyJSON)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].name, "Legacy Bass")
        XCTAssertFalse(decoded[0].xbassEnabled)
        XCTAssertFalse(decoded[0].autoEqEnabled)
        XCTAssertEqual(decoded[0].spatial, RoomSpatialParameters())
    }

    @MainActor
    func testOutputDeviceSortingOrder() {
        let dp = AudioDeviceInfo(
            id: 115,
            uid: "dp-1",
            name: "DisplayPort Audio (RTK)",
            manufacturer: "RTK",
            transportType: kAudioDeviceTransportTypeDisplayPort,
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
        let zh3 = AudioDeviceInfo(
            id: 130,
            uid: "AppleUSBAudioEngine:Fosi:Fosi Audio ZH3:1100000:1",
            name: "Fosi Audio ZH3",
            manufacturer: "Fosi",
            transportType: kAudioDeviceTransportTypeUSB,
            hasOutput: true,
            hasInput: false,
            supportsVolume: false,
            supportsMute: false
        )
        let virt = AudioDeviceInfo(
            id: 200,
            uid: "eqMac_UID",
            name: "eqMac",
            manufacturer: "Bitgapp",
            transportType: kAudioDeviceTransportTypeVirtual,
            hasOutput: true,
            hasInput: true,
            supportsVolume: true,
            supportsMute: true
        )

        let sorted = ZH3Controller.sortedOutputDevices([dp, virt, speakers, zh3])
        XCTAssertEqual(sorted.map(\.name), [
            "Fosi Audio ZH3",
            "MacBook Pro Speakers",
            "DisplayPort Audio (RTK)",
            "eqMac"
        ])
    }

    func testXBassFrequencyCurvesMatchIFISpecs() {
        let air = XBassParameters(enabled: true, profile: .zenAir, intensity: 1.0, analogDrive: 0.0, autoHeadroom: true, sampleRate: 48000)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 20, parameters: air), 10.0, accuracy: 0.25)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 60, parameters: air), 4.5, accuracy: 0.5)
        XCTAssertLessThan(XBassCurveModel.magnitudeDB(at: 200, parameters: air), 0.7)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 1000, parameters: air), 0.0, accuracy: 0.1)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 10000, parameters: air), 0.0, accuracy: 0.05)

        let trueBass = XBassParameters(enabled: true, profile: .trueBass, intensity: 1.0, analogDrive: 0.0, autoHeadroom: true, sampleRate: 48000)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 20, parameters: trueBass), 10.4, accuracy: 0.3)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 60, parameters: trueBass), 6.56, accuracy: 0.4)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 120, parameters: trueBass), 3.1, accuracy: 0.4)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 1000, parameters: trueBass), 0.0, accuracy: 0.15)

        let can = XBassParameters(enabled: true, profile: .zenCan, intensity: 1.0, analogDrive: 0.0, autoHeadroom: true, sampleRate: 48000)
        XCTAssertGreaterThan(XBassCurveModel.magnitudeDB(at: 20, parameters: can), 11.0)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 60, parameters: can), 4.14, accuracy: 0.5)
        XCTAssertEqual(XBassCurveModel.magnitudeDB(at: 1000, parameters: can), 0.0, accuracy: 0.1)
    }

    func testXBassSubsonicProtectionAndHighSampleRateStability() {
        for fs in [44100.0, 96000.0, 768000.0] {
            let params = XBassParameters(enabled: true, profile: .zenAir, intensity: 1.0, analogDrive: 0.35, autoHeadroom: true, sampleRate: fs)
            let db20 = XBassCurveModel.magnitudeDB(at: 20.0, parameters: params)
            let db5 = XBassCurveModel.magnitudeDB(at: 5.0, parameters: params)
            XCTAssertEqual(db20, 10.0, accuracy: 0.3, "Failed 20 Hz accuracy at \(fs) Hz")
            XCTAssertLessThan(db5, db20 - 4.0, "Subsonic 10 Hz HPF failed at \(fs) Hz")
        }
    }

    func testXBassDSPSineBoostAndAntiClippingLimiter() {
        let fs = 48000.0
        let frames = 9600 // 200 ms so biquad settles completely

        // 1. Measure real 30 Hz sub-bass gain without headroom trim or drive
        let boostParams = XBassParameters(enabled: true, profile: .zenAir, intensity: 1.0, analogDrive: 0.0, autoHeadroom: false, sampleRate: fs)
        let boostProc = XBassDSPProcessor(parameters: boostParams)

        var input = [Float](repeating: 0, count: frames * 2)
        var output = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let s = Float(0.20 * sin(2.0 * Double.pi * 30.0 * Double(i) / fs))
            input[i * 2] = s
            input[i * 2 + 1] = s
        }
        input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                boostProc.processInterleavedStereo(input: inPtr.baseAddress!, output: outPtr.baseAddress!, frameCount: frames)
            }
        }

        var inSq = 0.0
        var outSq = 0.0
        for i in (frames / 2)..<frames {
            inSq += Double(input[i * 2] * input[i * 2])
            outSq += Double(output[i * 2] * output[i * 2])
        }
        let gainDB = 10.0 * log10(outSq / inSq)
        XCTAssertEqual(gainDB, 8.7, accuracy: 0.6)

        // 2. Heavy 0.85 amplitude 30 Hz slam + 1.5x intensity + drive must never clip > 0.995
        let hotParams = XBassParameters(enabled: true, profile: .zenAir, intensity: 1.5, analogDrive: 0.85, autoHeadroom: true, sampleRate: fs)
        let hotProc = XBassDSPProcessor(parameters: hotParams)
        for i in 0..<frames {
            let s = Float(0.85 * sin(2.0 * Double.pi * 30.0 * Double(i) / fs))
            input[i * 2] = s
            input[i * 2 + 1] = s
        }
        input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                hotProc.processInterleavedStereo(input: inPtr.baseAddress!, output: outPtr.baseAddress!, frameCount: frames)
            }
        }
        var maxSample: Float = 0
        for s in output {
            XCTAssertTrue(s.isFinite)
            maxSample = max(maxSample, abs(s))
        }
        XCTAssertLessThanOrEqual(maxSample, 0.995)
        XCTAssertGreaterThan(maxSample, 0.5)
    }

    func testXBassBypassIsBitExact() {
        let proc = XBassDSPProcessor(parameters: XBassParameters(enabled: false, sampleRate: 48000))
        let frames = 256
        let input = (0..<(frames * 2)).map { Float(sin(Double($0) * 0.05) * 0.4) }
        var output = [Float](repeating: 0, count: frames * 2)

        input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                proc.processInterleavedStereo(input: inPtr.baseAddress!, output: outPtr.baseAddress!, frameCount: frames)
            }
        }
        XCTAssertEqual(output, input)
    }

    func testSharedRingReaderStreamsAudioCleanly() {
        let ringPtr = UnsafeMutablePointer<ZH3SharedRing>.allocate(capacity: 1)
        defer { ringPtr.deallocate() }
        zh3_ring_init_for_test(ringPtr, 48000)

        let totalWrite = 2048
        var src = [Float](repeating: 0, count: totalWrite * 2)
        for i in 0..<totalWrite {
            let v = Float(0.25 * sin(2.0 * Double.pi * 40.0 * Double(i) / 48000.0))
            src[i * 2] = v
            src[i * 2 + 1] = -v
        }
        src.withUnsafeBufferPointer { ptr in
            zh3_ring_write_stereo_for_test(ringPtr, ptr.baseAddress!, UInt32(totalWrite))
        }

        var reader = ZH3RingReader()
        zh3_ring_reader_reset(&reader)

        var out = [Float](repeating: 0, count: 256 * 2)
        let ok = out.withUnsafeMutableBufferPointer { outPtr in
            zh3_ring_read_stereo(ringPtr, &reader, outPtr.baseAddress!, 256, 48000.0)
        }
        XCTAssertTrue(ok)
        let energy = out.reduce(Float(0)) { $0 + abs($1) }
        XCTAssertGreaterThan(energy, 1.0)

        zh3_ring_set_running_for_test(ringPtr, 0)
        let stoppedOk = out.withUnsafeMutableBufferPointer { outPtr in
            zh3_ring_read_stereo(ringPtr, &reader, outPtr.baseAddress!, 256, 48000.0)
        }
        XCTAssertFalse(stoppedOk)
        XCTAssertEqual(out.reduce(Float(0)) { $0 + abs($1) }, 0.0)
    }

    func testXBassCustomCurveAndSavedProfileModel() {
        let custom = XBassCustomCurve(
            subBassDB: 12.0,
            punchDB: 4.0,
            upperBassDB: -3.5,
            shelfCutoffHz: 70.0,
            subsonicHz: 14.0
        )
        let params = XBassParameters(
            enabled: true,
            profile: .custom,
            intensity: 1.0,
            analogDrive: 0.25,
            autoHeadroom: false,
            sampleRate: 48000,
            customCurve: custom
        )

        let db25 = XBassCurveModel.magnitudeDB(at: 25.0, parameters: params)
        let db70 = XBassCurveModel.magnitudeDB(at: 70.0, parameters: params)
        let db150 = XBassCurveModel.magnitudeDB(at: 150.0, parameters: params)
        let db2000 = XBassCurveModel.magnitudeDB(at: 2000.0, parameters: params)

        XCTAssertGreaterThan(db25, 9.0)
        XCTAssertGreaterThan(db70, 3.0)
        XCTAssertLessThan(db150, 0.5)
        XCTAssertEqual(db2000, 0.0, accuracy: 0.15)
    }

    func testXBassUnityLoudnessAndZeroDiscontinuityAntiClip() {
        let fs = 48000.0
        let frames = 9600

        // 1. Midrange (1 kHz) must remain at 0.0 dB unity when autoHeadroom is false (no volume drop)
        let unityParams = XBassParameters(
            enabled: true,
            profile: .zenAir,
            intensity: 1.0,
            analogDrive: 0.35,
            autoHeadroom: false,
            sampleRate: fs
        )
        let unityProc = XBassDSPProcessor(parameters: unityParams)

        var input = [Float](repeating: 0, count: frames * 2)
        var output = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let s = Float(0.25 * sin(2.0 * Double.pi * 1000.0 * Double(i) / fs))
            input[i * 2] = s
            input[i * 2 + 1] = s
        }
        input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                unityProc.processInterleavedStereo(input: inPtr.baseAddress!, output: outPtr.baseAddress!, frameCount: frames)
            }
        }
        var inSq = 0.0
        var outSq = 0.0
        for i in (frames / 2)..<frames {
            inSq += Double(input[i * 2] * input[i * 2])
            outSq += Double(output[i * 2] * output[i * 2])
        }
        let midGainDB = 10.0 * log10(outSq / inSq)
        XCTAssertEqual(midGainDB, 0.0, accuracy: 0.08, "Enabling XBass+ should not drop vocal/midrange volume")

        // 2. Heavy 30 Hz +12 dB slam with autoHeadroom OFF must stay <= 0.989 with zero step-crack discontinuities
        let hotParams = XBassParameters(
            enabled: true,
            profile: .zenCan,
            intensity: 1.5,
            analogDrive: 0.85,
            autoHeadroom: false,
            sampleRate: fs
        )
        let hotProc = XBassDSPProcessor(parameters: hotParams)
        for i in 0..<frames {
            let s = Float(0.90 * sin(2.0 * Double.pi * 30.0 * Double(i) / fs))
            input[i * 2] = s
            input[i * 2 + 1] = s
        }
        input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                hotProc.processInterleavedStereo(input: inPtr.baseAddress!, output: outPtr.baseAddress!, frameCount: frames)
            }
        }
        var maxSample: Float = 0
        var maxStepJump: Float = 0
        for i in 1..<frames {
            let cur = output[i * 2]
            let prev = output[(i - 1) * 2]
            XCTAssertTrue(cur.isFinite)
            maxSample = max(maxSample, abs(cur))
            if i > 256 {
                maxStepJump = max(maxStepJump, abs(cur - prev))
            }
        }
        XCTAssertLessThanOrEqual(maxSample, 0.989)
        XCTAssertLessThan(maxStepJump, 0.04, "Detected limiter discontinuity step jump: \(maxStepJump)")
    }

    func testAutoEqIndexAndParametricParserAndSearch() {
        let indexSample = """
        - [Sennheiser HD 650](./oratory1990/over-ear/Sennheiser%20HD%20650) by oratory1990
        - [HIFIMAN Sundara (2018)](./Innerfidelity/over-ear/HIFIMAN%20Sundara%20(2018)) by Innerfidelity
        - [Moondrop Blessing 2](./crinacle/711%20in-ear/Moondrop%20Blessing%202) by crinacle on 711
        """
        let entries = AutoEqParser.parseIndexMarkdown(indexSample)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].formFactor, "Over-Ear")
        XCTAssertEqual(entries[1].relativePath, "Innerfidelity/over-ear/HIFIMAN%20Sundara%20(2018)")
        XCTAssertEqual(entries[2].formFactor, "In-Ear")

        let hits = AutoEqParser.search(entries, query: "sundara 2018")
        XCTAssertEqual(hits.first?.name, "HIFIMAN Sundara (2018)")

        let eqText = """
        Preamp: -6.1 dB
        Filter 1: ON LSC Fc 105 Hz Gain 6.4 dB Q 0.70
        Filter 2: ON PK Fc 3169 Hz Gain -3.5 dB Q 2.00
        Filter 3: ON HSC Fc 10000 Hz Gain -2.1 dB Q 0.70
        """
        let parsed = AutoEqParser.parseParametricEQ(eqText, entry: entries[0])
        XCTAssertEqual(parsed.preampDB, -6.1, accuracy: 1e-6)
        XCTAssertEqual(parsed.filters.count, 3)
        XCTAssertEqual(parsed.filters[0].type, .lsc)
        XCTAssertEqual(parsed.filters[1].type, .pk)
        XCTAssertEqual(parsed.filters[2].type, .hsc)
        XCTAssertNotNil(entries[0].parametricEQURL)
    }

    func testAutoEqBiquadCascadeAndCombinedDSPChain() {
        let filters = [
            AutoEqFilter(id: 1, type: .lsc, frequency: 105.0, gainDB: 6.0, q: 0.70),
            AutoEqFilter(id: 2, type: .hsc, frequency: 10000.0, gainDB: -3.0, q: 0.70)
        ]
        let eqProfile = AutoEqProfile(
            name: "Test Headphone",
            source: "by oratory1990",
            formFactor: "Over-Ear",
            relativePath: "oratory1990/over-ear/Test",
            preampDB: -4.0,
            filters: filters
        )

        for fs in [48000.0, 768000.0] {
            let eqParams = AutoEqParameters(enabled: true, strength: 1.0, profile: eqProfile, sampleRate: fs)
            let flatXBass = XBassParameters(enabled: false, sampleRate: fs)
            let db40 = XBassCurveModel.combinedMagnitudeDB(at: 40.0, xbass: flatXBass, autoEq: eqParams)
            let db15k = XBassCurveModel.combinedMagnitudeDB(at: 15000.0, xbass: flatXBass, autoEq: eqParams)
            XCTAssertGreaterThan(db40, 4.5)
            XCTAssertLessThan(db15k, -1.5)
        }

        // Combined AutoEQ + XBass+ + Large Room at 48 kHz must remain finite and strictly <= 0.989
        let proc = XBassDSPProcessor(
            parameters: XBassParameters(enabled: true, profile: .trueBass, intensity: 1.3, analogDrive: 0.6, autoHeadroom: false, sampleRate: 48000),
            autoEq: AutoEqParameters(enabled: true, strength: 1.0, profile: eqProfile, sampleRate: 48000),
            spatial: RoomSpatialParameters(roomEnabled: true, roomPreset: .largeRoom, roomMix: 0.35, crossfeedAmount: 0.4, stereoWidth: 1.25)
        )
        let frames = 4096
        var input = [Float](repeating: 0, count: frames * 2)
        var output = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            input[i * 2] = Float(0.85 * sin(2.0 * Double.pi * 45.0 * Double(i) / 48000.0))
            input[i * 2 + 1] = Float(0.85 * sin(2.0 * Double.pi * 45.0 * Double(i) / 48000.0 + 0.3))
        }
        input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                proc.processInterleavedStereo(input: inPtr.baseAddress!, output: outPtr.baseAddress!, frameCount: frames)
            }
        }
        var maxSample: Float = 0
        for s in output {
            XCTAssertTrue(s.isFinite)
            maxSample = max(maxSample, abs(s))
        }
        XCTAssertLessThanOrEqual(maxSample, 0.989)
        XCTAssertGreaterThan(maxSample, 0.4)
    }

    func testRoomSpatialProcessorPresetsBalanceCrossfeedAndMono() {
        for preset in SpatialRoomPreset.allCases {
            let sp = RoomSpatialParameters(roomEnabled: true, roomPreset: preset, roomMix: 0.40, roomDamping: 0.45)
            let proc = RoomSpatialProcessor(parameters: sp, sampleRate: 48000.0)
            var tailEnergy = 0.0
            for i in 0..<2400 {
                let impulse = (i < 16) ? 0.5 : 0.0
                let (l, r) = proc.processSample(left: impulse, right: impulse * 0.5)
                XCTAssertTrue(l.isFinite && r.isFinite)
                if i > 600 {
                    tailEnergy += abs(l) + abs(r)
                }
            }
            XCTAssertGreaterThan(tailEnergy, 0.05, "Expected audible reverb tail for \(preset.title)")
        }

        // Dynamic lazy transition: OFF -> ON -> OFF at 96 kHz
        let proc = RoomSpatialProcessor(parameters: RoomSpatialParameters(roomEnabled: false), sampleRate: 96000.0)
        let (dryL, dryR) = proc.processSample(left: 0.25, right: -0.25)
        XCTAssertEqual(dryL, 0.25, accuracy: 1e-6)
        XCTAssertEqual(dryR, -0.25, accuracy: 1e-6)

        proc.reconfigure(parameters: RoomSpatialParameters(roomEnabled: true, roomPreset: .cathedral, roomMix: 0.4), sampleRate: 96000.0, resetState: false)
        for _ in 0..<64 {
            let (l, r) = proc.processSample(left: 0.2, right: 0.2)
            XCTAssertTrue(l.isFinite && r.isFinite)
        }

        // Mono foldback test: opposite L/R signals cancel cleanly
        let monoProc = RoomSpatialProcessor(
            parameters: RoomSpatialParameters(roomEnabled: false, monoEnabled: true),
            sampleRate: 48000.0
        )
        let (ml, mr) = monoProc.processSample(left: 0.8, right: -0.8)
        XCTAssertEqual(ml, 0.0, accuracy: 1e-6)
        XCTAssertEqual(mr, 0.0, accuracy: 1e-6)

        // Balance full left test: attenuates right channel to 0
        let leftBalProc = RoomSpatialProcessor(
            parameters: RoomSpatialParameters(roomEnabled: false, balance: -1.0),
            sampleRate: 48000.0
        )
        let (bl, br) = leftBalProc.processSample(left: 0.7, right: 0.7)
        XCTAssertEqual(bl, 0.7, accuracy: 1e-6)
        XCTAssertEqual(br, 0.0, accuracy: 1e-6)
    }
}
