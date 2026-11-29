import AppKit
import CoreAudio
import ServiceManagement
import SwiftUI

struct AppSetting: Codable, Equatable {
    var volume: Float = 1     // slider position 0...1
    var muted = false
    var isDefault: Bool { volume >= 0.995 && !muted }
    /// Squared taper so the slider feels even to the ear (50% ≈ -12 dB).
    var gain: Float { muted ? 0 : volume * volume }
}

@MainActor
final class MixerModel: ObservableObject {
    static let shared = MixerModel()

    // Devices
    @Published private(set) var outputDevices: [AudioDevice] = []
    @Published private(set) var inputDevices: [AudioDevice] = []
    @Published private(set) var outputID = AudioDeviceID.unknown
    @Published private(set) var inputID = AudioDeviceID.unknown
    @Published private(set) var outputVolume: Float?
    @Published private(set) var outputMuted: Bool?
    @Published private(set) var inputVolume: Float?
    @Published private(set) var inputMuted: Bool?
    @Published private(set) var showVirtualDevices = UserDefaults.standard.bool(forKey: "showVirtualDevices")
    private var allOutputDevices: [AudioDevice] = []
    private var allInputDevices: [AudioDevice] = []

    // Apps
    @Published private(set) var apps: [AudioApp] = []
    @Published private(set) var settings: [String: AppSetting] = [:]
    @Published private(set) var permission: AudioCapturePermission.Status = .unknown
    @Published var errorMessage: String?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var allApps: [AudioApp] = []
    private var seenPlaying: Set<String> = []
    private var taps: [String: AppVolumeTap] = [:]
    private var isSyncing = false
    private var needsResync = false
    private var awaitingPermission = false
    private var lastDeviceEdit = Date.distantPast
    private var timer: Timer?
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private let settingsKey = "appSettings"

    private init() {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let saved = try? JSONDecoder().decode([String: AppSetting].self, from: data) {
            settings = saved
        }
    }

    // MARK: Lifecycle

