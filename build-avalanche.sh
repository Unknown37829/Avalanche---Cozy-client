#!/bin/bash
# Run once: installs Avalanche into your Applications folder and opens it. macOS 12 or later.
set -e
cd "$(dirname "$0")"
command -v swiftc >/dev/null || { echo "Run: xcode-select --install   then run this again."; exit 1; }
APP="$HOME/Applications/Avalanche.app"
if [ -n "$CI" ]; then APP="Avalanche.app"; fi   # building a download on GitHub
mkdir -p "$APP/Contents/MacOS"
TMP=$(mktemp -d)

cat > "$TMP/main.swift" <<'SWIFT'
import AppKit
import SwiftUI
import Carbon.HIToolbox

struct Surface { let key: String; let x, w, y: CGFloat; let depth: Int; let cap: CGFloat }
struct Flake { var x, y, r, phase: CGFloat }

var windows: [(id: Int, rect: CGRect)] = []   // front to back
var piles: [String: [CGFloat]] = [:]
var amount = 500
var buildRate: CGFloat = 2.5, ballSize: CGFloat = 28, gravity: CGFloat = 0.9, squish: CGFloat = 0
struct Ball { var x, y, r: CGFloat; var vx: CGFloat = 0, vy: CGFloat = 0, flat: CGFloat = 0 }
struct Leaf { var x, y: CGFloat; var vx: CGFloat = 0, vy: CGFloat = 0; let angle: CGFloat; let size: CGFloat; let art: Int; var grip: CGPoint? = nil }
struct Bit { var x, y, vx, vy, r: CGFloat; var life: Int; var color: CGColor? = nil }
var paused = false
var mode = 0          // 0 snow, 1 rain, 2 leaves, 3 sakura, 4 fireworks
var lights = false
var lightsBehind = true
var tree = true, sounds = true
var volume: Float = 0.25, rainVolume: Float = 0.2

// All sounds are made here in code, so there are no files to download.
func sound(_ seconds: Double, _ make: (Double) -> Double) -> NSSound {
    let rate = 22050, n = Int(seconds * Double(rate))
    var d = Data()
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + n * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8))
    put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
    d.append(contentsOf: Array("data".utf8)); put(UInt32(n * 2))
    for i in 0..<n { put(Int16(max(-1, min(1, make(Double(i) / Double(rate)))) * 32000)) }
    return NSSound(data: d)!
}
func noise() -> Double { Double.random(in: -1...1) }
var low = 0.0, grain = 0.0
let crunch = sound(0.28) { t in   // soft, grainy snow
    if Int.random(in: 0..<180) == 0 { grain = 1 }
    grain *= 0.992; low += (noise() - low) * 0.25
    return low * grain * (1 - t / 0.28) * 1.4
}
let rustle = sound(0.35) { t in   // dry, crisp leaves
    if Int.random(in: 0..<300) == 0 { grain = 1 }
    grain *= 0.985; let x = noise(); let high = x - low; low = x
    return high * grain * (1 - t / 0.35) * 0.5
}
let rainLoop = sound(4) { _ in
    if Int.random(in: 0..<900) == 0 { grain = 0.8 }
    grain *= 0.97; low += (noise() - low) * 0.18
    return low * 0.5 + noise() * grain * 0.25
}
func play(_ s: NSSound) { if sounds && !s.isPlaying { s.volume = volume; s.play() } }
func rainSound() {
    if mode == 1 && sounds && !paused {
        rainLoop.volume = rainVolume
        if !rainLoop.isPlaying { rainLoop.loops = true; rainLoop.play() }
    } else if rainLoop.isPlaying { rainLoop.stop() }
}
let fire = sound(5) { _ in
    if Int.random(in: 0..<2500) == 0 { grain = Double.random(in: 0.3...1) }
    grain *= 0.975; low += (noise() - low) * 0.02
    return low * 0.9 + noise() * grain * 0.5
}
func fireSound(_ on: Bool) {
    if on { fire.loops = true; fire.volume = volume; fire.play() } else { fire.stop() }
}
var plowArt: CGImage?   // your own snowplow.png, if you added one
func emoji(_ text: String) -> CGImage {
    let image = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { _ in
        (text as NSString).draw(at: NSPoint(x: 4, y: 0), withAttributes: [.font: NSFont.systemFont(ofSize: 54)])
        return true
    }
    return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
}
let leaves = [emoji("🍁"), emoji("🍂")]
let blossom = emoji("🌸")
let star = emoji("⭐️")
let petal: CGImage = {
    let c = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 32, y: 3))
    p.addCurve(to: CGPoint(x: 40, y: 60), control1: CGPoint(x: 62, y: 18), control2: CGPoint(x: 60, y: 54))
    p.addLine(to: CGPoint(x: 32, y: 52)); p.addLine(to: CGPoint(x: 24, y: 60))
    p.addCurve(to: CGPoint(x: 32, y: 3), control1: CGPoint(x: 4, y: 54), control2: CGPoint(x: 2, y: 18))
    c.addPath(p); c.clip()
    let colors = [CGColor(red: 0.95, green: 0.5, blue: 0.66, alpha: 1), CGColor(red: 1, green: 0.8, blue: 0.87, alpha: 1),
                  CGColor(red: 1, green: 0.94, blue: 0.96, alpha: 0.92)] as CFArray
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.5, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 32, y: 3), end: CGPoint(x: 32, y: 60), options: [])
    return c.makeImage()!
}()
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
let festive = [rgb(1,0.25,0.25), rgb(1,0.8,0.2), rgb(0.3,0.85,0.4), rgb(0.3,0.6,1), rgb(1,0.45,0.85)]
let autumn = [rgb(0.85,0.35,0.1), rgb(0.93,0.62,0.12), rgb(0.62,0.22,0.1)]
let step: CGFloat = 4

// One soft flake, drawn once and reused: far cheaper than a shadow on every flake.
let sprite: CGImage = {
    let c = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let colors = [CGColor(red: 1, green: 1, blue: 1, alpha: 1), CGColor(red: 0.96, green: 0.98, blue: 1, alpha: 0.95),
                  CGColor(red: 0.6, green: 0.72, blue: 0.9, alpha: 0)] as CFArray
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1])!
    c.drawRadialGradient(g, startCenter: CGPoint(x: 16, y: 16), startRadius: 0, endCenter: CGPoint(x: 16, y: 16), endRadius: 16, options: [])
    return c.makeImage()!
}()

