import AppKit
import SwiftUI
import IOKit.ps
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Notch state

final class NotchViewModel: ObservableObject {
    enum Tab { case home, shelf }

    enum Flash: Equatable {
        case charging(Int)
        case timerDone
        case output(String, Int?)   // nil = muted

        var symbol: String {
            switch self {
            case .charging: return "bolt.fill"
            case .timerDone: return "bell.fill"
            case .output(let symbol, _): return symbol
            }
        }
        var text: String {
            switch self {
            case .charging(let l): return "\(l)%"
            case .timerDone: return L.t("timerDone")
            case .output(_, let v): return v.map { "\($0)%" } ?? ""
            }
        }
        /// Icon shown on the right instead of text (used for mute).
        var trailingSymbol: String? {
            if case .output(_, nil) = self { return "speaker.slash.fill" }
            return nil
        }
        var color: Color {
            switch self {
            case .charging: return .green
            case .timerDone: return .orange
            case .output: return .cyan
            }
        }
    }

    static let activityExtra: CGFloat = 46

    @Published var isExpanded = false
    @Published var tab: Tab = .home
    @Published var notchSize = CGSize(width: 190, height: 32)
    @Published var dropTargeted = false
    @Published var flash: Flash?
    /// The timer is being edited: the panel accepts the keyboard and stays open.
    @Published var timerEditing = false

    let expandedSize = CGSize(width: 600, height: 196)

    private var flashWork: DispatchWorkItem?

    func show(_ f: Flash) {
        flash = f
        flashWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flash = nil }
        flashWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: w)
    }
}

// MARK: - Timer

final class TimerModel: ObservableObject {
    @Published var total: TimeInterval = 25 * 60
    @Published var remaining: TimeInterval = 25 * 60
    @Published var running = false

    private static let savedKey = "timerTotal"

    init() {
        // Last duration used
        let saved = UserDefaults.standard.double(forKey: Self.savedKey)
        if saved > 0 {
            total = saved
            remaining = saved
        }
    }

    var onFinish: (() -> Void)?
    private var endDate: Date?
    private var ticker: Timer?

    var progress: Double { total > 0 ? remaining / total : 0 }

    var remainingText: String { Self.format(remaining) }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    func set(minutes: Int) { set(seconds: TimeInterval(minutes * 60)) }

    func set(seconds: TimeInterval) {
        guard seconds > 0 else { return }
        pause()
        total = min(seconds, 24 * 3600)
        remaining = total
        UserDefaults.standard.set(total, forKey: Self.savedKey)
    }

    /// Accepts "25" = 25 minutes, "1:30" = a minute and a half, "1:05:00" = an hour and 5 minutes.
    /// Arabic and Persian digits work too.
    static func parse(_ input: String) -> TimeInterval? {
        let arabic = Array("٠١٢٣٤٥٦٧٨٩"), persian = Array("۰۱۲۳۴۵۶۷۸۹")
        var s = ""
        for ch in input.trimmingCharacters(in: .whitespaces) {
            if let i = arabic.firstIndex(of: ch) { s.append(Character(String(i))) }
            else if let i = persian.firstIndex(of: ch) { s.append(Character(String(i))) }
            else if ch == "." || ch == "," || ch == "٫" || ch == "：" { s.append(":") }
            else { s.append(ch) }
        }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, !parts.contains(where: { $0 == nil }) else { return nil }
        let n = parts.map { $0! }
        let secs: Int
        switch n.count {
        case 1: secs = n[0] * 60
        case 2: secs = n[0] * 60 + n[1]
        default: secs = n[0] * 3600 + n[1] * 60 + n[2]
        }
        return secs > 0 ? TimeInterval(secs) : nil
    }

    func toggle() { running ? pause() : start() }

    func start() {
        if remaining <= 0 { remaining = total }
        endDate = Date().addingTimeInterval(remaining)
        running = true
        ticker?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func pause() {
        ticker?.invalidate()
        ticker = nil
        running = false
        endDate = nil
    }

    func reset() {
        pause()
        remaining = total
    }

    private func tick() {
        guard let end = endDate else { return }
        remaining = max(0, end.timeIntervalSinceNow)
        if remaining <= 0 {
            pause()
            remaining = total
            NSSound(named: "Glass")?.play()
            onFinish?()
        }
    }
}

// MARK: - File shelf

/// The shelf copies every file into its own folder:
/// ~/Library/Application Support/Notchy/Shelf/<id>/<file name>
/// so the file stays available even if the original is moved or deleted.
/// Unused files are kept for 6 hours. Dragging a file out removes it from the shelf right away.
final class ShelfStore: ObservableObject {
    @Published var items: [URL] = []
    /// The file being dragged out of the shelf (if it is dropped outside the notch, it counts as used).
    var dragging: URL?
    static let lifetime: TimeInterval = 6 * 3600
    private var expiryWork: DispatchWorkItem?
    private let key = "shelfItems"
    private let fm = FileManager.default
    private let io = DispatchQueue(label: "notchy.shelf", qos: .userInitiated)

    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Notchy/Shelf", isDirectory: true)
    }()

