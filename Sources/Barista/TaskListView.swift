import BaristaCore
import SwiftUI

/// One compact row for a command, agent, or watched app that is keeping the Mac awake.
struct TaskRow: View {
    @AppStorage("privacyMode") private var privacy = false
    let lease: CoffeeLease
    @ObservedObject var session: AwakeSession

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VendorLogo(vendor: privacy ? "" : VendorLogo.forSession(lease.title) ?? "", fallback: icon, size: 16)
                .foregroundStyle(CoffeeTheme.accent).padding(.top, 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(privacy ? sourceKind : lease.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(privacy ? detail : lease.message ?? detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                if let progress = lease.progress {
                    ProgressView(value: progress).controlSize(.mini).accessibilityLabel("Task progress")
                }
            }
            Spacer(minLength: 4)
            Button { session.cancel(id: lease.id) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).help("Stop keeping awake for this task. The task keeps running.")
            .accessibilityLabel("Stop \(privacy ? sourceKind : lease.title)")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
    }

    private var icon: String {
        if lease.isScheduled { return "calendar" }
        return switch lease.source {
        case .manual: "cup.and.saucer.fill"
        case .agent: "sparkles"
        case .command: "terminal"
        case .application: "app"
        }
    }
    private var detail: String {
        let kind = lease.isScheduled ? scheduledUntil : sourceKind
        let display = lease.keepDisplayAwake ? "display on" : "display may sleep"
        return "\(kind) · \(display)"
    }
    private var sourceKind: String {
        switch lease.source {
        case .manual: "Your session"
        // Watched apps (Claude, ChatGPT) renew while busy; an app picked from the panel lasts until it quits.
        case .application: lease.expiresAt == nil ? "Until the app quits" : "While it’s busy"
        case .agent: "Agent"
        case .command: "Until the command finishes"
        }
    }
    private var scheduledUntil: String {
        guard let end = lease.expiresAt else { return "Scheduled" }
        return "Scheduled until \(end.formatted(date: Calendar.current.isDateInToday(end) ? .omitted : .abbreviated, time: .shortened))"
    }
}
