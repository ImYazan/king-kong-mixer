// King Kong Mixer is licensed under the GNU GPL v3 (see LICENSE).
//
// Portions adapted from FineTune (https://github.com/ronitsingh10/FineTune),
// Copyright (C) 2026 Ronit Singh, GPL v3: disableHardwareInputStreams(), turning off
// tap drift compensation on Bluetooth outputs, and the gain-ramp formula.
// The tap + aggregate device setup follows AudioCap (https://github.com/insidegui/AudioCap),
// Copyright (c) 2024 Guilherme Rambo, BSD 2-Clause; see THIRD-PARTY-NOTICES.md.

import CoreAudio
import AudioToolbox
import Foundation
import Synchronization

/// Per-app volume works like this (the same approach as FineTune / AudioCap on GitHub):
///  1. Create a Core Audio *process tap* on the app's processes with `.mutedWhenTapped`,
///     which silences the app's normal output while we're reading from the tap.
///  2. Create a private aggregate device = current output device + that tap.
///  3. In the aggregate's IO callback, copy the tapped audio to the output, multiplied by our gain.
final class AppVolumeTap {
    struct Failure: LocalizedError {
        let step: String
        let status: OSStatus
        var errorDescription: String? { "Could not \(step) (error \(status))" }
    }

    /// State shared with the real-time audio thread.
    final class RenderState: @unchecked Sendable {
        private let targetBits = Atomic<UInt32>(0)
        let peakBits = Atomic<UInt32>(0)     // loudest input sample seen (diagnostics)
        let callbacks = Atomic<Int>(0)
        var current: Float = 0          // touched only by the audio thread after start
        var smoothing: Float = 0.001    // per-sample ramp coefficient (avoids clicks)
        var leftChannel = 0             // destination channels on the output device (0-based)
        var rightChannel = 1

        var target: Float {
            get { Float(bitPattern: targetBits.load(ordering: .relaxed)) }
            set { targetBits.store(newValue.bitPattern, ordering: .relaxed) }
        }
    }

    let processObjectIDs: [AudioObjectID]
    let outputUID: String
    private let state = RenderState()
    private var tapID = AudioObjectID.unknown
    private var aggregateID = AudioObjectID.unknown
    private var procID: AudioDeviceIOProcID?
    private static let ioQueue = DispatchQueue(label: "KingKongMixer.io", qos: .userInteractive)

    init(appName: String, processes: [AudioObjectID], output: AudioDevice, gain: Float) throws {
        processObjectIDs = processes
        outputUID = output.uid
        state.target = gain
        state.current = gain
        do {
            try start(appName: appName, output: output)
        } catch {
            stop()
            throw error
        }
    }

    deinit { stop() }

    func setGain(_ gain: Float) { state.target = gain }

    /// Diagnostics: (IO callbacks so far, loudest tapped sample).
    var stats: (callbacks: Int, peak: Float) {
        (state.callbacks.load(ordering: .relaxed), Float(bitPattern: state.peakBits.load(ordering: .relaxed)))
    }

    private func start(appName: String, output: AudioDevice) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        description.uuid = UUID()
        description.name = "KingKongMixer \(appName)"
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true