    init() {
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        let urls = paths.map { URL(fileURLWithPath: $0) }.filter { fm.fileExists(atPath: $0.path) }
        // Entries from older versions were links to the original file: copy them now.
        items = urls.filter { isStored($0) }
        for old in urls where !isStored(old) { addCopy(of: old) }
        save()
        expire()
    }

    /// When the file was added (creation date of its folder).
    private func addedDate(_ dir: URL) -> Date {
        (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
    }

    /// Time left before the file is deleted.
    func remaining(_ url: URL) -> TimeInterval {
        max(0, addedDate(url.deletingLastPathComponent()).addingTimeInterval(Self.lifetime).timeIntervalSinceNow)
    }

    /// Deletes everything older than 6 hours (from the shelf and from disk) and schedules the next cleanup.
    func expire() {
        let now = Date()
        let dirs = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        var next: Date?
        var removed = false
        for dir in dirs {
            let end = addedDate(dir).addingTimeInterval(Self.lifetime)
            if end <= now {
                items.removeAll { $0.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL }
                try? fm.removeItem(at: dir)
                removed = true
            } else if next == nil || end < next! {
                next = end
            }
        }
        if removed { save() }

        expiryWork?.cancel()
        if let next {
            let w = DispatchWorkItem { [weak self] in self?.expire() }
            expiryWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + next.timeIntervalSinceNow + 1, execute: w)
        }
    }

    /// Dragged out: remove it from the shelf right away. The copy stays on disk until the 6 hours are up,
    /// because some apps (such as browser uploads) read the file after the drop.
    func markUsed(_ url: URL) {
        items.removeAll { $0 == url }
        save()
    }

    func add(_ providers: [NSItemProvider]) {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let self, let url else { return }
                DispatchQueue.main.async { self.addCopy(of: url) }
            }
        }
    }

    private func addCopy(of url: URL) {
        let src = url.standardizedFileURL
        guard !isStored(src) else { return }
        io.async { [weak self] in
            guard let self else { return }
            let dir = Self.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let dest = dir.appendingPathComponent(src.lastPathComponent)
            do {
                try self.fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try self.fm.copyItem(at: src, to: dest)
            } catch {
                NSLog("Notchy shelf copy failed: \(error)")
                try? self.fm.removeItem(at: dir)
                return
            }
            DispatchQueue.main.async {
                self.items.append(dest)
                self.save()
                self.expire()
            }
        }
    }

    func remove(_ url: URL) {
        items.removeAll { $0 == url }
        deleteCopy(url)
        save()
    }

    func clear() {
        let all = items
        items.removeAll()
        all.forEach(deleteCopy)
        save()
    }

    /// Remove files that no longer exist on disk from the list.
    func prune() {
        let alive = items.filter { fm.fileExists(atPath: $0.path) }
        if alive.count != items.count {
            items = alive
            save()
        }
    }

    private func isStored(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(Self.folder.standardizedFileURL.path + "/")
    }

    private func deleteCopy(_ url: URL) {
        guard isStored(url) else { return }   // never delete anything outside the shelf folder
        let dir = url.deletingLastPathComponent()
        io.async { [fm] in try? fm.removeItem(at: dir) }
    }

    private func save() {
        UserDefaults.standard.set(items.map(\.path), forKey: key)
    }
}

// MARK: - Battery

final class BatteryModel: ObservableObject {
    @Published var level = 100
    @Published var charging = false
    @Published var onAC = false
    @Published var hasBattery = false

    var onPlugIn: ((Int) -> Void)?
    private var first = true

    /// The system notifies us when the charge changes, so there is no polling.
    func start() {
        update()
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<BatteryModel>.fromOpaque(ctx).takeUnretainedValue().update()
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
    }

    fileprivate func update() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return }

        for src in list {
            guard let d = IOPSGetPowerSourceDescription(info, src)?.takeUnretainedValue() as? [String: Any]
            else { continue }
            if let type = d[kIOPSTypeKey] as? String, type != kIOPSInternalBatteryType { continue }

            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let mx = max(d[kIOPSMaxCapacityKey] as? Int ?? 100, 1)
            let newLevel = Int((Double(cur) / Double(mx) * 100).rounded())
            let newAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue

            if !first && newAC && !onAC { onPlugIn?(newLevel) }
            first = false

            hasBattery = true
            level = newLevel
            onAC = newAC
            charging = d[kIOPSIsChargingKey] as? Bool ?? false
            return
        }
    }
}

// MARK: - Launch at login

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Notchy login item error: \(error)")
        }
    }
}
