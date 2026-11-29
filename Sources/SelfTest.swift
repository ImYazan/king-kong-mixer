import AppKit
import CoreAudio
import SwiftUI

/// Hidden diagnostics:  open "King Kong Mixer.app" --args --selftest <out.txt> [--tap <app id or name>]
enum SelfTest {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest") else { return }
        let outPath = i + 1 < args.count ? args[i + 1] : NSTemporaryDirectory() + "soundmixer-selftest.txt"
        var log = ""
        func p(_ s: String) { log += s + "\n" }

        for direction in [Direction.output, .input] {
            let def = Devices.defaultDevice(direction)
            p("[\(direction == .output ? "output" : "input")] default=\(def)")
            for d in Devices.all(direction) {
                p("  \(d.id == def ? "*" : " ") \(d.name)  uid=\(d.uid)  vol=\(Devices.volume(d.id, direction).map { String($0) } ?? "n/a")  muted=\(Devices.isMuted(d.id, direction).map { String($0) } ?? "n/a")")
            }
        }
        p("permission=\(AudioCapturePermission.status)")
        let apps = AudioApps.current().sorted { $0.name < $1.name }
        for a in apps {
            p("app \(a.name)  id=\(a.id)  playing=\(a.isPlaying)  processes=\(a.processObjectIDs)")
        }

        if let j = args.firstIndex(of: "--tap"), j + 1 < args.count {
            let wanted = args[j + 1]
            if AudioCapturePermission.status != .authorized {
                p("requesting permission...")
                var done = false
                AudioCapturePermission.request { granted in p("granted=\(granted)"); done = true }
                let deadline = Date().addingTimeInterval(90)
                while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
                p("permission now=\(AudioCapturePermission.status)")
            }
            let outputID = Devices.defaultDevice(.output)
            if let app = AudioApps.current().first(where: { $0.id == wanted || $0.name == wanted }),
               let output = Devices.all(.output).first(where: { $0.id == outputID }) {
                do {
                    let tap = try AppVolumeTap(appName: app.name, processes: app.processObjectIDs, output: output, gain: 0)
                    RunLoop.main.run(until: Date().addingTimeInterval(3))
                    let s = tap.stats
                    p("tap OK on \(output.name): callbacks=\(s.callbacks) peak=\(s.peak)")
                    tap.setGain(0)
                    RunLoop.main.run(until: Date().addingTimeInterval(1))
                    tap.stop()
                    p("tap stopped")
                } catch {
                    p("tap FAILED: \(error.localizedDescription)")
                }
            } else {
                p("tap target '\(wanted)' not found")
            }
        }

        if let k = args.firstIndex(of: "--model-test"), k + 1 < args.count {
            MainActor.assumeIsolated {
                let m = MixerModel.shared
                m.start()
                RunLoop.main.run(until: Date().addingTimeInterval(1))
                guard let app = m.apps.first(where: { $0.id == args[k + 1] }) else { p("model-test: app not listed"); return }
                p("model-test: taps before=\(m.activeTapCount)")
                m.setAppVolume(app, 0)
                RunLoop.main.run(until: Date().addingTimeInterval(2))
                p("volume 0%: taps=\(m.activeTapCount) stats=\(String(describing: m.tapStats(app.id))) setting=\(m.setting(for: app))")
                m.setAppVolume(app, 0.2)
                m.toggleAppMute(app)
                RunLoop.main.run(until: Date().addingTimeInterval(1))
                p("muted: taps=\(m.activeTapCount) setting=\(m.setting(for: app)) gain=\(m.setting(for: app).gain)")
                m.resetApp(app)
                RunLoop.main.run(until: Date().addingTimeInterval(1))
                p("reset: taps=\(m.activeTapCount) settings=\(m.settings) error=\(m.errorMessage ?? "none")")
                m.shutdown()
            }
        }

        if let k = args.firstIndex(of: "--snapshot"), k + 1 < args.count {
            MainActor.assumeIsolated {
                let model = MixerModel.shared
                model.start()
                RunLoop.main.run(until: Date().addingTimeInterval(1.5))
                p("visible outputs: \(model.outputDevices.map(\.name))  inputs: \(model.inputDevices.map(\.name))")
                model.setShowVirtualDevices(true)
                p("with virtual: \(model.outputDevices.map(\.name))")
                model.setShowVirtualDevices(false)
                let host = NSHostingView(rootView: MixerView(model: model).background(Color(nsColor: .windowBackgroundColor)))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                window.orderFront(nil)
                RunLoop.main.run(until: Date().addingTimeInterval(1))
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[k + 1]))
                    p("snapshot \(host.bounds.size)")
                }
                model.shutdown()
            }
        }

        try? log.write(toFile: outPath, atomically: true, encoding: .utf8)
        exit(0)
    }
}
