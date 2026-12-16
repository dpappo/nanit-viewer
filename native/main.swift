import SwiftUI
import AppKit

@MainActor final class AppDelegate:NSObject,NSApplicationDelegate {
    let model = ViewerModel()
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        model.startService()
    }
    @objc private func willSleep(_ note: Notification) { model.systemWillSleep() }
    @objc private func didWake(_ note: Notification) { model.systemDidWake() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { true }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        model.shutdown { DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate:true) } }
        return .terminateLater
    }
}

@main struct NanitApplication:App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body:some Scene {
        Window("Nanit",id:"main") {
            ViewerRoot(model:delegate.model).frame(minWidth:780,minHeight:560)
        }
        .defaultSize(width:1180,height:760)
        .windowToolbarStyle(.unified)
        .commands {
            PlaybackCommands(model:delegate.model)
        }
    }
}

struct PlaybackCommands:Commands {
    @ObservedObject var model:ViewerModel
    var body:some Commands {
        CommandMenu("Playback") {
            Button(model.status.stream.active ? "Stop Live View" : "Start Live View") {
                if model.status.stream.active { model.stop() } else { model.start() }
            }.keyboardShortcut("l",modifiers:.command).disabled(!model.status.authenticated || model.busy)
            Button(model.muted ? "Turn On Audio" : "Mute Audio",action:model.toggleMute)
                .keyboardShortcut("m",modifiers:[.command,.shift]).disabled(model.status.stream.state != "playing")
        }
    }
}
