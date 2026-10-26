// Keyboard RGB: menu bar app that lights the URX Core75 to music and key presses.
// Audio comes from a Core Audio process tap on everything the Mac plays (no virtual driver).
// Colours go to the keyboard through ColorHoster's OpenRGB SDK server on 127.0.0.1:6742,
// which this app starts and stops itself.
import Accelerate
import AppKit
import CoreAudio
import ServiceManagement
import WebKit

// MARK: - Core75 layout

// [x, width] of each key in key units, per row, in LED order (matches ColorHoster's matrix map).
let rowSpecs: [[(Double, Double)]] = [
    [(0, 1), (1.25, 1), (2.25, 1), (3.25, 1), (4.25, 1), (5.5, 1), (6.5, 1), (7.5, 1), (8.5, 1), (9.75, 1), (10.75, 1), (11.75, 1), (12.75, 1), (15, 1)],
    (0..<13).map { (Double($0), 1.0) } + [(13, 2), (15, 1)],
    [(0, 1.5)] + (0..<12).map { (1.5 + Double($0), 1.0) } + [(13.5, 1.5), (15, 1)],
    [(0, 1.75)] + (0..<11).map { (1.75 + Double($0), 1.0) } + [(12.75, 2.25), (15, 1)],
    [(0, 2.25)] + (0..<10).map { (2.25 + Double($0), 1.0) } + [(12.25, 1.75), (14, 1), (15, 1)],
    [(0, 1.25), (1.25, 1.25), (2.5, 1.25), (3.75, 6.25), (10, 1), (11, 1), (13, 1), (14, 1), (15, 1)],
]
struct Key { let row: Int; let x, w: Double; var cx: Double { x + w / 2 }; var cy: Double { Double(row) + 0.5 } }
let keys: [Key] = rowSpecs.enumerated().flatMap { r, row in row.map { Key(row: r, x: $0.0, w: $0.1) } }

// macOS virtual key codes in the same order as `keys`.
let macKeyCodes: [Int] = [
    53, 122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 117,
    50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24, 51, 115,
    48, 12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42, 116,
    57, 0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39, 36, 121,
    56, 6, 7, 8, 9, 11, 45, 46, 43, 47, 44, 60, 126, 119,
    59, 58, 55, 49, 54, 63, 123, 125, 124,
]
let keyIndexForCode = Dictionary(uniqueKeysWithValues: macKeyCodes.enumerated().map { ($1, $0) })
// F-row keys usually send media events instead of key codes: NX_KEYTYPE -> LED index.
let mediaKeyIndex: [Int: Int] = [3: 1, 2: 2, 20: 7, 18: 7, 16: 8, 19: 9, 17: 9, 7: 10, 1: 11, 0: 12]

// MARK: - Settings

enum MusicStyle: String, CaseIterable { case spectrum, mirror, pulse, ripple, none
    var title: String { ["Spectrum", "Mirror", "Beat pulse", "Bass ripple", "No music effect"][Self.allCases.firstIndex(of: self)!] } }
enum KeyStyle: String, CaseIterable { case row, cross, star, wave, fountain, sparkle, afterglow, heat, splash, none
    var title: String { ["Row sweep", "Cross runner", "Starburst", "Shockwave", "Fountain", "Sparkle", "Afterglow", "Heat trail", "Splash", "No key effect"][Self.allCases.firstIndex(of: self)!] } }

let palettes: [(id: String, name: String, stops: [String])] = [
    ("rainbow", "Rainbow", ["#ff3b3b", "#ffb21f", "#e8ff2a", "#2bff88", "#20d8ff", "#4a5bff", "#c03bff"]),
    ("ocean", "Ocean", ["#00e5ff", "#008cff", "#2a3bff", "#00e5ff"]),
    ("sunset", "Sunset", ["#ff7a18", "#ff3d6e", "#c13bff", "#ff7a18"]),
    ("aurora", "Aurora", ["#1dff9b", "#16d6ff", "#8a5cff", "#1dff9b"]),
    ("ember", "Ember", ["#ff1e00", "#ff6a00", "#ffc400", "#ff1e00"]),
    ("ice", "Ice", ["#ffffff", "#9ae6ff", "#3fb5ff", "#ffffff"]),
]

