import Foundation

struct Match: Equatable {
    var confidence: Confidence
    var reason: String
    var isShared = false
}

/// Decides whether a file name belongs to an app. Never touches the disk.
struct Matcher {
    let app: AppIdentity
    /// Every other installed app, so one app's files are never credited to another.
    let others: [AppIdentity]

    private let id: String
    private let names: [String]
    private let otherIDs: Set<String>
    private let otherNames: Set<String>
    private let otherGroups: Set<String>

    init(app: AppIdentity, others: [AppIdentity]) {
        self.app = app
        self.others = others
        id = app.bundleID.lowercased()
        names = app.names.map { $0.lowercased() }
        otherIDs = Set(others.map { $0.bundleID.lowercased() }).subtracting([id])
        otherNames = Set(others.flatMap { $0.names.map { $0.lowercased() } })
        otherGroups = Set(others.flatMap { $0.appGroups.map { $0.lowercased() } })
    }

    // MARK: Bundle IDs

    func matchID(_ entry: String) -> Match? {
        var stem = Self.stem(entry)
        if let team = app.teamID?.lowercased(), stem.hasPrefix(team + ".") { stem.removeFirst(team.count + 1) }
        guard !Self.isApple(stem) else { return nil }

        if stem == id { return Match(confidence: .high, reason: "Named after the app's bundle ID") }
        if belongsToOther(stem) { return nil }
        if app.privilegedHelperIDs.contains(where: { $0.lowercased() == stem }) {
            return Match(confidence: .high, reason: "Helper the app declares it installs")
        }

        let nested = app.nestedBundleIDs.map { $0.lowercased() }
        if stem.hasPrefix(id + ".") {
            let suffix = String(stem.dropFirst(id.count + 1))
            if nested.contains(stem) {
                return Match(confidence: .high, reason: "Named after a component inside the app")
            }
            if Self.knownSuffixes.contains(suffix) {
                return Match(confidence: .high, reason: "Bundle ID plus a standard helper suffix")
            }
            return Match(confidence: .medium, reason: "Name starts with the app's bundle ID")
        }
        // Bundled third-party parts (Sparkle, for example) keep their own IDs and
        // appear in many apps, so only parts from the same developer count.
        if nested.contains(stem), let vendor = app.vendor, stem.split(separator: ".").dropFirst().first.map(String.init) == vendor {
            return Match(confidence: .medium, reason: "Named after a component inside the app that others from this developer may also use",
                         isShared: true)
        }
        return nil
    }

    /// True when another installed app is a closer owner of this ID than ours.
    private func belongsToOther(_ stem: String) -> Bool {
        otherIDs.contains { other in
            (stem == other || stem.hasPrefix(other + ".")) && !(id.hasPrefix(other + ".") && (stem == id || stem.hasPrefix(id + ".")))
        }
    }

    // MARK: Group containers

    func matchGroup(_ entry: String) -> Match? {
        let name = entry.lowercased()
        guard !name.contains("com.apple.") else { return nil }
        if app.appGroups.contains(where: { $0.lowercased() == name }) {
            if otherGroups.contains(name) {
                return Match(confidence: .low, reason: "Shared with another installed app", isShared: true)
            }
            if containsOwnID(name) {
                return Match(confidence: .high, reason: "Group container declared by the app and named after it")
            }
            return Match(confidence: .medium, reason: "Group container declared by the app; the developer's other apps may use it",
                         isShared: true)
        }
        if otherGroups.contains(name) { return nil }
        if let team = app.teamID?.lowercased(), name.hasPrefix(team + ".") {
            return Match(confidence: .low, reason: "Belongs to the same developer, but the app does not declare it", isShared: true)
        }
        if containsOwnID(name) {
            return Match(confidence: .medium, reason: "Group container named after the app", isShared: true)
        }
        return nil
    }

    /// The bundle ID appears as whole dot-separated parts, not as part of a longer word.
    private func containsOwnID(_ name: String) -> Bool { ("." + name + ".").contains("." + id + ".") }

    // MARK: Names

    func matchName(_ entry: String) -> Match? {
        let stem = Self.stem(entry)
        guard !Self.systemNames.contains(stem), !Self.isApple(stem) else { return nil }
        if names.contains(stem) {
            if otherNames.contains(stem) {
                return Match(confidence: .low, reason: "Another installed app has the same name", isShared: true)
            }
            return Match(confidence: .medium, reason: "Has the same name as the app")
        }
        if otherNames.contains(stem) || otherIDs.contains(stem) { return nil }
        if stem == app.idTail {
            return Match(confidence: .low, reason: "Matches the last part of the bundle ID", isShared: true)
        }
        if hasNamePrefix(stem) {
            return Match(confidence: .low, reason: "Name only starts with the app's name; may be a different product", isShared: true)
        }
        return nil
    }