func refreshWindows() {
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    windows = list.compactMap { info in
        guard info[kCGWindowLayer as String] as? Int == 0,
              info[kCGWindowAlpha as String] as? Double ?? 0 > 0.1,
              let id = info[kCGWindowNumber as String] as? Int,
              let b = info[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b as CFDictionary),
              r.width > 120, r.height > 60 else { return nil }
        return (id, CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height))
    }
}

// The Dock's width is not public, so it is estimated from its icons.
func dockRect(_ s: NSScreen) -> CGRect? {
    let h = s.visibleFrame.minY - s.frame.minY
    guard h > 20 else { return nil }   // hidden, on the side, or on another screen
    let d = UserDefaults(suiteName: "com.apple.dock")
    let pinned = d?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
    let ids = Set(pinned.compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String })
    let extra = NSWorkspace.shared.runningApplications.filter {
        $0.activationPolicy == .regular && !ids.contains($0.bundleIdentifier ?? "") && $0.bundleIdentifier != "com.apple.finder" }.count
    let others = d?.array(forKey: "persistent-others")?.count ?? 0
    let tile = CGFloat(d?.double(forKey: "tilesize") ?? 48)
    let count = CGFloat(pinned.count + extra + others + 2)
    let w = min(s.frame.width, count * (tile > 0 ? tile : 48) * 1.09 + 30)
    return CGRect(x: s.frame.midX - w / 2, y: s.frame.minY, width: w, height: h)
}

final class SnowView: NSView {
    let screen: NSScreen
    var flakes: [Flake] = []
    var surfaces: [Surface] = []
    var dock: CGRect?
    var balls: [Ball] = []
    var bits: [Bit] = []
    var held: Ball?
    var plow: CGFloat?      // 0...4: which pass, and how far along it
    var rockets: [Bit] = []
    var litter: [Leaf] = []
    var rakeX: CGFloat = 0
    var count = 0
    var last = CGPoint.zero

    init(_ s: NSScreen) { screen = s; super.init(frame: CGRect(origin: .zero, size: s.frame.size)) }
    required init?(coder: NSCoder) { fatalError() }

    func covered(_ p: CGPoint, _ depth: Int) -> Bool { windows.prefix(depth).contains { $0.rect.contains(p) } }

    func newFlake(anywhere: Bool) -> Flake {
        let f = screen.frame
        return Flake(x: .random(in: f.minX...f.maxX), y: anywhere ? .random(in: f.minY...f.maxY) : f.maxY,
                     r: .random(in: 1.2...2.8), phase: .random(in: 0...6.28))
    }

    func tick() {
        let f = screen.frame
        if count % 60 == 0 { dock = dockRect(screen) }
        count += 1
        if plow != nil { drive() }
        if mode == 4 { fireworks() }
        surfaces = []
        if let d = dock { surfaces.append(Surface(key: "dock\(f.minX)", x: d.minX, w: d.width, y: d.maxY, depth: 0, cap: screen.visibleFrame.maxY - d.maxY)) }
        for (i, win) in windows.enumerated() where win.rect.intersects(f) && win.rect.maxY < screen.visibleFrame.maxY - 8 {
            surfaces.append(Surface(key: "w\(win.id)", x: win.rect.minX, w: win.rect.width, y: win.rect.maxY, depth: i, cap: max(0, screen.visibleFrame.maxY - win.rect.maxY)))
        }
        surfaces.append(Surface(key: "floor\(f.minX)", x: f.minX, w: f.width, y: f.minY, depth: 0, cap: screen.visibleFrame.maxY - f.minY))

        let first = flakes.isEmpty
        let want = mode == 4 ? 0 : (mode >= 2 ? amount / 4 : amount)
        while flakes.count < want { flakes.append(newFlake(anywhere: first)) }
        if flakes.count > want { flakes.removeLast(flakes.count - want) }

        for i in flakes.indices {
            var p = flakes[i]
            let oldY = p.y
            p.y -= p.r * ([0.7, 6, 0.55, 0.45, 0] as [CGFloat])[mode]
            p.phase += 0.03
            p.x += sin(p.phase) * ([0.5, 0, 1.4, 1.2, 0] as [CGFloat])[mode]
            var landed = false
            for s in surfaces where plow == nil && mode == 0 && p.x >= s.x && p.x < s.x + s.w {
                let n = Int(s.w / step) + 1
                var pile = piles[s.key] ?? []
                if pile.count != n { pile = Array((pile + Array(repeating: 0, count: n)).prefix(n)) }
                let c = min(n - 1, Int((p.x - s.x) / step))
                let top = s.y + pile[c]
                if (oldY >= top || s.key.hasPrefix("floor")) && p.y <= top && !covered(CGPoint(x: p.x, y: s.y + 1), s.depth) {
                    for k in max(0, c - 3)...min(n - 1, c + 3) {
                        let edge = s.key.hasPrefix("floor") ? s.cap : CGFloat(min(k, n - 1 - k)) * 12 + 6   // rounded ends
                        pile[k] = min(min(s.cap, edge), pile[k] + p.r * 0.25 * buildRate * (1 - CGFloat(abs(k - c)) / 4))
                    }
                    piles[s.key] = pile
                    landed = true
                    break
                }
            }
            if (mode == 2 || mode == 3) && plow == nil && p.y <= support(p.x, oldY).y {
                if litter.count < 600 {
                    litter.append(Leaf(x: p.x, y: p.y, angle: .random(in: -3...3), size: mode == 2 ? p.r * 10 : p.r * 6,
                                       art: mode == 2 ? Int.random(in: 0...1) : 2))
                }
                landed = true
            }
            if mode == 1 && p.y < f.minY && i % 3 == 0 {
                bits.append(Bit(x: p.x, y: f.minY + 2, vx: .random(in: -2...2), vy: 3, r: 1.5, life: 6))
            }
            flakes[i] = landed || p.y < f.minY ? newFlake(anywhere: false) : p
        }
        physics()
        needsDisplay = true
    }

    // The pile under a point, if there is one.
    func pileAt(_ m: CGPoint) -> (s: Surface, c: Int)? {
        if mode != 0 || plow != nil { return nil }
        for s in surfaces where m.x >= s.x && m.x < s.x + s.w {
            guard let pile = piles[s.key], !pile.isEmpty else { continue }
            let c = min(pile.count - 1, Int((m.x - s.x) / step))
            if pile[c] > 3 && m.y >= s.y + max(0, pile[c] - 30) - 4 && m.y <= s.y + pile[c] + 8 && !covered(CGPoint(x: m.x, y: s.y + 1), s.depth) { return (s, c) }
        }
        return nil
    }
    // Takes (negative) or adds snow around one column.
    func change(_ s: Surface, _ c: Int, _ d: CGFloat) {
        guard var pile = piles[s.key], !pile.isEmpty else { return }
        for k in max(0, c - 4)...min(pile.count - 1, c + 4) { pile[k] = max(0, min(s.cap, pile[k] + d)) }
        piles[s.key] = pile
    }
    func ball(at m: CGPoint) -> Int? { balls.lastIndex { hypot($0.x - m.x, $0.y - m.y) < $0.r + 4 } }

