import AppKit

/// The menu-bar cup at any fill level, drawn by hand so the coffee rises inside the cup: an outline
/// cup and saucer when resting, filling to the brim when awake, with two wisps of steam once full.
/// A template image, so it follows the menu bar's color. Deliberately not on the main actor: AppKit may
/// run an image's drawing handler on whatever thread renders it.
enum CupIcon {
    static let size = NSSize(width: 18, height: 18)

    static func image(level: CGFloat) -> NSImage? {
        let level = min(1, max(0, level))
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            // Cup body: a soft-bottomed bowl from y 4.5 to 12.5.
            let cup = NSBezierPath()
            cup.move(to: NSPoint(x: 3, y: 12.5))
            cup.line(to: NSPoint(x: 3, y: 8))
            cup.curve(to: NSPoint(x: 7, y: 4.5), controlPoint1: NSPoint(x: 3, y: 5.8), controlPoint2: NSPoint(x: 4.8, y: 4.5))
            cup.line(to: NSPoint(x: 9.5, y: 4.5))
            cup.curve(to: NSPoint(x: 13.5, y: 8), controlPoint1: NSPoint(x: 11.7, y: 4.5), controlPoint2: NSPoint(x: 13.5, y: 5.8))
            cup.line(to: NSPoint(x: 13.5, y: 12.5))
            cup.close()
            // Coffee: the inside of the cup up to the level.
            if level > 0 {
                NSGraphicsContext.saveGraphicsState()
                cup.addClip()
                NSRect(x: 0, y: 0, width: size.width, height: 4.5 + 8 * level).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            cup.lineWidth = 1.4
            cup.lineJoinStyle = .round
            cup.stroke()
            // Handle.
            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 13.5, y: 11))
            handle.curve(to: NSPoint(x: 13.2, y: 7), controlPoint1: NSPoint(x: 17.2, y: 11.2), controlPoint2: NSPoint(x: 17, y: 6.8))
            handle.lineWidth = 1.4
            handle.lineCapStyle = .round
            handle.stroke()
            // Saucer.
            let saucer = NSBezierPath(roundedRect: NSRect(x: 1, y: 1.6, width: 15.5, height: 1.6), xRadius: 0.8, yRadius: 0.8)
            saucer.fill()
            // Steam, fading in over the last fifth of the pour.
            let steam = max(0, (level - 0.8) / 0.2)
            if steam > 0 {
                NSColor.black.withAlphaComponent(steam).setStroke()
                for x in [6.3, 10.0] {
                    let wisp = NSBezierPath()
                    wisp.move(to: NSPoint(x: x, y: 14))
                    wisp.curve(to: NSPoint(x: x, y: 17.4), controlPoint1: NSPoint(x: x - 1.3, y: 15.2), controlPoint2: NSPoint(x: x + 1.3, y: 16.2))
                    wisp.lineWidth = 1.1
                    wisp.lineCapStyle = .round
                    wisp.stroke()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Barista"
        return image
    }
}

@MainActor
final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void
    init(title: String, keyEquivalent: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError("Not used") }
    @objc private func run() { handler() }
}
