import AppKit
import BaristaCore
import SwiftUI

extension AccountProfile {
    static func cli(_ agent: HookAgent) -> Self? {
        switch agent {
        case .claude: .claude
        case .codex: .codex
        case .grok: .grok
        case .copilot: .copilot
        case .cursor: nil
        }
    }

    static func limits(_ plan: PlanLimits, followCodex: Bool) -> Self? {
        switch plan.agent {
        case .claude: plan.source == "Claude app" ? .claudeApp : .claude
        case .codex: followCodex || plan.source == "Codex" ? .codex : .chatGPT
        case .cursor: nil
        }
    }
}

/// A nickname identifies one login within a profile. For apps that do not expose
/// an account, it labels only the local profile. Neither value leaves this view layer.
struct AccountBadge: View {
    @ObservedObject var runtime: AppRuntime
    let profile: AccountProfile
    @State private var status: ProfileStatus?
    @State private var editing = false
    @State private var hovering = false
    @State private var reveal = false
    @State private var draft = ""
    @State private var generation = 0
    @State private var selected = false
    @Environment(\.controlActiveState) private var activity

    private struct Request: Equatable {
        let profile: AccountProfile
        let generation: Int
        let allowed: Bool
        let inspect: Bool
    }

    var body: some View {
        let allowed = !runtime.privacyMode && activity != .inactive
        if !runtime.privacyMode {
            let inspect = profile.shouldInspect(hovered: hovering, selected: selected, privateMode: !allowed)
            let request = Request(profile: profile, generation: generation, allowed: allowed, inspect: inspect)
            Group {
                if let status, allowed {
                    badge(status, key: profile.nicknameKey(for: status))
                } else {
                    Button { selected = true } label: {
                        Label(profile.title, systemImage: "person.crop.circle")
                            .foregroundStyle(.secondary).padding(.horizontal, 7).padding(.vertical, 4)
                            .background(.primary.opacity(0.045), in: Capsule())
                    }.buttonStyle(.plain).disabled(!allowed)
                        .accessibilityHint("Check this account and edit its nickname")
                }
            }
            .font(.caption)
            .onHover { over in hovering = over && allowed }
            .task(id: request) {
                guard request.allowed else { clear(); return }
                guard status == nil else { return }
                if runtime.isPreview || !profile.reportsIdentity {
                    status = .unavailable
                    return
                }
                guard request.inspect else { return }
                // Do not launch a provider when the page appears or the pointer passes over a label.
                if !selected {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                }
                defer { if !Task.isCancelled { selected = false } }
                if profile == .chatGPT && !runtime.hasSeparateProfile {
                    status = .signedOut
                    editing = selected
                    return
                }
                let task = Task.detached(priority: .utility) { request.profile.inspect() }
                let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
                guard !Task.isCancelled else { return }
                status = result
                if selected {
                    draft = UserDefaults.standard.string(forKey: profile.nicknameKey(for: result)) ?? ""
                    editing = true
                }
            }
            .onChange(of: runtime.isFetchingCodexLimits) { fetching in
                if !fetching && profile == .chatGPT { clear() }
            }
            .onDisappear { clear() }
        }
    }

    private func clear() {
        status = nil
        draft = ""
        editing = false
        hovering = false
        selected = false
        reveal = false
    }

    private func badge(_ status: ProfileStatus, key: String) -> some View {
        let nickname = UserDefaults.standard.string(forKey: key) ?? ""
        let label = nickname.isEmpty ? profile.title : nickname
        return Button {
            draft = nickname
            reveal = false
            editing = true
        } label: {
            Label(hovering && !editing ? detail(status, reveal: true) : label, systemImage: "person.crop.circle")
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(.primary.opacity(hovering ? 0.10 : 0.045), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(profile.title), account details and nickname")
        .popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 12) {
                Label(profile.title, systemImage: "person.crop.circle").font(.headline)
                HStack {
                    if case .signedIn = status {
                        Button { reveal.toggle() } label: {
                            Label(detail(status, reveal: reveal || hovering), systemImage: reveal ? "eye.slash" : "eye")
                                .lineLimit(2).truncationMode(.middle)
                        }
                        .buttonStyle(.plain).onHover { hovering = $0 }
                    } else {
                        Text(detail(status, reveal: false)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if profile.reportsIdentity {
                        Button { clear(); selected = true; generation += 1 } label: {
                            Label("Refresh account", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        }
                    }
                }
                if canName(status) {
                    TextField("Nickname", text: $draft, prompt: Text("Display name on this Mac"))
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: draft) { value in if value.count > 40 { draft = String(value.prefix(40)) } }
                    HStack {
                        Button("Clear") { draft = "" }.disabled(draft.isEmpty)
                        Spacer()
                        Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                        Button("Save") {
                            let name = AccountProfile.nickname(draft)
                            if name.isEmpty { UserDefaults.standard.removeObject(forKey: key) }
                            else { UserDefaults.standard.set(name, forKey: key) }
                            editing = false
                        }.keyboardShortcut(.defaultAction)
                    }
                }
            }.font(.callout).padding(16).frame(width: 325)
        }
    }

    private func canName(_ status: ProfileStatus) -> Bool {
        if case .signedIn = status { return true }
        return !profile.reportsIdentity || status == .noIdentity
    }

    private func detail(_ status: ProfileStatus, reveal: Bool) -> String {
        switch status {
        case .signedIn(let email): reveal ? email : "Signed in · Hover to reveal"
        case .signedOut: "Signed out"
        case .noIdentity: "Signed in · No email reported"
        case .unavailable: profile.reportsIdentity ? "Account unavailable" : "Local profile · Login not reported"
        }
    }
}
