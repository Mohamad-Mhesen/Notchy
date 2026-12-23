import Foundation
import CoreAudio
import AudioToolbox

struct AudioDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let name: String
    let transport: UInt32

    /// "Someone’s AirPods Pro" ← "AirPods Pro"
    var shortName: String {
        for sep in ["’s ", "'s "] {
            if let r = name.range(of: sep) { return String(name[r.upperBound...]) }
        }
        return name
    }

    var symbol: String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return n.contains("headphone") ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return n.contains("beats") ? "beats.headphones" : "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "tv"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplayaudio"
        case kAudioDeviceTransportTypeUSB:
            return "hifispeaker"
        default:
            return "speaker.wave.2.fill"
        }
    }
}

/// Sound output: which device is playing, switching devices, volume and mute.
/// Driven entirely by system notifications, so nothing is polled.
final class AudioOutputModel: ObservableObject {
    @Published private(set) var devices: [AudioDevice] = []
    @Published private(set) var current: AudioDevice?
    @Published private(set) var volume: Float = 0
    @Published private(set) var muted = false
    @Published private(set) var canSetVolume = false

    /// Called when the output device changes (not for the initial device).
    /// The number is the volume percentage, or nil when the device is muted.
    var onDeviceChange: ((AudioDevice, Int?) -> Void)?

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var deviceListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var listenedDevice: AudioDeviceID = 0
    private var started = false

    var volumeSymbol: String {
        if muted || volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    func start() {
        refreshDevices()
        refreshDefault()
        addListener(system, Self.addr(kAudioHardwarePropertyDefaultOutputDevice)) { [weak self] in self?.refreshDefault() }
        addListener(system, Self.addr(kAudioHardwarePropertyDevices)) { [weak self] in self?.refreshDevices() }
        started = true
    }

    // MARK: Actions

    func select(_ d: AudioDevice) {
        var id = d.id
        var a = Self.addr(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectSetPropertyData(system, &a, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    func setVolume(_ v: Float) {
        guard let dev = current?.id, var a = volumeAddress(dev) else { return }
        var value = Float32(min(max(v, 0), 1))
        AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        volume = value
        if muted && value > 0 { setMuted(false) }
    }

    func toggleMute() { setMuted(!muted) }

    private func setMuted(_ m: Bool) {
        guard let dev = current?.id else { return }
        var a = Self.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        guard AudioObjectHasProperty(dev, &a) else { return }
        var value: UInt32 = m ? 1 : 0
        AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        muted = m
    }

    // MARK: Reading

    private func refreshDevices() {
        var a = Self.addr(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return }

        devices = ids.compactMap { id in
            var s = Self.addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &s, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            if Self.get(id, Self.addr(kAudioDevicePropertyIsHidden), UInt32(0)) == 1 { return nil }
            // Like System Settings: hide virtual devices that cannot be the default output (e.g. Microsoft Teams Audio).
            if Self.get(id, Self.addr(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput), UInt32(0)) != 1 {
                return nil
            }
            return AudioDevice(id: id, name: Self.name(id) ?? "Output",
                               transport: Self.get(id, Self.addr(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0)
        }
        if let c = current, let fresh = devices.first(where: { $0.id == c.id }) { current = fresh }
    }

    private func refreshDefault() {
        guard let id = Self.get(system, Self.addr(kAudioHardwarePropertyDefaultOutputDevice), AudioDeviceID(0)), id != 0
        else { return }
        let changed = current?.id != id
        current = devices.first(where: { $0.id == id })
            ?? AudioDevice(id: id, name: Self.name(id) ?? "Output",
                           transport: Self.get(id, Self.addr(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0)
        listenToDevice(id)
        refreshVolume()
        if changed && started, let c = current {
            onDeviceChange?(c, muted ? nil : Int((volume * 100).rounded()))
        }
    }

    private func refreshVolume() {
        guard let dev = current?.id else { return }
        if var a = volumeAddress(dev) {
            var settable: DarwinBoolean = false
            AudioObjectIsPropertySettable(dev, &a, &settable)
            canSetVolume = settable.boolValue
            volume = Self.get(dev, a, Float32(0)) ?? 0
        } else {
            canSetVolume = false
            volume = 1
        }
        muted = Self.get(dev, Self.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), UInt32(0)) == 1
    }

    /// Best volume property for the device (some devices only expose per-channel volume).
    private func volumeAddress(_ dev: AudioDeviceID) -> AudioObjectPropertyAddress? {
        let candidates = [
            Self.addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput),
            Self.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput),
            Self.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 1),
        ]
        for var a in candidates where AudioObjectHasProperty(dev, &a) { return a }
        return nil
    }

    private func listenToDevice(_ id: AudioDeviceID) {
        guard id != listenedDevice else { return }
        for (addr, block) in deviceListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(listenedDevice, &a, DispatchQueue.main, block)
        }
        deviceListeners.removeAll()
        listenedDevice = id

        var addrs = [Self.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)]
        if let v = volumeAddress(id) { addrs.append(v) }
        for a in addrs {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refreshVolume() }
            var addr = a
            if AudioObjectAddPropertyListenerBlock(id, &addr, DispatchQueue.main, block) == noErr {
                deviceListeners.append((a, block))
            }
        }
    }

    private func addListener(_ obj: AudioObjectID, _ a: AudioObjectPropertyAddress, _ f: @escaping () -> Void) {
        var addr = a
        AudioObjectAddPropertyListenerBlock(obj, &addr, DispatchQueue.main) { _, _ in f() }
    }

    // MARK: Helpers

    private static func addr(_ sel: AudioObjectPropertySelector,
                             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                             _ el: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: el)
    }

    private static func get<T>(_ obj: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = addr
        var v = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    private static func name(_ id: AudioObjectID) -> String? {
        var a = addr(kAudioObjectPropertyName)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var name: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}

/// Reports as soon as any app starts or stops producing sound, instead of polling.
final class AudioActivityWatcher {
    var onChange: (() -> Void)?

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var watched: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]

    func start() {
        if #available(macOS 14.2, *) {
            var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                               mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(system, &a, .main) { [weak self] _, _ in
                self?.refreshProcesses()
                self?.onChange?()
            }
            refreshProcesses()
        }
    }

    /// Bundle IDs of the apps producing sound right now (e.g. com.google.Chrome.helper).
    func runningOutputBundleIDs() -> [String] {
        guard #available(macOS 14.2, *) else { return [] }
        var result: [String] = []
        for id in watched.keys {
            var r = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput,
                                               mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &r, 0, nil, &size, &running) == noErr, running == 1 else { continue }
            var b = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                               mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            if AudioObjectGetPropertyData(id, &b, 0, nil, &size, &name) == noErr, let n = name?.takeRetainedValue() {
                result.append(n as String)
            }
        }
        return result
    }

    @available(macOS 14.2, *)
    private func refreshProcesses() {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                           mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return }

        let current = Set(ids)
        var running = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        for (id, block) in watched where !current.contains(id) {
            AudioObjectRemovePropertyListenerBlock(id, &running, .main, block)
            watched[id] = nil
        }
        for id in current where watched[id] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange?() }
            if AudioObjectAddPropertyListenerBlock(id, &running, .main, block) == noErr {
                watched[id] = block
            }
        }
    }
}
