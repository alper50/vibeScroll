import XCTest
@testable import VibeScrollCore

final class EditorWindowsTests: XCTestCase {
    func testOnlyALiveWindowOnThatFolderCounts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ide-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func lock(_ name: String, pid: Int32, _ folder: String) throws {
            try Data(#"{"pid":\#(pid),"workspaceFolders":["\#(folder)"],"authToken":"x"}"#.utf8)
                .write(to: dir.appendingPathComponent(name))
        }
        try lock("1.lock", pid: getpid(), "/work/app")
        try lock("2.lock", pid: 99_999_999, "/work/gone")
        try Data("junk".utf8).write(to: dir.appendingPathComponent("3.lock"))
        XCTAssertTrue(EditorWindows.hasClaude(in: "/work/app/", locks: dir.path))
        XCTAssertFalse(EditorWindows.hasClaude(in: "/work", locks: dir.path))
        XCTAssertFalse(EditorWindows.hasClaude(in: "/work/gone", locks: dir.path))
        XCTAssertFalse(EditorWindows.hasClaude(in: "/work/app", locks: dir.path + "/none"))
    }
}
