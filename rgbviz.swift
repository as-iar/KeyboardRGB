// Audio-reactive spectrum bars on the URX Core75.
// Taps whatever the Mac is playing (Core Audio process tap, no virtual driver needed)
// and drives the keys through ColorHoster's OpenRGB SDK server on 127.0.0.1:6742.
import Accelerate
import CoreAudio
import Foundation

// ---- Tuning knobs ----
let floorDB: Float = -70        // band level drawn as an empty column
let ceilDB: Float = -8          // band level drawn as a full column
let tiltDB: Float = 2.0         // extra dB per band toward the treble (music is bass-heavy)
let decay: Float = 0.86         // per-frame fall-off of the bars (lower = snappier)
let background: Float = 0.06    // brightness of unlit keys
let fps = 60.0

// LED index at each (row, column) of the 6x16 key grid, -1 = no key (from ColorHoster's matrix map).
let grid: [[Int]] = [
    [0, 1, 2, 3, 4, -1, 5, 6, 7, 8, 9, 10, 11, 12, 13, -1],
    [14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, -1, 28],
    [29, -1, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43],
    [44, -1, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, -1, 57],
    [58, -1, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, -1, 70, 71],
    [72, 73, -1, 74, 75, -1, -1, -1, -1, -1, 76, 77, -1, 78, 79, 80],
]
let ledCount = 81
let rows = grid.count, cols = grid[0].count

// ---- Audio: global tap on all system output ----
let fftLog2n: vDSP_Length = 11
let fftN = 1 << Int(fftLog2n)
var ring = [Float](repeating: 0, count: fftN)
var ringPos = 0
let ringLock = NSLock() // lock in the audio callback, fine at this buffer rate

func check(_ status: OSStatus, _ what: String) {
    if status != noErr { print("\(what) failed (\(status))"); exit(1) }
}

let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
tapDesc.uuid = UUID()
tapDesc.isPrivate = true
tapDesc.muteBehavior = .unmuted
var tapID = AudioObjectID(kAudioObjectUnknown)
check(AudioHardwareCreateProcessTap(tapDesc, &tapID), "Creating audio tap")

let aggDesc: [String: Any] = [
    kAudioAggregateDeviceNameKey: "rgbviz tap",
    kAudioAggregateDeviceUIDKey: UUID().uuidString,
    kAudioAggregateDeviceIsPrivateKey: true,
    kAudioAggregateDeviceTapAutoStartKey: true,
    kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapDesc.uuid.uuidString]],
]
var aggID = AudioObjectID(kAudioObjectUnknown)
check(AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &aggID), "Creating tap device")

var sampleRate: Float64 = 48000
var rateSize = UInt32(MemoryLayout<Float64>.size)
var rateAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                          mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
AudioObjectGetPropertyData(aggID, &rateAddr, 0, nil, &rateSize, &sampleRate)

var procID: AudioDeviceIOProcID?
check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, nil) { _, input, _, _, _ in
    for buf in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
        guard let data = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
        let ch = Int(max(buf.mNumberChannels, 1))
        let frames = Int(buf.mDataByteSize) / (4 * ch)
        ringLock.lock()
        for f in 0..<frames {
            var s: Float = 0
            for c in 0..<ch { s += data[f * ch + c] }
            ring[ringPos] = s / Float(ch)
            ringPos = (ringPos + 1) % fftN
        }
        ringLock.unlock()
    }
}, "Creating audio callback")
check(AudioDeviceStart(aggID, procID), "Starting audio tap")

