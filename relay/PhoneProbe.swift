// Synthetic phone client for the portable interoperability check. No keychain or network.
import BaristaShared
import Foundation

@main
struct PhoneProbe {
    static func main() throws {
        var peer = try PairedDevice.scan(readLine() ?? "")
        var revision = ""
        for command in [PhoneCommand.status, .start(minutes: 15), .extend(minutes: 30), .stopTimer, .stopAll] {
            let packet = try peer.request(command, revision: revision)
            FileHandle.standardOutput.write(Data((packet.data.base64EncodedString() + "\n").utf8))
            guard let line = readLine(), let reply = Data(base64Encoded: line) else { throw PhoneError.invalid }
            let state = try peer.open(reply, for: packet)
            guard !state.rejected, state.control else { throw PhoneError.denied }
            switch command {
            case .status, .stopTimer:
                guard state.snapshot.tasks.count == 1, state.snapshot.timer == nil else { throw PhoneError.invalid }
            case .start, .extend:
                guard state.snapshot.timer?.endsAt != nil else { throw PhoneError.invalid }
            case .stopAll:
                guard !state.snapshot.awake else { throw PhoneError.invalid }
            default: throw PhoneError.invalid
            }
            revision = state.revision
            peer.counter = packet.request.counter
        }
    }
}
