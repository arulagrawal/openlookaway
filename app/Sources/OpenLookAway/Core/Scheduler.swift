import AppKit
import Observation

/// UserDefaults keys. Views bind with @AppStorage, the scheduler reads them live every tick.
enum Key {
    static let workMinutes = "workMinutes"
    static let breakSeconds = "breakSeconds"
    static let longBreakEvery = "longBreakEvery"
    static let longBreakMinutes = "longBreakMinutes"
    static let breakMode = "breakMode"            // 0 casual, 1 balanced, 2 hardcore
    static let snoozesPerDay = "snoozesPerDay"
    static let escAction = "escAction"            // 0 skip, 1 snooze 5 min
    static let lockOnBreak = "lockOnBreak"
    static let exercise = "exercise"              // breaks are reps you do, ended with "Done"
    static let exerciseName = "exerciseName"
    static let headsUpLead = "headsUpLead"        // seconds before a break, 0 = off
    static let headsUpVisible = "headsUpVisible"  // seconds the card stays up
    static let headsUpSound = "headsUpSound"      // sound name played with the card, "" = silent
    static let floatingCountdown = "floatingCountdown"
    static let alertPosition = "alertPosition"    // 0 left, 1 centre, 2 right
    static let idleResetMinutes = "idleResetMinutes"
    static let pauseForCalls = "pauseForCalls"
    static let pauseForVideo = "pauseForVideo"
    static let ignoreBrowserVideo = "ignoreBrowserVideo"
    static let ignoredVideoApps = "ignoredVideoApps" // bundle IDs of keep-awake apps whose display assertion isn't a video
    static let pauseForFullscreen = "pauseForFullscreen"
    static let blinkMinutes = "blinkMinutes"
    static let postureMinutes = "postureMinutes"
    static let blinkSpot = "blinkSpot"            // ScreenSpot raw value
    static let postureSpot = "postureSpot"
    static let blinkLastMinutes = "blinkLastMinutes"     // interval restored when a nudge is turned back on
    static let postureLastMinutes = "postureLastMinutes"
    static let soundStart = "soundStart"
    static let soundEnd = "soundEnd"
    static let soundName = "soundName"
    static let soundLevel = "soundLevel"          // break sounds, as a share of volume
    static let headsUpLevel = "headsUpLevel"      // heads-up chime, as a share of volume
    static let volume = "volume"
    static let showBreakClock = "showBreakClock"
    static let rollingBreakDigits = "rollingBreakDigits" // animated countdown; redraws the break screen every frame
    static let windowBlur = "windowBlur"
    static let backgroundOpacity = "backgroundOpacity"
    static let wallpaperAlgorithm = "wallpaperAlgorithm"
    static let customAlgorithm = "customAlgorithm"
    static let customRadius = "customRadius"
    static let wallpaperSigma = "wallpaperSigma"
    static let showWindowsBehindBreak = "showWindowsBehindBreak"
    static let background = "background"          // 0 blurred wallpaper, 1 gradient, 2 custom image
    static let customImage = "customImage"
    static let customMessages = "customMessages"
    static let showTimerInMenuBar = "showTimerInMenuBar"
    static let ignoredMicApps = "ignoredMicApps"     // bundle IDs, e.g. dictation apps that keep the mic open
    static let customReminders = "customReminders"   // JSON [CustomReminder]

    static let defaults: [String: Any] = [
        workMinutes: 20, breakSeconds: 20, longBreakEvery: 3, longBreakMinutes: 5,
        breakMode: 0, snoozesPerDay: 3, escAction: 0, lockOnBreak: false,
        exercise: false, exerciseName: "pull-ups",
        headsUpLead: 60, headsUpVisible: 8, headsUpSound: "", floatingCountdown: true, alertPosition: 1,
        idleResetMinutes: 5, pauseForCalls: true, pauseForVideo: false, ignoreBrowserVideo: false, ignoredVideoApps: ["com.vorssaint.utils"], pauseForFullscreen: false,
        blinkMinutes: 0, postureMinutes: 30, customReminders: "[]",
        blinkSpot: ScreenSpot.center.rawValue, postureSpot: ScreenSpot.center.rawValue, blinkLastMinutes: 20, postureLastMinutes: 30,
        soundStart: false, soundEnd: true, soundName: "Glass", volume: 0.7, soundLevel: 1.0, headsUpLevel: 1.0,
        showBreakClock: true, rollingBreakDigits: false, showWindowsBehindBreak: true, windowBlur: 0.65, backgroundOpacity: 0.20, wallpaperSigma: 60.0,
        background: 0, customImage: "", customMessages: "", showTimerInMenuBar: true,
        // Dictation apps keep the mic warm; they aren't calls.
        ignoredMicApps: ["com.kitlangton.Hex", "com.superduper.superwhisper", "com.electron.wispr-flow",
                         "com.goodsnooze.MacWhisper", "com.prakashjoshipax.VoiceInk"],
    ]
}

