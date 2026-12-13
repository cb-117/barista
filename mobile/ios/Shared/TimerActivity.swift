import ActivityKit
import Foundation

struct TimerActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let tasks: Int
        let endsAt: Date?
    }
}
