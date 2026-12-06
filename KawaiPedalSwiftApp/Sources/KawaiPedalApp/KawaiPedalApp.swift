import SwiftUI
import AppKit

@main
struct KawaiPedalApp: App {
    @StateObject private var engine = PedalEngine()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("Kawai F-30 Triple Pedal — MIDI CC Controller") {
            ContentView(engine: engine)
        }
        .windowResizability(.contentMinSize)
    }
}
