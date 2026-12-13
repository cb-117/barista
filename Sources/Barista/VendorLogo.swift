import AppKit
import BaristaCore
import SwiftUI

/// An agent's own logo when this build includes it (LocalAssets/Logos, local builds only), else a
/// generic symbol. Light and dark variants follow the current appearance.
struct VendorLogo: View {
    let vendor: String
    let fallback: String
    var size: CGFloat = 18
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let image = Self.image(vendor, dark: scheme == .dark) {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: size, height: size)
        } else {
            Image(systemName: fallback).font(.system(size: size * 0.8, weight: .semibold)).frame(width: size, height: size)
        }
    }

    private static let cache = NSCache<NSString, NSImage>()

    /// claude.png, or <vendor>-light.png / <vendor>-dark.png, from Resources/Logos.
    static func image(_ vendor: String, dark: Bool) -> NSImage? {
        guard !vendor.isEmpty, let folder = Bundle.main.resourceURL?.appendingPathComponent("Logos") else { return nil }
        let key = "\(vendor)-\(dark)" as NSString
        if let logo = cache.object(forKey: key) { return logo }
        for name in ["\(vendor)-\(dark ? "dark" : "light")", vendor] {
            if let image = NSImage(contentsOf: folder.appendingPathComponent("\(name).png")) { cache.setObject(image, forKey: key); return image }
        }
        return nil
    }
    /// Match only a known agent label at the start of a session title.
    static func forSession(_ title: String) -> String? {
        let label = title.components(separatedBy: " · ").first?.lowercased() ?? ""
        switch label {
        case "claude code", "claude", "cowork": return "claude"
        case "codex", "chatgpt", "chatgpt codex": return "openai"
        case "github copilot", "github copilot cli", "copilot": return "github"
        case "grok build", "grok": return "grok"
        default: return nil
        }
    }

    static var available: Bool { image("claude", dark: false) != nil }

    /// The logo key for a hook agent: Codex is OpenAI's, Copilot is GitHub's.
    static func vendor(_ agent: HookAgent) -> String {
        switch agent {
        case .claude: "claude"
        case .codex: "openai"
        case .cursor: "cursor"
        case .copilot: "github"
        case .grok: "grok"
        }
    }
    static func vendor(_ agent: UsageAgent) -> String {
        switch agent {
        case .claude: "claude"
        case .codex: "openai"
        case .cursor: "cursor"
        }
    }
}