    func isVendorFolder(_ entry: String) -> Bool {
        entry.lowercased() == app.vendor && !Self.systemNames.contains(entry.lowercased())
    }

    /// Entries inside the developer's own folder, such as Google/Chrome for "Google Chrome".
    func matchInsideVendorFolder(_ entry: String) -> Match? {
        if let match = matchID(entry) { return match }
        let stem = Self.stem(entry)
        if let vendor = app.vendor, names.contains(vendor + " " + stem) {
            return Match(confidence: .medium, reason: "The app's folder inside its developer's folder")
        }
        return matchName(entry)
    }

    /// Names that prove little: hidden folders and ~/.config, often used by command-line tools.
    func matchWeakName(_ entry: String) -> Match? {
        let name = entry.lowercased()
        guard names.contains(name) || name == app.idTail else { return nil }
        return Match(confidence: .low, reason: "Same name as the app, but command-line tools often use this folder", isShared: true)
    }

    /// Crash reports look like Firefox-2026-01-31-120000.ips or Firefox_<UUID>.plist.
    func matchReport(_ entry: String) -> Match? {
        let name = entry.lowercased()
        for own in names where name.hasPrefix(own) {
            let rest = name.dropFirst(own.count)
            guard let separator = rest.first, separator == "-" || separator == "_" else { continue }
            let tail = rest.dropFirst()
            if tail.range(of: #"^(\d{4}-\d{2}-\d{2}|[0-9a-f]{8}-[0-9a-f]{4}-)"#, options: .regularExpression) != nil {
                return Match(confidence: .medium, reason: "Crash or diagnostic report for a process with the app's name")
            }
        }
        return nil
    }

    private func hasNamePrefix(_ stem: String) -> Bool {
        names.contains { name in
            name.count >= 4 && stem.hasPrefix(name) && stem.dropFirst(name.count).first.map { " -_.".contains($0) } == true
        }
    }

    // MARK: launchd

    /// - Parameter plist: the parsed contents, or nil if the file could not be read.
    func matchLaunchItem(_ entry: String, plist: [String: Any]?) -> Match? {
        guard !Self.isApple(Self.stem(entry)) else { return nil }
        let program = plist?["Program"] as? String ?? (plist?["ProgramArguments"] as? [String])?.first
        if let program {
            if program.hasPrefix(app.path + "/") {
                return Match(confidence: .high, reason: "Launches a program inside the app")
            }
            if others.contains(where: { program.hasPrefix($0.path + "/") }) { return nil }
        }
        let associated = plist?["AssociatedBundleIdentifiers"]
        let associatedIDs = associated as? [String] ?? (associated as? String).map { [$0] } ?? []
        if associatedIDs.contains(where: { $0.lowercased() == id }) {
            return Match(confidence: .high, reason: "Declares that it belongs to the app")
        }
        return matchID(entry) ?? (plist?["Label"] as? String).flatMap(matchID)
    }

    // MARK: Helpers

    static func isApple(_ stem: String) -> Bool { stem == "com.apple" || stem.hasPrefix("com.apple.") }

    /// Lowercased name without the endings macOS adds to a bundle ID.
    static func stem(_ entry: String) -> String {
        var name = entry.lowercased()
        for ending in knownEndings where name.hasSuffix(ending) && name.count > ending.count {
            name.removeLast(ending.count)
            break
        }
        // Per-machine preferences: <bundle ID>.<hardware UUID>.plist
        if let range = name.range(of: #"\.[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$"#, options: .regularExpression) {
            name.removeSubrange(range)
        }
        return name
    }

    private static let knownEndings = [".plist", ".savedstate", ".binarycookies", ".bom", ".sfl", ".sfl2", ".sfl3", ".sfl4", ".app"]
    private static let knownSuffixes: Set<String> = ["shipit", "helper", "helper.renderer", "helper.gpu", "helper.plugin"]

    /// Folders macOS itself owns. An app that happens to share the name must not claim them.
    static let systemNames: Set<String> = [
        "addressbook", "animoji", "apple", "applepushservice", "assistant", "audio", "baseband", "btserver", "byhost",
        "callhistorydb", "callhistorytransactions", "clouddocs", "cloudkit", "colorsync", "controlcenter",
        "crashreporter", "desktop pictures", "diagnosticreports", "directoryservice", "diskimages", "dock", "facetime",
        "fileprovider", "geoservices", "icloud", "ilifemediabrowser", "knowledge", "logging", "loginwindow", "metadata",
        "mobilesync", "opendirectory", "passkit", "proapps", "quick look", "script editor", "spotlight", "syncservices",
        "systemconfiguration", "windowserver", "xsan",
    ]
}