private let d = UserDefaults.standard

/// Every sound the pickers offer, in menu groups: chimes bundled from app/Sounds, the macOS alert sounds,
/// and the macOS alert tones closest to Glass in loudness. A tone missing from this macOS version is left out.
enum Sounds {
    private static let tones = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/ToneLibrary.framework/Resources/AlertTones/Modern")

    static let groups = [
        (Bundle.main.urls(forResourcesWithExtension: "m4a", subdirectory: nil) ?? []).map { $0.deletingPathExtension().lastPathComponent }.sorted(),
        ["Glass", "Tink", "Purr", "Hero", "Ping", "Pop", "Submarine", "Blow", "Bottle", "Frog", "Funk", "Morse", "Sosumi"],
        ["Bamboo", "Chord", "Circles", "Complete", "Hello", "Note", "Pulse"].filter { FileManager.default.fileExists(atPath: tone($0).path) },
    ]

    private static func tone(_ name: String) -> URL { tones.appendingPathComponent("\(name).m4r") }

    /// Glass when the sound is gone, say a tone a macOS update removed, so a chosen sound never turns silent.
    static func sound(_ name: String) -> NSSound? {
        NSSound(named: name) ?? NSSound(contentsOf: tone(name), byReference: true) ?? NSSound(named: "Glass")
    }
}

/// Today's numbers, persisted as JSON and reset at midnight.
struct DayStats: Codable {
    var day = ""
    var taken = 0, takenSeconds = 0
    var natural = 0, naturalSeconds = 0
    var skipped = 0, snoozed = 0
    var screenSeconds = 0, longestStretch = 0

    /// 100 = perfect pacing. Skips, snoozes and very long stretches cost points.
    var score: Int {
        let overtime = max(0, longestStretch - 2 * d.integer(forKey: Key.workMinutes) * 60) / 60
        return max(0, min(100, 100 - skipped * 12 - snoozed * 5 - min(overtime, 30)))
    }
}

@MainActor @Observable
final class Scheduler {
    static let shared = Scheduler()

    enum Phase { case working, onBreak }

    private(set) var phase = Phase.working
    /// Seconds until the next break while working, seconds left while on a break.
    private(set) var remaining: Int
    private(set) var breakLength = 0
    private(set) var isLongBreak = false
    /// An untimed exercise break: `remaining` counts up from 0 and the user ends it with "Done".
    private(set) var isExercise = false
    private(set) var title = ""
    private(set) var message = ""
    /// Manual pause. `.distantFuture` means "until I resume".
    private(set) var pausedUntil: Date?
    /// Why the timer is currently frozen on its own ("In a call", "Away"...).
    private(set) var autoPauseReason: String?
    /// Why the break is being held back while the timer keeps counting ("Watching a video").
    /// When the cause goes away an overdue break starts straight away.
    private(set) var deferReason: String?
    private(set) var stats = DayStats()
    /// The app whose microphone use is pausing breaks, so the panel can offer to ignore it.
    private(set) var micApp: NSRunningApplication?
    /// "Resume anyway": ignore the current auto-pause until its cause goes away.
    private var overridingAutoPause = false