    func start() {
        permission = AudioCapturePermission.status
        refreshDevices()
        refreshApps()

        let selectors: [AudioObjectPropertySelector] = [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyProcessObjectList,
        ]
        for selector in selectors {
            var addr = CA.address(selector)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in
                    self?.refreshDevices()
                    self?.refreshApps()
                }
            }
            if AudioObjectAddPropertyListenerBlock(.system, &addr, .main, block) == noErr {
                listeners.append((addr, block))
            }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func shutdown() {
        timer?.invalidate()
        for (addr, block) in listeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(.system, &a, .main, block)
        }
        listeners.removeAll()
        taps.values.forEach { $0.stop() }
        taps.removeAll()
    }

    private func tick() {
        if permission != .authorized { permission = AudioCapturePermission.status }
        if Date().timeIntervalSince(lastDeviceEdit) > 1 { refreshDeviceLevels() }
        refreshApps()
    }

    // MARK: Devices

    func refreshDevices() {
        allOutputDevices = Devices.all(.output)
        allInputDevices = Devices.all(.input)
        outputID = Devices.defaultDevice(.output)
        inputID = Devices.defaultDevice(.input)
        applyDeviceFilter()
        refreshDeviceLevels()
    }

    /// Hides virtual devices unless asked to show them. The device currently in use is
    /// always listed, even if it's virtual, so the menu never shows a blank selection.
    private func applyDeviceFilter() {
        func visible(_ list: [AudioDevice], _ selected: AudioDeviceID) -> [AudioDevice] {
            list.filter { showVirtualDevices || !$0.isVirtual || $0.id == selected }
        }
        outputDevices = visible(allOutputDevices, outputID)
        inputDevices = visible(allInputDevices, inputID)
    }

    func setShowVirtualDevices(_ on: Bool) {
        showVirtualDevices = on
        UserDefaults.standard.set(on, forKey: "showVirtualDevices")
        applyDeviceFilter()
    }

    private func refreshDeviceLevels() {
        outputVolume = Devices.volume(outputID, .output)
        outputMuted = Devices.isMuted(outputID, .output)
        inputVolume = Devices.volume(inputID, .input)
        inputMuted = Devices.isMuted(inputID, .input)
    }

    func selectDevice(_ direction: Direction, _ id: AudioDeviceID) {
        Devices.setDefault(direction, id)
        refreshDevices()
        syncTaps()
    }

    func setDeviceVolume(_ direction: Direction, _ value: Float) {
        lastDeviceEdit = Date()
        let id = direction == .output ? outputID : inputID
        Devices.setVolume(id, direction, value)
        if direction == .output {
            outputVolume = value
            if value > 0, outputMuted == true { setDeviceMuted(.output, false) }
        } else {
            inputVolume = value
        }
    }

    func setDeviceMuted(_ direction: Direction, _ muted: Bool) {
        lastDeviceEdit = Date()
        let id = direction == .output ? outputID : inputID
        Devices.setMuted(id, direction, muted)
        if direction == .output { outputMuted = muted } else { inputMuted = muted }
    }

    // MARK: Apps

    func setting(for app: AudioApp) -> AppSetting { settings[app.id] ?? AppSetting() }

    func setAppVolume(_ app: AudioApp, _ volume: Float) {
        var s = setting(for: app)
        s.volume = min(max(volume, 0), 1)
        if s.volume > 0.005 { s.muted = false }
        update(app, s)
    }

    func toggleAppMute(_ app: AudioApp) {
        var s = setting(for: app)
        s.muted.toggle()
        if !s.muted && s.volume < 0.01 { s.volume = 1 }
        update(app, s)
    }

    func resetApp(_ app: AudioApp) { update(app, AppSetting()) }

    private func update(_ app: AudioApp, _ s: AppSetting) {
        if s.isDefault { settings.removeValue(forKey: app.id) } else { settings[app.id] = s }
        // Remember settings across launches for apps with a bundle ID.
        if let data = try? JSONEncoder().encode(settings.filter { !$0.key.hasPrefix("pid:") }) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
        // Fast path while dragging: just change the gain of the running tap.
        if let tap = taps[app.id], !s.isDefault {
            tap.setGain(s.gain)
        } else {
            syncTaps()
        }
    }

    func refreshApps() {
        let current = AudioApps.current()
        let ids = Set(current.map(\.id))
        seenPlaying.formIntersection(ids)
        for app in current where app.isPlaying { seenPlaying.insert(app.id) }
        allApps = current

        let visible = current
            .filter { $0.isPlaying || seenPlaying.contains($0.id) || settings[$0.id] != nil }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let changed = visible.map { "\($0.id)|\($0.isPlaying)|\($0.processObjectIDs)" }
            != apps.map { "\($0.id)|\($0.isPlaying)|\($0.processObjectIDs)" }
        if changed { apps = visible }
        syncTaps()
    }

    /// Makes the set of running taps match the settings: a tap exists only for apps whose
    /// volume isn't 100% or which are muted. Rebuilds taps when the output device or the
    /// app's processes change.
    private func syncTaps() {
        if isSyncing { needsResync = true; return }
        isSyncing = true
        defer {
            isSyncing = false
            if needsResync { needsResync = false; syncTaps() }
        }

        let wanted = allApps.filter { !(settings[$0.id]?.isDefault ?? true) }
        let output = allOutputDevices.first { $0.id == outputID }

        // Ask for "System Audio Recording" permission the first time it's needed.
        if !wanted.isEmpty && permission == .unknown && !awaitingPermission {
            awaitingPermission = true
            AudioCapturePermission.request { [weak self] granted in
                guard let self else { return }
                self.awaitingPermission = false
                self.permission = granted ? .authorized : AudioCapturePermission.status
                if self.permission == .unknown && granted { self.permission = .authorized }
                self.syncTaps()
            }
        }
        let allowed = permission == .authorized && output != nil

        for (id, tap) in taps where !allowed || !wanted.contains(where: { $0.id == id }) {
            tap.stop()
            taps.removeValue(forKey: id)
        }
        guard allowed, let output else { return }

        for app in wanted {
            let s = settings[app.id] ?? AppSetting()
            if let tap = taps[app.id], tap.processObjectIDs == app.processObjectIDs, tap.outputUID == output.uid {
                tap.setGain(s.gain)
                continue
            }
            do {
                // Build the new tap before removing the old one so muted apps never "blip".
                let newTap = try AppVolumeTap(appName: app.name, processes: app.processObjectIDs, output: output, gain: s.gain)
                taps[app.id]?.stop()
                taps[app.id] = newTap
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Misc

    var activeTapCount: Int { taps.count }
    func tapStats(_ appID: String) -> (callbacks: Int, peak: Float)? { taps[appID]?.stats }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorMessage = "Launch at login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