let defaults = UserDefaults.standard
struct Settings {
    var music = MusicStyle(rawValue: defaults.string(forKey: "music") ?? "") ?? .spectrum
    var keys = KeyStyle(rawValue: defaults.string(forKey: "keys") ?? "") ?? .wave
    var palette = defaults.string(forKey: "palette") ?? "rainbow"   // a palette id, or "custom"
    var custom = defaults.string(forKey: "custom") ?? "#ff4fd8"
    var keyColour = defaults.string(forKey: "keyColour") ?? "multi"  // "multi" or a hex colour
    var brightness = defaults.object(forKey: "brightness") as? Double ?? 100
    var glow = defaults.object(forKey: "glow") as? Double ?? 6
    var speed = defaults.object(forKey: "speed") as? Double ?? 100
    func save() {
        for (k, v) in ["music": music.rawValue, "keys": keys.rawValue, "palette": palette, "custom": custom, "keyColour": keyColour] { defaults.set(v, forKey: k) }
        for (k, v) in ["brightness": brightness, "glow": glow, "speed": speed] { defaults.set(v, forKey: k) }
    }
}
var settings = Settings()

typealias RGB = (Double, Double, Double)
func rgb(_ hex: String) -> RGB {
    let v = Int(hex.dropFirst(), radix: 16) ?? 0xffffff
    return (Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255)
}
/// Key-press light is added on top of the music, so a near-black colour would show nothing at all.
func visible(_ hex: String) -> Bool { let c = rgb(hex); return max(c.0, c.1, c.2) > 0.15 }
func colour(at t: Double) -> RGB {
    let stops = settings.palette == "custom" ? [settings.custom, settings.custom]
        : (palettes.first { $0.id == settings.palette } ?? palettes[0]).stops
    let n = Double(stops.count - 1), p = (t.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * n
    let i = min(Int(p), stops.count - 2), f = p - Double(i)
    let a = rgb(stops[i]), b = rgb(stops[i + 1])
    return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
}

// MARK: - Audio: tap on all system output

let fftLog2n: vDSP_Length = 11
let fftN = 1 << Int(fftLog2n)
var ring = [Float](repeating: 0, count: fftN)
var ringPos = 0
let ringLock = NSLock() // lock in the audio callback, fine at this buffer rate
var tapID = AudioObjectID(kAudioObjectUnknown), aggID = AudioObjectID(kAudioObjectUnknown)
var procID: AudioDeviceIOProcID?
var sampleRate: Float64 = 48000

func startAudio() -> Bool {
    let tap = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
    tap.uuid = UUID(); tap.isPrivate = true; tap.muteBehavior = .unmuted
    guard AudioHardwareCreateProcessTap(tap, &tapID) == noErr else { return false }
    let agg: [String: Any] = [
        kAudioAggregateDeviceNameKey: "Keyboard RGB tap", kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tap.uuid.uuidString]],
    ]
    guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr else { stopAudio(); return false }
    var size = UInt32(MemoryLayout<Float64>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectGetPropertyData(aggID, &addr, 0, nil, &size, &sampleRate)
    AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, nil) { _, input, _, _, _ in
        for buf in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            guard let data = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let ch = Int(max(buf.mNumberChannels, 1)), frames = Int(buf.mDataByteSize) / (4 * ch)
            ringLock.lock()
            for f in 0..<frames {
                var s: Float = 0
                for c in 0..<ch { s += data[f * ch + c] }
                ring[ringPos] = s / Float(ch); ringPos = (ringPos + 1) % fftN
            }
            ringLock.unlock()
        }
    }
    return AudioDeviceStart(aggID, procID) == noErr
}
func stopAudio() {
    if let p = procID { AudioDeviceStop(aggID, p); AudioDeviceDestroyIOProcID(aggID, p); procID = nil }
    if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID); aggID = kAudioObjectUnknown }
    if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID); tapID = kAudioObjectUnknown }
}

