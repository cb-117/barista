import AppKit

/// The menu-bar cup at any fill level. Deliberately not on the main actor: AppKit may run an image's
/// drawing handler on whatever thread renders it, and a main-actor closure there would trap.
enum CupIcon {
    /// Where the saucer stops and where the cup's rim is, as fractions of the symbol's height from the bottom.
    private static let saucerTop: CGFloat = 0.48, rimTop: CGFloat = 0.95
    /// The first part of the fill fades in the saucer and the bottom of the cup; the rest raises the coffee to the rim.
    private static let pourPhase: CGFloat = 0.25
    /// The full cup below a rising line and the empty one above it. Draining runs the same frames backwards.
    static func image(level: CGFloat) -> NSImage? {
        guard let empty = NSImage(systemSymbolName: "cup.and.saucer", accessibilityDescription: "Barista"),
              let full = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Barista") else { return nil }
        if level <= 0 || level >= 1 {
            let image = level >= 1 ? full : empty
            image.isTemplate = true
            return image
        }
        let image = NSImage(size: empty.size, flipped: false) { rect in
            func draw(_ symbol: NSImage, from bottom: CGFloat, to top: CGFloat, alpha: CGFloat = 1) {
                guard top > bottom, alpha > 0 else { return }
                NSGraphicsContext.saveGraphicsState()
                NSRect(x: rect.minX, y: bottom, width: rect.width, height: top - bottom).clip()
                symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
                NSGraphicsContext.restoreGraphicsState()
            }
            let saucer = rect.minY + rect.height * saucerTop
            if level < pourPhase {
                let pour = level / pourPhase
                draw(full, from: rect.minY, to: saucer, alpha: pour)
                draw(empty, from: rect.minY, to: saucer, alpha: 1 - pour)
                draw(empty, from: saucer, to: rect.maxY)
            } else {
                let rise = (level - pourPhase) / (1 - pourPhase)
                let line = saucer + (rect.minY + rect.height * rimTop - saucer) * rise
                draw(full, from: rect.minY, to: line)
                draw(empty, from: line, to: rect.maxY)
            }
            return true
        }
        image.alignmentRect = empty.alignmentRect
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
