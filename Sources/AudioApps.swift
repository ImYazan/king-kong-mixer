// King Kong Mixer is licensed under the GNU GPL v3 (see LICENSE).
//
// Portions adapted from FineTune (https://github.com/ronitsingh10/FineTune),
// Copyright (C) 2026 Ronit Singh, GPL v3: the list of hidden system processes and
// grouping helper processes under their app (responsible-process lookup + parent walk).

import AppKit
import CoreAudio
import Darwin

/// An application (possibly made of several helper processes) known to the audio system.
struct AudioApp: Identifiable {
    /// Stable key: bundle ID when known, otherwise "pid:<pid>". Used to remember settings.
    let id: String
    let pid: pid_t
    let name: String
    let icon: NSImage
    var processObjectIDs: [AudioObjectID]
    var isPlaying: Bool
}

enum AudioApps {
    // Background system services that use audio but aren't apps you'd want to mix.
    private static let hiddenBundlePrefixes = [
        "com.apple.siri", "com.apple.Siri", "com.apple.assistant", "com.apple.audio", "com.apple.coreaudio",
        "com.apple.mediaremote", "com.apple.systemsound", "com.apple.springboard", "com.apple.notificationcenter",
        "com.apple.NotificationCenter", "com.apple.UserNotifications", "com.apple.speech", "com.apple.SpeechRecognitionCore",
        "com.apple.dictation", "com.apple.corespeech", "com.apple.CoreSpeech", "com.apple.accessibility.heard",
        "com.apple.hearingd", "com.apple.voicebankingd", "com.apple.VoiceControl", "com.apple.frontboard",
    ]
    private static let hiddenNames = ["systemsoundserverd", "coreaudiod", "audiomxd", "speechrecognitiond", "dictationd", "corespeechd"]

    private typealias ResponsibleFunc = @convention(c) (pid_t) -> pid_t
    private static let responsibleFunc: ResponsibleFunc? = {
        // RTLD_DEFAULT is (void *)-2 on macOS.
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFunc.self)
    }()

    private static func kinfo(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    private static func parentPID(_ pid: pid_t) -> pid_t? {
        guard let ppid = kinfo(pid)?.kp_eproc.e_ppid else { return nil }
        return ppid > 1 && ppid != pid ? ppid : nil
    }

    private struct RunningApps {
        let byPID: [pid_t: NSRunningApplication]
        let byPath: [String: NSRunningApplication]

        init() {
            let all = NSWorkspace.shared.runningApplications
            byPID = Dictionary(all.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { _, b in b })
            byPath = Dictionary(all.compactMap { a in a.bundleURL.map { ($0.path, a) } }, uniquingKeysWith: { a, _ in a })
        }

        /// The user-facing app for a pid. Helper apps bundled inside another app
        /// (".../Microsoft Edge.app/.../Edge Helper.app") map to the outer app.
        func topLevelApp(_ pid: pid_t) -> NSRunningApplication? {
            guard let app = byPID[pid], let path = app.bundleURL?.path, path.hasSuffix(".app") else { return nil }
            if let r = path.range(of: ".app/") {
                let outer = String(path[..<r.lowerBound]) + ".app"
                return byPath[outer] ?? app
            }
            return app
        }
    }

    /// Maps helper processes (e.g. "Google Chrome Helper", "WebKit GPU") to the app the user sees.
    private static func owningApp(for pid: pid_t, in apps: RunningApps) -> NSRunningApplication? {
        // macOS tracks which app is "responsible" for helpers and XPC services.
        if let r = responsibleFunc?(pid), r > 0, let app = apps.topLevelApp(r) { return app }
        var current = pid
        var visited: Set<pid_t> = [pid]
        while true {
            if let app = apps.topLevelApp(current) { return app }
            guard let p = parentPID(current), visited.insert(p).inserted else { return nil }
            current = p
        }
    }

    private static func processName(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return String(cString: buf)
    }

    static func current() -> [AudioApp] {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let running = RunningApps()
        var byKey: [String: AudioApp] = [:]

        for object in CA.getArray(.system, kAudioHardwarePropertyProcessObjectList, as: AudioObjectID.self) {
            guard let pid = CA.get(object, kAudioProcessPropertyPID, as: pid_t.self), pid > 0, pid != myPID else { continue }
            let playing = (CA.get(object, kAudioProcessPropertyIsRunningOutput, as: UInt32.self) ?? 0) != 0
            let processBundleID = CA.getString(object, kAudioProcessPropertyBundleID).flatMap { $0.isEmpty ? nil : $0 }

            let app = owningApp(for: pid, in: running)
            if app?.processIdentifier == myPID { continue }
            // Background daemons running as root/system users aren't something to mix.
            if app == nil, let uid = kinfo(pid)?.kp_eproc.e_ucred.cr_uid, uid != getuid() { continue }
            let bundleID = app?.bundleIdentifier ?? processBundleID
            let name = [app?.localizedName, processName(pid), processBundleID?.components(separatedBy: ".").last]
                .compactMap { $0 }
                .first { !$0.isEmpty } ?? "Unknown"

            if let b = bundleID, hiddenBundlePrefixes.contains(where: { b.hasPrefix($0) }) { continue }
            if hiddenNames.contains(where: { name.lowercased().hasPrefix($0) }) { continue }

            let ownerPID = app?.processIdentifier ?? pid
            let key = bundleID ?? "pid:\(ownerPID)"

            if var existing = byKey[key] {
                existing.processObjectIDs.append(object)
                existing.isPlaying = existing.isPlaying || playing
                byKey[key] = existing
            } else {
                let icon = app?.icon
                    ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
                    ?? NSImage()
                byKey[key] = AudioApp(id: key, pid: ownerPID, name: name, icon: icon,
                                      processObjectIDs: [object], isPlaying: playing)
            }
        }

        return byKey.values.map { app in
            var a = app
            a.processObjectIDs.sort()
            return a
        }
    }
}
