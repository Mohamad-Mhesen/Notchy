import AppKit
import ImageIO

enum MediaSource {
    case youtube, youtubeMusic, appleMusic, spotify

    var name: String {
        switch self {
        case .youtube: return "YouTube"
        case .youtubeMusic: return "YT Music"
        case .appleMusic: return "Music"
        case .spotify: return "Spotify"
        }
    }
}

struct NowPlaying: Equatable {
    var source: MediaSource
    var appBundleID: String
    var title: String
    var artist: String
    var artworkURL: String?
    var isPlaying: Bool
    var position: Double
    var duration: Double
    var tabURL: String?
    var controllable = true
    /// Location of the tab in the browser, used by the quick check.
    var windowID: Int? = nil
    var tabIndex: Int? = nil

    var key: String { "\(appBundleID)|\(tabURL ?? "")" }
}

private struct Browser {
    let id: String
    let name: String
    let safari: Bool
}

private struct YTProbe: Decodable {
    let t: String
    let a: String
    let art: String
    let p: Bool
    let c: Double
    let d: Double
}

/// Reads what is playing in YouTube (Chrome / Brave / Edge / Safari), Music and Spotify through AppleScript.
final class MediaController: ObservableObject {
    @Published private(set) var current: NowPlaying?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var tint: NSColor = .white
    @Published private(set) var hint: String?

    private var stamp = Date()
    private let queue = DispatchQueue(label: "notchy.media")
    private var polling = false
    private var pendingPoll = false
    private let activity = AudioActivityWatcher()
    private var timer: Timer?
    private var artworkKey: String?
    private var compiled: [String: NSAppleScript] = [:]   // only used on `queue`

    private static let browsers = [
        Browser(id: "com.google.Chrome", name: "Chrome", safari: false),
        Browser(id: "com.brave.Browser", name: "Brave", safari: false),
        Browser(id: "com.microsoft.edgemac", name: "Edge", safari: false),
        Browser(id: "com.apple.Safari", name: "Safari", safari: true),
    ]

    // MARK: JavaScript

    private static let probeJS = """
    (function(){var v=document.querySelector('video');if(!v)return '';\
    var m=navigator.mediaSession&&navigator.mediaSession.metadata;var t=document.title,a='',art='';\
    if(m){t=m.title||t;a=m.artist||'';if(m.artwork&&m.artwork.length){art=m.artwork[m.artwork.length-1].src;}}\
    return JSON.stringify({t:t,a:a,art:art,p:!v.paused&&!v.ended,c:v.currentTime||0,d:isFinite(v.duration)?v.duration:0});})()
    """

    private static let toggleJS = """
    (function(){var v=document.querySelector('video');if(!v)return '';if(v.paused){v.play();}else{v.pause();}return 'ok';})()
    """

    private static let nextJS = """
    (function(){var b=document.querySelector('ytmusic-player-bar .next-button')||document.querySelector('.ytp-next-button');\
    if(b){b.click();}return 'ok';})()
    """

    /// Always goes to the previous song, even in the middle of the current one:
    /// YouTube and YouTube Music restart the song after about 3 seconds, so seek to 0 first and then press Previous.
    /// On regular YouTube without a playlist, go back to the previous video, but only if this tab really played one before
    /// (not a search page or the home page). Otherwise do nothing.
    private static func prevJS(allowBack: Bool) -> String {
        """
        (function(){var v=document.querySelector('video');\
        var b=document.querySelector('ytmusic-player-bar .previous-button');\
        if(!b){var p=document.querySelector('.ytp-prev-button');if(p&&p.offsetParent!==null){b=p;}}\
        if(b){if(v){v.currentTime=0;}setTimeout(function(){b.click();},150);return 'ok';}\
        \(allowBack ? "history.back();" : "")return 'ok';})()
        """
    }

    private static func seekJS(_ t: Double) -> String {
        "(function(){var v=document.querySelector('video');if(v){v.currentTime=\(String(format: "%.2f", t));}return 'ok';})()"
    }

