import Foundation
import CoreAudio
import os
import CZH3Shared

/// Strictly output-only CoreAudio engine supporting two clean roles:
/// 1. XMOS Keep-Alive: streams silent output frames to Fosi Audio ZH3 to avoid USB sleep truncation.
/// 2. Zero-Mic DSP Bridge: reads system mix from `ZH3Audio.driver` shared memory (`/zh3_audio_ring_v2`),
///    applies 64-bit AutoEQ + iFi XBass+ + eqMac Room/Spatial DSP (`XBassDSPProcessor`), and outputs straight to `Fosi Audio ZH3`.
/// Never opens an input stream, never invokes microphone APIs, and never triggers macOS mic/capture indicators.
public final class ZH3AudioEngine {
    public enum Mode: Equatable {
        case stopped
        case keepAlive(zh3ID: AudioDeviceID)
        case xbassBridge(zh3ID: AudioDeviceID, zh3AudioDriverID: AudioDeviceID)
    }

    public private(set) var mode: Mode = .stopped
    public var isRunning: Bool { mode != .stopped }

    public let dspProcessor: XBassDSPProcessor

    private var targetDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?

    private var ringLock = os_unfair_lock_s()
    private var shmRing: UnsafePointer<ZH3SharedRing>?
    private var ringReader = ZH3RingReader()
    private var outputSampleRate: Double = 48000.0
    private var bridgeActive: Bool = false

    private let scratchCapacity: Int = 8192
    private let scratchIn: UnsafeMutablePointer<Float>
    private let scratchOut: UnsafeMutablePointer<Float>
    private var shmRetryTimer: DispatchSourceTimer?

    public init(dspProcessor: XBassDSPProcessor = XBassDSPProcessor()) {
        self.dspProcessor = dspProcessor
        self.scratchIn = .allocate(capacity: scratchCapacity * 2)
        self.scratchOut = .allocate(capacity: scratchCapacity * 2)
        memset(self.scratchIn, 0, scratchCapacity * 2 * MemoryLayout<Float>.size)
        memset(self.scratchOut, 0, scratchCapacity * 2 * MemoryLayout<Float>.size)
        zh3_ring_reader_reset(&ringReader)
    }

    deinit {
        stop()
        scratchIn.deallocate()
        scratchOut.deallocate()
    }

    @discardableResult
    public func startKeepAlive(zh3ID: AudioDeviceID) -> OSStatus {
        let desired = Mode.keepAlive(zh3ID: zh3ID)
        if mode == desired {
            return noErr
        }
        stop()

        os_unfair_lock_lock(&ringLock)
        bridgeActive = false
        os_unfair_lock_unlock(&ringLock)

        let status = startIOProc(on: zh3ID)
        if status == noErr {
            mode = desired
        }
        return status
    }

    @discardableResult
    public func startXBassBridge(
        zh3ID: AudioDeviceID,
        zh3AudioDriverID: AudioDeviceID,
        sampleRate: Double
    ) -> OSStatus {
        let safeRate = max(8000.0, sampleRate)
        dspProcessor.updateSampleRate(safeRate)

        let desired = Mode.xbassBridge(zh3ID: zh3ID, zh3AudioDriverID: zh3AudioDriverID)
        if mode == desired {
            updateOutputSampleRate(safeRate)
            return noErr
        }
        stop()

        let mapped = zh3_shm_open_readonly()
        os_unfair_lock_lock(&ringLock)
        shmRing = mapped
        zh3_ring_reader_reset(&ringReader)
        outputSampleRate = safeRate
        bridgeActive = true
        os_unfair_lock_unlock(&ringLock)

        if mapped == nil {
            startRetryTimer()
        }

        let status = startIOProc(on: zh3ID)
        if status == noErr {
            mode = desired
        } else {
            stopRetryTimer()
            os_unfair_lock_lock(&ringLock)
            bridgeActive = false
            let toClose = shmRing
            shmRing = nil
            os_unfair_lock_unlock(&ringLock)
            if let toClose {
                zh3_shm_close_readonly(toClose)
            }
        }
        return status
    }

    public func updateOutputSampleRate(_ sampleRate: Double) {
        let safeRate = max(8000.0, sampleRate)
        dspProcessor.updateSampleRate(safeRate)
        os_unfair_lock_lock(&ringLock)
        outputSampleRate = safeRate
        zh3_ring_reader_reset(&ringReader)
        os_unfair_lock_unlock(&ringLock)
    }

    public func stop() {
        stopRetryTimer()

        if let procID = ioProcID, targetDeviceID != kAudioObjectUnknown {
            AudioDeviceStop(targetDeviceID, procID)
            AudioDeviceDestroyIOProcID(targetDeviceID, procID)
        }
        ioProcID = nil
        targetDeviceID = kAudioObjectUnknown
        mode = .stopped

        os_unfair_lock_lock(&ringLock)
        bridgeActive = false
        let toClose = shmRing
        shmRing = nil
        zh3_ring_reader_reset(&ringReader)
        os_unfair_lock_unlock(&ringLock)

        if let toClose {
            zh3_shm_close_readonly(toClose)
        }
    }

