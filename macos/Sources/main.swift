import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var console: Console!
    private var monitor: Any?
    private var activity: NSObjectProtocol?
    private var playbackObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        console = Console()
        let main = NSMenu()
        let appItem = main.addItem(withTitle: "Portview", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "Portview")
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About Portview", action: #selector(NSApp.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Portview", action: #selector(NSApp.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Portview", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        let viewItem = main.addItem(withTitle: "View", action: nil, keyEquivalent: "")
        let viewMenu = NSMenu(title: "View")
        viewItem.submenu = viewMenu
        viewMenu.addItem(withTitle: "Toggle Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f").keyEquivalentModifierMask = [.control, .command]
        NSApp.mainMenu = main

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 630),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Portview"
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = NSHostingView(rootView: Viewer(console: console))
        window.contentMinSize = NSSize(width: 710, height: 460)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Portview Main Window")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window.isKeyWindow, self.window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            switch event.keyCode {
            case 53 where self.console.fullScreen: self.window.toggleFullScreen(nil); return nil
            default: break
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f": if !event.isARepeat { self.window.toggleFullScreen(nil) }; return nil
            case "m": if !event.isARepeat { self.console.muted.toggle() }; return nil
            default: return event
            }
        }
        playbackObserver = console.$stream.sink { [weak self] stream in
            guard let self else { return }
            if let activity = self.activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
            if stream != nil {
                self.activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled], reason: "Displaying a live console input")
            }
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        console.fullScreen = true
        NSCursor.setHiddenUntilMouseMoves(true)
    }
    func windowWillExitFullScreen(_ notification: Notification) { console.fullScreen = false }
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        proposedOptions.union(.autoHideToolbar)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