    func burst(_ b: Ball) {
        for _ in 0..<Int(b.r * 1.5) {
            bits.append(Bit(x: b.x, y: b.y, vx: .random(in: -7...7) + b.vx * 0.15, vy: .random(in: -2...9),
                            r: .random(in: 2...max(3, b.r * 0.25)), life: .random(in: 15...45)))
        }
    }

    override func mouseDown(with e: NSEvent) {
        let m = NSEvent.mouseLocation
        last = m
        if leafAt(m) {
            for i in litter.indices where hypot(litter[i].x - m.x, litter[i].y - m.y) < 55 {
                litter[i].grip = CGPoint(x: (litter[i].x - m.x) * 0.6, y: (litter[i].y - m.y) * 0.6)
            }
            play(rustle)
            return
        }
        if let i = ball(at: m) { held = balls.remove(at: i) }
        else if let p = pileAt(m) { change(p.s, p.c, -8); held = Ball(x: m.x, y: m.y, r: min(10, ballSize)) }
        held?.vx = 0; held?.vy = 0
    }
    override func mouseUp(with e: NSEvent) {
        if let b = held { balls.append(b); if balls.count > 40 { balls.removeFirst() } }
        held = nil
        for i in litter.indices { litter[i].grip = nil }
    }

    func physics() {
        let m = NSEvent.mouseLocation, f = screen.frame
        if m != last && count % 6 == 0 && (held != nil || pileAt(m) != nil) { play(crunch) }
        moveLeaves(m)
        if var b = held {
            // Throw speed is a smoothed version of the pointer's speed.
            b.vx = b.vx * 0.5 + (m.x - last.x) * 0.5
            b.vy = b.vy * 0.5 + (m.y - last.y) * 0.5
            b.x = m.x; b.y = m.y
            if b.r < ballSize, m != last, let p = pileAt(m) { b.r = min(ballSize, b.r + 1); change(p.s, p.c, -3) }
            held = b
        }
        last = m
        let limit = 34 - squish * 24   // softer snow bursts at lower speed
        var i = 0
        while i < balls.count {
            var b = balls[i]
            let oldBottom = b.y - b.r * (1 - b.flat)
            b.vy -= gravity; b.x += b.vx; b.y += b.vy
            let h = b.r * (1 - b.flat)
            var smashed = false
            if b.x < f.minX + b.r || b.x > f.maxX - b.r {
                if abs(b.vx) > limit { smashed = true }
                b.x = min(max(b.x, f.minX + b.r), f.maxX - b.r); b.vx *= -0.3
            }
            var floor: CGFloat? = b.y - h < f.minY ? f.minY : nil
            var landedOn: Surface?
            for s in surfaces where b.x >= s.x && b.x < s.x + s.w {
                let pile = piles[s.key] ?? []
                let c = Int((b.x - s.x) / step)
                let top = s.y + (c < pile.count ? pile[c] * 0.6 : 0)
                if oldBottom >= top - 6 && b.y - h <= top && !covered(CGPoint(x: b.x, y: s.y + 1), s.depth) {
                    floor = top; landedOn = s; break
                }
            }
            for (j, o) in balls.enumerated() where j != i {
                let speed = hypot(b.vx - o.vx, b.vy - o.vy)
                if speed > limit && hypot(b.x - o.x, b.y - o.y) < b.r + o.r { smashed = true }
                let top = o.y + o.r * (1 - o.flat) * 0.85   // lets a snowman sit snugly
                if abs(b.x - o.x) < o.r * 0.8 && oldBottom >= o.y && b.y - h <= top { floor = max(floor ?? top, top) }
            }
            if let top = floor {
                let speed = -b.vy
                if speed > limit { smashed = true; if let s = landedOn { change(s, Int((b.x - s.x) / step), b.r * 0.5) } }
                else if speed > 5 {
                    b.flat = min(0.45, b.flat + speed * squish * 0.025)   // smush
                    b.vy = speed * 0.2
                } else { b.vy = 0 }
                b.vx *= 0.7
                b.y = top + b.r * (1 - b.flat)
            }
            if smashed { burst(b); balls.remove(at: i) } else { balls[i] = b; i += 1 }
        }
        for k in bits.indices { if bits[k].color != nil { bits[k].vx *= 0.96; bits[k].vy = bits[k].vy * 0.96 - 0.08 } else { bits[k].vy -= gravity * 0.6 }; bits[k].x += bits[k].vx; bits[k].y += bits[k].vy; bits[k].life -= 1 }
        bits.removeAll { $0.life <= 0 }
        window?.ignoresMouseEvents = !(leafAt(m) || litter.contains(where: { $0.grip != nil }) || held != nil || ball(at: m) != nil || pileAt(m) != nil)
    }

    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    func fireworks() {
        let f = screen.frame
        if Int.random(in: 0..<24) == 0 {
            let flight = Int.random(in: 30...50)
            rockets.append(Bit(x: .random(in: f.minX + 120...f.maxX - 120), y: f.minY, vx: .random(in: -1...1),
                               vy: f.height * .random(in: 0.55...0.82) / CGFloat(flight), r: 2, life: flight, color: festive.randomElement()!))
        }
        for i in rockets.indices { rockets[i].x += rockets[i].vx; rockets[i].y += rockets[i].vy; rockets[i].life -= 1 }
        for k in rockets where k.life <= 0 {
            let ring = Bool.random(), gold = Int.random(in: 0..<4) == 0
            let other = festive.randomElement()!
            for n in 0..<130 {
                let a = CGFloat.random(in: 0...6.283)
                let v: CGFloat = ring && n < 80 ? .random(in: 7.4...8) : 8 * sqrt(.random(in: 0...1))
                bits.append(Bit(x: k.x, y: k.y, vx: cos(a) * v, vy: sin(a) * v, r: .random(in: 1...2),
                                life: .random(in: gold ? 50...80 : 28...52), color: gold ? rgb(1,0.75,0.3) : (n < 80 ? k.color : other)))
            }
        }
        rockets.removeAll { $0.life <= 0 }
    }

