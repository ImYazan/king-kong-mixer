import CoreAudio
import Foundation

/// UID prefix for the private aggregate devices this app creates, so we can hide them.
let ownAggregateUIDPrefix = "local.KingKongMixer.tap."

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32

    func symbol(_ direction: Direction) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "square.stack.3d.up"
        default: return direction == .output ? "speaker.wave.2" : "mic"
        }
    }

    var isBluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// Software-only "fake" devices installed by apps such as Zoom, Teams or Crestron.
    var isVirtual: Bool { transport == kAudioDeviceTransportTypeVirtual }
}

enum Direction {
    case output, input
    var scope: AudioObjectPropertyScope {
        self == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
    }
    var defaultSelector: AudioObjectPropertySelector {
        self == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
    }
}

enum Devices {
    static func all(_ direction: Direction) -> [AudioDevice] {
        let ids = CA.getArray(.system, kAudioHardwarePropertyDevices, as: AudioDeviceID.self)
        return ids.compactMap { id -> AudioDevice? in
            guard let uid = CA.getString(id, kAudioDevicePropertyDeviceUID),
                  !uid.hasPrefix(ownAggregateUIDPrefix) else { return nil }
            if CA.get(id, kAudioDevicePropertyIsHidden, as: UInt32.self) == 1 { return nil }
            let streams = CA.getArray(id, kAudioDevicePropertyStreams, direction.scope, as: AudioStreamID.self)
            guard !streams.isEmpty else { return nil }
            let name = CA.getString(id, kAudioObjectPropertyName) ?? uid
            let transport = CA.get(id, kAudioDevicePropertyTransportType, as: UInt32.self) ?? 0
            return AudioDevice(id: id, uid: uid, name: name, transport: transport)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func defaultDevice(_ direction: Direction) -> AudioDeviceID {
        CA.get(.system, direction.defaultSelector, as: AudioDeviceID.self) ?? .unknown
    }

    static func setDefault(_ direction: Direction, _ id: AudioDeviceID) {
        CA.set(.system, direction.defaultSelector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain, id)
        // Keep alert/system sounds on the same speakers, like the macOS Sound menu does.
        if direction == .output {
            CA.set(.system, kAudioHardwarePropertyDefaultSystemOutputDevice,
                   kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain, id)
        }
    }

    // MARK: Volume

    /// Elements that carry a settable volume: the main element if available, otherwise channels 1 and 2.
    private static func volumeElements(_ id: AudioDeviceID, _ direction: Direction) -> [AudioObjectPropertyElement] {
        if CA.isSettable(id, kAudioDevicePropertyVolumeScalar, direction.scope, kAudioObjectPropertyElementMain) {
            return [kAudioObjectPropertyElementMain]
        }
        return [1, 2].filter { CA.isSettable(id, kAudioDevicePropertyVolumeScalar, direction.scope, $0) }
    }

    /// nil means the device has no software volume control (e.g. HDMI displays).
    static func volume(_ id: AudioDeviceID, _ direction: Direction) -> Float? {
        let elements = volumeElements(id, direction)
        let values = elements.compactMap { CA.get(id, kAudioDevicePropertyVolumeScalar, direction.scope, $0, as: Float32.self) }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Float(values.count)
    }

    static func setVolume(_ id: AudioDeviceID, _ direction: Direction, _ value: Float) {
        let v = Float32(min(max(value, 0), 1))
        for element in volumeElements(id, direction) {
            CA.set(id, kAudioDevicePropertyVolumeScalar, direction.scope, element, v)
        }
    }

    private static func muteElement(_ id: AudioDeviceID, _ direction: Direction) -> AudioObjectPropertyElement? {
        if CA.isSettable(id, kAudioDevicePropertyMute, direction.scope, kAudioObjectPropertyElementMain) {
            return kAudioObjectPropertyElementMain
        }
        return CA.isSettable(id, kAudioDevicePropertyMute, direction.scope, 1) ? 1 : nil
    }

    /// nil means the device can't be muted in software.
    static func isMuted(_ id: AudioDeviceID, _ direction: Direction) -> Bool? {
        guard let element = muteElement(id, direction) else { return nil }
        return CA.get(id, kAudioDevicePropertyMute, direction.scope, element, as: UInt32.self).map { $0 != 0 }
    }

    static func setMuted(_ id: AudioDeviceID, _ direction: Direction, _ muted: Bool) {
        if let element = muteElement(id, direction) {
            CA.set(id, kAudioDevicePropertyMute, direction.scope, element, UInt32(muted ? 1 : 0))
            if element == 1, CA.isSettable(id, kAudioDevicePropertyMute, direction.scope, 2) {
                CA.set(id, kAudioDevicePropertyMute, direction.scope, 2, UInt32(muted ? 1 : 0))
            }
        }
    }
}
