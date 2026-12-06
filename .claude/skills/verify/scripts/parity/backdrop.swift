import AppKit
// backdrop <image> <seconds> [x y w h]: full-screen click-through window below status-bar panels. With a rect
// (top-left screen points) the image is drawn there and the rest is filled with its corner colour.
let a = CommandLine.arguments
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let screen = NSScreen.main!
let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
w.level = .floating
w.ignoresMouseEvents = true
w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
let image = NSImage(contentsOfFile: a[1])!
let rep = image.representations.first as! NSBitmapImageRep
let fill = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh - 2) ?? .black
let root = NSView(frame: screen.frame)
root.wantsLayer = true
root.layer?.backgroundColor = fill.cgColor
let iv = NSImageView()
iv.image = image
iv.imageScaling = .scaleAxesIndependently
if a.count >= 7, let x = Double(a[3]), let y = Double(a[4]), let ww = Double(a[5]), let hh = Double(a[6]) {
    iv.frame = NSRect(x: x, y: screen.frame.height - y - hh, width: ww, height: hh)
} else {
    iv.frame = root.bounds
}
root.addSubview(iv)
w.contentView = root
w.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline: .now() + Double(a[2])!) { exit(0) }
app.run()
