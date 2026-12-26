import Foundation
import Testing
@testable import RemoverCore

/// A throwaway disk with fake apps and fake Library folders.
final class FakeDisk {
    let base: URL
    var home: URL { base.appendingPathComponent("home") }
    private var signatures: [String: SignatureInfo] = [:]

    init() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("suRemoverTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    @discardableResult
    func app(_ file: String, id: String?, name: String? = nil, executable: String? = nil, in folder: String = "Applications",
             signature: SignatureInfo = .init()) throws -> URL {
        let url = base.appendingPathComponent(folder).appendingPathComponent(file)
        var info: [String: Any] = [:]
        info["CFBundleIdentifier"] = id
        info["CFBundleName"] = name
        info["CFBundleExecutable"] = executable
        try plist(info, at: url.appendingPathComponent("Contents/Info.plist"))
        signatures[url.path] = signature
        return url
    }

    func plist(_ contents: [String: Any], at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0).write(to: url)
    }

    /// Creates folders, or files for names with a known file ending.
    func make(_ paths: String...) throws {
        for path in paths {
            let url = base.appendingPathComponent(path)
            if ["plist", "ips", "bom", "sfl3"].contains(url.pathExtension) {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("x".utf8).write(to: url)
            } else {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
    }

    func scan(_ app: URL, measureSizes: Bool = false) throws -> Result {
        let known = signatures
        let scanner = Scanner(environment: ScanEnvironment(home: home, root: base),
                              reader: AppReader { known[$0.path] ?? .init() })
        return Result(report: try scanner.scan(app, measureSizes: measureSizes), base: base.path + "/")
    }

    struct Result {
        let report: ScanReport
        let base: String
        func item(_ path: String) -> FoundItem? { report.items.first { $0.path == base + path } }
        subscript(_ path: String) -> Confidence? { item(path)?.confidence }
    }
}

private let support = "home/Library/Application Support/"
private let caches = "home/Library/Caches/"

@Suite struct ScannerTests {
    let disk: FakeDisk
    init() throws { disk = try FakeDisk() }

    private func vsCode() throws -> URL {
        try disk.app("Visual Studio Code.app", id: "com.microsoft.VSCode", name: "Code", executable: "Code")
    }

    @Test func findsFilesNamedAfterTheBundleID() throws {
        let app = try vsCode()
        let paths = [
            caches + "com.microsoft.VSCode", caches + "com.microsoft.VSCode.ShipIt",
            "home/Library/Preferences/com.microsoft.VSCode.plist",
            "home/Library/Preferences/ByHost/com.microsoft.VSCode.01234567-89AB-CDEF-0123-456789ABCDEF.plist",
            "home/Library/Saved Application State/com.microsoft.VSCode.savedState",
            "home/Library/Containers/com.microsoft.vscode", "private/var/db/receipts/com.microsoft.VSCode.bom",
        ]
        for path in paths { try disk.make(path) }
        let result = try disk.scan(app)
        for path in paths { #expect(result[path] == .high, "\(path)") }
        #expect(result["Applications/Visual Studio Code.app"] == .high)
        #expect(result.report.items.count == paths.count + 1)
    }

    /// Real case: VS Code keeps its data in "Code" and "~/.vscode".
    @Test func findsFoldersThatUseTheInternalName() throws {
        let app = try vsCode()
        try disk.make(support + "Code", "home/.vscode")
        let result = try disk.scan(app)
        #expect(result[support + "Code"] == .medium)
        #expect(result["home/.vscode"] == .low)
        #expect(!result.report.items.contains { $0.path.contains("//") })
    }

    /// Real case: the Claude command-line tool is a different product.
    @Test func similarNamesAreOnlyGuesses() throws {
        let app = try disk.app("Claude.app", id: "com.anthropic.claudefordesktop", name: "Claude")
        try disk.make(caches + "claude-cli-nodejs", "home/.claude", support + "Claude", support + "Claudette")
        let result = try disk.scan(app)
        #expect(result[caches + "claude-cli-nodejs"] == .low)
        #expect(result["home/.claude"] == .low)
        #expect(result[support + "Claude"] == .medium)
        #expect(result[support + "Claudette"] == nil)
    }

    @Test func anIDThatOnlyStartsTheSameIsADifferentApp() throws {
        let app = try vsCode()
        try disk.make(caches + "com.microsoft.VSCodeInsiders", caches + "com.microsoft.VSCode.Unknown")
        let result = try disk.scan(app)
        #expect(result[caches + "com.microsoft.VSCodeInsiders"] == nil)
        #expect(result[caches + "com.microsoft.VSCode.Unknown"] == .medium)
    }

    @Test func neverClaimsAnotherInstalledAppsFiles() throws {
        let basic = try disk.app("Foo.app", id: "com.acme.Foo")
        let pro = try disk.app("Foo Pro.app", id: "com.acme.Foo.Pro")
        try disk.make(caches + "com.acme.Foo", caches + "com.acme.Foo.Pro", caches + "com.acme.Foo.Pro.ShipIt",
                      support + "Foo", support + "Foo Pro")
        let first = try disk.scan(basic)
        #expect(first[caches + "com.acme.Foo"] == .high)
        #expect(first[caches + "com.acme.Foo.Pro"] == nil)
        #expect(first[caches + "com.acme.Foo.Pro.ShipIt"] == nil)
        #expect(first[support + "Foo Pro"] == nil)
        let second = try disk.scan(pro)
        #expect(second[caches + "com.acme.Foo.Pro.ShipIt"] == .high)
        #expect(second[caches + "com.acme.Foo"] == nil)
        #expect(second[support + "Foo"] == nil)
    }

    @Test func aSecondCopyMakesEverythingLow() throws {
        let app = try disk.app("Foo.app", id: "com.acme.Foo")
        try disk.app("Foo old.app", id: "com.acme.Foo")
        try disk.make(caches + "com.acme.Foo")
        let result = try disk.scan(app)
        #expect(result[caches + "com.acme.Foo"] == .low)
        #expect(result.item(caches + "com.acme.Foo")?.isShared == true)
        #expect(result["Applications/Foo.app"] == .high)
        #expect(result.report.warnings.count == 1)
    }

    @Test func groupContainers() throws {
        let app = try disk.app("Chat.app", id: "net.chat.Chat", signature: .init(
            teamID: "TEAM123456", appGroups: ["group.net.chat.Chat.shared", "group.net.chat.family", "group.net.chat.common"]))
        try disk.app("Chat Business.app", id: "net.chat.Business", signature: .init(
            teamID: "TEAM123456", appGroups: ["group.net.chat.common", "TEAM123456.business"]))
        let groups = "home/Library/Group Containers/"
        try disk.make(groups + "group.net.chat.Chat.shared", groups + "group.net.chat.family", groups + "group.net.chat.common",
                      groups + "TEAM123456.other", groups + "TEAM123456.business", groups + "group.com.apple.notes")
        let result = try disk.scan(app)
        #expect(result[groups + "group.net.chat.Chat.shared"] == .high)
        #expect(result[groups + "group.net.chat.family"] == .medium)
        #expect(result[groups + "group.net.chat.common"] == .low)
        #expect(result[groups + "TEAM123456.other"] == .low)
        #expect(result[groups + "TEAM123456.business"] == nil)
        #expect(result[groups + "group.com.apple.notes"] == nil)
    }

    @Test func componentsInsideTheApp() throws {
        let app = try disk.app("Foo.app", id: "com.acme.Foo")
        for (file, id) in [("PlugIns/Share.appex", "com.acme.Foo.Share"), ("XPCServices/Sync.xpc", "com.acme.Sync"),
                           ("Frameworks/Sparkle.framework/Updater.app", "org.sparkle-project.Sparkle")] {
            try disk.plist(["CFBundleIdentifier": id], at: app.appendingPathComponent("Contents/\(file)/Contents/Info.plist"))
        }
        try disk.make("home/Library/Containers/com.acme.Foo.Share", caches + "com.acme.Sync", caches + "org.sparkle-project.Sparkle")
        let result = try disk.scan(app)
        #expect(result["home/Library/Containers/com.acme.Foo.Share"] == .high)
        #expect(result[caches + "com.acme.Sync"] == .medium)
        #expect(result[caches + "org.sparkle-project.Sparkle"] == nil)
    }

    @Test func launchItemsAreMatchedByWhatTheyRun() throws {
        let app = try disk.app("Foo.app", id: "com.acme.Foo")
        let other = try disk.app("Bar.app", id: "com.acme.Bar")
        let agents = "home/Library/LaunchAgents/"
        func agent(_ name: String, _ contents: [String: Any]) throws {
            try disk.plist(contents, at: disk.base.appendingPathComponent(agents + name))
        }
        try agent("odd.name.plist", ["ProgramArguments": [app.path + "/Contents/MacOS/agent"]])
        try agent("com.acme.Foo.fake.plist", ["Program": other.path + "/Contents/MacOS/agent"])
        try agent("associated.plist", ["AssociatedBundleIdentifiers": "com.acme.Foo"])
        try agent("unrelated.plist", ["Program": "/usr/bin/true"])
        let result = try disk.scan(app)
        #expect(result[agents + "odd.name.plist"] == .high)
        #expect(result[agents + "associated.plist"] == .high)
        #expect(result[agents + "com.acme.Foo.fake.plist"] == nil)
        #expect(result[agents + "unrelated.plist"] == nil)
    }

    @Test func prefersTheAppsPartOfADeveloperFolder() throws {
        let app = try disk.app("Google Chrome.app", id: "com.google.Chrome")
        try disk.make(support + "Google/Chrome", support + "Google/DriveFS", caches + "Google/Other")
        let result = try disk.scan(app)
        #expect(result[support + "Google/Chrome"] == .medium)
        #expect(result[support + "Google/DriveFS"] == nil)
        #expect(result[support + "Google"] == nil)
        #expect(result[caches + "Google"] == .low)
        #expect(result.item(caches + "Google")?.isShared == true)
    }

    @Test func neverClaimsSystemFolders() throws {
        let app = try disk.app("Dock.app", id: "com.acme.Dock")
        try disk.make(support + "Dock", caches + "com.apple.dock", "home/Library/Preferences/com.apple.dock.plist")
        #expect(try disk.scan(app).report.items.count == 1)
    }

    @Test func crashReports() throws {
        let app = try disk.app("Foo.app", id: "com.acme.Foo")
        let reports = "home/Library/Logs/DiagnosticReports/"
        try disk.make(reports + "Foo-2026-01-31-120000.ips", reports + "Foo-Bar-2026-01-31-120000.ips", reports + "Food-2026-01-31-120000.ips")
        let result = try disk.scan(app)
        #expect(result[reports + "Foo-2026-01-31-120000.ips"] == .medium)
        #expect(result.report.items.count == 2)
    }

    @Test func reportsFoldersItCannotRead() throws {
        let app = try disk.app("Foo.app", id: "com.acme.Foo")
        try disk.make(caches + "com.acme.Foo")
        let folder = disk.base.appendingPathComponent(caches).path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        #expect(try disk.scan(app).report.unreadable.map { $0 + "/" } == [disk.base.path + "/" + caches])
    }

    @Test func followsALinkToTheApp() throws {
        let app = try disk.app("Foo.app", id: "com.acme.Foo", in: "Library/Application Support/Acme")
        try disk.make("Applications")
        let link = disk.base.appendingPathComponent("Applications/Foo.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        // The result must be the same whichever of the two is scanned.
        for url in [link, app] {
            let result = try disk.scan(url)
            #expect(result["Applications/Foo.app"] == .high)
            #expect(result["Library/Application Support/Acme/Foo.app"] == .high)
            #expect(result.report.items.count == 2)
            #expect(result.report.warnings.isEmpty)
        }
    }

    @Test func rejectsThingsThatAreNotUsableApps() throws {
        try disk.make("Applications/Folder")
        #expect(throws: AppReadError.self) { try disk.scan(disk.base.appendingPathComponent("Applications/Folder")) }
        let noID = try disk.app("NoID.app", id: nil)
        #expect(throws: AppReadError.noBundleID(noID.path)) { try disk.scan(noID) }
    }

    @Test func warnsAboutAppleApps() throws {
        let app = try disk.app("Safari.app", id: "com.apple.Safari")
        #expect(try disk.scan(app).report.warnings.count == 1)
    }

    @Test func measuresSizesOnlyWhenAsked() throws {
        let app = try disk.app("Foo.app", id: "com.acme.Foo")
        #expect(try disk.scan(app).item("Applications/Foo.app")?.size == nil)
        #expect(try #require(disk.scan(app, measureSizes: true).item("Applications/Foo.app")?.size) > 0)
    }

    @Test func scanningChangesNothing() throws {
        let app = try vsCode()
        try disk.make(caches + "com.microsoft.VSCode", support + "Code", "home/.vscode")
        let before = try FileManager.default.subpathsOfDirectory(atPath: disk.base.path).sorted()
        _ = try disk.scan(app, measureSizes: true)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: disk.base.path).sorted() == before)
    }
}
