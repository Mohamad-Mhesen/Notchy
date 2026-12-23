import AppKit
import SwiftUI
import Combine

/// نافذة شفافة بدون إطار فوق النوتش.
final class NotchPanel: NSPanel {
    /// بس وقت الكتابة بالمؤقت منقبل الكيبورد، غير هيك الكتابة بتضل للبرنامج اللي إنت فيه.
    var allowKey = false
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }
}

/// حتى أول كبسة على زر تشتغل مباشرة بدون ما تحتاج "تركيز" على النافذة.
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

        // صار في LaunchAgent بيشغّله دايماً، فمنلغي طريقة "Open at Login" القديمة لحتى ما ينفتح مرتين.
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

        // وقت ما تكون قائمة السماعات مفتوحة ما منسكّر اللوحة.
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = true
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = false
            DispatchQueue.main.async { self?.tick() }
        }

        // بدل ما نفحص مكان الماوس كل شوي، منستنى النظام يخبرنا لما يتحرك (ما بيصرف بطارية وهو واقف).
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

        // ملف انسحب من الرف وانفلت برا النوتش: يعني استعملته، فبيختفي من الرف.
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
            // إذا بتسحب ملف من الرف لبرا، منضل فاتحين لحد ما تفلت الماوس.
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
            // رجّع الكيبورد للبرنامج اللي كنت فيه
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
