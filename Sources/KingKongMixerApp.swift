import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        SelfTest.runIfRequested()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MixerModel.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Apps go back to their normal volume when the mixer quits.
        MixerModel.shared.shutdown()
    }
}

@main
struct KingKongMixerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = MixerModel.shared

    var body: some Scene {
        MenuBarExtra {
            MixerView(model: model)
        } label: {
            Image(systemName: model.outputMuted == true ? "speaker.slash.fill" : "slider.vertical.3")
        }
        .menuBarExtraStyle(.window)
    }
}
