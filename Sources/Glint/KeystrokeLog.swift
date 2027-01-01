import AppKit

// the keys of one recording, with modifiers kept open for as long as they are held on their own
struct KeystrokeLog {
    private(set) var entries: [VideoKeystroke] = []
    private var held: VideoKeystroke?
    private var modifiers: NSEvent.ModifierFlags = []

    mutating func press(_ text: String, modifiers: NSEvent.ModifierFlags, at time: Double, isRepeat: Bool = false) {
        // a key held down stays one press
        if isRepeat, entries.last?.text == text { entries[entries.count - 1].releaseTime = time; return }
        release(at: time)
        entries.append(.init(time: time, text: text, isShortcut: Self.isShortcut(modifiers)))
    }

    // a nil press time follows the keys without showing them, a release always counts
    mutating func change(to flags: NSEvent.ModifierFlags, pressedAt time: Double?, releasedAt end: Double) {
        let flags = flags.intersection([.control, .option, .shift, .command])
        // caps lock and the second of a pair change nothing here
        guard flags != modifiers else { return }
        let previous = modifiers
        modifiers = flags
        let added = !flags.subtracting(previous).isEmpty
        // a key already used in a shortcut does not come back on its own
        let shows = !flags.isEmpty && (added || held != nil)
        if !added { release(at: end) }
        guard shows, let time else { return }
        release(at: time)
        held = .init(time: time, text: Self.symbols(flags), isShortcut: Self.isShortcut(flags))
    }

    // modifiers down when recording stops are left out when they belong to the shortcut that stops it
    mutating func end(at time: Double, stopShortcut: String?) {
        guard let last = held, stopShortcut?.hasPrefix(last.text) == true else { release(at: time); return }
        var start: Double? = last.time
        held = nil
        while let time = start, let last = entries.last, last.releaseTime == time {
            entries.removeLast()
            start = last.time
        }
    }

    func shown(at time: Double, onlyShortcuts: Bool) -> VideoKeystroke.Look? {
        if var held, !onlyShortcuts || held.isShortcut {
            held.releaseTime = .infinity
            return held.look(at: time, after: entries.last { !onlyShortcuts || $0.isShortcut })
        }
        return entries.shown(at: time, onlyShortcuts: onlyShortcuts)
    }

    private mutating func release(at time: Double) {
        guard var key = held else { return }
        held = nil
        key.releaseTime = max(key.time, time)
        entries.append(key)
    }

    private static func isShortcut(_ flags: NSEvent.ModifierFlags) -> Bool {
        !flags.isDisjoint(with: [.control, .option, .command])
    }

    static func symbols(_ flags: NSEvent.ModifierFlags) -> String {
        (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
    }
}
