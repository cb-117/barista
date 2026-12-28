import BaristaCore
import Foundation

/// barista:// links: what each one asks for, and that bad ones are ignored.
func linkChecks() {
    func link(_ text: String) -> BaristaLink? { BaristaLink(URL(string: text)!) }
    precondition(link("barista://start?minutes=60") == .start(seconds: 3600), "Start for an hour")
    precondition(link("barista://start?minutes=0") == .start(seconds: nil), "0 means until stopped")
    precondition(link("barista://start") == .start(seconds: nil), "No minutes means until stopped")
    precondition(link("BARISTA://START?minutes=15") == .start(seconds: 900), "Scheme and host ignore case")
    precondition(link("barista://start?minutes=-5") == nil, "No negative timers")
    precondition(link("barista://start?minutes=99999") == nil, "No more than a day")
    precondition(link("barista://start?minutes=1440") == .start(seconds: 86400) && link("barista://start?minutes=1441") == nil, "A day is the limit")
    precondition(link("barista://start?minutes=") == nil && link("barista://start?minutes") == nil, "Empty minutes do nothing")
    precondition(link("barista://start?minutes=abc") == nil, "Minutes must be a number")
    precondition(link("barista://stop") == .stop && link("barista://dashboard") == .dashboard, "Stop and windows")
    precondition(link("barista://format-disk") == nil && link("https://stop") == nil, "Unknown links do nothing")
    for known in [BaristaLink.start(seconds: 3600), .start(seconds: nil), .stop, .panel, .usage, .settings, .dashboard] {
        precondition(BaristaLink(known.url) == known, "Round trip: \(known)")
    }
    print("Passed the link check: start, stop, windows, limits, and unknown links.")
}
