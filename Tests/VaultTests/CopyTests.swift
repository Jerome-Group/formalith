import Foundation
import Vault
import XCTest

final class CopyTests: XCTestCase {
    func testBackupRetainsEarlierAttachmentsAndConflictHeads() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let original = try Vault(at: parent.appendingPathComponent("original"), create: true)
        let id = UUID()
        let data = Data("original attachment".utf8)
        let hash = try original.put(data)
        let first = try original.save(record: id, payload: Data("1".utf8), base: nil, assets: [hash])
        let b = parent.appendingPathComponent("b")
        _ = try original.copy(to: b)
        let other = try Vault(at: b, create: false)
        try other.save(record: id, payload: Data("2".utf8), base: first.id)
        try original.save(record: id, payload: Data("3".utf8), base: first.id)
        _ = try original.mergeAvailable(from: b)
        _ = try original.put(Data("orphan".utf8))
        let target = parent.appendingPathComponent("copy")
        let report = try original.copy(to: target, referencedOnly: true)
        XCTAssertEqual(report.conflicts, 1)
        XCTAssertEqual(report.revisions, 3)
        XCTAssertEqual(report.objects, 1)
        XCTAssertEqual(try original.storage().objects, 2)
        let restored = try Vault(at: target, create: false)
        XCTAssertEqual(try restored.snapshot(), try original.snapshot())
        XCTAssertEqual(try restored.data(hash), data)
        XCTAssertThrowsError(try original.copy(to: target))
        XCTAssertThrowsError(try original.copy(to: original.root.appendingPathComponent("nested")))
        let file = original.root.appendingPathComponent("objects/\(hash.prefix(2))/\(hash)")
        try FileManager.default.removeItem(at: file)
        let incomplete = parent.appendingPathComponent("partial")
        XCTAssertThrowsError(try original.copy(to: incomplete))
        XCTAssertFalse(FileManager.default.fileExists(atPath: incomplete.path))
    }
}
