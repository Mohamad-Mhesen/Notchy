import SwiftUI
import AppKit

/// Renders the UI with demo data to PNG files, for the README: Notchy --snapshot <folder>
enum Snapshot {
    @MainActor
    static func run(to folder: String) {
        _ = NSApplication.shared
        let vm = NotchViewModel()
        vm.notchSize = CGSize(width: 185, height: 32)
        let media = MediaController()
        media.injectDemo()
        let timer = TimerModel()
        timer.remaining = 17 * 60 + 42
        let shelf = ShelfStore()
        shelf.items = demoFiles()   // in memory only; the saved shelf is not touched
        let battery = BatteryModel()
        battery.hasBattery = true
        battery.level = 82
        let audio = AudioOutputModel()
        audio.start()

        for (name, expanded, tab) in [("expanded", true, NotchViewModel.Tab.home), ("shelf", true, .shelf), ("collapsed", false, .home)] {
            vm.isExpanded = expanded
            vm.tab = tab
            let size = CGSize(width: 720, height: expanded ? 240 : 72)
            let view = NotchRootView(vm: vm, media: media, timer: timer, shelf: shelf, battery: battery, audio: audio)
                .frame(width: size.width, height: size.height)
                .background(LinearGradient(colors: [Color(red: 0.42, green: 0.80, blue: 1.0), Color(red: 0.16, green: 0.45, blue: 0.98)],
                                           startPoint: .top, endPoint: .bottom))
            write(view, size: size, to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    /// Uses a real offscreen window, because ImageRenderer cannot draw AppKit-backed views.
    @MainActor
    private static func write(_ view: some View, size: CGSize, to url: URL) {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.close()
    }

    /// Empty sample files, so the shelf shows real file icons.
    private static func demoFiles() -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notchy-demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return ["Report.pdf", "Photo.png", "Notes.txt", "Slides.key"].map { name in
            let url = dir.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            return url
        }
    }
}
