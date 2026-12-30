import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Notch shape

struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let t = topRadius, b = bottomRadius
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Root

struct NotchRootView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var media: MediaController
    @ObservedObject var timer: TimerModel
    @ObservedObject var shelf: ShelfStore
    @ObservedObject var battery: BatteryModel
    @ObservedObject var audio: AudioOutputModel

    private var hasActivity: Bool {
        vm.flash != nil || timer.running || media.current?.isPlaying == true
    }
    private var topR: CGFloat { vm.isExpanded ? 14 : 6 }
    private var botR: CGFloat { vm.isExpanded ? 30 : 10 }
    private var bodySize: CGSize {
        if vm.isExpanded { return vm.expandedSize }

        let extra = hasActivity ? NotchViewModel.activityExtra : 0
        return CGSize(width: vm.notchSize.width + extra * 2, height: vm.notchSize.height)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if vm.isExpanded {
                    ExpandedView(vm: vm, media: media, timer: timer, shelf: shelf, battery: battery, audio: audio)
                        .padding(.horizontal, topR)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.88, anchor: .top))
                                .animation(.spring(response: 0.4, dampingFraction: 0.8).delay(0.05)),
                            removal: .opacity.animation(.easeOut(duration: 0.1))))
                } else {
                    CollapsedView(vm: vm, media: media, timer: timer, visible: hasActivity)
                        .padding(.horizontal, topR)
                        .transition(.opacity)
                }
            }
            .frame(width: bodySize.width + topR * 2, height: bodySize.height, alignment: .top)
            .background(Color.black)
            .clipShape(NotchShape(topRadius: topR, bottomRadius: botR))
            .shadow(color: .black.opacity(vm.isExpanded ? 0.6 : 0), radius: 18, y: 8)
            .contentShape(NotchShape(topRadius: topR, bottomRadius: botR))
            .onDrop(of: [.fileURL], isTargeted: $vm.dropTargeted) { providers in
                shelf.add(providers)
                vm.tab = .shelf
                return true
            }
            .onChange(of: vm.dropTargeted) { _, targeted in
                if targeted { vm.tab = .shelf }
            }
            .contextMenu {
                Button(L.t("quit")) { NSApp.terminate(nil) }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: vm.isExpanded)
        .animation(hasActivity ? .spring(response: 0.2, dampingFraction: 0.86) : .easeOut(duration: 0.15), value: hasActivity)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Collapsed (live activity)

