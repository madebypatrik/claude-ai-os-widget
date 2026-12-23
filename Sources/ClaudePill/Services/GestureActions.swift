import AppKit
import ApplicationServices

/// What a recognized gesture does on the Mac.
@MainActor
enum GestureActions {
    /// Sending key presses needs Accessibility. With `prompt`, macOS shows its dialog once.
    static func hasAccessibility(prompt: Bool) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// ⌃Tab or ⌃⇧Tab to the frontmost app: next or previous tab in browsers, editors and terminals.
    static func switchTab(forward: Bool) {
        let tab: CGKeyCode = 48
        var flags: CGEventFlags = .maskControl
        if !forward { flags.insert(.maskShift) }
        let source = CGEventSource(stateID: .hidSystemState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: tab, keyDown: keyDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    /// Brings the next or previous open app (the ones in the Dock) to the front.
    static func switchApp(forward: Bool) {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .sorted { ($0.launchDate ?? .distantPast, $0.processIdentifier) < ($1.launchDate ?? .distantPast, $1.processIdentifier) }
        guard apps.count > 1 else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let current = apps.firstIndex { $0.processIdentifier == front?.processIdentifier } ?? 0
        let next = (current + (forward ? 1 : apps.count - 1)) % apps.count
        apps[next].unhide()
        apps[next].activate()
    }
}
