import AppKit
import SwiftUI
import Combine

/// Transparent borderless window above the notch.
final class NotchPanel: NSPanel {
    /// Accept the keyboard only while editing the timer; otherwise typing stays in the user's current app.
    var allowKey = false
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }
}

/// Lets the first click on a button work without focusing the window first.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class NotchController {
    let vm = NotchViewModel()
    let media = MediaController()
    let timer = TimerModel()
    let shelf = ShelfStore()
    let battery = BatteryModel()
    let audio = AudioOutputModel()

    private var panel: NotchPanel!
    private var monitors: [Any] = []
    private var holdOpen = false
    private var menuOpen = false
    private var cancellables = Set<AnyCancellable>()

    init() {
        setupPanel()
        reposition()

        // A LaunchAgent now starts the app, so remove the old "Open at Login" item to avoid launching twice.
        if LoginItem.isEnabled { LoginItem.set(false) }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in self?.reposition() }

        vm.$timerEditing
            .removeDuplicates()
            .sink { [weak self] editing in self?.setKeyboard(editing) }
            .store(in: &cancellables)

        battery.onPlugIn = { [weak self] level in self?.vm.show(.charging(level)) }
        timer.onFinish = { [weak self] in self?.vm.show(.timerDone) }
        audio.onDeviceChange = { [weak self] d, vol in self?.vm.show(.output(d.symbol, vol)) }

        // Keep the panel open while the output device menu is open.
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = true
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = false
            DispatchQueue.main.async { self?.tick() }
        }

        // Wait for mouse-moved events instead of polling the position, so an idle mouse costs nothing.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp, .leftMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.tick() }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.tick(); return e }) {
            monitors.append(l)
        }

        media.start()
        battery.start()
        audio.start()

        if CommandLine.arguments.contains("--demo-expanded") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.expand() }
        }
    }

    private var screen: NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func setupPanel() {
        panel = NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true

        let root = NotchRootView(vm: vm, media: media, timer: timer, shelf: shelf, battery: battery, audio: audio)
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
    }

    private func reposition() {
        let s = screen
        let f = s.frame
        var notchH = s.safeAreaInsets.top
        if notchH <= 0 { notchH = max(24, f.maxY - s.visibleFrame.maxY) }
        var notchW: CGFloat = 190
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            notchW = f.width - l.width - r.width
        }
        vm.notchSize = CGSize(width: notchW, height: notchH)

        let w = vm.expandedSize.width + 80
        let h = vm.expandedSize.height + 50
        panel.setFrame(NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h), display: true)
    }

    private var hasActivity: Bool {
        vm.flash != nil || timer.running || media.current?.isPlaying == true
    }

    private func tick() {
        let p = NSEvent.mouseLocation
        let f = screen.frame
        let n = vm.notchSize
        let pressed = NSEvent.pressedMouseButtons & 1 != 0

        // A file was dragged from the shelf and dropped outside the notch: it was used, so remove it.
        if let dragged = shelf.dragging, !pressed {
            let e = vm.expandedSize
            let area = NSRect(x: f.midX - e.width / 2, y: f.maxY - e.height, width: e.width, height: e.height)
            if !area.contains(p) { shelf.markUsed(dragged) }
            shelf.dragging = nil
        }

        if !vm.isExpanded {
            let extra = hasActivity ? NotchViewModel.activityExtra : 0
            let hot = NSRect(x: f.midX - n.width / 2 - extra - 4, y: f.maxY - n.height - 2,
                             width: n.width + extra * 2 + 8, height: n.height + 6)
            if hot.contains(p) { expand(dragging: pressed) }
        } else {
            if menuOpen || vm.timerEditing { return }
            let e = vm.expandedSize
            let area = NSRect(x: f.midX - e.width / 2 - 2, y: f.maxY - e.height - 2,
                              width: e.width + 4, height: e.height + 6)
            let inside = area.contains(p)
            // While a file is being dragged out of the shelf, stay open until the mouse is released.
            if inside && pressed { holdOpen = true }
            if !pressed { holdOpen = false }
            if !inside && !holdOpen { collapse() }
        }
    }

    private func setKeyboard(_ on: Bool) {
        panel.allowKey = on
        if on {
            panel.makeKey()
        } else if panel.isKeyWindow {
            panel.resignKey()
            // Give the keyboard back to the app the user was in
            NSWorkspace.shared.frontmostApplication?.activate()
            DispatchQueue.main.async { [weak self] in self?.tick() }
        }
    }

    private func expand(dragging: Bool = false) {
        if dragging { vm.tab = .shelf }
        shelf.prune()
        shelf.expire()
        vm.isExpanded = true
        panel.ignoresMouseEvents = false
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        media.setFast(true)
    }

    private func collapse() {
        vm.isExpanded = false
        media.setFast(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.shelf.prune() }
        vm.dropTargeted = false
        panel.ignoresMouseEvents = true
    }
}