    private var breaksSinceLong = 0
    private var warned = false
    private var prewarmed = false
    private var away: Date?
    /// When a timed break ends on the wall clock, so time spent asleep still counts toward it.
    private var breakEndsAt: Date?
    private var breakTimer: Timer?
    /// Working countdown borrowed by a preview break, handed back when the preview closes.
    private var previewRemaining: Int?
    private var stretch = 0
    private var nextBlink = Date.distantFuture
    private var nextPosture = Date.distantFuture
    /// The intervals nextBlink and nextPosture were set from, to notice a settings change.
    private var reminderMinutes = (blink: 0, posture: 0)
    /// When each custom reminder is next due, with the interval it was set from.
    private var customDue: [UUID: (minutes: Int, due: Date)] = [:]
    private var previousApp: NSRunningApplication?
    /// Video, mic and fullscreen checks are slow system calls, so tick reuses their results for a few seconds.
    private var probed = (video: System.VideoPlayback.none, reason: String?.none, at: Date.distantPast)

    var workSeconds: Int { d.integer(forKey: Key.workMinutes) * 60 }
    var snoozesLeft: Int { max(0, d.integer(forKey: Key.snoozesPerDay) - stats.snoozed) }
    var isPaused: Bool { pausedUntil != nil }
    private var finalBreakTime = 0
    var displayedBreakTime: Int { phase == .onBreak ? remaining : finalBreakTime }
    var breakElapsed: Int { isExercise ? displayedBreakTime : breakLength - displayedBreakTime }

