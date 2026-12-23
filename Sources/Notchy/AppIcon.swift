import SwiftUI
import AppKit

/// App icon: an empty black notch hanging from the top of a blue gradient.
/// Rendered with: Notchy --icon <file.png>
struct AppIconView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 186, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 0.42, green: 0.80, blue: 1.0),
                             Color(red: 0.16, green: 0.45, blue: 0.98),
                             Color(red: 0.07, green: 0.16, blue: 0.55)],
                    startPoint: .top, endPoint: .bottom))
                .overlay(
                    RadialGradient(colors: [.white.opacity(0.45), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: 420)
                )
                .overlay(alignment: .top) {
                    NotchShape(topRadius: 44, bottomRadius: 92)
                        .fill(.black)
                        .frame(width: 520, height: 230)
                        .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                }
                .clipShape(RoundedRectangle(cornerRadius: 186, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 186, style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 4)
                )
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
        }
        .frame(width: 1024, height: 1024)
    }
}

enum IconExport {
    @MainActor
    static func run(to path: String) {
        let r = ImageRenderer(content: AppIconView())
        r.scale = 1
        if let cg = r.cgImage {
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}
