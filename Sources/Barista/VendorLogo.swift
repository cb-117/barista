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

    /// claude.png, or <vendor>-light.png / <vendor>-dark.png, from Resources/Logos.
    static func image(_ vendor: String, dark: Bool) -> NSImage? {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Logos") else { return nil }
        for name in ["\(vendor)-\(dark ? "dark" : "light")", vendor] {
            if let image = NSImage(contentsOf: folder.appendingPathComponent("\(name).png")) { return image }
        }
        return nil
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