// 16 log-spaced bands (40 Hz to 16 kHz), one per keyboard column, each 0...1.
let floorDB: Float = -70, ceilDB: Float = -8, tiltDB: Float = 2.0 // tuning knobs
let fftSetup = vDSP_create_fftsetup(fftLog2n, FFTRadix(kFFTRadix2))!
let window: [Float] = { var w = [Float](repeating: 0, count: fftN); vDSP_hann_window(&w, vDSP_Length(fftN), Int32(vDSP_HANN_NORM)); return w }()
func bandLevels() -> [Float] {
    var frame = [Float](repeating: 0, count: fftN)
    ringLock.lock()
    for i in 0..<fftN { frame[i] = ring[(ringPos + i) % fftN] }
    ringLock.unlock()
    vDSP_vmul(frame, 1, window, 1, &frame, 1, vDSP_Length(fftN))
    var re = [Float](repeating: 0, count: fftN / 2), im = re, mags = re
    re.withUnsafeMutableBufferPointer { rp in
        im.withUnsafeMutableBufferPointer { ip in
            var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
            frame.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(fftN / 2)) }
            vDSP_fft_zrip(fftSetup, &split, 1, fftLog2n, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(fftN / 2))
        }
    }
    let binHz = Float(sampleRate) / Float(fftN), norm = Float(fftN * fftN)
    return (0..<16).map { b in
        let lo = max(Int(40 * pow(400, Float(b) / 16) / binHz), 1)
        let hi = min(max(Int(40 * pow(400, Float(b + 1) / 16) / binHz), lo + 1), fftN / 2)
        let db = 10 * log10((mags[lo..<hi].max() ?? 0) / norm + 1e-12) + tiltDB * Float(b)
        return min(max((db - floorDB) / (ceilDB - floorDB), 0), 1)
    }
}

// MARK: - Key presses (listen-only: we only learn which key went down, nothing is stored)

struct Press { let key: Int; let t: Double; let hue: Double }
var presses: [Press] = []
var keyTap: CFMachPort?
var keyEvents = 0 // key presses seen since launch; written to defaults as "keyEvents" for troubleshooting
let now = { CACurrentMediaTime() }

func startKeyTap() -> Bool {
    if keyTap != nil { return true }
    guard CGPreflightListenEventAccess() else { defaults.set("no permission", forKey: "keyTapState"); return false }
    let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue) | (1 << 14) // 14 = system-defined (media keys)
    keyTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, _ in
        var index: Int?
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let t = keyTap { CGEvent.tapEnable(tap: t, enable: true) }
        case .keyDown where event.getIntegerValueField(.keyboardEventAutorepeat) == 0, .flagsChanged:
            index = keyIndexForCode[Int(event.getIntegerValueField(.keyboardEventKeycode))] // modifiers flash on release too
        default:
            if let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8, (e.data1 & 0xff00) == 0x0a00 { // media key down
                index = mediaKeyIndex[(e.data1 & 0xffff0000) >> 16]
            }
        }
        if let i = index { DispatchQueue.main.async { presses.append(Press(key: i, t: now(), hue: keys[i].cx / 16)); keyEvents += 1 } }
        return Unmanaged.passUnretained(event)
    }, userInfo: nil)
    defaults.set(keyTap == nil ? "tap failed" : "active", forKey: "keyTapState") // shown by `defaults read in.aswin.keyboardrgb`
    guard let tap = keyTap else { return false }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    return true
}
func stopKeyTap() {
    if let t = keyTap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t); keyTap = nil }
}

// MARK: - Effects

func gauss(_ d: Double, _ w: Double) -> Double { exp(-(d * d) / (2 * w * w)) }
func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }

var bands = [Double](repeating: 0, count: 16), kick = 0.0, bassAvg = 0.0, lastBeat = 0.0
var bassWaves: [Double] = []

/// Brightness 0...1 and palette position for a key from the music style.
func musicLight(_ k: Key, _ t: Double, _ speed: Double) -> (Double, Double) {
    let bar = { (b: Int) in clamp(bands[min(b, 15)] * 6 - Double(5 - k.row)) }
    switch settings.music {
    case .spectrum: return (bar(Int(k.cx)), k.cx / 16)
    case .mirror: return (bar(Int(abs(k.cx - 8) / 8 * 16)), abs(k.cx - 8) / 8)
    case .pulse: return (0.15 + 0.85 * kick, t * 0.05 + k.cx / 16 * 0.3)
    case .ripple:
        let d = hypot(k.cx - 8, (k.cy - 3) * 1.4)
        let v = bassWaves.map { w -> Double in let r = (t - w) * 11 * speed; return gauss(d - r, 0.8) * max(0, 1 - r / 13) }.max() ?? 0
        return (v, t * 0.07 + d / 12)
    case .none: return (0, 0)
    }
}

/// Repeatable pseudo-random 0..<1 for a (key, press) pair.
func noise(_ k: Key, _ seed: Double) -> Double { let v = sin(k.cx * 12.9898 + k.cy * 78.233 + seed * 37.719) * 43758.5453; return v - v.rounded(.down) }

