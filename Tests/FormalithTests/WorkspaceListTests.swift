import XCTest
@testable import Formalith

final class WorkspaceListTests: XCTestCase {
    @MainActor
    func testEarlierFoldersStaySearchableAndResumeIsOptional() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let paths = (1...15).map { "/Studies/\($0)/Seminar" }
        defaults.set(paths + [paths[1]], forKey: "recentFolders")
        defaults.set(paths[2], forKey: "recentWorkspace")
        let list = WorkspaceList(defaults: defaults)
        XCTAssertNil(list.startup)
        XCTAssertEqual(list.folders.first?.path, paths[2])
        XCTAssertEqual(list.matching(" seminar ").count, 15)
        let last = try XCTUnwrap(list.matching("15/seminar").first)
        list.opened(last)
        list.showAtLaunch = false
        let reopened = WorkspaceList(defaults: defaults)
        XCTAssertEqual(reopened.startup?.path, paths.last)
        XCTAssertEqual(reopened.folders.count, 15)
        reopened.forget(last)
        XCTAssertNil(defaults.string(forKey: "recentWorkspace"))
        XCTAssertNil(WorkspaceList(defaults: defaults).startup)
        XCTAssertEqual(WorkspaceList(defaults: defaults).folders.count, 14)
    }

    @MainActor
    func testAddingFoldersChecksEveryIdentityAndLeavesFilesAlone() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let one = try Library(dir.appendingPathComponent("A"), create: true)
        let two = try Library(dir.appendingPathComponent("B"), create: true)
        let alias = dir.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: two.root)
        let list = WorkspaceList(defaults: nil)
        XCTAssertTrue(list.folders.isEmpty)
        list.opened(one.root)
        do {
            try await list.add([two.root, dir])
            XCTFail("Accepted a folder without a workspace identity")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("workspace.json"))
        }
        XCTAssertEqual(list.folders, [one.root])
        try await list.add([two.root, alias, one.root])
        XCTAssertEqual(list.folders.map(\.path), [one.root.path, two.root.path])
        list.forget(two.root)
        XCTAssertEqual(try Library(two.root).id, two.id)
        XCTAssertTrue(WorkspaceList(defaults: nil).folders.isEmpty)
    }
}
