import ClaudePillCore
import AppKit
import SwiftUI

/// `ClaudePill --render-previews <dir>`: renders pill and card states to PNG (design check without a screen).
@MainActor
enum PreviewRenderer {
    static func run(outputDirectory: String) {
        let dir = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        JumpingDots.drawsStill = true
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "claudepill.preview")!
        let settings = AppSettings(defaults: defaults)

        func store(_ events: [(String, String, String?, String?)], ago: TimeInterval = 42) -> SessionStore {
            let store = SessionStore(settings: settings)
            for (name, session, tool, command) in events {
                store.ingest(HookEvent(
                    eventName: name, sessionId: session, cwd: "/Users/dev/projects/\(session)", toolName: tool,
                    toolInput: command.map { .object(["command": .string($0)]) }
                ))
            }
            store.debugAdvance(by: ago)
            return store
        }

        let approval = store([("UserPromptSubmit", "my-app", nil, nil),
                              ("PreToolUse", "my-app", "Bash", "npm run build"),
                              ("PermissionRequest", "my-app", "Bash", "npm run build")])
        let yourTurn = store([("Stop", "my-app", nil, nil)], ago: 75)
        let working = store([("UserPromptSubmit", "my-app", nil, nil)], ago: 12)
        let multi = store([("UserPromptSubmit", "my-app", nil, nil),
                           ("PreToolUse", "my-app", "Bash", "npm run build"),
                              ("PermissionRequest", "my-app", "Bash", "npm run build"),
                           ("Stop", "web-app", nil, nil),
                           ("UserPromptSubmit", "api-server", nil, nil)])
        let idle = SessionStore(settings: settings)

        // The slide-in message, as it shows when two chats wait for you.
        let announcing = PillModel()
        announcing.style = .named
        announcing.announcement = "2 väntar på ditt svar"
        write(PillView(store: multi, model: announcing).padding(6).background(Color(white: 0.92)), to: dir.appendingPathComponent("pill-announcement.png"))

        let panel = PanelModel()
        panel.isVisible = true
        panel.servers.setForPreview([
            DevServer(port: 3000, pid: 1, processChain: [1], folder: "/Users/dev/projects/my-app"),
            DevServer(port: 5173, pid: 2, processChain: [2], folder: "/Users/dev/projects/web-app"),
        ])
        for (name, s) in [("approval", approval), ("yourturn", yourTurn), ("working", working), ("multi", multi), ("idle", idle)] {
            write(PillView(store: s, model: PillModel()).padding(6).background(Color(white: 0.92)), to: dir.appendingPathComponent("pill-\(name).png"))
            let named = PillModel()
            named.style = .named
            write(PillView(store: s, model: named).padding(6).background(Color(white: 0.92)), to: dir.appendingPathComponent("pill-named-\(name).png"))
            let card = ActivityCardView(store: s, panel: panel, port: 47824, onOpen: { _ in }, onSnooze: {})
                .padding(10).background(Color(white: 0.92)).environment(\.colorScheme, .dark)
            write(card, to: dir.appendingPathComponent("card-\(name).png"))
            let widget = CompactWidgetView(store: s, onOpen: { _ in }, onSnooze: {}, onExpand: {})
                .padding(10).background(Color(white: 0.92)).environment(\.colorScheme, .dark)
            write(widget, to: dir.appendingPathComponent("widget-\(name).png"))
        }
        // A chat with side chats: open, and folded while one of them waits.
        let nested = SessionStore(settings: settings)
        for (name, id, title, parent) in [
            ("UserPromptSubmit", "a", "Redesign the start page", nil),
            ("Stop", "b", "Write tests for login", "a"),
            ("UserPromptSubmit", "c", "Update the docs", "a"),
            ("UserPromptSubmit", "d", "Fix login bug", nil),
        ] as [(String, String, String, String?)] {
            nested.ingestForPreview(name, id: id, title: title, parent: parent)
        }
        nested.debugAdvance(by: 42)
        nested.setBackgroundJobForPreview("b")
        for folded in [false, true] {
            panel.foldedGroups = folded ? ["a"] : []
            let card = ActivityCardView(store: nested, panel: panel, port: 47824, onOpen: { _ in }, onSnooze: {})
                .padding(10).background(Color(white: 0.92)).environment(\.colorScheme, .dark)
            write(card, to: dir.appendingPathComponent("card-nested-\(folded ? "folded" : "open").png"))
        }
        // One chat paused, a job running in another.
        nested.pause("d")
        panel.foldedGroups = []
        panel.showsPaused = true
        let paused = ActivityCardView(store: nested, panel: panel, port: 47824, onOpen: { _ in }, onSnooze: {})
            .padding(10).background(Color(white: 0.92)).environment(\.colorScheme, .dark)
        write(paused, to: dir.appendingPathComponent("card-paused.png"))
        for style in PillStyle.allCases {
            let model = PillModel()
            model.style = style
            write(PillView(store: nested, model: model).padding(6).background(Color(white: 0.92)), to: dir.appendingPathComponent("pill-job-\(style.rawValue).png"))
        }
        print("Previews written to \(dir.path)")
    }

    private static func write(_ view: some View, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
