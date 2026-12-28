import AppKit
import BaristaCore
import Charts
import SwiftUI

struct InsightsView: View {
    @ObservedObject var runtime: AppRuntime
    @AppStorage("privacyMode") private var privacy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                limits
                Text("Each mark shows the share of the plan window that has elapsed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(24).frame(maxWidth: 980).frame(maxWidth: .infinity)
        }
    }

    private var limits: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Plan capacity").font(.title2.weight(.semibold))
                Spacer()
                if runtime.isRefreshingUsage { ProgressView().controlSize(.small) }
                else { Button("Refresh") { runtime.refreshLimits() }.buttonStyle(.link) }
            }
            ForEach((runtime.usage?.limits ?? []).filter { $0.agent != .cursor }, id: \.agent) { plan in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        VendorLogo(vendor: VendorLogo.vendor(plan.agent), fallback: AgentStyle.symbol(plan.agent), size: 16)
                        Text(planTitle(plan)).font(.headline)
                        if let profile = AccountProfile.limits(plan) {
                            AccountBadge(runtime: runtime, profile: profile).id(profile)
                        }
                        if !privacy, let name = plan.plan { Text(name).font(.caption).foregroundStyle(.secondary) }
                    }
                    if plan.available, !plan.windows.isEmpty {
                        ForEach(plan.windows, id: \.id) { window in LimitCard(window: window, color: AgentStyle.color(plan.agent)) }
                    } else {
                        UnavailableCard(text: unavailableText(plan.agent))
                    }
                }
            }
            ForEach([HookAgent.copilot, .grok], id: \.self) { agent in
                HStack(spacing: 9) {
                    VendorLogo(vendor: VendorLogo.vendor(agent), fallback: "terminal", size: 16)
                    Text(agent.displayName).font(.headline)
                    Spacer()
                    Text("Session tracking only").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func planTitle(_ plan: PlanLimits) -> String {
        switch plan.agent {
        case .claude: "Claude"
        case .codex: "ChatGPT"
        case .cursor: "Cursor"
        }
    }
    private func unavailableText(_ agent: UsageAgent) -> String {
        switch agent {
        case .claude where runtime.claudeNeedsPermission: "Barista needs your permission to read Claude Code’s login. Allow access under Agents → Accounts."
        case .claude where runtime.claudeAccountLimits && runtime.claudeAccount == .expired:
            "Claude Code’s login has expired. Open Claude Code to renew it, or sign in again under Agents → Accounts."
        case .codex where runtime.codexAccountLimits && runtime.codexAccount == .expired:
            "Codex’s login has expired. Open Codex to renew it."
        case .claude: "No data yet. Turn on Claude under Agents → Accounts, or run Claude Code once."
        case .codex: "No data yet. Turn on ChatGPT under Agents → Accounts, or run Codex once."
        case .cursor: "Cursor doesn’t share plan limits with other apps."
        }
    }

}

/// One limit window: big percentage on the left, a wide bar with the pace mark and a reset chip.
private struct LimitCard: View {
    let window: LimitWindow
    let color: Color

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(window.label).font(.callout).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(window.usedPercent.rounded()))%").font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("used").font(.caption).foregroundStyle(.secondary)
                }
                if let projected = window.projectedPercent {
                    Text("On pace for \(Int(projected))%")
                        .font(.caption).foregroundStyle(window.pace == "over" ? .orange : .secondary)
                }
            }
            .frame(width: 140, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 6)
                        .fill(fill.opacity(0.75))
                        .frame(width: geometry.size.width * min(1, window.usedPercent / 100))
                    if let elapsed = window.elapsedPercent {
                        Rectangle().fill(Color.primary).frame(width: 2, height: geometry.size.height + 6)
                            .offset(x: geometry.size.width * min(1, elapsed / 100) - 1)
                            .help("Where even use would be by now")
                    }
                    if let reset = window.resetsAt {
                        HStack {
                            Spacer()
                            Label(Self.left(reset), systemImage: "arrow.clockwise")
                                .font(.caption.weight(.medium)).monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(.white)
                                .padding(.trailing, 6)
                        }
                    }
                }
            }
            .frame(height: 28)
            .accessibilityLabel("Remaining capacity")
            .accessibilityValue("\(max(0, Int(100 - window.usedPercent))) percent")
        }
        .safeAreaInset(edge: .bottom, alignment: .leading) {
            if let date = window.limitAt {
                Text("Projected exhaustion \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private var fill: Color { window.usedPercent >= 95 ? .red : window.pace == "over" ? .orange : color }
    static func left(_ date: Date) -> String {
        let seconds = max(0, date.timeIntervalSinceNow)
        return Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }
}

private struct UnavailableCard: View {
    let text: String
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Each agent's mark and color, used across usage views.
enum AgentStyle {
    static func color(_ agent: UsageAgent) -> Color {
        switch agent {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: .teal
        case .cursor: .indigo
        }
    }
    static func symbol(_ agent: UsageAgent) -> String {
        switch agent {
        case .claude: "asterisk"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .cursor: "cursorarrow.rays"
        }
    }
}
