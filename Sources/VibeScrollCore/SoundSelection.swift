import Foundation

/// Which sound to play for an event.
///
/// Three sources, one type: silence, one of macOS's built-in sounds, or a file
/// the user chose. Encoding lives here rather than in the settings layer so the
/// round trip through `UserDefaults` — the part that silently loses a user's
/// choice when it goes wrong — is directly testable.
public enum SoundSelection: Equatable, Hashable, Sendable {
    case silent
    /// A sound from `/System/Library/Sounds`, referenced by name. Costs nothing
    /// to ship, carries no licence question, and is already familiar.
    case system(String)
    /// A file the user picked. Copied into the app's own directory at pick
    /// time, so it cannot disappear from under the setting later.
    case custom(URL)
    /// A sound shipped inside the app bundle. Kept distinct from `system`
    /// rather than folded into it: `NSSound(named:)` happens to resolve both,
    /// but one set is Apple's and one is ours, and a picker that says otherwise
    /// is lying about where a sound came from.
    case bundled(String)
    /// A different clip each time, drawn from a folder of the user's own —
    /// the way a game unit answers an order with one of several lines rather
    /// than the same one every time. What is in the folder is theirs: nothing
    /// is shipped, so nothing has to be licensed. An empty folder is silence.
    case randomFromFolder

    /// The sounds macOS ships. Listed rather than discovered so the order is
    /// stable in the picker; the app filters out any the system cannot load,
    /// so a future macOS dropping one of these degrades quietly.
    public static let systemNames = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
        "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink",
    ]

    /// Sounds shipped in `Resources/Sounds/`. The farts and the lamb are cut
    /// from CC0 and public-domain recordings by `scripts/make-sounds.py`; the
    /// Mario clips were supplied by the repository owner. See NOTICE.md for
    /// each. Listed rather than discovered
    /// for the same reason as `systemNames`: the picker's order should not
    /// depend on how a directory happens to enumerate.
    ///
    /// Four lengths rather than four takes of the same thing — 0.26s and 1.77s
    /// are different alerts, and which one suits depends on how often it fires.
    public static let bundledNames = ["Fart 1", "Fart 2", "Fart 3", "Fart 4", "Lamb",
                                      "Mario 1", "Mario 2", "Mario 3"] + valorantNames

    /// Valorant voice lines, supplied by the repository owner like the Mario
    /// clips. Part of `bundledNames` — they ship and resolve the same way —
    /// but the picker lists them under their own heading, since thirteen
    /// numbered clips mixed into the rest would bury it.
    public static let valorantNames = (1...13).map { "Valorant \($0)" }

    /// File types a clip in the folder may be. Whatever `NSSound` plays;
    /// anything else in the folder — a stray `.DS_Store`, a note — is ignored.
    public static let clipExtensions: Set<String> = ["wav", "aiff", "aif", "caf", "mp3", "m4a", "aac"]

    /// The clips in a folder listing, in a stable order.
    public static func clips(in names: [String]) -> [String] {
        names.filter { clipExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
    }

    /// Which clip plays next: any of them, but never the one that just played
    /// when there is another to choose — the same line twice in a row is what
    /// makes variety sound like a loop. `sample` is 0..<1.
    public static func pickClip(from clips: [String], after last: String?, sample: Double) -> String? {
        let choices = clips.count > 1 ? clips.filter { $0 != last } : clips
        guard !choices.isEmpty else { return nil }
        let index = min(Int(sample * Double(choices.count)), choices.count - 1)
        return choices[max(0, index)]
    }

    // MARK: - Persistence

    public var encoded: String {
        switch self {
        case .silent: return "silent"
        case .system(let name): return "system:\(name)"
        case .bundled(let name): return "bundled:\(name)"
        case .randomFromFolder: return "folder"
        case .custom(let url): return "custom:\(url.path)"
        }
    }

    /// Decodes a stored value. Returns `nil` when there is nothing stored or
    /// the value is unusable, so the caller can apply its own default rather
    /// than a corrupt setting silently becoming silence.
    public static func decode(_ raw: String?) -> SoundSelection? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw == "silent" { return .silent }
        if let name = raw.dropPrefix("system:") {
            // An empty or unknown name is not a valid selection: it would
            // resolve to no sound while the picker showed a name.
            guard !name.isEmpty, systemNames.contains(name) else { return nil }
            return .system(name)
        }
        if let name = raw.dropPrefix("bundled:") {
            // A name dropped from a later build must not resolve to silence
            // while the picker still shows it.
            guard !name.isEmpty, bundledNames.contains(name) else { return nil }
            return .bundled(name)
        }
        if raw == "folder" { return .randomFromFolder }
        if let path = raw.dropPrefix("custom:") {
            guard path.hasPrefix("/") else { return nil }
            return .custom(URL(fileURLWithPath: path))
        }
        return nil
    }

    /// Label for the picker.
    public var displayName: String {
        switch self {
        case .silent: return String(localized: "None")
        case .system(let name): return name
        // The one bundled sound with a name that is a word rather than a
        // label, so it is the one worth reading in the app's language.
        case .bundled(let name):
            return name == "Lamb" ? String(localized: "sound.lamb", defaultValue: "Lamb") : name
        case .randomFromFolder: return String(localized: "Random from my folder")
        case .custom(let url): return url.deletingPathExtension().lastPathComponent
        }
    }

    public var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }
}

private extension String {
    /// The remainder after `prefix`, or `nil` if the string doesn't start with it.
    func dropPrefix(_ prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}
