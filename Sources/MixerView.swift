import SwiftUI
import CoreAudio

struct MixerView: View {
    @ObservedObject var model: MixerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("King Kong Mixer").font(.headline)
                Spacer()
            }

            if model.permission == .denied {
                PermissionBanner()
            }

            DeviceSection(model: model, direction: .output)
            Divider()
            DeviceSection(model: model, direction: .input)
            Divider()
            appsSection

            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .onTapGesture { model.errorMessage = nil }
            }

            Divider()
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Launch at login", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }))
                    Toggle("Show virtual devices", isOn: Binding(
                        get: { model.showVirtualDevices },
                        set: { model.setShowVirtualDevices($0) }))
                        .help("Fake speakers and mics installed by apps like Zoom, Teams and Crestron. You normally don't pick these yourself.")
                }
                .toggleStyle(.checkbox)
                .font(.callout)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 360)
        .onAppear {
            model.refreshDevices()
            model.refreshApps()
        }
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Apps", symbol: "square.grid.2x2")
            if model.apps.isEmpty {
                Text("No apps are playing sound right now. Start playing something and it will appear here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(model.apps) { app in
                            AppRow(model: model, app: app)
                        }
                    }
                }
                .frame(maxHeight: 320)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SectionTitle: View {
    let text: String
    let symbol: String
    var body: some View {
        Label(text.uppercased(), systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

struct DeviceSection: View {
    @ObservedObject var model: MixerModel
    let direction: Direction

    private var isOutput: Bool { direction == .output }
    private var devices: [AudioDevice] { isOutput ? model.outputDevices : model.inputDevices }
    private var selected: AudioDeviceID { isOutput ? model.outputID : model.inputID }
    private var volume: Float? { isOutput ? model.outputVolume : model.inputVolume }
    private var muted: Bool? { isOutput ? model.outputMuted : model.inputMuted }

    private var levelSymbol: String {
        let isMuted = muted == true || (volume ?? 1) == 0
        if isOutput { return isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill" }
        return isMuted ? "mic.slash.fill" : "mic.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: isOutput ? "Output" : "Input", symbol: isOutput ? "hifispeaker" : "mic")

            if devices.isEmpty {
                Text("No \(isOutput ? "output" : "input") devices found").font(.callout).foregroundStyle(.secondary)
            } else {
                Picker("Device", selection: Binding(
                    get: { selected },
                    set: { model.selectDevice(direction, $0) })) {
                    ForEach(devices) { device in
                        Label(device.name, systemImage: device.symbol(direction)).tag(device.id)
                    }
                }
                .labelsHidden()
            }

            HStack(spacing: 10) {
                Button {
                    model.setDeviceMuted(direction, !(muted ?? false))
                } label: {
                    Image(systemName: levelSymbol)
                        .frame(width: 20)
                        .foregroundStyle(muted == true ? .red : .primary)
                }
                .buttonStyle(.borderless)
                .disabled(muted == nil)
                .help(muted == true ? "Unmute" : "Mute")

                Slider(value: Binding(
                    get: { Double(volume ?? 0) },
                    set: { model.setDeviceVolume(direction, Float($0)) }), in: 0...1)
                    .disabled(volume == nil)
                    .opacity(muted == true ? 0.5 : 1)

                Text(volume.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
            }
            if volume == nil && !devices.isEmpty {
                Text("This device's volume can only be changed on the device itself.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct AppRow: View {
    @ObservedObject var model: MixerModel
    let app: AudioApp

    var body: some View {
        let s = model.setting(for: app)
        HStack(spacing: 10) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: 28, height: 28)
                .opacity(app.isPlaying ? 1 : 0.6)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(app.name).font(.callout).lineLimit(1)
                    if app.isPlaying {
                        Image(systemName: "waveform")
                            .font(.caption2)
                            .foregroundStyle(.green)
                            .help("Playing")
                    }
                    Spacer()
                    Text(s.muted ? "Muted" : "\(Int((s.volume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(s.muted ? .red : .secondary)
                        .onTapGesture(count: 2) { model.resetApp(app) }
                        .help("Double-click to reset to 100%")
                }
                HStack(spacing: 8) {
                    Button { model.toggleAppMute(app) } label: {
                        Image(systemName: s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 20)
                            .foregroundStyle(s.muted ? .red : .primary)
                    }
                    .buttonStyle(.borderless)
                    .help(s.muted ? "Unmute \(app.name)" : "Mute \(app.name)")

                    Slider(value: Binding(
                        get: { Double(s.volume) },
                        set: { model.setAppVolume(app, Float($0)) }), in: 0...1)
                        .controlSize(.small)
                        .opacity(s.muted ? 0.5 : 1)
                }
            }
        }
    }
}

struct PermissionBanner: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Permission needed for per-app volume", systemImage: "lock.fill")
                .font(.callout.weight(.semibold))
            Text("Turn on King Kong Mixer under System Settings › Privacy & Security › Screen & System Audio Recording (System Audio Recording Only).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings") { AudioCapturePermission.openSettings() }
                .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
    }
}
