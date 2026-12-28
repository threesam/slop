import AppKit
import Metal
import QuartzCore

final class WalkWindow: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let forest = Forest()
    private let gpu = GPU(scene: scene)
    private let picture = CAMetalLayer()
    private var window: NSWindow!
    private var link: CADisplayLink?
    private var now = 0.0
    private var previous: Double?
    private var paused = false
    private var monitor: Any?

    func applicationDidFinishLaunching(_ note: Notification) {
        let menu = NSMenu(), item = NSMenuItem(), appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit slop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = appMenu
        menu.addItem(item)
        NSApp.mainMenu = menu
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 630),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "slop • \(scene.title)"
        window.contentMinSize = NSSize(width: 480, height: 270)
        window.contentAspectRatio = NSSize(width: 16, height: 9)
        window.collectionBehavior = [.fullScreenPrimary]
        window.backgroundColor = .black
        window.delegate = self

        let view = window.contentView!
        view.wantsLayer = true
        picture.device = gpu.device
        picture.pixelFormat = .bgra8Unorm
        picture.framebufferOnly = false
        picture.displaySyncEnabled = true
        picture.isOpaque = true
        picture.maximumDrawableCount = 3
        picture.frame = view.bounds
        picture.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer!.addSublayer(picture)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !event.modifierFlags.contains(.command), !event.isARepeat else { return event }
            if event.keyCode == 53 { NSApp.terminate(nil); return nil }
            let key = event.charactersIgnoringModifiers?.lowercased()
            if key == " " { self.paused.toggle(); self.updateLink(); return nil }
            switch scene {
            case .library:
                switch event.keyCode {
                case 123: self.gpu.library?.steer(.left)
                case 124: self.gpu.library?.steer(.right)
                default:
                    guard key == "d" else { return event }
                    self.gpu.library?.steer(.dive)
                }
            case .forest:
                switch key {
                case "k": self.gpu.snow.hit(self.now)
                case "s": self.gpu.flicker.hit(self.now)
                default: return event
                }
            case .cover: return event
            }
            return nil
        }
        link = view.displayLink(target: self, selector: #selector(draw(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
        link?.add(to: .main, forMode: .common)
        updateLink()
    }

    private func updateLink() {
        previous = nil
        link?.isPaused = paused || !window.occlusionState.contains(.visible)
    }
    func windowDidChangeOcclusionState(_ notification: Notification) { updateLink() }

    @objc private func draw(_ link: CADisplayLink) {
        guard let view = window.contentView, !view.inLiveResize, gpu.reserve() else { return }
        let s = view.convertToBacking(view.bounds).size
        let ratio = min(1, 1920 / max(1, s.width), 1080 / max(1, s.height))
        let width = max(64, Int(s.width * ratio)), height = max(64, Int(s.height * ratio))
        let size = CGSize(width: width, height: height)
        if picture.drawableSize != size { picture.drawableSize = size }
        guard let drawable = picture.nextDrawable() else { gpu.cancelReservation(); return }
        if let previous { now += min(0.1, max(0, link.timestamp - previous)) }
        previous = link.timestamp
        _ = gpu.render(forest, now, width, height, palette(), christmas: true, painting: paintedLook, presenting: [drawable])
    }

    func applicationWillTerminate(_ note: Notification) {
        link?.invalidate()
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
