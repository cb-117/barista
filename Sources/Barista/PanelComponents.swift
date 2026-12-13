import AppKit
import BaristaCore
import SwiftUI

struct NoticeBanner: View {
    let text: String
    var actionTitle: String? = nil
    var action: () -> Void = {}
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text(text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                if let actionTitle {
                    Button(actionTitle, action: action)
                        .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(CoffeeTheme.accent)
                }
            }
            Spacer(minLength: 0)
            Button(action: dismiss) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss notice")
        }
        .padding(10).background(CoffeeTheme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct UpdateBanner: View {
    let update: AvailableUpdate
    @ObservedObject var runtime: AppRuntime
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(CoffeeTheme.accent)
            Text(runtime.isInstallingUpdate ? "Updating to \(update.version)…" : "Barista \(update.version) is available")
                .font(.system(size: 11, weight: .medium))
            Spacer(minLength: 0)
            if runtime.isInstallingUpdate {
                ProgressView().controlSize(.small)
            } else {
                Button(runtime.canInstallUpdate ? "Update" : "Download") { runtime.installUpdate() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(CoffeeTheme.accent)
                    .help(runtime.canInstallUpdate ? "Install the update and relaunch Barista. Your sessions stop while it restarts." : "Open the download")
                Button { runtime.dismissUpdate() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss update")
            }
        }
        .padding(10).background(CoffeeTheme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct AgentSuggestionBanner: View {
    @ObservedObject var runtime: AppRuntime
    var body: some View {
        let names = ListFormatter.localizedString(byJoining: runtime.agentsToSuggest.map(\.displayName))
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(CoffeeTheme.accent)
            VStack(alignment: .leading, spacing: 6) {
                Text("Keep your Mac awake while \(names) \(runtime.agentsToSuggest.count == 1 ? "works" : "work")?").font(.system(size: 11, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Connect") { runtime.connectSuggestedAgents() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(CoffeeTheme.accent)
            }
            Spacer(minLength: 0)
            Button { runtime.dismissAgentSuggestion() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Not now")
        }
        .padding(10).background(CoffeeTheme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
    }
}

/// The last seven days of active time; click for History.
struct WeekSparkline: View {
    let days: [(date: Date, seconds: Int)]
    let accent: Color
    let action: () -> Void

    var body: some View {
        let peak = max(1, days.map(\.seconds).max() ?? 1)
        let total = days.reduce(0) { $0 + $1.seconds }
        Button(action: action) {
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last 7 days").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    Text(UsageReport.formatDuration(total)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }
                Spacer(minLength: 8)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(day.seconds > 0 ? accent.opacity(index == days.count - 1 ? 1 : 0.55) : Color.primary.opacity(0.12))
                            .frame(width: 9, height: max(3, 26 * CGFloat(day.seconds) / CGFloat(peak)))
                            .help("\(day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())): \(UsageReport.formatDuration(day.seconds))")
                    }
                }
                .frame(height: 26, alignment: .bottom)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help("Active time per day across your projects. Click for History.")
        .accessibilityLabel("Last 7 days: \(UsageReport.formatDuration(total)) active. Open History.")
    }
}
