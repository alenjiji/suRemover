import Foundation

/// How entries in a folder are named, which decides the rules that apply there.
struct MatchRules: OptionSet {
    let rawValue: Int
    /// Entries named after bundle IDs. Applies in every location that lists it.
    static let ids = MatchRules(rawValue: 1)
    /// Entries named after the app or its developer.
    static let names = MatchRules(rawValue: 2)
    /// Shared group containers.
    static let groups = MatchRules(rawValue: 4)
    /// launchd property lists, whose contents are checked as well.
    static let launchd = MatchRules(rawValue: 8)
    /// Crash and diagnostic reports: the process name followed by a date or UUID.
    static let reports = MatchRules(rawValue: 16)
    /// Hidden files and folders in the home folder.
    static let dotfiles = MatchRules(rawValue: 32)
    /// A folder of plain tool folders such as ~/.config, where names prove little.
    static let weakNames = MatchRules(rawValue: 64)
}

struct Location {
    let url: URL
    let category: Category
    let rules: MatchRules
}

/// Where to look. Tests point this at a temporary folder.
public struct ScanEnvironment: Sendable {
    public var home: URL
    public var root: URL
    /// Per-user cache and temporary folders under /var/folders.
    public var darwinFolders: [URL]

    public init(home: URL, root: URL, darwinFolders: [URL] = []) {
        self.home = home
        self.root = root
        self.darwinFolders = darwinFolders
    }

    public static var current: ScanEnvironment {
        .init(home: FileManager.default.homeDirectoryForCurrentUser, root: URL(fileURLWithPath: "/"),
              darwinFolders: [_CS_DARWIN_USER_CACHE_DIR, _CS_DARWIN_USER_TEMP_DIR].compactMap(confstrURL))
    }

    var appFolders: [URL] {
        [root.appendingPathComponent("Applications"), home.appendingPathComponent("Applications")]
    }

    var locations: [Location] {
        func user(_ path: String, _ category: Category, _ rules: MatchRules) -> Location {
            // Appending an empty path would leave a double slash in every result.
            Location(url: path.isEmpty ? home : home.appendingPathComponent(path), category: category, rules: rules)
        }
        func system(_ path: String, _ category: Category, _ rules: MatchRules) -> Location {
            Location(url: root.appendingPathComponent(path), category: category, rules: rules)
        }
        return [
            user("Library/Application Support", .support, [.ids, .names]),
            user("Library/Application Support/CrashReporter", .logs, [.reports]),
            user("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments", .state, [.ids]),
            user("Library/Caches", .caches, [.ids, .names]),
            user("Library/Caches/com.apple.nsurlsessiond/Downloads", .caches, [.ids]),
            user("Library/Preferences", .preferences, [.ids, .names]),
            user("Library/Preferences/ByHost", .preferences, [.ids]),
            user("Library/Containers", .containers, [.ids]),
            user("Library/Group Containers", .groupContainers, [.groups]),
            user("Library/Application Scripts", .scripts, [.ids, .groups]),
            user("Library/HTTPStorages", .web, [.ids]),
            user("Library/WebKit", .web, [.ids]),
            user("Library/Cookies", .web, [.ids]),
            user("Library/Saved Application State", .state, [.ids]),
            user("Library/Logs", .logs, [.ids, .names]),
            user("Library/Logs/DiagnosticReports", .logs, [.reports]),
            user("Library/LaunchAgents", .launchItems, [.launchd]),
            user("", .home, [.dotfiles]),
            user(".config", .home, [.weakNames]),
            user(".cache", .home, [.weakNames]),
            user(".local/share", .home, [.weakNames]),
            system("Library/Application Support", .support, [.ids, .names]),
            system("Library/Caches", .caches, [.ids, .names]),
            system("Library/Preferences", .preferences, [.ids, .names]),
            system("Library/Logs", .logs, [.ids, .names]),
            system("Library/Logs/DiagnosticReports", .logs, [.reports]),
            system("Library/LaunchAgents", .launchItems, [.launchd]),
            system("Library/LaunchDaemons", .launchItems, [.launchd]),
            system("Library/PrivilegedHelperTools", .helpers, [.ids]),
            system("private/var/db/receipts", .receipts, [.ids]),
        ] + darwinFolders.map { Location(url: $0, category: .caches, rules: [.ids]) }
    }

    private static func confstrURL(_ name: Int32) -> URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(name, &buffer, buffer.count) > 0 else { return nil }
        return URL(fileURLWithPath: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
    }
}
