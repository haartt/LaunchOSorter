import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: Model?
    var reopenWindow: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Asks before quitting (closing the window quits too) when there are unapplied changes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.dirty, !model.busy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Apply changes before quitting?"
        alert.informativeText = "Applying quits LaunchOS, saves the layout, then reopens LaunchOS. If you don't apply, your changes are lost."
        alert.addButton(withTitle: "Apply Changes")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Apply")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task {
                let perPage = max(1, UserDefaults.standard.integer(forKey: "perPage"))
                let saved = await model.applyChanges(perPage: perPage)
                if !saved { reopenWindow?() }
                sender.reply(toApplicationShouldTerminate: saved)
            }
            return .terminateLater
        case .alertThirdButtonReturn:
            return .terminateNow
        default:
            reopenWindow?()
            return .terminateCancel
        }
    }
}

@main
struct LaunchOSorterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Model()

    var body: some Scene {
        Window("LaunchOSorter", id: "main") { ContentView(model: model, delegate: delegate) }
            .windowResizability(.contentMinSize)
    }
}
