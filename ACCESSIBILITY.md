# Accessibility in Barista

Starting a timer, finding what is keeping a computer awake and stopping a session should work with a keyboard and assistive technology. Our aim is to communicate status in text, keep focus visible, respect reduced motion and avoid requiring a precise pointer gesture.

## Ways to use Barista

| Environment | Available controls |
| --- | --- |
| macOS 13 and later | Open the app from Finder. Use **⌘K** for search, the arrow keys and Return to choose an action, Escape to close search, **⌘0** for the sidebar and **⌘,** for Settings. |
| Windows 10 and 11 | Use the notification area, the WebView2 dashboard where available or the CLI. |
| Linux | Use a desktop tray that supports StatusNotifierItem, the read-only browser dashboard or the CLI. |
| iPhone and Apple Watch | The companion source preview targets iOS 18 and watchOS 11. It requires a paired desktop and a relay. |
| Website | Download links work without JavaScript. The page respects reduced motion. |

On Mac, the panel and Dashboard both offer buttons for timers. Pressing and holding the cup is optional. Account labels can be selected to show details without relying on hover. For a text-only view, use `barista status`. The [agent guide](docs/AGENTS.md) explains how to locate the CLI.

## Known limitations

Visual checks cover light and dark appearance, short windows and a scrolling prompt table. That does not establish screen reader support. VoiceOver, Narrator, Orca, keyboard-only use, high contrast, large text and physical Watch controls still need end-to-end testing. Charts and the activity heat map can be difficult to navigate. Use the usage tables or `barista usage --json` for underlying figures. Initial phone pairing uses a visual QR code.

## Report a barrier

[Open an accessibility report](https://github.com/cb-117/barista/issues/new?template=accessibility.yml). Describe what you wanted to do, the control or page involved, what happened and what would have helped. Include assistive technology and settings only if you wish. You do not need to provide medical information or a recording.

If the issue reveals private information, use the [private security channel](SECURITY.md) instead.
