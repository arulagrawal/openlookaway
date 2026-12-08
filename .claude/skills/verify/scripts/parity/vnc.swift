import CommonCrypto
import Foundation
import ImageIO
import UniformTypeIdentifiers

// vnc <url> size | shot <out.png> [x y w h] | click <x> <y> | move <x0> <y0> <x1> <y1> <seconds> | key <name|combo> | type <text>
// A minimal RFB 3.8 client for Tart's VM screen. Coordinates are framebuffer pixels.
let args = CommandLine.arguments
alarm(30)  // fail rather than hang if the server never answers
func die(_ message: String) -> Never { FileHandle.standardError.write("vnc: \(message)\n".data(using: .utf8)!); exit(1) }
guard args.count >= 3, let url = URL(string: args[1]), let port = url.port else {
    FileHandle.standardError.write("usage: vnc vnc://:password@host:port <size|shot|click|move|key|type> ...\n".data(using: .utf8)!)
    exit(2)
}

let fd = socket(AF_INET, SOCK_STREAM, 0)
var addr = sockaddr_in()
addr.sin_family = sa_family_t(AF_INET)
addr.sin_port = in_port_t(UInt16(port).bigEndian)
inet_pton(AF_INET, url.host ?? "127.0.0.1", &addr.sin_addr)
let connected = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
}
guard connected == 0 else { die("connect to \(url.host ?? ""):\(port) failed") }

func read(_ n: Int) -> [UInt8] {
    var buf = [UInt8](repeating: 0, count: n)
    var got = 0
    while got < n {
        let r = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + got, n - got) }
        guard r > 0 else { die("connection closed") }
        got += r
    }
    return buf
}
func send(_ bytes: [UInt8]) { _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress!, bytes.count) } }
func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
func u32(_ b: [UInt8], _ i: Int) -> Int { u16(b, i) << 16 | u16(b, i + 2) }
func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }
func be32(_ v: Int) -> [UInt8] { be16(v >> 16) + be16(v & 0xffff) }

_ = read(12)
send(Array("RFB 003.008\n".utf8))
let types = read(Int(read(1)[0]))
if types.contains(2) {
    send([2])
    let challenge = read(16)
    let key = (Array((url.password ?? "").utf8.prefix(8)) + [UInt8](repeating: 0, count: 8)).prefix(8).map { b in
        (0..<8).reduce(UInt8(0)) { $0 | ((b >> $1) & 1) << (7 - $1) }
    }
    var response = [UInt8](repeating: 0, count: 16)
    var moved = 0
    CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode),
            key, 8, nil, challenge, 16, &response, 16, &moved)
    send(response)
} else if types.contains(1) {
    send([1])
} else {
    die("no supported security type in \(types)")
}
guard u32(read(4), 0) == 0 else { die("VNC authentication failed") }
send([1])
let initMsg = read(24)
let width = u16(initMsg, 0), height = u16(initMsg, 2)
_ = read(u32(initMsg, 20))
send([0, 0, 0, 0, 32, 24, 0, 1] + be16(255) + be16(255) + be16(255) + [16, 8, 0, 0, 0, 0])
send([2, 0] + be16(3) + be32(0) + be32(-223 & 0xffffffff) + be32(-308 & 0xffffffff))

func pointer(_ x: Double, _ y: Double, _ buttons: UInt8) {
    send([5, buttons] + be16(Int(x.rounded())) + be16(Int(y.rounded())))
}
func number(_ i: Int) -> Double { Double(args[i])! }