    // The highest visible ledge at or below a point.
    func support(_ x: CGFloat, _ y: CGFloat) -> (y: CGFloat, id: Int) {
        var best = (y: screen.frame.minY, id: 0)
        for (n, s) in surfaces.enumerated() where x >= s.x && x < s.x + s.w && s.y <= y + 6 && s.y > best.y {
            if !covered(CGPoint(x: x, y: s.y + 1), s.depth) { best = (s.y, n + 1) }
        }
        return best
    }
    func leafAt(_ m: CGPoint) -> Bool { !covered(m, windows.count) && litter.contains { hypot($0.x - m.x, $0.y - m.y) < 16 } }

    func moveLeaves(_ m: CGPoint) {
        let dx = m.x - last.x, dy = m.y - last.y, f = screen.frame
        var heap: [Int: Int] = [:]
        var brushed = false
        for i in litter.indices {
            var l = litter[i]
            if let g = l.grip { l.x = m.x + g.x; l.y = m.y + g.y; l.vx = 0; l.vy = 0; litter[i] = l; continue }
            if NSEvent.pressedMouseButtons == 0 && hypot(dx, dy) > 3 && hypot(l.x - m.x, l.y - m.y) < 30 && !covered(m, windows.count) {
                l.vx = dx * 0.5 + .random(in: -2...2); l.vy = abs(dy) * 0.3 + .random(in: 2...5); brushed = true
            }
            l.x = min(max(l.x + l.vx, f.minX + 5), f.maxX - 5)
            let ledge = support(l.x, l.y)
            let key = ledge.id * 100000 + Int((l.x - f.minX) / 14)
            let rest = ledge.y + 4 + CGFloat(heap[key] ?? 0) * 3
            l.vy -= 0.5
            l.y += max(l.vy, -5)
            if l.y <= rest { l.y = rest; l.vy = 0; l.vx *= 0.6; heap[key, default: 0] += 1 }
            litter[i] = l
        }
        if brushed { play(rustle) }
    }

    func drawLeaves(_ g: CGContext) {
        g.saveGState()
        clipBehindWindows(g)
        for l in litter {
            g.saveGState(); g.translateBy(x: l.x, y: l.y); g.rotate(by: l.angle)
            g.draw(l.art == 2 ? petal : leaves[l.art], in: CGRect(x: -l.size / 2, y: -l.size / 2, width: l.size, height: l.size))
            g.restoreGState()
        }
        g.restoreGState()
    }

    func drawRake(_ g: CGContext) {
        g.saveGState()
        clipBehindWindows(g)
        g.translateBy(x: rakeX + 50, y: screen.frame.minY)
        g.setLineCap(.round)
        func line(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ w: CGFloat, _ c: CGColor) {
            g.setStrokeColor(c); g.setLineWidth(w)
            g.move(to: CGPoint(x: a.0, y: a.1)); g.addLine(to: CGPoint(x: b.0, y: b.1)); g.strokePath()
        }
        line((0, 62), (-120, 230), 11, rgb(0.45,0.27,0.12))
        line((0, 62), (-120, 230), 5, rgb(0.72,0.5,0.28))
        for n in 0..<7 {
            let x = CGFloat(n) * 11 - 33
            line((0, 62), (x, 30), 4, rgb(0.3,0.32,0.36))
            line((x, 30), (x + 8, 4), 4, rgb(0.55,0.58,0.63))
        }
        line((-36, 30), (36, 30), 8, rgb(0.7,0.15,0.12))
        g.restoreGState()
    }

    // The tree lives on the main screen, bottom left, just above the Dock.
    var hasTree: Bool { tree && screen.frame.origin == .zero }
    func drawTree(_ g: CGContext) {
        if !hasTree { return }
        g.saveGState()
        clipBehindWindows(g)
        let cx = screen.visibleFrame.minX + 104, y = screen.visibleFrame.minY + 8
        g.setFillColor(rgb(0.4,0.24,0.12)); g.fill(CGRect(x: cx - 9, y: y, width: 18, height: 34))
        for (n, w) in ([84, 68, 52, 36] as [CGFloat]).enumerated() {
            let low = y + 28 + CGFloat(n) * 36
            g.setFillColor(n % 2 == 0 ? rgb(0.06,0.34,0.19) : rgb(0.09,0.42,0.23))
            g.move(to: CGPoint(x: cx - w, y: low))
            g.addQuadCurve(to: CGPoint(x: cx + w, y: low), control: CGPoint(x: cx, y: low + 18))
            g.addLine(to: CGPoint(x: cx, y: low + 66)); g.closePath(); g.fillPath()
            for k in 0..<4 {
                let at = CGFloat(k) / 3 - 0.5
                let bright: CGFloat = 0.7 + 0.3 * sin(CGFloat(count) / 15 + CGFloat(n * 4 + k))
                g.setFillColor(festive[(n + k) % festive.count].copy(alpha: bright)!)
                g.fillEllipse(in: CGRect(x: cx + at * w * 1.4 - 4, y: low + 10 + abs(at) * 6, width: 8, height: 8))
            }
        }
        g.draw(star, in: CGRect(x: cx - 17, y: y + 190, width: 34, height: 34))
        g.restoreGState()
    }

    // Glowing streaks that fade and twinkle as they burn out.
    func drawSparks(_ g: CGContext) {
        g.saveGState()
        clipBehindWindows(g)
        g.setBlendMode(.plusLighter); g.setLineCap(.round)
        for p in bits + rockets {
            guard let c = p.color else { continue }
            var alpha = min(1, CGFloat(p.life) / 28)
            if p.life < 14 && Bool.random() { alpha *= 0.25 }
            let tail = CGPoint(x: p.x - p.vx * 3, y: p.y - p.vy * 3), head = CGPoint(x: p.x, y: p.y)
            for (width, strength) in [(p.r * 4, 0.18), (p.r * 1.4, 0.9)] as [(CGFloat, CGFloat)] {
                g.setStrokeColor(c.copy(alpha: alpha * strength)!); g.setLineWidth(width)
                g.move(to: tail); g.addLine(to: head); g.strokePath()
            }
            g.setFillColor(rgb(1, 1, 0.95, alpha))
            g.fillEllipse(in: CGRect(x: p.x - p.r * 0.7, y: p.y - p.r * 0.7, width: p.r * 1.4, height: p.r * 1.4))
        }
        g.restoreGState()
    }

