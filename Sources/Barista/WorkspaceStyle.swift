import SwiftUI

/// Use the system's motion preference consistently across native workspace pages.
extension View {
    func workspaceChange<Value: Equatable>(_ value: Value) -> some View {
        modifier(WorkspaceTransition(value: value))
    }
}

private struct WorkspaceTransition<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: value)
    }
}

struct UsageMeter: View {
    let fraction: Double
    var color = CoffeeTheme.accent
    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.primary.opacity(0.08))
                .overlay(alignment: .leading) {
                    Capsule().fill(color.gradient).frame(width: geometry.size.width * max(0, min(1, fraction)))
                }
        }
        .frame(height: 6).workspaceChange(fraction)
        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue(fraction.formatted(.percent))
    }
}

struct WorkspaceNumber: View {
    let label: String
    let value: String
    var compact = false
    var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            Text(value).font(.system(size: compact ? 15 : 20, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(highlighted ? CoffeeTheme.accent : Color.primary)
                .contentTransition(.numericText()).workspaceChange(value)
        }.frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
