import SwiftUI
import AppKit

@main
struct TriageApp: App {
    var body: some Scene {
        WindowGroup("PhotoTriage") {
            ContentView()
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
    }
}