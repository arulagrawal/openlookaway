import AppKit
import Combine
import SwiftUI

/// Screen Recording lets a reminder ripple the screen behind it.
@MainActor
enum ScreenRecording {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// The first request shows the system prompt. After that macOS stays quiet, so it opens the setting instead.
    static func request() {
        let d = UserDefaults.standard
        if d.bool(forKey: "askedScreenCapture"),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        } else {
            d.set(true, forKey: "askedScreenCapture")
            CGRequestScreenCaptureAccess()
        }
    }
}

/// The first-launch window: a welcome and the Screen Recording request.
@MainActor
enum Onboarding {
    private static var window: NSWindow?

    static func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 480),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: OnboardingView {
            w.close()
            window = nil
            HUD.toast("OpenLookAway is running in your menu bar")
        })
        // The window follows the content's height, which shrinks once Screen Recording is allowed.
        host.sizingOptions = [.preferredContentSize]
        w.contentView = host
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
}

private struct OnboardingView: View {
    let done: () -> Void
    @ViewState private var allowed = ScreenRecording.allowed
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 24) {
            Mascot().frame(width: 72, height: 72)
            VStack(spacing: 8) {
                Text("Welcome to OpenLookAway").font(.system(size: 22, weight: .bold))
                Text("It reminds you to look away from the screen and take breaks. One thing to set up first.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Tile(symbol: "rectangle.dashed.badge.record", size: 26)
                    Text("Screen Recording").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if allowed {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green)
                    }
                }
                Text("Reminders refract and ripple the screen behind them, so OpenLookAway needs to see it. Nothing is recorded, saved or sent.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !allowed {
                    Button("Allow Screen Recording") { ScreenRecording.request() }
                        .buttonStyle(GlassPill(prominent: true))
                    Text("After you turn it on, macOS may ask to quit and reopen OpenLookAway.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
            Button(allowed ? "Get Started" : "Not Now", action: done)
                .buttonStyle(GlassPill(prominent: allowed))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 36)
        .padding(.top, 40)
        .padding(.bottom, 32)
        .frame(width: 460)
        .tint(.brandPink)
        .onReceive(poll) { _ in allowed = ScreenRecording.allowed }
    }
}
