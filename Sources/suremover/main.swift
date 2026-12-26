import Foundation
import RemoverCore

let usage = """
Usage: suremover <app> [options]
       suremover --list

Finds the files that belong to an app. It only reads; it never deletes anything.

<app> is a path, a name or a bundle ID:
  suremover "/Applications/Firefox.app"
  suremover firefox
  suremover org.mozilla.firefox

Options:
  --sizes            Measure disk space (slower; macOS may ask for permission)
  --min <level>      Show only matches of at least this level: low, medium, high
  --json             Print the report as JSON
  --list             List installed apps
  -h, --help         Show this help
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }

func tilde(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

func findApp(_ query: String, _ scanner: RemoverCore.Scanner) -> URL {
    let path = (query as NSString).expandingTildeInPath
    if path.lowercased().hasSuffix(".app") || path.lowercased().hasSuffix(".app/"), FileManager.default.fileExists(atPath: path) {
        return URL(fileURLWithPath: path)
    }
    let wanted = query.lowercased()
    let matches = scanner.installedApps().filter { app in
        app.bundleID.lowercased() == wanted || app.names.contains { $0.lowercased() == wanted }
    }
    switch matches.count {
    case 0: fail("No installed app matches \"\(query)\". Try --list, or give the full path.")
    case 1: return URL(fileURLWithPath: matches[0].path)
    default: fail("Several apps match \"\(query)\". Give the full path:\n" + matches.map { "  " + $0.path }.joined(separator: "\n"))
    }
}

var query: String?
var json = false, sizes = false, list = false
var minimum = Confidence.low
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "-h", "--help": print(usage); exit(0)
    case "--json": json = true
    case "--sizes": sizes = true
    case "--list": list = true
    case "--min":
        guard !arguments.isEmpty, let level = Confidence(rawValue: arguments.removeFirst()) else {
            fail("--min needs low, medium or high")
        }
        minimum = level
    case _ where argument.hasPrefix("-"): fail("Unknown option \(argument)\n\n\(usage)")
    case _ where query != nil: fail("Give one app at a time. Put names with spaces in quotes.")
    default: query = argument
    }
}

let scanner = RemoverCore.Scanner()
if list {
    for app in scanner.installedApps() { print("\(app.displayName)  \(app.bundleID)  \(tilde(app.path))") }
    exit(0)
}
guard let query else { print(usage); exit(1) }

do {
    let report = try scanner.scan(findApp(query, scanner), measureSizes: sizes).filtered(minimum: minimum)
    if json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
        exit(0)
    }

    let app = report.app
    print("\(app.displayName) \(app.version ?? "")  (\(app.bundleID))")
    for warning in report.warnings { print("WARNING: \(warning)") }
    for level in Confidence.allCases.reversed() {
        let items = report.items.filter { $0.confidence == level }
        guard !items.isEmpty else { continue }
        let heading = switch level {
        case .high: "HIGH: belongs to the app"
        case .medium: "MEDIUM: probably the app's, check first"
        case .low: "LOW: a guess, may belong to something else"
        }
        print("\n\(heading)")
        for item in items {
            var tags = [item.category.rawValue]
            if item.requiresAdmin { tags.append("needs admin") }
            if item.isShared { tags.append("may be shared") }
            if sizes { tags.append(item.size.map(bytes) ?? "size unknown") }
            print("  \(tilde(item.path))\n      \(item.reason) [\(tags.joined(separator: ", "))]")
        }
    }
    if !report.unreadable.isEmpty {
        print("\nCould not read these folders, so results may be incomplete:")
        for path in report.unreadable { print("  \(tilde(path))") }
        print("Give your terminal Full Disk Access in System Settings > Privacy & Security to include them.")
    }
    print("\n\(report.items.count) items found. Nothing was changed.")
} catch {
    fail("\(error)")
}
