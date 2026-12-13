import AppIntents
import BaristaCore
import SwiftUI
import WidgetKit

/// A Control Center and menu-bar control: on keeps your Mac awake for an hour, off stops your timer.
@available(macOS 26.0, *)
struct KeepAwakeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "BaristaKeepAwake", provider: KeepAwakeValue()) { isOn in
            ControlWidgetToggle("Keep Awake", isOn: isOn, action: SetKeepAwakeIntent()) { on in
                Label(on ? "Awake" : "Can sleep", systemImage: on ? "cup.and.saucer.fill" : "cup.and.saucer")
            }
            .tint(Color(red: 0.78, green: 0.35, blue: 0.17))
        }
        .displayName("Keep Mac Awake")
        .description("Keep your Mac awake for an hour, or stop your timer.")
    }
}

@available(macOS 26.0, *)
struct KeepAwakeValue: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool {
        let store = WidgetStore.shared(appGroup: Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String)
        return store?.load()?.timer != nil
    }
}

@available(macOS 26.0, *)
struct SetKeepAwakeIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Keep Mac Awake"
    @Parameter(title: "Keep awake") var value: Bool
    func perform() async throws -> some IntentResult {
        await openBarista(value ? .start(seconds: 3600) : .stop)
        return .result()
    }
}