// ---- Spectrum: 16 log-spaced bands, one per keyboard column ----
let fftSetup = vDSP_create_fftsetup(fftLog2n, FFTRadix(kFFTRadix2))!
var window = [Float](repeating: 0, count: fftN)
vDSP_hann_window(&window, vDSP_Length(fftN), Int32(vDSP_HANN_NORM))
let binHz = Float(sampleRate) / Float(fftN)
let bandEdges: [Int] = (0...cols).map { i in
    Int(40 * pow(16000 / 40, Float(i) / Float(cols)) / binHz)
}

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
            frame.withUnsafeBytes {
                vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(fftN / 2))
            }
            vDSP_fft_zrip(fftSetup, &split, 1, fftLog2n, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(fftN / 2))
        }
    }
    let norm = Float(fftN * fftN)
    return (0..<cols).map { b in
        let lo = max(bandEdges[b], 1), hi = max(bandEdges[b + 1], lo + 1)
        let peak = mags[lo..<min(hi, fftN / 2)].max() ?? 0
        let db = 10 * log10(peak / norm + 1e-12) + tiltDB * Float(b)
        return min(max((db - floorDB) / (ceilDB - floorDB), 0), 1)
    }
}

// ---- OpenRGB SDK client (ColorHoster) ----
signal(SIGPIPE, SIG_IGN)
setvbuf(stdout, nil, _IOLBF, 0) // print lines immediately, even when logging to a file

func le<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
func packet(_ id: UInt32, _ body: [UInt8] = []) -> [UInt8] {
    Array("ORGB".utf8) + le(UInt32(0)) + le(id) + le(UInt32(body.count)) + body
}

var sock: Int32 = -1
func send(_ bytes: [UInt8]) -> Bool {
    bytes.withUnsafeBytes { Darwin.send(sock, $0.baseAddress, $0.count, 0) } == bytes.count
}
func connectSDK() -> Bool {
    sock = socket(AF_INET, SOCK_STREAM, 0)
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = UInt16(6742).bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let ok = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    } == 0
    if !ok { close(sock); return false }
    return send(packet(1100)) // switch the keyboard to per-key (direct) mode
}

// Hue across the columns: red (bass) to violet (treble).
func rgb(_ h: Float, _ v: Float) -> [UInt8] {
    let k = { (n: Float) -> UInt8 in
        let x = (n + h * 6).truncatingRemainder(dividingBy: 6)
        return UInt8(255 * v * (1 - max(0, min(x, 4 - x, 1))))
    }
    return [k(5), k(3), k(1), 0]
}

// ---- Render loop ----
var shown = [Float](repeating: 0, count: cols)
var silentFrames = 0
var connected = false
var frame = 0
let debug = CommandLine.arguments.contains("--debug") // prints band levels once a second, for tuning the knobs

let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now(), repeating: 1 / fps)
timer.setEventHandler {
    if !connected {
        connected = connectSDK()
        if !connected { return } // ColorHoster not up yet, retry next frame
        print("Connected to ColorHoster, visualizer running. Ctrl-C to stop.")
    }
    let levels = bandLevels()
    for c in 0..<cols { shown[c] = max(levels[c], shown[c] * decay) }

    if debug, frame % Int(fps) == 0 { print(levels.map { String(format: "%.2f", $0) }.joined(separator: " ")) }
    frame += 1
    silentFrames = levels.allSatisfy { $0 == 0 } ? silentFrames + 1 : 0
    if silentFrames == Int(fps) * 10 {
        print("No audio for 10 s. If music is playing, allow this app under System Settings > Privacy & Security > Screen & System Audio Recording.")
    }

    var colors = [UInt8](repeating: 0, count: ledCount * 4)
    for r in 0..<rows {
        let fromBottom = Float(rows - 1 - r)
        for c in 0..<cols where grid[r][c] >= 0 {
            let fill = min(max(shown[c] * Float(rows) - fromBottom, 0), 1)
            let px = rgb(Float(c) / Float(cols) * 0.8, background + (1 - background) * fill)
            colors.replaceSubrange(grid[r][c] * 4..<grid[r][c] * 4 + 4, with: px)
        }
    }
    let body = le(UInt16(ledCount)) + colors
    if !send(packet(1050, le(UInt32(body.count + 4)) + body)) {
        close(sock)
        connected = false
        print("Lost ColorHoster, reconnecting...")
    }
}
timer.resume()
print("Waiting for ColorHoster on 127.0.0.1:6742...")
dispatchMain()
