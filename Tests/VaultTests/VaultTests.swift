import Foundation
import XCTest
import Vault

final class VaultTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func copy(_ vault: Vault) throws -> Vault {
        let root = try folder().appendingPathComponent("copy")
        try FileManager.default.copyItem(at: vault.root, to: root)
        return try Vault(at: root, create: false)
    }

    private func revisionURL(_ revision: Revision, in vault: Vault) -> URL {
        vault.root.appendingPathComponent("records")
            .appendingPathComponent(revision.record.uuidString.lowercased())
            .appendingPathComponent(revision.id + ".json")
    }

    private func objectURL(_ digest: String, in vault: Vault) -> URL {
        vault.root.appendingPathComponent("objects").appendingPathComponent(String(digest.prefix(2)))
            .appendingPathComponent(digest)
    }

    func testExactReadableJSONAndTypedDecodeSurviveReopen() throws {
        struct Note: Codable, Equatable { let title: String }
        let root = try folder()
        let vault = try Vault(at: root, create: true)
        let note = Note(title: "群")
        let payload = Data(" {\n  \"title\": \"群\"\n} ".utf8)
        let record = UUID()
        let blob = Data([0, 1, 255, 3])
        let digest = try vault.put(blob)
        XCTAssertEqual(try vault.put(blob), digest)
        let revision = try vault.save(record: record, payload: payload, base: nil, assets: [digest, digest])
        XCTAssertEqual(revision.assets, [digest])
        let stored = try Data(contentsOf: revisionURL(revision, in: vault))
        XCTAssertNotNil(stored.range(of: payload))
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: stored) as? [String: Any])

        let reopened = try Vault(at: root, create: false)
        XCTAssertEqual(reopened.id, vault.id)
        XCTAssertEqual(try reopened.snapshot().current[record], revision)
        XCTAssertEqual(try reopened.history(record), [revision])
        XCTAssertEqual(try reopened.data(digest), blob)
        XCTAssertEqual(try revision.decode(Note.self), note)
        XCTAssertEqual(try reopened.verifyIntegrity(), [])
    }

    func testDriveCopiesAreIgnoredOnlyWhileBothFilesMatchTheDigest() throws {
        let vault = try Vault(at: folder(), create: true)
        let id = UUID()
        let asset = try vault.put(Data("PDF".utf8))
        let revision = try vault.save(record: id, payload: Data("1".utf8), base: nil, assets: [asset])
        let original = revisionURL(revision, in: vault)
        let object = objectURL(asset, in: vault)
        let duplicate = original.deletingLastPathComponent().appendingPathComponent(revision.id + " (1).json")
        let second = object.deletingLastPathComponent().appendingPathComponent(asset + " (2) (1)")
        try FileManager.default.copyItem(at: original, to: duplicate)
        try FileManager.default.copyItem(at: object, to: second)
        XCTAssertEqual(try vault.verifyIntegrity(), [])
        XCTAssertEqual(try vault.history(id), [revision])
        try Data("2".utf8).write(to: duplicate, options: .atomic)
        try Data("other".utf8).write(to: second, options: .atomic)
        XCTAssertEqual(try vault.verifyIntegrity().count, 2)
        try FileManager.default.removeItem(at: duplicate)
        try FileManager.default.moveItem(at: original, to: duplicate)
        XCTAssertNotNil(try vault.snapshot().waiting[id])
        try FileManager.default.removeItem(at: duplicate)
        XCTAssertNotNil(try vault.snapshot().waiting[id])
    }

    func testMissingAncestorAndAssetPreserveTheLastCompleteRevision() throws {
        let local = try Vault(at: folder(), create: true)
        let record = UUID()
        let first = try local.save(record: record, payload: Data("1".utf8), base: nil)
        let remote = try copy(local)
        let second = try remote.save(record: record, payload: Data("2".utf8), base: first.id)
        let contents = Data("External binary".utf8)
        let digest = try remote.put(contents)
        let third = try remote.save(record: record, payload: Data("3".utf8), base: second.id, assets: [digest])
        try FileManager.default.copyItem(at: revisionURL(third, in: remote), to: revisionURL(third, in: local))

        let pending = try local.snapshot()
        XCTAssertEqual(pending.current[record], first)
        XCTAssertEqual(pending.waiting[record], pending.pending)
        XCTAssertTrue(pending.pending.contains { $0.contains(second.id) && $0.contains(digest) })
        XCTAssertEqual(try local.history(record), [first])

        let fourth = try local.save(record: record, payload: Data("4".utf8), base: first.id)
        let merged = try local.mergeAvailable(from: remote.root)
        XCTAssertEqual(merged.pending, [])
        XCTAssertEqual(merged.current[record], first)
        XCTAssertEqual(merged.conflicts[record]?.map(\.id), [third.id, fourth.id].sorted())
        XCTAssertEqual(Set(try local.history(record).map(\.id)), Set([first, second, third, fourth].map(\.id)))
    }

    func testFolderReconcileCombinesIndependentFieldsAndBlocksDeterministically() throws {
        let a = try Vault(at: folder(), create: true)
        let record = UUID()
        let original = Data("""
        {"title":"Old","precise":1.123456789012345678901234567890123456789,
         "blocks":[{"id":"intro","text":"a"},{"id":"proof","text":"b"}]}
        """.utf8)
        let initial = try a.save(record: record, payload: original, base: nil)
        let b = try copy(a)
        let left = Data("""
        {"title":"New","precise":1.123456789012345678901234567890123456789,
         "blocks":[{"id":"intro","text":"changed"},{"id":"proof","text":"b"}]}
        """.utf8)
        let right = Data("""
        {"title":"Old","precise":1.123456789012345678901234567890123456789,
         "blocks":[{"id":"intro","text":"a"},{"id":"proof","text":"fixed"},{"id":"end","text":"c"}]}
        """.utf8)
        let ours = try a.save(record: record, payload: left, base: initial.id)
        let theirs = try b.save(record: record, payload: right, base: initial.id)
        try FileManager.default.copyItem(at: revisionURL(theirs, in: b), to: revisionURL(theirs, in: a))
        try FileManager.default.copyItem(at: revisionURL(ours, in: a), to: revisionURL(ours, in: b))

        XCTAssertEqual(try a.snapshot().current[record], initial)
        XCTAssertEqual(try a.history(record).count, 3)
        XCTAssertEqual(try a.verifyIntegrity(), [])
        XCTAssertEqual(try a.history(record).count, 3)
        let merged = try XCTUnwrap(a.reconcile().current[record])
        XCTAssertEqual(try b.reconcile().current[record], merged)
        XCTAssertEqual(try a.reconcile().current[record], merged)
        XCTAssertEqual(merged.parents, [ours.id, theirs.id].sorted())
        XCTAssertEqual(try a.history(record).count, 4)
        let expected = Data("""
        {"blocks":[{"id":"intro","text":"changed"},{"id":"proof","text":"fixed"},{"id":"end","text":"c"}],"precise":1.123456789012345678901234567890123456789,"title":"New"}
        """.utf8)
        XCTAssertEqual(merged.payload, expected)
    }

    func testOverlapRequiresResolutionAgainstEveryLiveHead() throws {
        let local = try Vault(at: folder(), create: true)
        let record = UUID()
        let initial = try local.save(record: record, payload: Data("{\"field\":0}".utf8), base: nil)
        let remote = try copy(local)
        let one = try local.save(record: record, payload: Data("{\"field\":true}".utf8), base: initial.id)
        let two = try remote.save(record: record, payload: Data("{\"field\":1}".utf8), base: initial.id)
        let snapshot = try local.mergeAvailable(from: remote.root)
        XCTAssertEqual(snapshot.current[record], initial)
        XCTAssertEqual(snapshot.conflicts[record]?.map(\.id), [one.id, two.id].sorted())
        XCTAssertThrowsError(try local.save(record: record, payload: one.payload, base: one.id))
        XCTAssertThrowsError(try local.resolve(record: record, heads: [one.id, initial.id], payload: one.payload)) {
            XCTAssertEqual($0 as? VaultError,
                           .stale(record: record, expected: [one.id, initial.id].sorted(), actual: [one.id, two.id].sorted()))
        }
        let operation = UUID()
        let resolution = try local.resolve(record: record, heads: [two.id, one.id], payload: one.payload, operation: operation)
        XCTAssertEqual(try local.resolve(record: record, heads: [one.id, two.id], payload: one.payload, operation: operation), resolution)
        XCTAssertEqual(try local.snapshot().current[record], resolution)
        XCTAssertNil(try local.snapshot().conflicts[record])
        XCTAssertEqual(try remote.mergeAvailable(from: local.root).current[record], resolution)
        XCTAssertEqual(try local.history(record).count, 4)
    }

    func testConcurrentChangesWithinOneBlockStayTogether() throws {
        let first = try Vault(at: folder(), create: true)
        let record = UUID()
        let original = try first.save(
            record: record, payload: Data(#"{"blocks":[{"id":"proof","text":"old","premises":["p1"]}]}"#.utf8), base: nil
        )
        let second = try copy(first)
        let one = try first.save(
            record: record, payload: Data(#"{"blocks":[{"id":"proof","text":"new","premises":["p1"]}]}"#.utf8),
            base: original.id
        )
        let two = try second.save(
            record: record, payload: Data(#"{"blocks":[{"id":"proof","text":"old","premises":["p2"]}]}"#.utf8),
            base: original.id
        )
        let snapshot = try first.mergeAvailable(from: second.root)
        XCTAssertEqual(snapshot.current[record], original)
        XCTAssertEqual(snapshot.conflicts[record]?.map(\.id), [one.id, two.id].sorted())
    }

    func testFolderMergeRetainsUnreferencedAssetsAndRecoversInterruptedTransfer() throws {
        let local = try Vault(at: folder(), create: true)
        let remote = try copy(local)
        let record = UUID()
        let unrelated = Data("An unattached draft artifact".utf8)
        let orphan = try remote.put(unrelated)
        let bytes = Data("Revision attachment".utf8)
        let digest = try remote.put(bytes)
        let revision = try remote.save(record: record, payload: Data("null".utf8), base: nil, assets: [digest])
        let object = objectURL(digest, in: remote)
        try Data("partial".utf8).write(to: object, options: .atomic)

        let partial = try local.mergeAvailable(from: remote.root)
        XCTAssertNil(partial.current[record])
        XCTAssertTrue(partial.pending.contains { $0.contains(digest) })
        XCTAssertEqual(try local.data(orphan), unrelated)
        XCTAssertFalse(FileManager.default.fileExists(atPath: objectURL(digest, in: local).path))

        try bytes.write(to: object, options: .atomic)
        let complete = try local.mergeAvailable(from: remote.root)
        XCTAssertEqual(complete.current[record], revision)
        XCTAssertEqual(complete.pending, [])
        XCTAssertEqual(try local.data(digest), bytes)
    }

    func testLateUncoveredHeadSurvivesAnEarlierResolution() throws {
        let local = try Vault(at: folder(), create: true)
        let record = UUID()
        let initial = try local.save(record: record, payload: Data("0".utf8), base: nil)
        let remote = try copy(local)
        let one = try local.save(record: record, payload: Data("1".utf8), base: initial.id)
        let two = try remote.save(record: record, payload: Data("2".utf8), base: initial.id)
        let branch = try copy(remote)
        let later = try branch.save(record: record, payload: Data("3".utf8), base: two.id)

        XCTAssertTrue(try local.mergeAvailable(from: remote.root).pending.isEmpty)
        let resolved = try local.resolve(record: record, heads: [one.id, two.id], payload: Data("4".utf8))
        let arrived = try local.mergeAvailable(from: branch.root)
        XCTAssertEqual(arrived.current[record], two)
        XCTAssertEqual(arrived.conflicts[record]?.map(\.id), [later.id, resolved.id].sorted())
    }

    func testIdempotentReplayUsesOriginalReceiptBeforeCheckingBase() throws {
        let local = try Vault(at: folder(), create: true)
        let record = UUID()
        let operation = UUID()
        let original = try local.save(record: record, payload: Data("1".utf8), base: nil, operation: operation)
        let successor = try local.save(record: record, payload: Data("2".utf8), base: original.id)

        let reopened = try Vault(at: local.root, create: false)
        XCTAssertEqual(try reopened.save(record: record, payload: original.payload, base: nil, operation: operation), original)
        XCTAssertEqual(try reopened.snapshot().current[record], successor)
        XCTAssertEqual(try reopened.history(record).count, 2)
        XCTAssertThrowsError(try reopened.save(record: record, payload: successor.payload, base: nil, operation: operation)) {
            XCTAssertEqual($0 as? VaultError, .operationReused(operation))
        }
        XCTAssertThrowsError(try reopened.save(record: UUID(), payload: original.payload, base: nil, operation: operation)) {
            XCTAssertEqual($0 as? VaultError, .operationReused(operation))
        }
    }

    func testExclusiveGuardWithConcurrentVaultInstancesAndPathAlias() throws {
        let vault = try Vault(at: folder(), create: true)
        let alias = try folder().appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: vault.root)
        let record = UUID()
        let original = try vault.save(record: record, payload: Data("0".utf8), base: nil)
        let attempts = 12
        let guardLock = NSLock()
        var results: [Result<Revision, Error>] = []
        DispatchQueue.concurrentPerform(iterations: attempts) { index in
            let result = Result {
                let writer = try Vault(at: index.isMultiple(of: 2) ? alias : vault.root, create: false)
                return try writer.save(record: record, payload: Data(String(index + 1).utf8), base: original.id)
            }
            guardLock.lock()
            results.append(result)
            guardLock.unlock()
        }
        let successes = results.compactMap { try? $0.get() }
        XCTAssertEqual(successes.count, 1)
        let winner = try XCTUnwrap(successes.first)
        for case let .failure(error) in results {
            XCTAssertEqual(error as? VaultError, .stale(record: record, expected: [original.id], actual: [winner.id]))
        }
        XCTAssertEqual(try vault.snapshot().current[record], winner)
        XCTAssertEqual(try vault.history(record), [winner, original])
    }

    func testCorruptionIsReportedAndCorrectedArrivalRestoresTheHead() throws {
        let vault = try Vault(at: folder(), create: true)
        let record = UUID()
        let first = try vault.save(record: record, payload: Data("0".utf8), base: nil)
        let bytes = Data(repeating: 97, count: 2 * 1024 * 1024)
        let digest = try vault.put(bytes)
        let second = try vault.save(record: record, payload: Data("1".utf8), base: first.id, assets: [digest])
        XCTAssertEqual(try vault.snapshot().current[record], second)

        let object = objectURL(digest, in: vault)
        let bad = Data(repeating: 33, count: bytes.count)
        try bad.write(to: object)
        XCTAssertEqual(try vault.snapshot().current[record], first)
        XCTAssertTrue(try vault.verifyIntegrity().contains { $0.contains(digest) })
        XCTAssertThrowsError(try vault.data(digest))

        try bytes.write(to: object, options: .atomic)
        XCTAssertEqual(try vault.snapshot().current[record], second)
        XCTAssertEqual(try vault.verifyIntegrity(), [])
        XCTAssertEqual(try vault.data(digest), bytes)

        try Data("partial".utf8).write(to: revisionURL(second, in: vault))
        XCTAssertEqual(try vault.snapshot().current[record], first)
        XCTAssertTrue(try vault.verifyIntegrity().contains { $0.contains(second.id) })
    }

    func testAbandonedStagingAndMalformedPathsAreSafe() throws {
        let vault = try Vault(at: folder(), create: true)
        let other = try Vault(at: folder(), create: true)
        let record = UUID()
        let first = try vault.save(record: record, payload: Data("true".utf8), base: nil)
        let staged = revisionURL(first, in: vault).deletingLastPathComponent().appendingPathComponent(".formalith-stage-stopped")
        try Data("partial".utf8).write(to: staged)
        XCTAssertEqual(try vault.snapshot().current[record], first)
        XCTAssertEqual(try vault.snapshot().pending, [])
        XCTAssertThrowsError(try vault.data("../../workspace.json"))
        XCTAssertThrowsError(try vault.mergeAvailable(from: other.root)) {
            XCTAssertEqual($0 as? VaultError, .differentWorkspace(expected: vault.id, found: other.id))
        }
        for malformed in ["", "00", "[1,]", "{\"a\":1,\"a\":2}", "1e-", "null null"] {
            XCTAssertThrowsError(try vault.save(record: record, payload: Data(malformed.utf8), base: first.id)) {
                XCTAssertEqual($0 as? VaultError, .invalidJSON)
            }
        }
    }

    func testSymlinkAtAssetPathIsNotReadOrReplaced() throws {
        let vault = try Vault(at: folder(), create: true)
        let bytes = Data("linked asset contents".utf8)
        let digest = try vault.put(bytes)
        let outside = try folder().appendingPathComponent("outside-file")
        try bytes.write(to: outside)
        let object = objectURL(digest, in: vault)
        try FileManager.default.removeItem(at: object)
        try FileManager.default.createSymbolicLink(at: object, withDestinationURL: outside)

        XCTAssertThrowsError(try vault.data(digest))
        XCTAssertThrowsError(try vault.put(bytes))
        XCTAssertThrowsError(try vault.save(record: UUID(), payload: Data("null".utf8), base: nil, assets: [digest]))
        XCTAssertTrue(try vault.verifyIntegrity().contains { $0.contains(digest) })
        XCTAssertEqual(try Data(contentsOf: outside), bytes)
    }
}