struct CollapsedView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var media: MediaController
    @ObservedObject var timer: TimerModel
    let visible: Bool

    var body: some View {
        HStack(spacing: 0) {
            leading.frame(width: NotchViewModel.activityExtra)
            Spacer(minLength: 0)
            trailing.frame(width: NotchViewModel.activityExtra)
        }
        .frame(height: vm.notchSize.height)
        .opacity(visible ? 1 : 0)
    }

    @ViewBuilder private var leading: some View {
        if let f = vm.flash {
            Image(systemName: f.symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(f.color)
                .symbolEffect(.pulse)
        } else if media.current?.isPlaying == true {
            ArtworkView(image: media.artwork, size: 22, radius: 6)
        } else if timer.running {
            Image(systemName: "timer").font(.system(size: 13, weight: .semibold)).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var trailing: some View {
        if let f = vm.flash {
            if let sym = f.trailingSymbol {
                Image(systemName: sym).font(.system(size: 12, weight: .semibold)).foregroundStyle(.red.opacity(0.9))
            } else {
                Text(f.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(f.color)
            }
        } else if timer.running {
            Text(timer.remainingText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.orange)
        } else if media.current?.isPlaying == true {
            EqualizerBars(color: Color(nsColor: media.tint), playing: true)
        }
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var media: MediaController
    @ObservedObject var timer: TimerModel
    @ObservedObject var shelf: ShelfStore
    @ObservedObject var battery: BatteryModel
    @ObservedObject var audio: AudioOutputModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                TabButton(symbol: "music.note", selected: vm.tab == .home) { vm.tab = .home }
                TabButton(symbol: "tray.full.fill", selected: vm.tab == .shelf, badge: shelf.items.count) { vm.tab = .shelf }
                Spacer()
                OutputMenu(audio: audio)
                if battery.hasBattery { BatteryBadge(battery: battery).padding(.leading, 8) }
            }
            .padding(.horizontal, 20)
            .frame(height: vm.notchSize.height)

            Group {
                switch vm.tab {
                case .home:
                    HStack(spacing: 16) {
                        MusicCard(media: media, audio: audio).frame(maxWidth: .infinity)
                        Rectangle().fill(.white.opacity(0.08)).frame(width: 1).padding(.vertical, 6)
                        TimerCard(timer: timer, vm: vm).frame(width: 150)
                    }
                case .shelf:
                    ShelfView(shelf: shelf, targeted: vm.dropTargeted)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 18)
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Music

struct MusicCard: View {
    @ObservedObject var media: MediaController
    @ObservedObject var audio: AudioOutputModel
    @State private var scrub: Double?

    var body: some View {
        if let np = media.current {
            HStack(spacing: 14) {
                ArtworkView(image: media.artwork, size: 88, radius: 16)
                    .shadow(color: Color(nsColor: media.tint).opacity(np.isPlaying ? 0.55 : 0.15), radius: 18)
                    .scaleEffect(np.isPlaying ? 1 : 0.94)
                    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: np.isPlaying)
                    .overlay(alignment: .bottomTrailing) { SourceBadge(source: np.source).offset(x: 6, y: 6) }

                VStack(alignment: .leading, spacing: 3) {
                    Text(np.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(np.artist.isEmpty ? np.source.name : np.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if np.controllable {
                        progress(np)
                    } else if let hint = media.hint {
                        Text(hint)
                            .font(.system(size: 9))
                            .foregroundStyle(.orange.opacity(0.85))
                            .lineLimit(2)
                            .help(hint)
                    }
                    controls(np)
                }
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note.list").font(.system(size: 24)).foregroundStyle(.white.opacity(0.4))
                Text(L.t("nothingPlaying"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                if let hint = media.hint {
                    Text(hint)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
                VolumeControl(audio: audio).frame(width: 140).padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func progress(_ np: NowPlaying) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let pos = scrub ?? media.position(at: ctx.date)
            let frac = np.duration > 0 ? pos / np.duration : 0
            VStack(spacing: 3) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.15))
                        Capsule().fill(Color(nsColor: media.tint))
                            .frame(width: max(4, geo.size.width * frac))
                    }
                    .frame(height: scrub == nil ? 4 : 6)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard np.duration > 0 else { return }
                            scrub = min(max(0, v.location.x / geo.size.width), 1) * np.duration
                        }
                        .onEnded { _ in
                            if let s = scrub { media.seek(to: s) }
                            scrub = nil
                        })
                }
                .frame(height: 10)
                .animation(.easeOut(duration: 0.15), value: scrub == nil)

                HStack {
                    Text(Self.fmt(pos))
                    Spacer()
                    Text(np.duration > 0 ? "-" + Self.fmt(max(0, np.duration - pos)) : "LIVE")
                }
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private func controls(_ np: NowPlaying) -> some View {
        HStack(spacing: 10) {
            IconButton(symbol: "backward.fill", size: 14) { media.previous() }
            IconButton(symbol: np.isPlaying ? "pause.fill" : "play.fill", size: 20) { media.togglePlay() }
                .contentTransition(.symbolEffect(.replace))
            IconButton(symbol: "forward.fill", size: 14) { media.next() }
            Spacer(minLength: 8)
            VolumeControl(audio: audio).frame(width: 96)
        }
    }

    static func fmt(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Timer

struct TimerCard: View {
    @ObservedObject var timer: TimerModel
    @ObservedObject var vm: NotchViewModel
    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(.white.opacity(0.1), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: timer.progress)
                        .stroke(AngularGradient(colors: [.orange, .pink, .orange], center: .center),
                                style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.25), value: timer.progress)
                    if vm.timerEditing {
                        TextField(L.t("timerPlaceholder"), text: $text)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.center)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(invalid ? .red : .white)
                            .frame(width: 50)
                            .focused($focused)
                            .onSubmit { commit() }
                            .onExitCommand { endEditing() }
                            .onChange(of: text) { _, _ in invalid = false }
                    } else {
                        Text(timer.remainingText)
                            .font(.system(size: (timer.remaining >= 3600) ? 11 : 13, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                }
                .frame(width: 64, height: 64)
                .contentShape(Circle())
                .onTapGesture { startEditing() }
                .help(L.t("timerTapHint"))
                .onChange(of: focused) { _, isFocused in
                    if !isFocused && vm.timerEditing { commit() }
                }
                .onChange(of: vm.timerEditing) { _, editing in
                    if editing { DispatchQueue.main.async { focused = true } }
                }

                VStack(spacing: 8) {
                    CircleButton(symbol: timer.running ? "pause.fill" : "play.fill", fill: .orange) { timer.toggle() }
                    CircleButton(symbol: "arrow.counterclockwise", fill: .white.opacity(0.12)) { timer.reset() }
                }
            }
            HStack(spacing: 6) {
                ForEach([5, 15, 25], id: \.self) { m in
                    Chip(text: L.f("minutesShort", m), selected: timer.total == TimeInterval(m * 60)) { timer.set(minutes: m) }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func startEditing() {
        guard !vm.timerEditing else { return }
        text = ""
        invalid = false
        vm.timerEditing = true
    }

    private func commit() {
        guard vm.timerEditing else { return }
        if text.trimmingCharacters(in: .whitespaces).isEmpty { endEditing(); return }
        guard let secs = TimerModel.parse(text) else {
            invalid = true
            NSSound.beep()
            return
        }
        timer.set(seconds: secs)
        endEditing()
    }

    private func endEditing() {
        focused = false
        vm.timerEditing = false
    }
}

// MARK: - File shelf

struct ShelfView: View {
    @ObservedObject var shelf: ShelfStore
    let targeted: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .fill(.white.opacity(targeted ? 0.09 : 0.03))
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .foregroundStyle(.white.opacity(targeted ? 0.7 : 0.18))

            if shelf.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 26))
                        .symbolEffect(.bounce, value: targeted)
                    Text(L.t("shelfEmpty"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.white.opacity(targeted ? 0.9 : 0.5))
            } else {
                HStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(shelf.items, id: \.self) { url in
                                ShelfItem(url: url, shelf: shelf) { shelf.remove(url) }
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                    Button { shelf.clear() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 12)
                    .help(L.t("clearShelf"))
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: targeted)
    }
}

struct ShelfItem: View {
    let url: URL
    let shelf: ShelfStore
    let onRemove: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 46, height: 46)
            Text(url.lastPathComponent)
                .font(.system(size: 10))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 72)
                .foregroundStyle(.white.opacity(0.8))
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(hover ? 0.1 : 0)))
        .onHover { hover = $0 }
        .onDrag {
            shelf.dragging = url
            return NSItemProvider(object: url as NSURL)
        }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .contextMenu {
            Button(L.t("open")) { NSWorkspace.shared.open(url) }
            Button(L.t("showInFinder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button(L.t("removeFromShelf"), action: onRemove)
        }
        .help(Self.expiryText(shelf.remaining(url)))
    }

    static func expiryText(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        let time = m >= 60 ? String(format: "%d:%02d", m / 60, m % 60) : "0:\(String(format: "%02d", m))"
        return L.f("expiresIn", time)
    }
}

// MARK: - Sound

/// Shows the current output device; click to choose another one.
struct OutputMenu: View {
    @ObservedObject var audio: AudioOutputModel

    var body: some View {
        Menu {
            Section(L.t("output")) {
                ForEach(audio.devices) { d in
                    Button {
                        audio.select(d)
                    } label: {
                        Label(d.name, systemImage: d.id == audio.current?.id ? "checkmark" : d.symbol)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: audio.current?.symbol ?? "speaker.wave.2.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text(audio.current?.shortName ?? "—")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .opacity(0.5)
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(.white.opacity(0.1)))
            .frame(maxWidth: 130)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L.t("output"))
    }
}

struct VolumeControl: View {
    @ObservedObject var audio: AudioOutputModel
    @State private var dragging: Float?

    var body: some View {
        HStack(spacing: 6) {
            Button { audio.toggleMute() } label: {
                Image(systemName: audio.volumeSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PressStyle())

            GeometryReader { geo in
                let v = CGFloat(dragging ?? (audio.muted ? 0 : audio.volume))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(.white.opacity(0.9)).frame(width: max(4, geo.size.width * v))
                }
                .frame(height: dragging == nil ? 4 : 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let f = Float(min(max(0, g.location.x / geo.size.width), 1))
                        dragging = f
                        audio.setVolume(f)
                    }
                    .onEnded { _ in dragging = nil })
                .animation(.easeOut(duration: 0.12), value: dragging == nil)
            }
            .frame(height: 16)
        }
        .disabled(!audio.canSetVolume)
        .opacity(audio.canSetVolume ? 1 : 0.4)
    }
}

// MARK: - Small components

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                LinearGradient(colors: [.purple.opacity(0.7), .blue.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .animation(.easeOut(duration: 0.25), value: image != nil)
    }
}

struct SourceBadge: View {
    let source: MediaSource

    var body: some View {
        let (symbol, color): (String, Color) = {
            switch source {
            case .youtube: return ("play.fill", .red)
            case .youtubeMusic: return ("music.note", .red)
            case .appleMusic: return ("music.note", Color(red: 0.98, green: 0.24, blue: 0.35))
            case .spotify: return ("waveform", .green)
            }
        }()
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(color))
            .overlay(Circle().stroke(.black, lineWidth: 2.5))
    }
}

/// Equalizer bars animated by Core Animation, so the app does not redraw every frame.
/// The frame rate is capped, because WindowServer has to composite the screen for each one.
struct EqualizerBars: NSViewRepresentable {
    let color: Color
    let playing: Bool

    func makeNSView(context: Context) -> EqualizerNSView { EqualizerNSView() }

    func updateNSView(_ v: EqualizerNSView, context: Context) {
        v.update(color: NSColor(color).cgColor, playing: playing)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EqualizerNSView, context: Context) -> CGSize? {
        CGSize(width: 18, height: 14)
    }
}

final class EqualizerNSView: NSView {
    private var bars: [CALayer] = []
    private var isPlaying: Bool?
    private let durations: [Double] = [0.42, 0.31, 0.37, 0.27]

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 14))
        wantsLayer = true
        for i in 0..<4 {
            let b = CALayer()
            b.cornerRadius = 1.5
            b.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            b.frame = CGRect(x: CGFloat(i) * 5, y: 0, width: 3, height: 14)
            layer?.addSublayer(b)
            bars.append(b)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 14) }

    func update(color: CGColor, playing: Bool) {
        bars.forEach { $0.backgroundColor = color }
        guard playing != isPlaying else { return }
        isPlaying = playing
        for (i, b) in bars.enumerated() {
            b.removeAllAnimations()
            if playing {
                let a = CABasicAnimation(keyPath: "transform.scale.y")
                a.fromValue = 0.3
                a.toValue = 1.0
                a.duration = durations[i]
                a.autoreverses = true
                a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                a.timeOffset = Double(i) * 0.13
                // Uncapped, these small bars roughly doubled the CPU use of WindowServer on a quiet screen.
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12)
                b.add(a, forKey: "eq")
            } else {
                b.transform = CATransform3DMakeScale(1, 0.3, 1)
            }
        }
    }
}