    private func startIOProc(on deviceID: AudioDeviceID) -> OSStatus {
        var procID: AudioDeviceIOProcID?
        let proc: AudioDeviceIOProc = { _, _, _, _, outOutputData, _, clientData -> OSStatus in
            guard let clientData else {
                ZH3AudioEngine.zeroBuffers(outOutputData)
                return noErr
            }
            let engine = Unmanaged<ZH3AudioEngine>.fromOpaque(clientData).takeUnretainedValue()
            engine.renderOutput(outOutputData)
            return noErr
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let regStatus = AudioDeviceCreateIOProcID(deviceID, proc, selfPtr, &procID)
        guard regStatus == noErr, let procID else {
            return regStatus
        }

        let startStatus = AudioDeviceStart(deviceID, procID)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(deviceID, procID)
            return startStatus
        }

        self.targetDeviceID = deviceID
        self.ioProcID = procID
        return noErr
    }

    private func startRetryTimer() {
        stopRetryTimer()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            os_unfair_lock_lock(&self.ringLock)
            let needOpen = self.bridgeActive && self.shmRing == nil
            os_unfair_lock_unlock(&self.ringLock)

            guard needOpen else {
                self.stopRetryTimer()
                return
            }

            if let opened = zh3_shm_open_readonly() {
                var replaced = false
                os_unfair_lock_lock(&self.ringLock)
                if self.bridgeActive && self.shmRing == nil {
                    self.shmRing = opened
                    zh3_ring_reader_reset(&self.ringReader)
                    replaced = true
                }
                os_unfair_lock_unlock(&self.ringLock)
                if !replaced {
                    zh3_shm_close_readonly(opened)
                }
                self.stopRetryTimer()
            }
        }
        shmRetryTimer = timer
        timer.resume()
    }

    private func stopRetryTimer() {
        shmRetryTimer?.cancel()
        shmRetryTimer = nil
    }

    private static func zeroBuffers(_ outOutputData: UnsafeMutablePointer<AudioBufferList>) {
        let outList = UnsafeMutableAudioBufferListPointer(outOutputData)
        for i in 0..<outList.count {
            if let ptr = outList[i].mData {
                memset(ptr, 0, Int(outList[i].mDataByteSize))
            }
        }
    }

    private func renderOutput(_ outOutputData: UnsafeMutablePointer<AudioBufferList>) {
        guard os_unfair_lock_trylock(&ringLock) else {
            Self.zeroBuffers(outOutputData)
            return
        }
        defer { os_unfair_lock_unlock(&ringLock) }

        guard bridgeActive, let ring = shmRing else {
            Self.zeroBuffers(outOutputData)
            return
        }

        let rate = outputSampleRate
        let outList = UnsafeMutableAudioBufferListPointer(outOutputData)
        guard outList.count > 0 else { return }

        if outList.count == 1 {
            let buf = outList[0]
            let channels = Int(buf.mNumberChannels)
            guard channels >= 2, let rawData = buf.mData else {
                Self.zeroBuffers(outOutputData)
                return
            }
            let dst = rawData.assumingMemoryBound(to: Float.self)
            let totalFrames = Int(buf.mDataByteSize) / (MemoryLayout<Float>.size * channels)
            guard totalFrames > 0 else { return }

            if channels > 2 {
                memset(rawData, 0, Int(buf.mDataByteSize))
            }

            var offset = 0
            while offset < totalFrames {
                let chunk = min(scratchCapacity, totalFrames - offset)
                let hasAudio = zh3_ring_read_stereo(ring, &ringReader, scratchIn, UInt32(chunk), rate)
                if hasAudio {
                    if channels == 2 {
                        dspProcessor.processInterleavedStereo(
                            input: scratchIn,
                            output: dst.advanced(by: offset * 2),
                            frameCount: chunk
                        )
                    } else {
                        dspProcessor.processInterleavedStereo(
                            input: scratchIn,
                            output: scratchOut,
                            frameCount: chunk
                        )
                        for f in 0..<chunk {
                            let base = (offset + f) * channels
                            dst[base] = scratchOut[f * 2]
                            dst[base + 1] = scratchOut[f * 2 + 1]
                        }
                    }
                } else if channels == 2 {
                    memset(dst.advanced(by: offset * 2), 0, chunk * 2 * MemoryLayout<Float>.size)
                }
                offset += chunk
            }
        } else {
            guard let rawL = outList[0].mData, let rawR = outList[1].mData else {
                Self.zeroBuffers(outOutputData)
                return
            }
            let dstL = rawL.assumingMemoryBound(to: Float.self)
            let dstR = rawR.assumingMemoryBound(to: Float.self)
            let totalFrames = min(
                Int(outList[0].mDataByteSize) / MemoryLayout<Float>.size,
                Int(outList[1].mDataByteSize) / MemoryLayout<Float>.size
            )
            guard totalFrames > 0 else { return }

            var offset = 0
            while offset < totalFrames {
                let chunk = min(scratchCapacity, totalFrames - offset)
                let hasAudio = zh3_ring_read_stereo(ring, &ringReader, scratchIn, UInt32(chunk), rate)
                if hasAudio {
                    dspProcessor.processInterleavedStereo(
                        input: scratchIn,
                        output: scratchOut,
                        frameCount: chunk
                    )
                    for f in 0..<chunk {
                        dstL[offset + f] = scratchOut[f * 2]
                        dstR[offset + f] = scratchOut[f * 2 + 1]
                    }
                } else {
                    memset(dstL.advanced(by: offset), 0, chunk * MemoryLayout<Float>.size)
                    memset(dstR.advanced(by: offset), 0, chunk * MemoryLayout<Float>.size)
                }
                offset += chunk
            }
        }
    }
}
