import CoreAudio
import Foundation
import os

/// Levels of the 16 DAW playback channels: what the Mac sends to the Symphony, from every app.
/// The box sends no output meters over USB, so this listens to the Symphony's output stream
/// with a Core Audio tap (macOS 14.2+). macOS asks once for "System Audio Recording" permission;
/// without it the tap hears silence.
///
/// Levels read like the box's input meters: RMS, scaled so a sine reads its peak in dBFS.
final class PlaybackTap {
    static let channels = 16

    private struct Acc {
        var sumSq = [Float](repeating: 0, count: PlaybackTap.channels)
        var frames = 0
    }
    private let acc = OSAllocatedUnfairLock(initialState: Acc())
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private(set) var running = false

    /// Starts listening, or restarts if the Symphony's Core Audio device changed (e.g. after a USB reset).
    func ensureRunning() {
        guard #available(macOS 14.2, *) else { return }
        let dev = ToneOut.symphonyDevice()
        if running && dev == device { return }
        stop()
        guard let dev, let uid = Self.uid(of: dev) else { return }
        device = dev

        let desc = CATapDescription(__excludingProcesses: [], andDeviceUID: uid, withStream: 0)
        desc.name = "Symphony Control playback meters"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var tapID = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(desc, &tapID) == noErr else { return }
        tap = tapID

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Symphony Control playback meters",
            kAudioAggregateDeviceUIDKey: "ca.arraymusic.symphonycontrol.playbacktap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: true]],
        ]
        var aggID = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr else { stop(); return }
        aggregate = aggID

        let acc = self.acc
        var id: AudioDeviceIOProcID?
        let err = AudioDeviceCreateIOProcIDWithBlock(&id, aggID, nil) { _, inData, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            acc.withLockIfAvailable { a in
                var ch = 0, frames = 0
                for b in list {
                    let n = Int(max(b.mNumberChannels, 1))
                    guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { ch += n; continue }
                    frames = Int(b.mDataByteSize) / 4 / n
                    for c in 0..<n where ch + c < PlaybackTap.channels {
                        var s: Float = 0
                        for f in 0..<frames { let v = d[f * n + c]; s += v * v }
                        a.sumSq[ch + c] += s
                    }
                    ch += n
                }
                a.frames += frames
            }
        }
        guard err == noErr, let id else { stop(); return }
        proc = id
        guard AudioDeviceStart(aggID, id) == noErr else { stop(); return }
        running = true
    }

    /// dBFS per playback channel since the last call (nil if no audio arrived).
    func takeLevels() -> [Double]? {
        guard running else { return nil }
        let snap = acc.withLock { a -> Acc in let s = a; a = Acc(); return s }
        guard snap.frames > 0 else { return nil }
        return snap.sumSq.map { s in
            let rms = sqrt(Double(s) / Double(snap.frames)) * 2.0.squareRoot()
            return rms > 1e-6 ? max(20 * log10(rms), Levels.silent) : Levels.silent
        }
    }

    func stop() {
        if let p = proc {
            AudioDeviceStop(aggregate, p)
            AudioDeviceDestroyIOProcID(aggregate, p)
            proc = nil
        }
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = AudioObjectID(kAudioObjectUnknown) }
        if tap != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
        device = AudioObjectID(kAudioObjectUnknown)
        running = false
        acc.withLock { $0 = Acc() }
    }

    private static func uid(of dev: AudioObjectID) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &n, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    deinit { stop() }
}
