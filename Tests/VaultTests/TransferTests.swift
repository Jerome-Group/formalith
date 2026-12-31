import Foundation
import XCTest
@testable import Vault

final class TransferTests: XCTestCase {
    private actor Pipe {
        private var data = Data()
        func write(_ value: Data) { data.append(value) }
        func read(_ count: Int) -> Data {
            let chunk = data.prefix(count)
            data.removeFirst(chunk.count)
            return Data(chunk)
        }
    }

    private func pair() throws -> (Vault, Vault) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let source = try Vault(at: root.appendingPathComponent("original"), create: true)
        let peer = try Vault.makeReplica(of: source.id, at: root.appendingPathComponent("peer"))
        return (source, peer)
    }

    func testOnlyReferencedDataAndNewHistoryTravel() async throws {
        let (source, peer) = try pair()
        let large = Data(repeating: 6, count: 2_050_009)
        let asset = try source.put(large)
        let unused = try source.put(Data("unrelated".utf8))
        let first = try source.save(record: UUID(), payload: Data("1".utf8), base: nil, assets: [asset])
        let second = try source.save(record: first.record, payload: Data("2".utf8), base: first.id, author: "Mac")
        let export = try source.checkpoint()
        XCTAssertEqual(export.parts.count, 3)
        XCTAssertFalse(export.parts.contains { $0.digest == unused })
        let pipe = Pipe()
        try await export.send(export.parts) { await pipe.write($0) }
        let original = try peer.checkpoint()
        try await original.receive(export.parts) { await pipe.read($0) }
        XCTAssertEqual(try peer.data(asset), large)
        XCTAssertThrowsError(try peer.data(unused))
        XCTAssertEqual(try peer.history(first.record), [second, first])
        let same = try peer.checkpoint()
        XCTAssertEqual(same.stamp, export.stamp)
        XCTAssertTrue(try same.missing(from: export.parts).isEmpty)
        let next = try peer.save(record: first.record, payload: Data("3".utf8), base: second.id, author: "iPad")
        let returning = try peer.checkpoint()
        let delta = try export.missing(from: returning.parts)
        XCTAssertEqual(delta.map(\.digest), [next.id])
        try await returning.send(delta) { await pipe.write($0) }
        try await export.receive(delta) { await pipe.read($0) }
        XCTAssertEqual(try source.receipt(next.operation), next)
        XCTAssertEqual(try source.checkpoint().stamp, returning.stamp)
        XCTAssertTrue(try source.verifyIntegrity().isEmpty)
    }

    func testTransferredFieldChangesWaitForTheirOwnerEvenAfterReopen() async throws {
        let (source, peer) = try pair()
        let id = UUID()
        let first = try source.save(record: id, payload: Data(#"{"title":"A","text":"B"}"#.utf8), base: nil)
        let pipe = Pipe()
        let initial = try source.checkpoint()
        try await initial.send(initial.parts) { await pipe.write($0) }
        try await peer.checkpoint().receive(initial.parts) { await pipe.read($0) }
        let left = try source.save(record: id, payload: Data(#"{"title":"A1","text":"B"}"#.utf8), base: first.id)
        let right = try peer.save(record: id, payload: Data(#"{"title":"A","text":"B1"}"#.utf8), base: first.id)
        let remote = try peer.checkpoint()
        let local = try source.checkpoint()
        let delta = try local.missing(from: remote.parts)
        try await remote.send(delta) { await pipe.write($0) }
        try await local.receive(delta) { await pipe.read($0) }
        let heads = [left.id, right.id].sorted()
        XCTAssertEqual(try source.snapshot().conflicts[id]?.map(\.id), heads)
        let reopened = try Vault(at: source.root, create: false)
        XCTAssertEqual(try reopened.reconcile().conflicts[id]?.map(\.id), heads)
        XCTAssertEqual(try reopened.history(id).count, 3)
        XCTAssertThrowsError(try reopened.proposedMerge(record: id, heads: [left.id]))
        let candidate = try XCTUnwrap(reopened.proposedMerge(record: id, heads: heads))
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: candidate.payload), ["title": "A1", "text": "B1"])
        XCTAssertEqual(try reopened.reconcile().current[id], first)
        let approved = try reopened.resolve(record: id, heads: heads, payload: candidate.payload, assets: candidate.assets)
        XCTAssertEqual(try reopened.reconcile().current[id], approved)
        XCTAssertNil(try reopened.snapshot().conflicts[id])
    }

    func testIncompleteTransfersAndInvalidGraphsPublishNothing() async throws {
        let (source, peer) = try pair()
        let asset = try source.put(Data(repeating: 9, count: 1_200_222))
        let base = try source.save(record: UUID(), payload: Data("1".utf8), base: nil, assets: [asset])
        let head = try source.save(record: base.record, payload: Data("2".utf8), base: base.id)
        let export = try source.checkpoint()
        let local = try peer.checkpoint()
        XCTAssertThrowsError(try local.missing(from: export.parts + export.parts))
        XCTAssertThrowsError(try local.missing(from: [VaultPart(record: nil, digest: "../file", size: 1)]))
        XCTAssertThrowsError(try local.missing(from: [VaultPart(record: nil, digest: asset, size: -1)]))
        for pieces in [export.parts.filter { $0.digest == head.id }, export.parts.filter { $0.digest != asset },
                       export.parts.filter { $0.record == nil }] {
            let pipe = Pipe()
            try await export.send(pieces) { await pipe.write($0) }
            do {
                try await local.receive(pieces) { await pipe.read($0) }
                XCTFail("The transfer had an absent parent, a missing attachment or a loose object")
            } catch {}
        }
        let pipe = Pipe()
        try await export.send(export.parts) { await pipe.write($0) }
        do {
            try await local.receive(export.parts, validate: { _ in throw VaultError.invalidJSON }) { await pipe.read($0) }
            XCTFail("Failed application validation")
        } catch { XCTAssertEqual(error as? VaultError, .invalidJSON) }
        for size in [0, 1] {
            do {
                try await local.receive(export.parts) { Data(repeating: 0, count: $0 * size) }
                XCTFail("Accepted short or corrupt bytes")
            } catch {}
        }
        XCTAssertNil(try peer.receipt(head.operation))
        XCTAssertEqual(try peer.storage().objects, 0)
        XCTAssertEqual(try peer.storage().revisions, 0)
        XCTAssertTrue(try peer.verifyIntegrity().isEmpty)
    }
}
