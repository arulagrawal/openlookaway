import AppKit
import SwiftUI

/// The first-launch welcome window, showing where the menu bar app lives.
@MainActor
enum Onboarding {
    private static var window: NSWindow?

    static func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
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

    var body: some View {
        VStack(spacing: 24) {
            Mascot().frame(width: 72, height: 72)
            VStack(spacing: 8) {
                Text("Welcome to OpenLookAway").font(.system(size: 22, weight: .bold))
                Text("It reminds you to look away from the screen and take breaks. Look for the icon in your menu bar.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Get Started", action: done)
                .buttonStyle(GlassPill(prominent: true))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 36)
        .padding(.top, 40)
        .padding(.bottom, 32)
        .frame(width: 420)
        .tint(.brandPink)
    }
}