/// Brightness 0...1 a press adds to key k, `age` seconds after it.
func keyLight(_ k: Key, _ p: Key, _ age: Double, _ speed: Double, _ seed: Double) -> Double {
    switch settings.keys {
    case .row:
        guard k.row == p.row else { return 0 }
        let d = abs(k.cx - p.cx), front = age * 22 * speed
        return d <= front ? max(0, 1 - age * 1.6) * (0.4 + 0.6 * gauss(d - front, 1.2)) : 0
    case .cross:
        let front = age * 16 * speed, fade = max(0, 1 - front / 14)
        var v = 0.0
        if k.row == p.row { v = max(v, gauss(abs(k.cx - p.cx) - front, 0.7)) }
        if abs(k.cx - p.cx) < max(k.w, 1) * 0.55 { v = max(v, gauss(abs(k.cy - p.cy) * 1.5 - front, 0.7)) }
        return v * fade + (k.row == p.row && k.x == p.x ? max(0, 1 - age * 2) : 0)
    case .wave:
        let r = age * 12 * speed
        return gauss(hypot(k.cx - p.cx, (k.cy - p.cy) * 1.2) - r, 0.75) * max(0, 1 - r / 11)
    case .star: // eight points flying out: row, column and both diagonals
        let front = age * 13 * speed, fade = max(0, 1 - front / 12)
        var v = 0.0
        for a in stride(from: 0.0, to: 2 * Double.pi, by: Double.pi / 4) {
            v = max(v, gauss(hypot(k.cx - (p.cx + cos(a) * front), (k.cy - (p.cy + sin(a) * front * 0.7)) * 1.3), 0.55))
        }
        return v * fade + (k.row == p.row && k.x == p.x ? max(0, 1 - age * 2) : 0)
    case .fountain: // shoots up the key's column, then the column fades
        guard abs(k.cx - p.cx) < (k.w + 1) / 2 * 0.9, k.row <= p.row else { return 0 }
        let up = Double(p.row - k.row), front = age * 14 * speed
        return (gauss(up - front, 0.6) + 0.35 * (up <= front ? 1 : 0)) * max(0, 1 - age * 1.4 * speed)
    case .sparkle: // nearby keys twinkle at random moments
        let d = hypot(k.cx - p.cx, (k.cy - p.cy) * 1.2), n = noise(k, seed)
        guard d < 3.2, n < 0.55 || d < 0.6 else { return 0 }
        return gauss(age * speed - (d < 0.6 ? 0 : n * 1.1), 0.07) * (1 - d / 4)
    case .afterglow: // just the key, fading slowly
        guard k.row == p.row && k.x == p.x else { return 0 }
        let f = max(0, 1 - age * 0.45 * speed); return f * f
    case .heat: // typing warms an area; busy spots stay lit longer
        return 0.3 * gauss(hypot(k.cx - p.cx, k.cy - p.cy), 0.85) * exp(-age * 0.55 * speed)
    case .splash:
        return max(0, 1 - age * 0.9 * speed) * gauss(hypot(k.cx - p.cx, k.cy - p.cy), 0.9 + age * 1.5)
    case .none: return 0
    }
}

func renderFrame(_ t: Double) -> [UInt8] {
    let levels = bandLevels().map(Double.init)
    for b in 0..<16 { bands[b] = max(levels[b], bands[b] * 0.86) }
    // Beat = bass jumping well above its running average.
    let bass = (levels[0] + levels[1] + levels[2]) / 3
    if bass > bassAvg * 1.25 + 0.08, t - lastBeat > 0.28 { lastBeat = t; kick = 1; bassWaves.append(t) }
    bassAvg = bassAvg * 0.95 + bass * 0.05
    kick *= 0.88
    bassWaves.removeAll { t - $0 > 2.5 }
    presses.removeAll { t - $0.t > 6 }

    let speed = settings.speed / 100, glow = settings.glow / 100, bright = settings.brightness / 100
    let single = settings.keyColour == "multi" ? nil : rgb(settings.keyColour)
    var out = [UInt8](repeating: 0, count: keys.count * 4)
    for (i, k) in keys.enumerated() {
        let (v, hue) = musicLight(k, t, speed)
        let c = colour(at: hue), m = glow + (1 - glow) * v
        var px = (c.0 * m, c.1 * m, c.2 * m)
        for p in presses {
            let v = keyLight(k, keys[p.key], t - p.t, speed, p.t)
            guard v > 0.01 else { continue }
            let kc = single ?? colour(at: p.hue)
            px = (px.0 + kc.0 * v, px.1 + kc.1 * v, px.2 + kc.2 * v)
        }
        out[i * 4] = UInt8(255 * clamp(px.0) * bright)
        out[i * 4 + 1] = UInt8(255 * clamp(px.1) * bright)
        out[i * 4 + 2] = UInt8(255 * clamp(px.2) * bright)
    }
    return out
}

