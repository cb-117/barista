import AppKit
import BaristaCore
import SwiftUI

/// One stretch of scheduled hours: which days, from when, until when.
struct ScheduleRuleEditor: View {
    @Binding var rule: ScheduleRule
    let canDelete: Bool
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(weekOrder, id: \.self) { day in
                    let on = rule.days.contains(day)
                    Button {
                        if on { rule.days.remove(day) } else { rule.days.insert(day) }
                    } label: {
                        Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                            .font(.system(size: 11, weight: on ? .semibold : .regular))
                            .frame(width: 26, height: 24)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .background(on ? CoffeeTheme.accent : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer()
                if canDelete {
                    Button(action: delete) { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Remove these hours").accessibilityLabel("Remove these hours")
                }
            }
            HStack {
                DatePicker("From", selection: time($rule.start), displayedComponents: .hourAndMinute)
                DatePicker("to", selection: time($rule.end), displayedComponents: .hourAndMinute)
            }
            .controlSize(.small)
            Text(rule.days.isEmpty ? "Choose at least one day." : rule.description())
                .font(.caption).foregroundStyle(rule.days.isEmpty ? CoffeeTheme.accent : .secondary)
        }
        .padding(.vertical, 2)
    }

    private var weekOrder: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }
    /// Minutes after midnight, edited as a time of day.
    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

/// A plain window for Settings; this is a menu-bar app with no SwiftUI App scene.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let runtime: AppRuntime
    init(runtime: AppRuntime) { self.runtime = runtime }

    func show() {
        if window == nil {
            let controller = NSHostingController(rootView: CoffeeSettingsView(runtime: runtime, session: runtime.session))
            let window = NSWindow(contentViewController: controller)
            window.title = "Barista Settings"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