        var tap = AudioObjectID.unknown
        var err = AudioHardwareCreateProcessTap(description, &tap)
        guard err == noErr else { throw Failure(step: "tap \(appName)'s audio", status: err) }
        tapID = tap

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "KingKongMixer \(appName)",
            kAudioAggregateDeviceUIDKey: ownAggregateUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output.uid,
            kAudioAggregateDeviceClockDeviceKey: output.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output.uid]],
            kAudioAggregateDeviceTapListKey: [[
                // Bluetooth output and tap share a clock; drift compensation there causes crackles.
                kAudioSubTapDriftCompensationKey: !output.isBluetooth,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var agg = AudioObjectID.unknown
        err = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg)
        guard err == noErr else { throw Failure(step: "create the playback device", status: err) }
        aggregateID = agg

        // Give the HAL a moment to bring the new device up.
        for _ in 0..<100 where CA.get(agg, kAudioDevicePropertyDeviceIsAlive, as: UInt32.self) != 1 {
            usleep(5_000)
        }

        let sampleRate = CA.get(agg, kAudioDevicePropertyNominalSampleRate, as: Float64.self) ?? 48_000
        state.smoothing = Float(1 - exp(-1 / (max(sampleRate, 8_000) * 0.03)))   // ~30 ms ramp
        let stereo = CA.getArray(output.id, kAudioDevicePropertyPreferredChannelsForStereo,
                                 kAudioObjectPropertyScopeOutput, as: UInt32.self)
        if stereo.count == 2, stereo[0] >= 1, stereo[1] >= 1 {
            state.leftChannel = Int(stereo[0]) - 1
            state.rightChannel = Int(stereo[1]) - 1
        }

        let renderState = state
        err = AudioDeviceCreateIOProcIDWithBlock(&procID, agg, Self.ioQueue) { _, input, _, output, _ in
            AppVolumeTap.render(renderState, input, output)
        }
        guard err == noErr, procID != nil else { throw Failure(step: "start audio processing", status: err) }

        disableHardwareInputStreams()

        err = AudioDeviceStart(agg, procID)
        guard err == noErr else { throw Failure(step: "start playback", status: err) }
    }

    func stop() {
        if aggregateID.isValid {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID.isValid {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = .unknown
        tapID = .unknown
    }

    /// If the output device also has microphones (USB/Bluetooth headsets), tell the HAL we
    /// don't use them. Otherwise macOS would turn the mic on, ask for microphone permission,
    /// and Bluetooth headsets would drop to low-quality "call" mode.
    private func disableHardwareInputStreams() {
        guard let procID else { return }
        let inputCount = CA.getArray(aggregateID, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput,
                                     as: AudioStreamID.self).count
        guard inputCount > 1 else { return }   // only the tap stream; nothing to disable

        // struct AudioHardwareIOProcStreamUsage { void *mIOProc; UInt32 mNumberStreams; UInt32 mStreamIsOn[]; }
        let header = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
        let size = header + inputCount * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(procID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(inputCount), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        for i in 0..<inputCount {
            // The tap is the last input stream of the aggregate; keep only that one on.
            raw.storeBytes(of: UInt32(i == inputCount - 1 ? 1 : 0), toByteOffset: header + i * 4, as: UInt32.self)
        }
        var addr = CA.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(aggregateID, &addr, 0, nil, UInt32(size), raw)
    }

    // MARK: Real-time audio (no allocations, no locks)

    private static func render(_ state: RenderState,
                               _ inList: UnsafePointer<AudioBufferList>,
                               _ outList: UnsafeMutablePointer<AudioBufferList>) {
        let outputs = UnsafeMutableAudioBufferListPointer(outList)
        for buffer in outputs {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }

        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inList))
        guard inputs.count > 0 else { return }
        let tap = inputs[inputs.count - 1]
        guard let tapData = tap.mData else { return }
        let inChannels = max(1, Int(tap.mNumberChannels))
        let inFrames = Int(tap.mDataByteSize) / (MemoryLayout<Float>.size * inChannels)
        let src = tapData.assumingMemoryBound(to: Float.self)

        var totalChannels = 0
        for buffer in outputs { totalChannels += Int(buffer.mNumberChannels) }
        guard totalChannels > 0, inFrames > 0 else { return }

        // Map a flat output channel index to (buffer, channel within buffer).
        func locate(_ flat: Int) -> (Int, Int) {
            var remaining = min(max(flat, 0), totalChannels - 1)
            for i in 0..<outputs.count {
                let n = Int(outputs[i].mNumberChannels)
                if remaining < n { return (i, remaining) }
                remaining -= n
            }
            return (0, 0)
        }
        let (lBuf, lCh) = locate(state.leftChannel)
        let (rBuf, rCh) = locate(totalChannels == 1 ? 0 : state.rightChannel)
        guard let lData = outputs[lBuf].mData, let rData = outputs[rBuf].mData else { return }
        let lStride = max(1, Int(outputs[lBuf].mNumberChannels))
        let rStride = max(1, Int(outputs[rBuf].mNumberChannels))
        let lFrames = Int(outputs[lBuf].mDataByteSize) / (MemoryLayout<Float>.size * lStride)
        let rFrames = Int(outputs[rBuf].mDataByteSize) / (MemoryLayout<Float>.size * rStride)
        let frames = min(inFrames, lFrames, rFrames)
        let left = lData.assumingMemoryBound(to: Float.self)
        let right = rData.assumingMemoryBound(to: Float.self)
        let mono = lBuf == rBuf && lCh == rCh

        let target = state.target
        let k = state.smoothing
        var gain = state.current
        var peak = Float(bitPattern: state.peakBits.load(ordering: .relaxed))
        state.callbacks.add(1, ordering: .relaxed)
        for f in 0..<frames {
            gain += (target - gain) * k
            let inL = src[f * inChannels]
            let inR = inChannels > 1 ? src[f * inChannels + 1] : inL
            peak = max(peak, abs(inL), abs(inR))
            let l = inL * gain
            let r = inR * gain
            if mono {
                left[f * lStride + lCh] = (l + r) * 0.5
            } else {
                left[f * lStride + lCh] = l
                right[f * rStride + rCh] = r
            }
        }
        state.current = gain
        state.peakBits.store(peak.bitPattern, ordering: .relaxed)
    }
}
