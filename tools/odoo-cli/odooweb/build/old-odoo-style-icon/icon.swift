import AppKit
let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(red: 0.62, green: 0.40, blue: 0.56, alpha: 1),
           ending: NSColor(red: 0.33, green: 0.20, blue: 0.30, alpha: 1))!.draw(in: path, angle: -60)
// ring "O"
let ring = NSBezierPath(ovalIn: NSRect(x: 300, y: 330, width: 424, height: 424))
ring.lineWidth = 92
NSColor.white.setStroke(); ring.stroke()
// status dots
let colors: [NSColor] = [.systemGreen, .systemGreen, NSColor(white: 1, alpha: 0.45)]
for (i, c) in colors.enumerated() {
  c.setFill()
  NSBezierPath(ovalIn: NSRect(x: 382 + Double(i) * 100, y: 190, width: 60, height: 60)).fill()
}
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