struct BatteryBadge: View {
    @ObservedObject var battery: BatteryModel

    private var symbol: String {
        if battery.charging || battery.onAC { return "battery.100percent.bolt" }
        switch battery.level {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
    private var color: Color {
        if battery.charging || battery.onAC { return .green }
        return battery.level <= 20 ? .red : .white
    }

    var body: some View {
        HStack(spacing: 5) {
            Text("\(battery.level)%")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Image(systemName: symbol)
                .font(.system(size: 13))
                .symbolRenderingMode(.hierarchical)
        }
        .foregroundStyle(color)
    }
}

struct TabButton: View {
    let symbol: String
    let selected: Bool
    var badge: Int = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 22)
                .background(Capsule().fill(.white.opacity(selected ? 0.18 : 0.0)))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.5))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().fill(.blue))
                            .offset(x: 4, y: -3)
                    }
                }
        }
        .buttonStyle(PressStyle())
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

struct IconButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: size + 16, height: size + 12)
                .background(Circle().fill(.white.opacity(hover ? 0.12 : 0)))
        }
        .buttonStyle(PressStyle())
        .onHover { hover = $0 }
    }
}

struct CircleButton: View {
    let symbol: String
    let fill: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(fill))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressStyle())
    }
}

struct Chip: View {
    let text: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Capsule().fill(selected ? Color.orange.opacity(0.85) : .white.opacity(0.1)))
        }
        .buttonStyle(PressStyle())
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
