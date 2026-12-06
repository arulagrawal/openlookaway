import AppKit
import CoreAudio
import IOKit.pwr_mgt
import UniformTypeIdentifiers

enum System {
    /// Seconds since the last keyboard/mouse/trackpad event.
    static func idleSeconds() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// True while any app is recording from the default microphone (Zoom, Meet, FaceTime, Slack huddles...).
    // ponytail: default input device only; iterate all input devices if people on external mics report missed calls.
    static func micInUse() -> Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return false }

        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    /// Regular apps (not system daemons like the "Hey Siri" listener) recording from any microphone.
    /// nil when macOS can't report per-process input (before 14.2); callers fall back to `micInUse()`.
    static func appsUsingMic() -> [NSRunningApplication]? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.compactMap { id in
            var running: UInt32 = 0, pid: pid_t = 0
            var s = UInt32(MemoryLayout<UInt32>.size)
            var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput,
                                               mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &running) == noErr, running != 0 else { return nil }
            s = UInt32(MemoryLayout<pid_t>.size)
            a.mSelector = kAudioProcessPropertyPID
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &pid) == noErr,
                  let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier != nil,
                  app.bundleURL?.pathExtension == "app" else { return nil }
            return app
        }
    }

    /// True when the frontmost app has a window covering a whole screen (videos, games, presentations).
    static func frontAppIsFullscreen() -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let screens = Set(NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" })
        return windows.contains { w in
            guard w[kCGWindowOwnerPID as String] as? pid_t == pid,
                  w[kCGWindowLayer as String] as? Int == 0,
                  let dict = w[kCGWindowBounds as String] as! CFDictionary?,
                  let b = CGRect(dictionaryRepresentation: dict) else { return false }
            return screens.contains("\(Int(b.width))x\(Int(b.height))")
        }
    }

    /// Apps that open both web links and HTML files, looked up once. Players like mpv open links too, but not HTML.
    private static let browsers: Set<String> = {
        let ws = NSWorkspace.shared
        let ids = { (urls: [URL]) in Set(urls.compactMap { Bundle(url: $0)?.bundleIdentifier }) }
        return ids(ws.urlsForApplications(toOpen: URL(string: "https://example.com")!)).intersection(ids(ws.urlsForApplications(toOpen: .html)))
    }()

    /// True when the frontmost app is a web browser.
    static func frontAppIsBrowser() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return browsers.contains(id)
    }

    enum VideoPlayback: Equatable {
        case none, browser, app

        var isPlaying: Bool { self != .none }
    }

    /// Detects whether an app is keeping the display awake (video players, browsers playing video, presentations).
    /// Command-line tools like `caffeinate -d` and the `ignored` bundle IDs (keep-awake apps) don't count.
    static func videoPlayback(ignored: Set<String>) -> VideoPlayback {
        var byProcess: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&byProcess) == kIOReturnSuccess,
              let dict = byProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return .none }
        var browserPlaying = false
        for (pid, assertions) in dict {
            for a in assertions {
                guard let type = a["AssertType"] as? String,
                      type == "PreventUserIdleDisplaySleep" || type == "NoDisplaySleepAssertion" else { continue }
                let owner = (a["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value ?? pid.int32Value
                guard let id = NSRunningApplication(processIdentifier: owner)?.bundleIdentifier,
                      !ignored.contains(id) else { continue }
                // Safari plays video in WebKit helper processes.
                if browsers.contains(id) || id.hasPrefix("com.apple.WebKit") {
                    browserPlaying = true
                } else {
                    return .app
                }
            }
        }
        return browserPlaying ? .browser : .none
    }

    /// Locks the screen like the Control Center "Lock Screen" item.
    static func lockScreen() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let sym = dlsym(handle, "SACLockScreenImmediate") else { return }
        typealias Lock = @convention(c) () -> Int32
        _ = unsafeBitCast(sym, to: Lock.self)()
    }
}