// MARK: - Keyboard bridge (ColorHoster) and SDK client

var bridge: Process?
var sock: Int32 = -1
func le<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
func packet(_ id: UInt32, _ body: [UInt8] = []) -> [UInt8] { Array("ORGB".utf8) + le(UInt32(0)) + le(id) + le(UInt32(body.count)) + body }
func send(_ b: [UInt8]) -> Bool { sock >= 0 && b.withUnsafeBytes { Darwin.send(sock, $0.baseAddress, $0.count, 0) } == b.count }

func connectSDK() -> Bool {
    sock = socket(AF_INET, SOCK_STREAM, 0)
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET); addr.sin_port = UInt16(6742).bigEndian; addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
    if !ok { close(sock); sock = -1; return false }
    return send(packet(1100)) // per-key (direct) mode
}
func disconnectSDK() { if sock >= 0 { close(sock); sock = -1 } }

func runQuiet(_ path: String, _ args: [String]) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    try? p.run(); p.waitUntilExit()
}
func startBridge() {
    // A leftover bridge (e.g. after a crash) keeps the keyboard busy, so clear it out first.
    runQuiet("/usr/bin/pkill", ["-INT", "-x", "ColorHoster"]); usleep(800_000)
    runQuiet("/usr/bin/pkill", ["-9", "-x", "ColorHoster"])
    let res = Bundle.main.resourceURL!
    let work = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("KeyboardRGB")
    try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    let p = Process()
    p.executableURL = res.appendingPathComponent("ColorHoster")
    p.arguments = ["--brightness", "--json", res.appendingPathComponent("URX_Core75_VIA.json").path, "--profiles", work.appendingPathComponent("profiles").path]
    p.currentDirectoryURL = work
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try? p.run()
    bridge = p
}
func stopBridge() {
    disconnectSDK()
    guard let p = bridge else { return }
    bridge = nil
    p.interrupt() // Ctrl-C lets it release the keyboard cleanly
    for _ in 0..<30 where p.isRunning { usleep(100_000) }
    if p.isRunning { kill(p.processIdentifier, SIGKILL) }
}

// MARK: - App

class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, WKScriptMessageHandler {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    var timer: Timer?
    var on = false
    var bridgeStarted = 0.0
    var keyAccessWanted = false
    var frames = 0

    func applicationDidFinishLaunching(_ n: Notification) {
        signal(SIGPIPE, SIG_IGN)
        menu.delegate = self
        item.menu = menu
        updateIcon()
        if defaults.bool(forKey: "on") { setOn(true) }
        if CommandLine.arguments.contains("--styles") { openStyles() }
    }
    // Opening the app again (Spotlight, Finder, Dock) while it's running shows the preview window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { openStyles(); return false }
    func applicationWillTerminate(_ n: Notification) { setOn(false, remember: false) }

    func updateIcon() {
        item.button?.image = NSImage(systemSymbolName: on ? "keyboard.fill" : "keyboard", accessibilityDescription: "Keyboard RGB")
        item.button?.image?.isTemplate = true
    }