    private init() {
        d.register(defaults: Key.defaults)
        remaining = d.integer(forKey: Key.workMinutes) * 60
        if let data = d.data(forKey: "stats"), let s = try? JSONDecoder().decode(DayStats.self, from: data), s.day == Self.today {
            stats = s
        }
        stats.day = Self.today
        resetReminders()
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { Scheduler.shared.tick() }
        }
        timer.tolerance = 0.2
        // Sleeping the Mac counts as a break; screen dim/wake only resets the screen break timer.
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if Scheduler.shared.phase == .onBreak {
                        if Scheduler.shared.breakEndsAt != nil { Scheduler.shared.breakTick() }
                    } else {
                        Scheduler.shared.restart()
                    }
                    if name == NSWorkspace.didWakeNotification { Scheduler.shared.resetReminders() }
                    Scheduler.shared.probed.at = .distantPast
                }
            }
        }
    }

    var status: String {
        if phase == .onBreak { return "On a break" }
        if let until = pausedUntil {
            return until == .distantFuture ? "Paused" : "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        }
        if let reason = autoPauseReason { return "Paused · \(reason)" }
        if let reason = deferReason {
            return remaining <= 0 ? "Break when you stop · \(reason)" : "Next break in \(clock(remaining)) · \(reason)"
        }
        return "Next break in \(clock(remaining))"
    }

    // MARK: - Loop

    private func tick() {
        if stats.day != Self.today { stats = DayStats(day: Self.today); save() }
        if phase == .onBreak { return }
        if let until = pausedUntil {
            if until > .now { return }
            pausedUntil = nil
            restart()
            resetReminders()
        }

        let probe = Date.now.timeIntervalSince(probed.at) >= 5
        if probe {
            probed.at = .now
            probed.video = System.videoPlayback(ignored: Set(d.stringArray(forKey: Key.ignoredVideoApps) ?? []))
        }
        let video = probed.video
        let ignoreBrowser = d.bool(forKey: Key.ignoreBrowserVideo)
        let deferVideo = d.bool(forKey: Key.pauseForVideo)
            && (video == .app || (video == .browser && !ignoreBrowser))
        let idle = System.idleSeconds()
        // Watching a video leaves the keyboard and mouse alone; that isn't being away.
        if !video.isPlaying, idle >= Double(d.integer(forKey: Key.idleResetMinutes) * 60) {
            // They walked away: that was the break. Start fresh when they're back.
            if away == nil {
                away = Date(timeIntervalSinceNow: -idle)
                stats.natural += 1
                save()
            }
            autoPauseReason = "Away"
            restart()
            resetReminders()
            return
        }
        if let since = away {
            stats.naturalSeconds += Int(Date.now.timeIntervalSince(since))
            away = nil
            save()
        }
        if probe { probed.reason = autoPause(video: video, deferVideo: deferVideo, ignoreBrowser: ignoreBrowser) }
        let reason = probed.reason
        if reason == nil && !deferVideo { overridingAutoPause = false }
        if let reason, !overridingAutoPause {
            autoPauseReason = reason
            deferReason = nil
            HUD.hideAlerts()
            return
        }
        autoPauseReason = nil
        // A video keeps the timer counting but holds the break until it stops,
        // so an hour of watching ends in a break straight away.
        let deferring = deferVideo && !overridingAutoPause
        deferReason = deferring ? "Watching a video" : nil
        remaining = deferring ? max(remaining - 1, 0) : remaining - 1

        if idle < 60 || video.isPlaying {
            stats.screenSeconds += 1
            stretch += 1
            stats.longestStretch = max(stats.longestStretch, stretch)
            if stats.screenSeconds % 30 == 0 { save() }
        }
        if !prewarmed, remaining <= 30 {
            prewarmed = true
            Backdrop.prewarm()
        }
        if deferring {
            HUD.hideAlerts()
            return
        }

        // Reminders keep their own clock across screen breaks; only time away resets them.
        let blink = d.integer(forKey: Key.blinkMinutes), posture = d.integer(forKey: Key.postureMinutes)
        if blink != reminderMinutes.blink {
            reminderMinutes.blink = blink
            nextBlink = next(Key.blinkMinutes)
        }
        if posture != reminderMinutes.posture {
            reminderMinutes.posture = posture
            nextPosture = next(Key.postureMinutes)
        }
        let customs = CustomReminder.decode(d.string(forKey: Key.customReminders) ?? "")
        syncCustom(customs)
        // A nudge waits while the heads-up or countdown is on screen rather than being dropped.
        if Date.now >= nextBlink {
            if HUD.nudge(.blink) { nextBlink = next(Key.blinkMinutes) }
        } else if Date.now >= nextPosture {
            if HUD.nudge(.posture) { nextPosture = next(Key.postureMinutes) }
        } else if let r = customs.first(where: { customDue[$0.id].map { $0.due <= .now } ?? false }), HUD.remind(r) {
            customDue[r.id]?.due = .now.addingTimeInterval(Double(r.minutes) * 60)
        }

        let lead = d.integer(forKey: Key.headsUpLead)
        if lead > 0, !warned, remaining <= lead, remaining > 5 {
            warned = true
            HUD.headsUp(self)
        }
        if d.bool(forKey: Key.floatingCountdown), remaining <= 5, remaining > 0 {
            HUD.floatingCountdown(self)
        }
        if remaining <= 0 { startBreak() }
    }

    private func breakTick() {
        guard phase == .onBreak else {
            breakTimer?.invalidate()
            breakTimer = nil
            return
        }
        if isExercise {
            remaining += 1
            scheduleBreakTick(at: .now.addingTimeInterval(1))
            return
        }
        guard let end = breakEndsAt else { return }
        let left = end.timeIntervalSinceNow
        if left <= 0.05 {
            remaining = 0
            // Ticks stop while the Mac sleeps, so a break that ended long ago ended while they were away.
            endBreak(completed: true, sound: left >= -3)
            return
        }
        let next = min(breakLength, max(1, Int(left.rounded())))
        remaining = next
        scheduleBreakTick(at: end.addingTimeInterval(-Double(next - 1)))
    }

    private func scheduleBreakTick(at fireDate: Date) {
        breakTimer?.invalidate()
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { Scheduler.shared.breakTick() }
        }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        breakTimer = timer
    }

    /// Conditions that freeze the timer. A playing video holds the break back instead, so it beats fullscreen.
    private func autoPause(video: System.VideoPlayback, deferVideo: Bool, ignoreBrowser: Bool) -> String? {
        micApp = nil
        if d.bool(forKey: Key.pauseForCalls) {
            if let apps = System.appsUsingMic() {
                let ignored = Set(d.stringArray(forKey: Key.ignoredMicApps) ?? [])
                if let app = apps.first(where: { !ignored.contains($0.bundleIdentifier ?? "") }) {
                    micApp = app
                    return "\(app.localizedName ?? "An app") is using the mic"
                }
            } else if System.micInUse() {
                return "In a call"
            }
        }
        let allowFullscreenBrowserVideo = video == .browser && d.bool(forKey: Key.pauseForVideo) && ignoreBrowser && System.frontAppIsBrowser()
        if !deferVideo, !allowFullscreenBrowserVideo, d.bool(forKey: Key.pauseForFullscreen), System.frontAppIsFullscreen() {
            return "Fullscreen app"
        }
        return nil
    }

    // MARK: - Actions

    /// Shows the break overlay. A `preview` is a test run from Settings: the same screen, but it hands the
    /// working clock back when it ends and touches no stats, snoozes, sounds or screen lock.
    func startBreak(preview: Bool = false) {
        // A real break or preview already on screen owns the overlay, so don't replace it.
        if preview, phase == .onBreak { return }
        breakTimer?.invalidate()
        breakTimer = nil
        let every = d.integer(forKey: Key.longBreakEvery)
        isExercise = d.bool(forKey: Key.exercise)
        isLongBreak = !isExercise && every > 0 && breaksSinceLong + 1 >= every
        breakLength = isExercise ? 0 : isLongBreak ? d.integer(forKey: Key.longBreakMinutes) * 60 : d.integer(forKey: Key.breakSeconds)
        previewRemaining = preview ? remaining : nil
        remaining = breakLength
        (title, message) = pickCopy()
        phase = .onBreak
        if !preview { pausedUntil = nil }
        HUD.hideAlerts()
        previousApp = NSWorkspace.shared.frontmostApplication
        Overlay.show(self)
        if isExercise {
            breakEndsAt = nil
            scheduleBreakTick(at: .now.addingTimeInterval(1))
        } else {
            let end = Date.now.addingTimeInterval(Double(breakLength))
            breakEndsAt = end
            scheduleBreakTick(at: end.addingTimeInterval(-Double(max(0, breakLength - 1))))
        }
        guard !preview else { return }
        if d.bool(forKey: Key.soundStart) { playSound(level: d.double(forKey: Key.soundLevel)) }
        if d.bool(forKey: Key.lockOnBreak) { System.lockScreen() }
    }

    func endBreak(completed: Bool, sound: Bool = true) {
        if previewRemaining != nil { return endPreview() }
        if completed {
            stats.taken += 1
            stats.takenSeconds += isExercise ? remaining : breakLength
            breaksSinceLong = isLongBreak ? 0 : breaksSinceLong + 1
        } else {
            stats.skipped += 1
        }
        save()
        leaveBreak()
        // Start the fade before the sound: waking the audio device can stall the main thread.
        if completed, sound, d.bool(forKey: Key.soundEnd) { playSound(level: d.double(forKey: Key.soundLevel)) }
        restart()
    }

    /// Closes a preview break without counting it or moving the schedule.
    private func endPreview() {
        guard let saved = previewRemaining else { return }
        previewRemaining = nil
        leaveBreak()
        remaining = saved
    }

    private func leaveBreak() {
        breakTimer?.invalidate()
        breakTimer = nil
        breakEndsAt = nil
        finalBreakTime = max(0, remaining)
        phase = .working
        Overlay.hide(returningTo: previousApp)
    }

    /// Push the upcoming (or current) break back. Uses one of today's snoozes.
    func snooze(minutes: Int) {
        if previewRemaining != nil { return endPreview() }
        guard snoozesLeft > 0 else { return }
        stats.snoozed += 1
        save()
        if phase == .onBreak {
            leaveBreak()
        }
        HUD.hideAlerts()
        remaining = minutes * 60
        warned = false
        prewarmed = false
    }

    func skipNext() {
        HUD.hideAlerts()
        if phase == .onBreak { return endBreak(completed: false) }
        stats.skipped += 1
        save()
        restart()
    }

    func pause(minutes: Int?) {
        if phase == .onBreak { endBreak(completed: false) }
        HUD.hideAlerts()
        pausedUntil = minutes.map { .now.addingTimeInterval(Double($0) * 60) } ?? .distantFuture
    }

    /// Keep counting even though a smart-pause condition is active.
    func resumeAnyway() {
        overridingAutoPause = true
        autoPauseReason = nil
        deferReason = nil
        probed.at = .distantPast
    }

    /// Never pause for this app's microphone use again (dictation tools keep the mic open).
    func ignoreMicApp() {
        guard let id = micApp?.bundleIdentifier else { return }
        d.set((d.stringArray(forKey: Key.ignoredMicApps) ?? []) + [id], forKey: Key.ignoredMicApps)
        micApp = nil
        autoPauseReason = nil
        probed.at = .distantPast
    }

    func resume() {
        pausedUntil = nil
        probed.at = .distantPast
        restart()
        resetReminders()
    }

    func restart() {
        guard phase == .working else { return }
        remaining = workSeconds
        warned = false
        prewarmed = false
        stretch = 0
        HUD.hideAlerts()
    }

    /// Plays `name`, or the break sound, at `level` times the volume in General.
    func playSound(_ name: String? = nil, level: Double = 1) {
        guard let s = Sounds.sound(name ?? d.string(forKey: Key.soundName) ?? "Glass") else { return }
        s.volume = d.float(forKey: Key.volume) * Float(level)
        s.play()
    }

    /// Puts the scheduler in a given state for `--snapshots`.
    func stage(remaining: Int, onBreak: Bool = false) {
        phase = onBreak ? .onBreak : .working
        breakLength = 20
        self.remaining = remaining
        isExercise = d.bool(forKey: Key.exercise)
        (title, message) = isExercise ? pickCopy() : Self.copy[0]
        stats = DayStats(day: Self.today, taken: 9, takenSeconds: 180, natural: 3, naturalSeconds: 2460,
                         skipped: 1, snoozed: 1, screenSeconds: 18900, longestStretch: 1920)
    }

    // MARK: - Helpers

    private func save() {
        d.set(try? JSONEncoder().encode(stats), forKey: "stats")
    }

    private func next(_ key: String) -> Date {
        let m = d.integer(forKey: key)
        return m > 0 ? .now.addingTimeInterval(Double(m) * 60) : .distantFuture
    }

    private func resetReminders() {
        reminderMinutes = (d.integer(forKey: Key.blinkMinutes), d.integer(forKey: Key.postureMinutes))
        nextBlink = next(Key.blinkMinutes)
        nextPosture = next(Key.postureMinutes)
        customDue = [:]
    }

    /// Starts the clock for new reminders and restarts one whose interval changed. Editing a title keeps its clock.
    private func syncCustom(_ list: [CustomReminder]) {
        customDue = Dictionary(uniqueKeysWithValues: list.map { r in
            if let e = customDue[r.id], e.minutes == r.minutes { return (r.id, e) }
            return (r.id, (r.minutes, Date.now.addingTimeInterval(Double(r.minutes) * 60)))
        })
    }

    private func pickCopy() -> (String, String) {
        if isExercise {
            let name = (d.string(forKey: Key.exerciseName) ?? "").trimmingCharacters(in: .whitespaces)
            return ("Time for \(name.isEmpty ? "reps" : name)", "Get up and do your reps. Hit Done when you're finished.")
        }
        if isLongBreak { return ("Time for a longer break", "Stand up, stretch, and walk around for a few minutes.") }
        let (t, m) = Self.copy.randomElement()!
        let custom = (d.string(forKey: Key.customMessages) ?? "")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (t, custom.randomElement() ?? m)
    }

    static let copy = [
        ("Rest your eyes", "Pick something far away and let your focus soften until the timer ends."),
        ("Find the horizon", "Look out of a window or across the room. Let your eyes wander."),
        ("Look far away", "Twenty feet or more. Your eye muscles relax when they focus far."),
        ("Blink and breathe", "Slow blinks, slow breaths. The screen will still be here."),
        ("Soften your gaze", "Unclench your jaw, drop your shoulders, look into the distance."),
    ]

    private static var today: String { Date.now.formatted(.iso8601.year().month().day()) }
}

func clock(_ seconds: Int) -> String {
    let s = max(seconds, 0)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
}

/// "1h 12m", "45m", "30s".
func duration(_ seconds: Int) -> String {
    if seconds >= 3600 { return "\(seconds / 3600)h \(seconds / 60 % 60)m" }
    return seconds >= 60 ? "\(seconds / 60)m" : "\(seconds)s"
}