    // Limits drawing to the desktop, so it appears to be behind every window.
    func clipBehindWindows(_ g: CGContext) {
        for w in windows where w.rect.intersects(screen.frame) {
            g.addRect(screen.frame.insetBy(dx: -4000, dy: -4000))
            g.addRect(w.rect)
            g.clip(using: .evenOdd)
        }
    }

    // The plow crosses four times, each pass higher than the last.
    var lane: (base: CGFloat, band: CGFloat, x: CGFloat, right: Bool) {
        let f = screen.frame, t = plow ?? 0, k = floor(t)
        let band = (screen.visibleFrame.maxY - f.minY) / 4, right = Int(k) % 2 == 0
        let run = (t - k) * (f.width + 300) - 150
        return (f.minY + k * band, band, right ? f.minX + run : f.maxX - run, right)
    }
    func drive() {
        if mode == 2 || mode == 3 {   // the rake: one pass, pushing everything ahead of it
            let t = plow! + 1.0 / 160
            rakeX = screen.frame.minX - 100 + t * (screen.frame.width + 300)
            for i in litter.indices where litter[i].x < rakeX {
                litter[i].x = rakeX + .random(in: 0...45); litter[i].grip = nil
            }
            if count % 10 == 0 && !litter.isEmpty { play(rustle) }
            if t >= 1 { plow = nil; litter = [] } else { plow = t }
            return
        }
        let l = lane
        balls.removeAll { $0.y < l.base || ($0.y < l.base + l.band && (l.right ? $0.x < l.x : $0.x > l.x)) }
        let t = plow! + (plow! < 3 ? 0.01 : 0.02)   // the last pass rushes off
        if t >= 4 { plow = nil; piles = [:]; balls = [] } else { plow = t }
    }
    func drawPlow(_ g: CGContext) {
        if mode == 2 || mode == 3 { drawRake(g); return }
        let l = lane
        g.saveGState()
        clipBehindWindows(g)
        g.translateBy(x: l.x, y: l.base)
        g.scaleBy(x: l.right ? 1 : -1, y: 1)
        g.setShadow(offset: CGSize(width: 0, height: -3), blur: 6, color: rgb(0,0,0,0.35))
        if let art = plowArt {
            let w: CGFloat = 230
            g.draw(art, in: CGRect(x: -w + 30, y: 0, width: w, height: w * CGFloat(art.height) / CGFloat(art.width)))
        } else {
            func shape(_ pts: [(CGFloat, CGFloat)], _ top: CGColor, _ bottom: CGColor) {
                let path = CGMutablePath()
                path.addLines(between: pts.map { CGPoint(x: $0.0, y: $0.1) }); path.closeSubpath()
                g.setFillColor(bottom); g.addPath(path); g.fillPath()   // casts the shadow
                g.saveGState(); g.addPath(path); g.clip()
                let box = path.boundingBox
                let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [bottom, top] as CFArray, locations: [0, 1])!
                g.drawLinearGradient(grad, start: CGPoint(x: 0, y: box.minY), end: CGPoint(x: 0, y: box.maxY), options: [])
                g.restoreGState()
            }
            func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: CGColor) {
                g.setFillColor(c); g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            let orange = rgb(1,0.68,0.12), rust = rgb(0.78,0.38,0.03), steel = rgb(0.75,0.79,0.84), dark = rgb(0.18,0.2,0.24)
            shape([(-176, 26), (-10, 26), (-10, 40), (-176, 40)], rgb(0.35,0.37,0.42), dark)            // chassis
            shape([(-182, 40), (-178, 78), (-104, 78), (-100, 40)], orange, rust)                        // spreader
            shape([(-96, 40), (-96, 112), (-86, 120), (-46, 120), (-32, 82), (-10, 76), (-8, 40)], orange, rust)  // cab and hood
            shape([(-86, 82), (-86, 110), (-52, 110), (-41, 82)], rgb(0.85,0.95,1), rgb(0.25,0.42,0.6))   // window
            shape([(-72, 120), (-70, 130), (-56, 130), (-54, 120)], rgb(1,0.85,0.4), count % 12 < 6 ? rgb(1,0.5,0) : rgb(0.6,0.25,0))
            for x in [-166, -154, -142, -130, -118] as [CGFloat] { shape([(x, 46), (x + 4, 46), (x + 4, 72), (x, 72)], rust, rust) }
            shape([(-8, 46), (12, 40), (12, 34), (-8, 34)], dark, dark)                                   // arm
            let blade = CGMutablePath()
            blade.move(to: CGPoint(x: 8, y: 4)); blade.addQuadCurve(to: CGPoint(x: 34, y: 84), control: CGPoint(x: -2, y: 58))
            g.setLineCap(.round)
            for (width, c) in [(14, dark), (10, steel), (3, rgb(1,1,1,0.8))] as [(CGFloat, CGColor)] {
                g.setStrokeColor(c); g.setLineWidth(width); g.addPath(blade); g.strokePath()
            }
            for x in [-150, -44] as [CGFloat] {
                disc(x, 27, 27, rgb(0.08,0.08,0.1)); disc(x, 27, 19, dark); disc(x, 27, 12, steel); disc(x, 27, 4, dark)
                for n in 0..<6 {
                    let a = CGFloat(n) * 1.047 - (plow ?? 0) * 40
                    disc(x + cos(a) * 8, 27 + sin(a) * 8, 1.6, dark)
                }
            }
            disc(-12, 62, 5, rgb(1,0.96,0.7))                                                             // headlight
        }
        for i in 0..<60 {   // snow thrown off the blade
            let t = CGFloat((i * 37 + count * 5) % 60) / 60, spread = CGFloat(i % 7)
            let x = 26 + t * (30 + spread * 12), y = 30 + (60 + spread * 8) * t - 90 * t * t
            let d = 9 * (1 - t) + 2
            g.draw(sprite, in: CGRect(x: x, y: max(0, y), width: d, height: d))
        }
        g.restoreGState()
    }

    func drawSnowmen(_ g: CGContext) {
        func below(_ b: Ball) -> Int? {
            balls.firstIndex { abs($0.x - b.x) < $0.r * 0.8 && abs((b.y - b.r) - ($0.y + $0.r * 0.85)) < 4 }
        }
        let supports = Set(balls.compactMap { below($0) })
        for (i, head) in balls.enumerated() where !supports.contains(i) {
            guard let j = below(head) else { continue }
            let body = balls[j], r = head.r, x = head.x, y = head.y
            func dot(_ cx: CGFloat, _ cy: CGFloat, _ d: CGFloat) {
                g.setFillColor(rgb(0.15,0.12,0.12)); g.fillEllipse(in: CGRect(x: cx - d, y: cy - d, width: d * 2, height: d * 2))
            }
            func line(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat, _ c: CGColor) {
                g.setStrokeColor(c); g.setLineWidth(w); g.setLineCap(.round); g.move(to: a); g.addLine(to: b); g.strokePath()
            }
            for side in [-1, 1] as [CGFloat] {   // stick arms
                line(CGPoint(x: body.x + side * body.r * 0.8, y: body.y), CGPoint(x: body.x + side * body.r * 1.7, y: body.y + body.r * 0.5), max(2, body.r * 0.09), rgb(0.42,0.26,0.15))
                dot(x + side * r * 0.32, y + r * 0.22, max(1.5, r * 0.1))
            }
            dot(body.x, body.y + body.r * 0.25, max(1.5, body.r * 0.08))
            dot(body.x, body.y - body.r * 0.15, max(1.5, body.r * 0.08))
            line(CGPoint(x: x, y: y), CGPoint(x: x + r * 0.75, y: y - r * 0.1), max(2, r * 0.18), rgb(0.95,0.52,0.12))
            line(CGPoint(x: x - r * 0.7, y: y - r * 0.75), CGPoint(x: x + r * 0.7, y: y - r * 0.75), r * 0.28, rgb(0.8,0.15,0.22))
            line(CGPoint(x: x - r * 0.45, y: y - r * 0.8), CGPoint(x: x - r * 0.6, y: y - r * 1.5), r * 0.25, rgb(0.8,0.15,0.22))
            g.setFillColor(rgb(0.16,0.18,0.25))
            g.fill(CGRect(x: x - r * 0.8, y: y + r * 0.7, width: r * 1.6, height: r * 0.18))
            g.fill(CGRect(x: x - r * 0.5, y: y + r * 0.8, width: r, height: r * 0.8))
        }
    }

    func drawLights(_ g: CGContext) {
        let f = screen.frame, top = screen.visibleFrame.maxY - 2
        g.saveGState()
        if lightsBehind { clipBehindWindows(g) }
        let span: CGFloat = 180, gap: CGFloat = 36
        func wire(_ at: CGFloat) -> CGFloat {
            let part: CGFloat = (at - f.minX).truncatingRemainder(dividingBy: span) / span
            return top - 22 * sin(part * CGFloat.pi)
        }
        g.setStrokeColor(rgb(0.08,0.22,0.13)); g.setLineWidth(2.5)
        g.move(to: CGPoint(x: f.minX, y: top))
        for x in stride(from: f.minX, through: f.maxX, by: 6) { g.addLine(to: CGPoint(x: x, y: wire(x))) }
        g.strokePath()
        var n = 0
        for x in stride(from: f.minX + gap / 2, to: f.maxX, by: gap) {
            let c = festive[n % festive.count], y = wire(x)
            let shine: CGFloat = 0.75 + 0.25 * sin(CGFloat(count) / 18 + CGFloat(n) * 2.1)
            let halo = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [c.copy(alpha: 0.5 * shine)!, c.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
            let mid = CGPoint(x: x, y: y - 15)
            g.drawRadialGradient(halo, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: 24, options: [])
            let bulb = CGMutablePath()
            bulb.move(to: CGPoint(x: x - 3, y: y - 7))
            bulb.addCurve(to: CGPoint(x: x, y: y - 26), control1: CGPoint(x: x - 11, y: y - 14), control2: CGPoint(x: x - 4, y: y - 23))
            bulb.addCurve(to: CGPoint(x: x + 3, y: y - 7), control1: CGPoint(x: x + 4, y: y - 23), control2: CGPoint(x: x + 11, y: y - 14))
            g.setFillColor(c); g.addPath(bulb); g.fillPath()
            g.setFillColor(rgb(1,1,1,0.75 * shine)); g.fillEllipse(in: CGRect(x: x - 4, y: y - 17, width: 3, height: 7))
            g.setFillColor(rgb(0.12,0.3,0.18)); g.fill(CGRect(x: x - 3.5, y: y - 8, width: 7, height: 7))
            n += 1
        }
        g.restoreGState()
    }

    override func draw(_ dirty: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        g.translateBy(x: -screen.frame.minX, y: -screen.frame.minY)
        g.setFillColor(NSColor(white: 1, alpha: 0.95).cgColor)
        g.setShadow(offset: CGSize(width: 0, height: -1), blur: 2, color: NSColor(white: 0, alpha: 0.35).cgColor)
        if mode == 2 { g.setFillColor(autumn[0]) }
        if mode == 3 { g.setFillColor(rgb(1,0.75,0.85)) }
        g.saveGState()
        if plow != nil {
            let l = lane, f = screen.frame
            g.addRect(f)
            g.addRect(CGRect(x: f.minX, y: f.minY, width: f.width, height: l.base - f.minY))
            let edge = min(max(l.x, f.minX), f.maxX)
            g.addRect(CGRect(x: l.right ? f.minX : edge, y: l.base, width: l.right ? edge - f.minX : f.maxX - edge, height: l.band))
            g.clip(using: .evenOdd)
        }
        for s in surfaces {
            guard let pile = piles[s.key] else { continue }
            let path = CGMutablePath()
            var open = false
            var lastX = s.x
            for (c, h) in pile.enumerated() {
                let x = min(s.x + CGFloat(c) * step, s.x + s.w)
                let hidden = h < 0.5 || covered(CGPoint(x: x, y: s.y + 1), s.depth)
                if !hidden {
                    if !open { path.move(to: CGPoint(x: x, y: s.y)); open = true }
                    path.addLine(to: CGPoint(x: x, y: s.y + h))
                    lastX = x
                } else if open {
                    path.addLine(to: CGPoint(x: lastX, y: s.y)); path.closeSubpath(); open = false
                }
            }
            if open { path.addLine(to: CGPoint(x: lastX, y: s.y)); path.closeSubpath() }
            g.addPath(path)
            g.fillPath()
        }
        g.restoreGState()
        g.setShadow(offset: .zero, blur: 0, color: nil)
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { g.draw(sprite, in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
        for p in flakes where !covered(CGPoint(x: p.x, y: p.y), windows.count) && dock?.contains(CGPoint(x: p.x, y: p.y)) != true {
            if mode == 0 { dot(p.x, p.y, p.r * 1.35) }
            else if mode == 1 {
                g.setStrokeColor(rgb(0.55,0.72,1,0.75)); g.setLineWidth(1.4)
                g.move(to: CGPoint(x: p.x, y: p.y)); g.addLine(to: CGPoint(x: p.x, y: p.y + p.r * 7)); g.strokePath()
            } else {
                let art = mode == 2 ? leaves[Int(p.r * 10) % 2] : (Int(p.r * 100) % 9 == 0 ? blossom : petal)
                let d = p.r * (mode == 2 ? 10 : 6)
                g.saveGState(); g.translateBy(x: p.x, y: p.y)
                g.rotate(by: sin(p.phase) * 1.2 + p.r)
                g.scaleBy(x: 0.3 + 0.7 * abs(cos(p.phase * 1.7)), y: 1)   // tumbling
                g.draw(art, in: CGRect(x: -d / 2, y: -d / 2, width: d, height: d))
                g.restoreGState()
            }
        }
        for p in bits where p.color == nil { dot(p.x, p.y, p.r * 1.2) }
        drawSparks(g)
        g.setFillColor(rgb(0.97,0.98,1))
        g.setShadow(offset: CGSize(width: 0, height: -2), blur: 4, color: rgb(0.1,0.2,0.4,0.45))
        for b in balls.sorted(by: { $0.y < $1.y }) + (held.map { [$0] } ?? []) {
            let w = b.r * (1 + b.flat), h = b.r * (1 - b.flat)
            g.fillEllipse(in: CGRect(x: b.x - w, y: b.y - h, width: w * 2, height: h * 2))
        }
        g.setShadow(offset: .zero, blur: 0, color: nil)
        drawSnowmen(g)
        drawTree(g)
        drawLeaves(g)
        if plow != nil { drawPlow(g) }
        if lights { drawLights(g) }
    }
}

final class App: NSObject, NSApplicationDelegate {
    var overlays: [NSWindow] = []
    var item: NSStatusItem!
    var frame = 0

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "mountain.2.fill", accessibilityDescription: "Avalanche")
        item.button?.target = self
        item.button?.action = #selector(showPanel)
        let bar = NSMenu(), root = NSMenuItem(), sub = NSMenu()
        sub.addItem(withTitle: "Close window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        sub.addItem(withTitle: "Quit Avalanche", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        root.submenu = sub; bar.addItem(root); NSApp.mainMenu = bar
        showPanel()
        NotificationCenter.default.addObserver(self, selector: #selector(build), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        build()
        registerHotKey()
        let png = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("snowplow.png")
        plowArt = NSImage(contentsOf: png)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [unowned self] _ in
            rainSound()
            if paused { return }
            if frame % 4 == 0 {
                refreshWindows()
                let live = Set(windows.map { "w\($0.id)" })
                piles = piles.filter { !$0.key.hasPrefix("w") || live.contains($0.key) }
            }
            frame += 1
            overlays.forEach { ($0.contentView as? SnowView)?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)   // keeps snowing while the menu is open
    }

    @objc func build() {
        overlays.forEach { $0.orderOut(nil) }
        piles = [:]
        overlays = NSScreen.screens.map { s in
            let w = NSWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true   // clicks pass through
            w.level = .statusBar          // above the Dock
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            w.contentView = SnowView(s)
            w.setFrame(s.frame, display: true)
            w.orderFrontRegardless()
            return w
        }
    }
    @objc func toggle() { paused.toggle(); overlays.forEach { paused ? $0.orderOut(nil) : $0.orderFrontRegardless() } }
    @objc func clear() {
        for w in overlays { if let v = w.contentView as? SnowView, v.plow == nil { v.plow = 0 } }
        if paused { toggle() }
    }

    var panel: NSWindow?
    @objc func showPanel() {
        if panel == nil {
            let host = NSHostingController(rootView: Panel(cozy: Cozy()))
            let w = NSWindow(contentViewController: host)
            w.title = "Avalanche"
            w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.collectionBehavior = [.moveToActiveSpace]
            w.setContentSize(host.view.fittingSize)
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.center()
            panel = w
        }
        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { showPanel(); return true }

    func setMode(_ m: Int) {
        mode = m
        piles = [:]
        for w in overlays { if let v = w.contentView as? SnowView { v.flakes = []; v.balls = []; v.bits = []; v.rockets = []; v.litter = []; v.held = nil; v.plow = nil } }
    }

    // Control-Shift-Tab from any app. This kind of hot key needs no permission.
    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? App)?.clear() }
            return noErr
        }, 1, &spec, nil, nil)
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_Tab), UInt32(controlKey | shiftKey), EventHotKeyID(signature: 0x534E4F57, id: 1),
                            GetApplicationEventTarget(), 0, &ref)
    }
}

