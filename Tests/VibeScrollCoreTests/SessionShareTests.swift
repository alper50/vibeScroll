import XCTest
@testable import VibeScrollCore

final class SessionShareTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func write(_ text: String, _ path: String) throws {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testWhatIsPackedComesOutTheSame() throws {
        try write("{\"a\":1}\n", "fork.jsonl")
        try write("{}", "parent.jsonl")
        try write("long output", "parent/tool-results/x.txt")
        try write("private to the parent", "parent/custom-title.json")
        try FileManager.default.createSymbolicLink(
            atPath: dir.path + "/parent/tool-results/link.txt", withDestinationPath: "/etc/hosts")
        let info = SessionShare.Info(name: "Giriş hatası", remote: "https://github.com/a/b.git",
                                     subfolder: "web/", commit: "abc")
        let zip = try SessionShare.pack(transcript: dir.path + "/fork.jsonl", original: dir.path + "/parent.jsonl",
                                        info: info, readme: "hi", in: dir.appendingPathComponent("out"))
        XCTAssertEqual(zip.lastPathComponent, "vibescroll-giris-hatasi.zip")

        let package = try SessionShare.open(zip, unpackingInto: dir.appendingPathComponent("in"))
        XCTAssertEqual(package.info, info)
        XCTAssertEqual(try String(contentsOfFile: package.transcript, encoding: .utf8), "{\"a\":1}\n")
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: package.sidecar).sorted(),
                       ["tool-results", "tool-results/x.txt"])
        let folder = (package.transcript as NSString).deletingLastPathComponent
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder + "/import.sh"))
        // Already unzipped, as Safari leaves it.
        XCTAssertEqual(try SessionShare.open(URL(fileURLWithPath: folder), unpackingInto: dir).info, info)
    }

    func testAnythingElseIsRefused() throws {
        try write("not a zip", "x.zip")
        try write("", "folder/readme.txt")
        try write("name=x\n", "linked/info.txt")
        try FileManager.default.createSymbolicLink(
            atPath: dir.path + "/linked/session.jsonl", withDestinationPath: "/etc/hosts")
        for name in ["x.zip", "folder", "linked", "missing.zip"] {
            XCTAssertThrowsError(try SessionShare.open(dir.appendingPathComponent(name),
                                                       unpackingInto: dir.appendingPathComponent("in-\(name)")), name)
        }
    }

    func testInfoStaysOneLinePerFact() {
        let info = SessionShare.Info(name: "a\nremote=evil")
        XCTAssertNil(SessionShare.Info(text: info.text).remote)
        XCTAssertEqual(SessionShare.Info(text: "").name, "Shared session")
        XCTAssertEqual(SessionShare.Info(text: "name=a=b\n").name, "a=b")
    }

    func testRemotesMatchHoweverTheyWereCloned() {
        XCTAssertTrue(SessionShare.sameRepository("git@github.com:A/b.git", "https://github.com/a/b"))
        XCTAssertTrue(SessionShare.sameRepository("ssh://git@github.com/a/b.git", "https://u:t@github.com/a/b/"))
        XCTAssertFalse(SessionShare.sameRepository("git@github.com:a/b.git", "git@github.com:a/c.git"))
        XCTAssertFalse(SessionShare.sameRepository("", ""))
    }

    func testATokenInTheRemoteIsNotShared() {
        XCTAssertEqual(SessionShare.withoutCredentials("https://me:ghp_x@github.com/a/b.git"), "https://github.com/a/b.git")
        XCTAssertEqual(SessionShare.withoutCredentials("git@github.com:a/b.git"), "git@github.com:a/b.git")
    }

    func testFolderNamesAreSafeToType() {
        XCTAssertEqual(SessionShare.folderName(for: "Işık & \"$(rm)\" (fork 2)"), "vibescroll-isik-rm-fork-2")
        XCTAssertEqual(SessionShare.folderName(for: "🎉"), "vibescroll-session")
    }

    /// The whole way through the real Claude Code, when asked for:
    /// VIBESCROLL_CLAUDE=<binary> VIBESCROLL_TRANSCRIPT=<file> swift test --filter SessionShare
    func testRoundTripThroughClaudeCode() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let claude = environment["VIBESCROLL_CLAUDE"], let source = environment["VIBESCROLL_TRANSCRIPT"] else {
            throw XCTSkip("needs Claude Code")
        }
        let project = dir.appendingPathComponent("Proje ğ")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let ids = (0..<2).map { _ in UUID().uuidString.lowercased() }
        defer {
            for id in ids {
                guard let path = SessionFork.transcript(of: id) else { continue }
                try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent)
            }
        }
        let fork = try XCTUnwrap(SessionFork.run(source: source, forkID: ids[0], name: "Deneme", entrypoint: "claude-vscode",
                                                 directory: project.path, executable: claude))
        try write("out", "parent/tool-results/x.txt")
        let zip = try SessionShare.pack(transcript: fork, original: dir.path + "/parent.jsonl",
                                        info: .init(name: "Deneme"), readme: "", in: dir.appendingPathComponent("out"))
        let package = try SessionShare.open(zip, unpackingInto: dir.appendingPathComponent("in"))
        XCTAssertTrue(SessionShare.add(package, as: ids[1], in: project.path, entrypoint: "claude-vscode", executable: claude))
        let added = try XCTUnwrap(SessionFork.transcript(of: ids[1]))
        XCTAssertEqual(SessionTitle.name(at: added), "Deneme")
        XCTAssertEqual(SessionFork.entrypoint(at: added), "claude-vscode")
        XCTAssertTrue(try String(contentsOfFile: added, encoding: .utf8).contains("MANOLYA-73"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: (added as NSString).deletingPathExtension + "/tool-results/x.txt"))
    }
}