    /// Fake data for screenshots.
    func injectDemo() {
        current = NowPlaying(source: .youtube, appBundleID: "com.google.Chrome", title: "Lofi beats to study to",
                             artist: "Chill Channel", artworkURL: nil, isPlaying: true, position: 83, duration: 214, tabURL: "x")
        tint = NSColor(hue: 0.75, saturation: 0.55, brightness: 0.95, alpha: 1)
    }

    // MARK: Lifecycle

    func start() {
        pollNow()
        schedule(interval: 3)

        // Check immediately when any app starts producing sound, without spending battery while waiting.
        activity.onChange = { [weak self] in self?.audioActivityChanged() }
        activity.start()

        // Music and Spotify post their own notification when playback changes.
        let dnc = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                self?.pollNow()
            }
        }
    }

    /// Called when sound activity on the Mac changes:
    /// if the sound comes from the app that owns the current song, show it as playing right away,
    /// then run a few quick checks in a row, because YouTube can be slow to update its state.
    private func audioActivityChanged() {
        let sources = activity.runningOutputBundleIDs()
        Dbg.log("audio activity changed: \(sources)")
        if let c = current {
            appOutputOpen = sources.contains(where: { Self.belongs($0, to: c.appBundleID) })
        } else {
            appOutputOpen = false
        }
        updateSchedule()
        if var c = current, !c.isPlaying, c.controllable,
           sources.contains(where: { Self.belongs($0, to: c.appBundleID) }) {
            c.isPlaying = true
            current = c
            stamp = Date()
            lastPlayingAt = Date()
            updateSchedule()
        }
        quickCheck()
        pollNow()
        for d in [0.6, 1.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in self?.pollNow() }
        }
    }

    private static func sameState(_ a: NowPlaying, _ b: NowPlaying) -> Bool {
        a.key == b.key && a.isPlaying == b.isPlaying && a.title == b.title && a.artist == b.artist
            && abs(a.duration - b.duration) < 1 && a.controllable == b.controllable
            && a.windowID == b.windowID && a.tabIndex == b.tabIndex
    }

    private static func belongs(_ processID: String, to app: String) -> Bool {
        if app == "com.apple.Safari" {
            return processID.hasPrefix("com.apple.WebKit") || processID.hasPrefix("com.apple.Safari")
        }
        return processID.hasPrefix(app)   // com.google.Chrome.helper, com.google.Chrome.app.…
    }

    private var expandedFast = false

    /// Videos played in each tab, in order (search pages excluded). Cleared when the tab leaves for a non-video page.
    private var videoHistory: [String: [String]] = [:]

    private func slot(_ n: NowPlaying) -> String? {
        guard n.source == .youtube, let w = n.windowID, let i = n.tabIndex else { return nil }
        return "\(n.appBundleID)#\(w)#\(i)"
    }

    private static func videoID(_ url: String) -> String? {
        guard let comps = URLComponents(string: url) else { return nil }
        if let v = comps.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty { return v }
        if comps.path.hasPrefix("/shorts/") { return String(comps.path.dropFirst("/shorts/".count)) }
        return nil
    }

    /// full = every tab was checked: a tab that had a video and is now missing has moved to another page.
    private func recordHistory(_ items: [NowPlaying], full: Bool) {
        var seen = Set<String>()
        for n in items {
            guard let key = slot(n), let url = n.tabURL, let id = Self.videoID(url) else { continue }
            seen.insert(key)
            var h = videoHistory[key] ?? []
            if h.last == id {
                // same video
            } else if h.count >= 2 && h[h.count - 2] == id {
                h.removeLast()          // went back to the previous video
            } else {
                h.append(id)            // new video
                if h.count > 50 { h.removeFirst() }
            }
            videoHistory[key] = h
        }
        if full {
            for key in videoHistory.keys where !seen.contains(key) {
                videoHistory[key] = nil
            }
        }
    }
    private var lastPlayingAt: Date?
    /// The browser's audio stream is still open (Chrome keeps it open for a while after a pause,
    /// and sends no notification when playback resumes, so keep checking quickly).
    private var appOutputOpen = false
    private var quickTimer: Timer?
    private var quickBusy = false

    /// Very light check: one question to the tab that owns the song, without looping over all tabs.
    /// Runs every 0.4 s while a song plays, so the notch hides as soon as it is paused.
    func quickCheck() {
        guard !quickBusy, let c = current, c.controllable,
              let w = c.windowID, let i = c.tabIndex, let url = c.tabURL,
              let b = Self.browsers.first(where: { $0.id == c.appBundleID }) else { return }
        quickBusy = true
        let js = Self.literal(Self.probeJS)
        let exec = b.safari ? "do JavaScript \(js) in t" : "execute t javascript \(js)"
        let src = """
        set TB to character id 9
        tell application id "\(b.id)"
            set t to tab \(i) of window id \(w)
            return (URL of t) & TB & (\(exec))
        end tell
        """
        queue.async { [weak self] in
            guard let self else { return }
            var updated: NowPlaying?
            let t0 = Date()
            let res = self.run(src)
            Dbg.log(String(format: "quick check took %.0f ms: %@", Date().timeIntervalSince(t0) * 1000, String(describing: res).prefix(120) as CVarArg))
            if case .success(let out) = res {
                let parts = out.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                if parts.count == 2, parts[0] == url,
                   let data = parts[1].data(using: .utf8),
                   let p = try? JSONDecoder().decode(YTProbe.self, from: data) {
                    var n = c
                    n.isPlaying = p.p
                    n.position = p.c
                    n.duration = p.d
                    n.title = Self.cleanTitle(p.t)
                    n.artist = p.a
                    if !p.art.isEmpty { n.artworkURL = p.art }
                    updated = n
                }
            }
            DispatchQueue.main.async {
                self.quickBusy = false
                guard let updated else { self.pollNow(); return }   // tab closed or changed: run a full check
                guard self.current?.key == updated.key else { return }
                self.recordHistory([updated], full: false)
                self.apply([updated], hints: self.hint.map { [$0] } ?? [])
            }
        }
    }

    /// To save battery, check every second only while the panel is open or something is playing,
    /// or for 15 seconds after a song stops (in case it resumes soon). Otherwise every 3 seconds.
    func setFast(_ fast: Bool) {
        expandedFast = fast
        updateSchedule()
        if fast { pollNow() }
    }

    private func updateSchedule() {
        if current?.isPlaying == true { lastPlayingAt = Date() }
        let recentlyPlayed = lastPlayingAt.map { Date().timeIntervalSince($0) < 15 } ?? false
        let active = current?.isPlaying == true || recentlyPlayed || appOutputOpen
        let quick = active && current?.tabIndex != nil && current?.controllable == true
        setQuick(quick)
        schedule(interval: (expandedFast || (active && !quick)) ? 1 : 3)
    }

    private func setQuick(_ on: Bool) {
        if on {
            guard quickTimer == nil else { return }
            let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.quickCheck() }
            t.tolerance = 0.08
            RunLoop.main.add(t, forMode: .common)
            quickTimer = t
        } else {
            quickTimer?.invalidate()
            quickTimer = nil
        }
    }

    private func schedule(interval: TimeInterval) {
        if let t = timer, t.timeInterval == interval { return }
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.pollNow() }
        t.tolerance = interval * 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func position(at date: Date) -> Double {
        guard let c = current else { return 0 }
        var p = c.position + (c.isPlaying ? date.timeIntervalSince(stamp) : 0)
        if c.duration > 0 { p = min(p, c.duration) }
        return max(0, p)
    }

    // MARK: Polling

    func pollNow() {
        guard !polling else { pendingPoll = true; return }
        polling = true
        let t0 = Date()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))

        queue.async { [weak self] in
            guard let self else { return }
            var items: [NowPlaying] = []
            var hints: [String] = []

            // Never send AppleScript to an app that is not running, because that would launch it.
            for b in Self.browsers where running.contains(b.id) {
                items += self.pollBrowser(b, hints: &hints)
            }
            if running.contains("com.apple.Music"), let m = self.pollMusic() { items.append(m) }
            if running.contains("com.spotify.client"), let s = self.pollSpotify() { items.append(s) }

            Dbg.log(String(format: "poll took %.0f ms, items=%d playing=%d", Date().timeIntervalSince(t0) * 1000, items.count, items.filter(\.isPlaying).count))
            DispatchQueue.main.async {
                self.recordHistory(items, full: true)
                self.apply(items, hints: hints)
                self.polling = false
                if self.pendingPoll {
                    self.pendingPoll = false
                    self.pollNow()
                }
            }
        }
    }

    private func apply(_ items: [NowPlaying], hints: [String]) {
        let prevKey = current?.key
        let pick = items.first(where: { $0.isPlaying })
            ?? items.first(where: { $0.key == prevKey })
            ?? items.first

        // If only the position changed, and as predicted, skip the UI update to save power.
        if let c = current, let p = pick, Self.sameState(c, p),
           abs(position(at: Date()) - p.position) < 1.5, hint == hints.first {
            return
        }

        if pick?.key != current?.key, let p = pick {
            appOutputOpen = activity.runningOutputBundleIDs().contains(where: { Self.belongs($0, to: p.appBundleID) })
        }
        current = pick
        stamp = Date()
        hint = hints.first
        updateSchedule()

        let newArtKey = pick.map { $0.key + "|" + $0.title }
        if newArtKey != artworkKey {
            artworkKey = newArtKey
            artwork = nil
            tint = .white
            if let pick { loadArtwork(pick, key: newArtKey) }
        }
    }

    // MARK: Browsers (YouTube)

    private func pollBrowser(_ b: Browser, hints: inout [String]) -> [NowPlaying] {
        let js = Self.literal(Self.probeJS)
        let exec = b.safari ? "do JavaScript \(js) in t" : "execute t javascript \(js)"
        let titleProp = b.safari ? "name" : "title"
        let src = """
        set TB to character id 9
        set LF to character id 10
        set out to ""
        tell application id "\(b.id)"
            repeat with w in windows
                try
                    set wid to id of w
                    set n to count of tabs of w
                    repeat with i from 1 to n
                        set t to tab i of w
                        set u to URL of t
                        if u is not missing value then
                            if (u contains "youtube.com/watch") or (u contains "music.youtube.com") or (u contains "youtube.com/shorts") then
                                try
                                    set r to \(exec)
                                    if r is missing value then set r to ""
                                    set out to out & "OK" & TB & u & TB & wid & TB & i & TB & r & LF
                                on error errMsg
                                    set out to out & "ERR" & TB & u & TB & wid & TB & i & TB & (\(titleProp) of t) & TB & errMsg & LF
                                end try
                            end if
                        end if
                    end repeat
                end try
            end repeat
        end tell
        return out
        """

        let result = run(src)
        guard case .success(let out) = result else {
            if case .failure(let e) = result, e.number == -1743 {
                hints.append(L.f("hintAutomation", b.name))
            }
            return []
        }

        var items: [NowPlaying] = []
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 5 else { continue }
            let url = parts[1]
            let wid = Int(parts[2])
            let idx = Int(parts[3])
            let source: MediaSource = url.contains("music.youtube.com") ? .youtubeMusic : .youtube

            if parts[0] == "OK" {
                let json = parts[4...].joined(separator: "\t")
                guard let data = json.data(using: .utf8),
                      let p = try? JSONDecoder().decode(YTProbe.self, from: data) else { continue }
                if p.d <= 0 && !p.p { continue }
                items.append(NowPlaying(
                    source: source, appBundleID: b.id,
                    title: Self.cleanTitle(p.t), artist: p.a,
                    artworkURL: p.art.isEmpty ? Self.thumbnail(for: url) : p.art,
                    isPlaying: p.p, position: p.c, duration: p.d, tabURL: url,
                    windowID: wid, tabIndex: idx))
            } else {
                // JavaScript is disabled in the browser: show the title only.
                let menu = b.safari ? "Safari → Settings → Advanced → Show features for web developers, Develop → Allow JavaScript from Apple Events"
                                    : "\(b.name) → View → Developer → Allow JavaScript from Apple Events"
                hints.append(L.f("hintJS", menu))
                items.append(NowPlaying(
                    source: source, appBundleID: b.id,
                    title: Self.cleanTitle(parts[4]), artist: b.name,
                    artworkURL: Self.thumbnail(for: url),
                    isPlaying: false, position: 0, duration: 0, tabURL: url, controllable: false))
            }
        }
        return items
    }

    private static func cleanTitle(_ t: String) -> String {
        var s = t
        if let r = s.range(of: #"^\(\d+\)\s*"#, options: .regularExpression) { s.removeSubrange(r) }
        for suffix in [" - YouTube Music", " - YouTube"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
        }
        return s
    }

    private static func thumbnail(for url: String) -> String? {
        guard let comps = URLComponents(string: url) else { return nil }
        var id = comps.queryItems?.first(where: { $0.name == "v" })?.value
        if id == nil, comps.path.hasPrefix("/shorts/") { id = String(comps.path.dropFirst("/shorts/".count)) }
        guard let id, !id.isEmpty else { return nil }
        return "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"
    }

    // MARK: Music & Spotify

    private func pollMusic() -> NowPlaying? {
        let src = """
        set LF to character id 10
        tell application id "com.apple.Music"
            if player state is stopped then return ""
            set tr to current track
            set d to 0
            try
                set d to duration of tr
            end try
            return (name of tr) & LF & (artist of tr) & LF & ((player state is playing) as string) & LF & (player position as string) & LF & (d as string)
        end tell
        """
        guard case .success(let out) = run(src) else { return nil }
        let l = out.components(separatedBy: "\n")
        guard l.count >= 5 else { return nil }
        return NowPlaying(source: .appleMusic, appBundleID: "com.apple.Music",
                          title: l[0], artist: l[1], artworkURL: nil,
                          isPlaying: l[2] == "true", position: Self.num(l[3]), duration: Self.num(l[4]))
    }

    private func pollSpotify() -> NowPlaying? {
        let src = """
        set LF to character id 10
        tell application id "com.spotify.client"
            if player state is stopped then return ""
            set tr to current track
            return (name of tr) & LF & (artist of tr) & LF & ((player state is playing) as string) & LF & (player position as string) & LF & (((duration of tr) / 1000) as string) & LF & (artwork url of tr)
        end tell
        """
        guard case .success(let out) = run(src) else { return nil }
        let l = out.components(separatedBy: "\n")
        guard l.count >= 6 else { return nil }
        return NowPlaying(source: .spotify, appBundleID: "com.spotify.client",
                          title: l[0], artist: l[1], artworkURL: l[5],
                          isPlaying: l[2] == "true", position: Self.num(l[3]), duration: Self.num(l[4]))
    }

    private static func num(_ s: String) -> Double {
        Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? 0
    }

    // MARK: Controls

    func togglePlay() {
        guard var c = current else { return }
        c.position = position(at: Date())
        c.isPlaying.toggle()
        current = c
        stamp = Date()
        perform(c, js: Self.toggleJS, appCommand: "playpause", system: 2)
    }

    func next() {
        guard let c = current else { return }
        perform(c, js: Self.nextJS, appCommand: "next track", system: 4)
    }

    func previous() {
        guard let c = current else { return }
        // Spotify restarts the song after a few seconds, so seek to 0 first. In Music, "previous track" always goes back.
        let cmd = c.source == .spotify ? "set player position to 0\nprevious track" : "previous track"
        let allowBack = slot(c).map { (videoHistory[$0]?.count ?? 0) >= 2 } ?? false
        perform(c, js: Self.prevJS(allowBack: allowBack), appCommand: cmd, system: 5)
    }

    func seek(to t: Double) {
        guard var c = current else { return }
        c.position = t
        current = c
        stamp = Date()
        perform(c, js: Self.seekJS(t), appCommand: "set player position to \(String(format: "%.2f", t))", system: nil)
    }

    private func perform(_ c: NowPlaying, js: String, appCommand: String, system: Int32?) {
        queue.async { [weak self] in
            guard let self else { return }
            if !c.controllable {
                // JavaScript is disabled: send the system-wide media command (like the keyboard keys).
                if let system { SystemMedia.command(system) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.pollNow() }
                return
            }
            switch c.source {
            case .youtube, .youtubeMusic:
                guard let url = c.tabURL, let b = Self.browsers.first(where: { $0.id == c.appBundleID }) else { return }
                let lit = Self.literal(js)
                let exec = b.safari ? "do JavaScript \(lit) in t" : "execute t javascript \(lit)"
                _ = self.run(cache: false, """
                tell application id "\(b.id)"
                    repeat with w in windows
                        try
                            repeat with t in tabs of w
                                if (URL of t) is \(Self.literal(url)) then
                                    \(exec)
                                    return "done"
                                end if
                            end repeat
                        end try
                    end repeat
                end tell
                """)
            case .appleMusic, .spotify:
                _ = self.run(cache: false, "tell application id \"\(c.appBundleID)\"\n\(appCommand)\nend tell")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.pollNow() }
        }
    }

    // MARK: Artwork

    private func loadArtwork(_ np: NowPlaying, key: String?) {
        let finish: (NSImage?) -> Void = { [weak self] img in
            DispatchQueue.main.async {
                guard let self, self.artworkKey == key, let img else { return }
                self.artwork = img
                self.tint = Self.vividAverage(img)
            }
        }

        if np.source == .appleMusic {
            queue.async { [weak self] in
                guard let self else { return }
                let src = "tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track"
                var err: NSDictionary?
                let d = self.script(src)?.executeAndReturnError(&err)
                finish(d.flatMap { Self.thumbnailImage($0.data) })
            }
            return
        }

        guard let s = np.artworkURL, let url = URL(string: s) else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            finish(data.flatMap { Self.thumbnailImage($0) })
        }.resume()
    }

    /// Downscale the artwork to its display size (180 px) in the background, instead of keeping and drawing a large image.
    private static func thumbnailImage(_ data: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 180,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// Average artwork color, brightened so it stands out on black.
    private static func vividAverage(_ img: NSImage) -> NSColor {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .white }
        var px = [UInt8](repeating: 0, count: 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard ok else { return .white }
        let c = NSColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: s < 0.12 ? s : max(s, 0.5), brightness: max(b, 0.9), alpha: 1)
    }

    // MARK: AppleScript helpers

    private struct ScriptError: Error {
        let number: Int
        let message: String
    }

    private static func literal(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func script(_ src: String, cache: Bool = true) -> NSAppleScript? {
        if let s = compiled[src] { return s }
        guard let s = NSAppleScript(source: src) else { return nil }
        var err: NSDictionary?
        s.compileAndReturnError(&err)
        if cache {
            if compiled.count > 40 { compiled.removeAll() }
            compiled[src] = s
        }
        return s
    }

    private func run(cache: Bool = true, _ src: String) -> Result<String, ScriptError> {
        guard let s = script(src, cache: cache) else { return .failure(ScriptError(number: 0, message: "compile")) }
        var err: NSDictionary?
        let out = s.executeAndReturnError(&err)
        if let err {
            return .failure(ScriptError(number: err[NSAppleScript.errorNumber] as? Int ?? 0,
                                        message: err[NSAppleScript.errorMessage] as? String ?? ""))
        }
        return .success(out.stringValue ?? "")
    }
}


/// System-wide media commands (play/pause, next, previous) through MediaRemote.
private enum SystemMedia {
    typealias SendFn = @convention(c) (Int32, CFDictionary?) -> Bool
    static let send: SendFn? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let sym = dlsym(h, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(sym, to: SendFn.self)
    }()

    /// 2 = play/pause, 4 = next, 5 = previous
    static func command(_ c: Int32) { _ = send?(c, nil) }
}

enum Dbg {
    static let on = ProcessInfo.processInfo.environment["NOTCHY_DEBUG"] != nil
    static func log(_ m: String) {
        guard on else { return }
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
        FileHandle.standardError.write("[\(f.string(from: Date()))] \(m)\n".data(using: .utf8)!)
    }
}