// What the control window shows and changes.
final class Cozy: ObservableObject {
    @Published var scene = mode { didSet { (NSApp.delegate as? App)?.setMode(scene) } }
    @Published var snowfall = Double(amount) { didSet { amount = Int(snowfall) } }
    @Published var buildup = Double(buildRate) { didSet { buildRate = CGFloat(buildup) } }
    @Published var ball = Double(ballSize) { didSet { ballSize = CGFloat(ball) } }
    @Published var loud = Double(volume) { didSet { volume = Float(loud); fire.volume = volume } }
    @Published var rain = Double(rainVolume) { didSet { rainVolume = Float(rain) } }
    @Published var fairy = lights { didSet { lights = fairy } }
    @Published var behind = lightsBehind { didSet { lightsBehind = behind } }
    @Published var xmas = tree { didSet { tree = xmas } }
    @Published var audio = sounds { didSet { sounds = audio; if !audio { crackle = false } } }
    @Published var crackle = false { didSet { fireSound(crackle && sounds) } }
}

struct Panel: View {
    @ObservedObject var cozy: Cozy
    let names = [("❄️", "Snow"), ("🌧", "Rain"), ("🍂", "Autumn"), ("🌸", "Sakura"), ("🎆", "New Year")]
    let notes = ["Grab a cocoa. The snow has it from here. ☕️", "Stay in. Listen to the rain. 🕯",
                 "Crunchy leaves, warm socks. 🧦", "Petals on the breeze. Breathe out. 🍵", "Here's to a bright new year. ✨"]
    func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack { Text(title).frame(width: 96, alignment: .leading); Slider(value: value, in: range) }
    }
    func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.14)))
    }
    var header: some View {
        ZStack {
            TimelineView(.animation) { time in
                Canvas { c, size in
                    let t = time.date.timeIntervalSinceReferenceDate
                    for (peak, high, shade) in [(0.22, 0.62, 0.35), (0.78, 0.72, 0.5), (0.5, 0.42, 0.9)] {
                        var hill = Path()
                        hill.move(to: CGPoint(x: size.width * (peak - 0.42), y: size.height))
                        hill.addLine(to: CGPoint(x: size.width * peak, y: size.height * (1 - high)))
                        hill.addLine(to: CGPoint(x: size.width * (peak + 0.42), y: size.height))
                        c.fill(hill, with: .color(Color(red: 0.78, green: 0.86, blue: 1).opacity(shade)))
                    }
                    for i in 0..<45 {
                        let x = Double((i * 73) % 360), y = (Double((i * 41) % 150) + t * Double(12 + i % 5 * 5)).truncatingRemainder(dividingBy: 150)
                        c.fill(Path(ellipseIn: CGRect(x: x, y: y, width: Double(2 + i % 3), height: Double(2 + i % 3))), with: .color(.white.opacity(0.85)))
                    }
                }
            }
            VStack(spacing: 4) {
                Text("AVALANCHE").font(.system(size: 30, weight: .heavy, design: .rounded)).kerning(4)
                Text(notes[cozy.scene]).font(.system(.callout, design: .rounded))
            }.shadow(color: .black.opacity(0.7), radius: 4).padding(.bottom, 40)
        }.frame(height: 150)
    }
    var body: some View {
        VStack(spacing: 12) {
            header
            HStack(spacing: 8) {
                ForEach(0..<5, id: \.self) { i in
                    SwiftUI.Button { withAnimation(.spring()) { cozy.scene = i } } label: {
                        VStack(spacing: 4) { Text(names[i].0).font(.system(size: 28)); Text(names[i].1).font(.caption) }
                            .frame(width: 60, height: 66)
                            .background(RoundedRectangle(cornerRadius: 16).fill(cozy.scene == i ? Color.orange.opacity(0.55) : Color.white.opacity(0.08)))
                            .scaleEffect(cozy.scene == i ? 1.08 : 1)
                    }.buttonStyle(.plain)
                }
            }
            card {
                row("Amount", $cozy.snowfall, 50...1200)
                if cozy.scene == 0 {
                    row("Buildup", $cozy.buildup, 0.5...20)
                    row("Snowball size", $cozy.ball, 10...70)
                }
                if cozy.scene == 1 { row("Rain volume", $cozy.rain, 0...1) }
            }
            card {
                Toggle("🎄 Christmas tree", isOn: $cozy.xmas)
                Toggle("💡 Christmas lights", isOn: $cozy.fairy)
                if cozy.fairy { Toggle("Keep lights behind windows", isOn: $cozy.behind) }
                Toggle("🔔 Sounds", isOn: $cozy.audio)
                if cozy.audio {
                    Toggle("🔥 Crackling fireplace", isOn: $cozy.crackle)
                    row("Volume", $cozy.loud, 0...1)
                }
            }
            HStack(spacing: 10) {
                SwiftUI.Button(cozy.scene == 2 || cozy.scene == 3 ? "🧹 Rake" : "🚜 Plow") { (NSApp.delegate as? App)?.clear() }
                    .disabled(cozy.scene == 1 || cozy.scene == 4)
                SwiftUI.Button("⏯ Pause") { (NSApp.delegate as? App)?.toggle() }
                SwiftUI.Button("Quit") { NSApp.terminate(nil) }
            }.controlSize(.large)
        }
        .toggleStyle(.switch)
        .padding(18)
        .frame(width: 380)
        .foregroundColor(.white)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.11, blue: 0.26), Color(red: 0.2, green: 0.2, blue: 0.42), Color(red: 0.35, green: 0.17, blue: 0.22)], startPoint: .top, endPoint: .bottom))
        .tint(.orange)
    }
}

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--icon" {
    let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)); c.clip()
    let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(0.45,0.3,0.5), rgb(0.06,0.1,0.28)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(sky, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
    func poly(_ pts: [CGPoint], _ color: CGColor) { c.setFillColor(color); c.addLines(between: pts); c.closePath(); c.fillPath() }
    poly([CGPoint(x: 40, y: 100), CGPoint(x: 420, y: 700), CGPoint(x: 800, y: 100)], rgb(0.62,0.72,0.92))
    poly([CGPoint(x: 330, y: 100), CGPoint(x: 700, y: 560), CGPoint(x: 1060, y: 100)], rgb(0.82,0.89,1))
    poly([CGPoint(x: 312, y: 530), CGPoint(x: 420, y: 700), CGPoint(x: 528, y: 530), CGPoint(x: 470, y: 565), CGPoint(x: 420, y: 515), CGPoint(x: 370, y: 565)], rgb(1,1,1))
    c.setFillColor(rgb(1,1,1))
    for (x, y, r) in [(260, 820, 16), (600, 760, 22), (760, 840, 12), (500, 860, 10), (200, 640, 12), (830, 650, 18)] as [(CGFloat, CGFloat, CGFloat)] {
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
SWIFT

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Avalanche</string>
<key>CFBundleIdentifier</key><string>local.avalanche</string>
<key>CFBundleName</key><string>Avalanche</string>
<key>CFBundleIconFile</key><string>Avalanche</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSMinimumSystemVersion</key><string>12.0</string>
</dict></plist>
PLIST

if [ -n "$CI" ]; then   # one app for both Apple silicon and Intel Macs
  for A in arm64 x86_64; do swiftc -O -target $A-apple-macos12.0 "$TMP/main.swift" -o "$TMP/$A"; done
  lipo -create "$TMP/arm64" "$TMP/x86_64" -output "$APP/Contents/MacOS/Avalanche"
else
  swiftc -O "$TMP/main.swift" -o "$APP/Contents/MacOS/Avalanche"
fi
mkdir -p "$APP/Contents/Resources" "$TMP/icon.iconset"
"$APP/Contents/MacOS/Avalanche" --icon "$TMP/icon.png"
for n in 16 32 128 256 512; do
  sips -z $n $n "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${n}x${n}.png" >/dev/null
  sips -z $((n*2)) $((n*2)) "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/icon.iconset" -o "$APP/Contents/Resources/Avalanche.icns"
codesign --force -s - "$APP"
rm -rf "$TMP"
if [ -n "$CI" ]; then exit 0; fi
pkill -x DesktopSnow 2>/dev/null || true
pkill -x Avalanche 2>/dev/null || true
sleep 1
open "$APP"
open -R "$APP"
echo "Installed. Open Avalanche from that Finder window any time; no Terminal needed."