    func setOn(_ value: Bool, remember: Bool = true) {
        if remember { defaults.set(value, forKey: "on") }
        guard value != on else { return }
        on = value
        updateIcon()
        if on {
            bridgeStarted = now()
            DispatchQueue.global().async { startBridge() }
            if !startAudio() { NSLog("Keyboard RGB: audio tap failed") }
            syncKeyTap()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in self.tick() }
        } else {
            timer?.invalidate(); timer = nil
            stopKeyTap(); stopAudio(); stopBridge()
            presses.removeAll()
        }
    }

    func syncKeyTap() {
        if on && settings.keys != .none {
            if !startKeyTap() && !keyAccessWanted { keyAccessWanted = true; CGRequestListenEventAccess() }
        } else { stopKeyTap() }
    }

    func tick() {
        let t = now()
        if sock < 0 {
            if bridge != nil, connectSDK() { return }
            // Bridge stuck on startup: restart it.
            if t - bridgeStarted > 8 { bridgeStarted = t; DispatchQueue.global().async { stopBridge(); startBridge() } }
            return
        }
        frames += 1
        if settings.keys != .none && keyTap == nil && frames % 120 == 0 { _ = startKeyTap() } // picks up a fresh permission grant
        if frames % 300 == 0, let tap = keyTap, !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) } // self-heal a tap macOS switched off
        if frames % 300 == 0 { defaults.set(keyEvents, forKey: "keyEvents"); defaults.set(keyTap == nil ? "none" : (CGEvent.tapIsEnabled(tap: keyTap!) ? "enabled" : "disabled"), forKey: "keyTapNow") }
        let colours = renderFrame(t)
        let body = le(UInt16(keys.count)) + colours
        if !send(packet(1050, le(UInt32(body.count + 4)) + body)) { disconnectSDK() }
    }

    // Menu is rebuilt each time it opens, so checkmarks always match the settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(menu, on ? "Turn lighting off" : "Turn lighting on", #selector(toggle))
        add(menu, "Open preview…", #selector(openStyles))
        menu.addItem(.separator())
        let music = submenu(menu, "Music style")
        for s in MusicStyle.allCases { add(music, s.title, #selector(pickMusic(_:)), s.rawValue, settings.music == s) }
        let keyMenu = submenu(menu, "Key-press style")
        for s in KeyStyle.allCases { add(keyMenu, s.title, #selector(pickKeys(_:)), s.rawValue, settings.keys == s) }
        let colours = submenu(menu, "Colours")
        for p in palettes { add(colours, p.name, #selector(pickPalette(_:)), p.id, settings.palette == p.id) }
        add(colours, "One colour…", #selector(pickCustom), nil, settings.palette == "custom")
        let keyCol = submenu(menu, "Key-press colour")
        add(keyCol, "Multicolour (from Colours)", #selector(pickKeyMulti), nil, settings.keyColour == "multi")
        add(keyCol, "One colour…", #selector(pickKeySingle), nil, settings.keyColour != "multi")
        let bright = submenu(menu, "Brightness")
        for v in [100.0, 75, 50, 25] { add(bright, "\(Int(v))%", #selector(pickBrightness(_:)), v, settings.brightness == v) }
        let glow = submenu(menu, "Background glow")
        for (n, v) in [("Off", 0.0), ("Low", 6), ("Medium", 15), ("High", 30)] { add(glow, n, #selector(pickGlow(_:)), v, settings.glow == v) }
        let speed = submenu(menu, "Effect speed")
        for (n, v) in [("Slow", 60.0), ("Normal", 100), ("Fast", 150)] { add(speed, n, #selector(pickSpeed(_:)), v, settings.speed == v) }
        menu.addItem(.separator())
        if on && settings.keys != .none && keyTap == nil {
            add(menu, "Key presses blocked: allow Input Monitoring…", #selector(openInputMonitoring))
        }
        add(menu, "Start at login", #selector(toggleLogin), nil, SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add(menu, "Quit Keyboard RGB", #selector(NSApplication.terminate(_:)), target: NSApp)
    }

    func submenu(_ parent: NSMenu, _ title: String) -> NSMenu {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), m = NSMenu()
        i.submenu = m; parent.addItem(i); return m
    }
    @discardableResult
    func add(_ m: NSMenu, _ title: String, _ action: Selector, _ value: Any? = nil, _ checked: Bool = false, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = target ?? self; i.representedObject = value; i.state = checked ? .on : .off
        m.addItem(i); return i
    }
    func changed(fromPage: Bool = false) { settings.save(); syncKeyTap(); if !fromPage { pushToPage() } }

    @objc func toggle() { setOn(!on) }
    @objc func pickMusic(_ i: NSMenuItem) { settings.music = MusicStyle(rawValue: i.representedObject as! String)!; changed() }
    @objc func pickKeys(_ i: NSMenuItem) { settings.keys = KeyStyle(rawValue: i.representedObject as! String)!; changed() }
    @objc func pickPalette(_ i: NSMenuItem) { settings.palette = i.representedObject as! String; changed() }
    @objc func pickBrightness(_ i: NSMenuItem) { settings.brightness = i.representedObject as! Double; changed() }
    @objc func pickGlow(_ i: NSMenuItem) { settings.glow = i.representedObject as! Double; changed() }
    @objc func pickSpeed(_ i: NSMenuItem) { settings.speed = i.representedObject as! Double; changed() }
    @objc func pickKeyMulti() { settings.keyColour = "multi"; changed() }

    // The colour panel edits one of two colours: the "One colour" palette or the key-press colour.
    var editingKeyColour = false
    @objc func pickCustom() { editingKeyColour = false; settings.palette = "custom"; changed(); showPanel(settings.custom) }
    @objc func pickKeySingle() {
        editingKeyColour = true
        if settings.keyColour == "multi" { settings.keyColour = "#ffffff"; changed() }
        showPanel(settings.keyColour)
    }
    func showPanel(_ hex: String) {
        let c = rgb(hex), panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        panel.setTarget(self); panel.setAction(#selector(colourChanged(_:)))
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
    }
    @objc func colourChanged(_ panel: NSColorPanel) {
        guard let c = panel.color.usingColorSpace(.sRGB) else { return }
        let hex = String(format: "#%02x%02x%02x", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
        if editingKeyColour { if visible(hex) { settings.keyColour = hex } } else { settings.custom = hex }
        changed()
    }

    @objc func openInputMonitoring() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }
    // MARK: Styles window: the preview page, with its picks applied to the keyboard live.
    var stylesWindow: NSWindow?
    @objc func openStyles() {
        if stylesWindow == nil {
            let cfg = WKWebViewConfiguration()
            cfg.preferences.inactiveSchedulingPolicy = .none // keep the previews animating when another app is in front
            cfg.userContentController.addUserScript(WKUserScript(source: "window.KEYBOARD_RGB = \(settingsJSON());", injectionTime: .atDocumentStart, forMainFrameOnly: true))
            cfg.userContentController.add(self, name: "settings")
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1120, height: 820), configuration: cfg)
            let page = Bundle.main.url(forResource: "styles", withExtension: "html")!
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
            let w = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Keyboard RGB"
            w.contentView = web
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            stylesWindow = w
        }
        // A menu bar app isn't frontmost, so pull the window to the front explicitly.
        NSApp.activate()
        stylesWindow?.makeKeyAndOrderFront(nil)
        stylesWindow?.orderFrontRegardless()
    }
    func settingsJSON() -> String {
        let s = settings
        let d: [String: Any] = ["music": s.music.rawValue, "keys": s.keys.rawValue, "palette": s.palette, "custom": s.custom,
                                "keyColour": s.keyColour, "bright": s.brightness, "base": s.glow, "speed": s.speed]
        return String(data: try! JSONSerialization.data(withJSONObject: d), encoding: .utf8)!
    }
    /// Mirror menu changes into the open styles window.
    func pushToPage() {
        (stylesWindow?.contentView as? WKWebView)?.evaluateJavaScript("window.applyFromApp && applyFromApp(\(settingsJSON()))")
    }
    // Closing drops the window, so the next open starts from the latest settings (menu changes included).
    func windowWillClose(_ n: Notification) {
        (stylesWindow?.contentView as? WKWebView)?.configuration.userContentController.removeScriptMessageHandler(forName: "settings")
        stylesWindow = nil
    }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any] else { return }
        if let v = d["music"] as? String, let m = MusicStyle(rawValue: v) { settings.music = m }
        if let v = d["keys"] as? String, let k = KeyStyle(rawValue: v) { settings.keys = k }
        if let v = d["palette"] as? String, v == "custom" || palettes.contains(where: { $0.id == v }) { settings.palette = v }
        if let v = d["custom"] as? String, v.hasPrefix("#") { settings.custom = v }
        if let v = d["keyColour"] as? String, v == "multi" || (v.hasPrefix("#") && visible(v)) { settings.keyColour = v }
        if let v = d["bright"] as? Double { settings.brightness = min(max(v, 10), 100) }
        if let v = d["base"] as? Double { settings.glow = min(max(v, 0), 50) }
        if let v = d["speed"] as? Double { settings.speed = min(max(v, 25), 300) }
        changed(fromPage: true)
    }
    @objc func toggleLogin() {
        let s = SMAppService.mainApp
        do { if s.status == .enabled { try s.unregister() } else { try s.register() } } catch { NSLog("Keyboard RGB: login item: \(error)") }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
