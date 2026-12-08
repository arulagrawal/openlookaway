// Rebuilds the bundled chimes in app/Sounds from CC0 Freesound recordings: trims each to its
// first strike, fades the tail, matches its loudness to macOS's Glass, and writes AAC .m4a files.
// swift scripts/chimes.swift
import AVFoundation

struct Chime {
    let name: String, length: Double, fade: Double
    let title: String, page: String, preview: String
}

let chimes = [
    Chime(name: "Singing Bowl", length: 3.0, fade: 2.0, title: "1 gong Tibetan bowl by pazdalma",
          page: "https://freesound.org/people/pazdalma/sounds/718293/",
          preview: "https://cdn.freesound.org/previews/718/718293_15570215-hq.mp3"),
    Chime(name: "Wind Chimes", length: 2.4, fade: 1.2, title: "Wind Chime (G-003) by GnoteSoundz",
          page: "https://freesound.org/people/GnoteSoundz/sounds/169855/",
          preview: "https://cdn.freesound.org/previews/169/169855_3126007-hq.mp3"),
    Chime(name: "Songbird", length: 1.1, fade: 0.3, title: "Bird Sound #1 by danlucaz",
          page: "https://freesound.org/people/danlucaz/sounds/517736/",
          preview: "https://cdn.freesound.org/previews/517/517736_9996727-hq.mp3"),
    Chime(name: "Kalimba", length: 2.2, fade: 1.2, title: "Kalimba (C-note) by foochie_foochie",
          page: "https://freesound.org/people/foochie_foochie/sounds/331047/",
          preview: "https://cdn.freesound.org/previews/331/331047_2603667-hq.mp3"),
    Chime(name: "Music Box", length: 1.8, fade: 0.8, title: "Hand Crank Music Box [G5 Note] by moodyfingers",
          page: "https://freesound.org/people/moodyfingers/sounds/732943/",
          preview: "https://cdn.freesound.org/previews/732/732943_15504031-hq.mp3"),
    Chime(name: "Droplet", length: 0.45, fade: 0.15, title: "Single Water Drop by paespedro",
          page: "https://freesound.org/people/paespedro/sounds/174718/",
          preview: "https://cdn.freesound.org/previews/174/174718_1850811-hq.mp3"),
    Chime(name: "Two-Tone", length: 1.0, fade: 0.4, title: "Computer Chimes - Notification by marlonnnnnn",
          page: "https://freesound.org/people/marlonnnnnn/sounds/351879/",
          preview: "https://cdn.freesound.org/previews/351/351879_195590-hq.mp3"),
]

func read(_ url: URL) -> AVAudioPCMBuffer {
    let file = try! AVAudioFile(forReading: url)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try! file.read(into: buffer)
    return buffer
}

func channels(_ b: AVAudioPCMBuffer) -> [UnsafeMutablePointer<Float>] {
    (0..<Int(b.format.channelCount)).map { b.floatChannelData![$0] }
}

/// RMS per window of `seconds`, mixed to mono.
func envelope(_ b: AVAudioPCMBuffer, seconds: Double, from start: Int = 0, to end: Int? = nil) -> [Float] {
    let size = Int(b.format.sampleRate * seconds), chans = channels(b), end = end ?? Int(b.frameLength)
    return stride(from: start, to: end - size, by: size).map { s in
        var sum: Float = 0
        for c in chans { for i in s..<s + size { sum += c[i] * c[i] } }
        return (sum / Float(size * chans.count)).squareRoot()
    }
}

/// The loudest 100 ms, so a long tail doesn't make a chime seem quieter than its strike.
func loudness(_ b: AVAudioPCMBuffer, from start: Int = 0, to end: Int? = nil) -> Float {
    envelope(b, seconds: 0.1, from: start, to: end).max()!
}

let reference = loudness(read(URL(fileURLWithPath: "/System/Library/Sounds/Glass.aiff")))
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let out = root.appendingPathComponent("app/Sounds")
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

for chime in chimes {
    let download = FileManager.default.temporaryDirectory.appendingPathComponent(URL(string: chime.preview)!.lastPathComponent)
    try! Data(contentsOf: URL(string: chime.preview)!).write(to: download)
    let src = read(download)
    let rate = src.format.sampleRate

    let env = envelope(src, seconds: 0.005)
    let onset = env.firstIndex { $0 > env.max()! * 0.1 }!
    let start = max(0, Int((Double(onset) * 0.005 - 0.015) * rate))
    let count = min(Int(chime.length * rate), Int(src.frameLength) - start)
    let fadeIn = start > 0 ? Int(0.005 * rate) : 0, fadeOut = Int(chime.fade * rate)

    let peak = channels(src).map { c in (start..<start + count).map { abs(c[$0]) }.max()! }.max()!
    let gain = min(reference / loudness(src, from: start, to: start + count), 0.89 / peak)

    let dst = AVAudioPCMBuffer(pcmFormat: src.format, frameCapacity: AVAudioFrameCount(count))!
    dst.frameLength = AVAudioFrameCount(count)
    for (s, d) in zip(channels(src), channels(dst)) {
        for i in 0..<count {
            var g = gain
            if i < fadeIn { g *= Float(i) / Float(fadeIn) }
            if i > count - fadeOut { g *= Float(0.5 + 0.5 * cos(Double.pi * Double(i - (count - fadeOut)) / Double(fadeOut))) }
            d[i] = s[start + i] * g
        }
    }

    let url = out.appendingPathComponent("\(chime.name).m4a")
    try? FileManager.default.removeItem(at: url)
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                                   AVNumberOfChannelsKey: src.format.channelCount, AVEncoderBitRateKey: 256_000]
    try! AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false).write(from: dst)
    print(String(format: "%@: %.2fs from %.2fs, gain %+.1f dB", chime.name, Double(count) / rate, Double(start) / rate, 20 * log10(gain)))
}

let credits = chimes.map { "  \($0.name): \($0.title) — \($0.page)" }.joined(separator: "\n")
try! """
OpenLookAway chimes — sound credits

Each chime is a real recording from Freesound, released under CC0 (public domain) and verified on its page.
Trimmed, faded and loudness-matched by scripts/chimes.swift.

\(credits)

""".write(to: out.appendingPathComponent("CREDITS.txt"), atomically: true, encoding: .utf8)