// Reads one framebuffer update for the region into RGBA pixels. Only the first request on a connection is answered
// at once; Apple's server holds later ones until the screen changes.
func update(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> [UInt8] {
    send([3, 0] + be16(x) + be16(y) + be16(w) + be16(h))
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    var filled = 0
    while filled < w * h {
        let type = read(1)[0]
        switch type {
        case 0:
            for _ in 0..<u16(read(3), 1) {
                let r = read(12)
                let (rx, ry, rw, rh, enc) = (u16(r, 0), u16(r, 2), u16(r, 4), u16(r, 6), u32(r, 8))
                if enc == -308 & 0xffffffff { _ = read(3 + 16 * Int(read(1)[0])) }
                if enc == -308 & 0xffffffff || enc == -223 & 0xffffffff {
                    guard (rw, rh) == (width, height) else { die("screen resized to \(rw)x\(rh) during the shot") }
                    continue
                }
                guard enc == 0 else { die("unexpected encoding \(enc)") }
                let data = read(rw * rh * 4)
                for row in 0..<rh where ry + row >= y && ry + row < y + h {
                    for col in 0..<rw where rx + col >= x && rx + col < x + w {
                        let src = (row * rw + col) * 4, dst = ((ry + row - y) * w + (rx + col - x)) * 4
                        pixels[dst] = data[src + 2]; pixels[dst + 1] = data[src + 1]
                        pixels[dst + 2] = data[src]; pixels[dst + 3] = 255
                    }
                }
                filled += rw * rh
            }
        case 2: break
        case 3: _ = read(u32(read(7), 3))
        default: die("unexpected server message \(type)")
        }
    }
    return pixels
}

switch args[2] {
case "size":
    print("\(width) \(height)")
case "shot":
    // The server sends only on-screen pixels but echoes the requested size, so clamp the region first.
    let (x, y) = args.count >= 8 ? (min(Int(number(4)), width - 1), min(Int(number(5)), height - 1)) : (0, 0)
    let (w, h) = args.count >= 8 ? (min(Int(number(6)), width - x), min(Int(number(7)), height - y)) : (width, height)
    let pixels = update(x, y, w, h)
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[3]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { die("could not write \(args[3])") }
case "click":
    pointer(number(3), number(4), 0); usleep(150_000)
    pointer(number(3), number(4), 1); usleep(60_000)
    pointer(number(3), number(4), 0); usleep(100_000)
case "move":
    let steps = max(1, Int(number(7) * 120))
    for i in 0...steps {
        let t = Double(i) / Double(steps)
        pointer(number(3) + (number(5) - number(3)) * t, number(4) + (number(6) - number(4)) * t, 0)
        usleep(8_333)
    }
case "key":
    // A key or a combo such as cmd+shift+g: press each part in order, release in reverse.
    let named = ["escape": 0xff1b, "return": 0xff0d, "space": 0x20, "tab": 0xff09, "delete": 0xff08,
                 "left": 0xff51, "up": 0xff52, "right": 0xff53, "down": 0xff54,
                 "shift": 0xffe1, "cmd": 0xffe9]  // Apple's VNC server reads Alt_L as Command
    let syms = args[3].split(separator: "+").map { part in
        named[String(part)] ?? (part.count == 1 ? Int(part.unicodeScalars.first!.value) : nil) ?? { die("unknown key \(part)") }()
    }
    for sym in syms { send([4, 1, 0, 0] + be32(sym)); usleep(30_000) }
    for sym in syms.reversed() { send([4, 0, 0, 0] + be32(sym)); usleep(30_000) }
    usleep(100_000)
case "type":
    // The server maps each keysym to a key without adding Shift, so press it for capitals and shifted symbols.
    let shifted = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ~!@#$%^&*()_+{}|:\"<>?".unicodeScalars)
    for scalar in args[3].unicodeScalars {
        let sym = Int(scalar.value), shift = shifted.contains(scalar)
        if shift { send([4, 1, 0, 0] + be32(0xffe1)); usleep(20_000) }
        send([4, 1, 0, 0] + be32(sym)); usleep(20_000)
        send([4, 0, 0, 0] + be32(sym)); usleep(20_000)
        if shift { send([4, 0, 0, 0] + be32(0xffe1)); usleep(20_000) }
    }
    usleep(100_000)
default:
    die("unknown command \(args[2])")
}
close(fd)
