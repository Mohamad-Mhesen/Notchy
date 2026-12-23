import SwiftUI
import AppKit

/// يرسم الواجهة لصورة PNG (للتجربة فقط): Notchy --snapshot <folder>
enum Snapshot {
    @MainActor
    static func run(to folder: String) {
        let vm = NotchViewModel()
        vm.notchSize = CGSize(width: 185, height: 32)
        let media = MediaController()
        media.injectDemo()
        let timer = TimerModel()
        timer.remaining = 17 * 60 + 42
        let shelf = ShelfStore()
        let battery = BatteryModel()
        battery.hasBattery = true
        battery.level = 82
        let audio = AudioOutputModel()
        audio.start()

        for (name, expanded, tab) in [("expanded", true, NotchViewModel.Tab.home), ("shelf", true, .shelf), ("collapsed", false, .home)] {
            vm.isExpanded = expanded
            vm.tab = tab
            let view = NotchRootView(vm: vm, media: media, timer: timer, shelf: shelf, battery: battery, audio: audio)
                .frame(width: 680, height: expanded ? 250 : 60)
                .background(Color(white: 0.85))
            let r = ImageRenderer(content: view)
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
            }
        }
    }
}
