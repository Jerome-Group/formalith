import CoreImage
import Foundation
import XCTest
@testable import Formalith

@MainActor
final class MacHostTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let trust = DeviceStore.memory()

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func host() -> MacHost {
        MacHost(store: trust, directory: directory.appendingPathComponent("Hosted"), name: "Study", loopback: true)
    }

    private func join(_ host: MacHost, as kind: ClientKind = .iPad) async throws -> HostClient {
        let invitation = try host.invite()
        let code = try XCTUnwrap(invitation.code.pairingImage)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil))
        let text = try XCTUnwrap((detector.features(in: CIImage(cgImage: code)).first as? CIQRCodeFeature)?.messageString)
        return try await HostClient.pair(text, kind: kind, loopback: true)
    }

    func testPairingKeysSurviveRelaunchOnlyOnThisInstallation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FORMALITH_KEYCHAIN_LIVE_TEST"] == "1", "Requires macOS Keychain")
        let suite = "Formalith.ConnectionChecks." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = DeviceStore("peer", defaults: defaults)
        defer { try? keys.remove() }
        let value = DeviceChannel(.device, scope: UUID()).code
        try keys.save(value)
        XCTAssertTrue(try DeviceStore("peer", defaults: defaults).read(String.self) == value)
        XCTAssertFalse(defaults.persistentDomain(forName: suite)?.description.contains(value) ?? true)
        XCTAssertNil(try DeviceStore("host", defaults: defaults).read(String.self))
        try keys.remove()
        XCTAssertNil(try keys.read(String.self))
    }

    private func waitFor(_ message: String, _ ready: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while try !ready() {
            guard .now < deadline else { return XCTFail(message) }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func testConnectionRestoresAfterSleepAndExchangesOfflineChangesOnce() async throws {
        let service = host()
        defer { service.stop() }
        let mac = try Library(directory.appendingPathComponent("Lectures"), create: true)
        try service.share(mac)
        let store = DeviceStore.memory()
        let root = directory.appendingPathComponent("Cache")
        let original = MacLink(store: store, root: root, loopback: true)
        try await original.pair(service.invite().code, as: .mac)
        let space = try XCTUnwrap(original.spaces.first)
        let url = try await original.open(space)
        original.select(space.id)
        let local = try Library(url)
        let hostEdit = try mac.save(Record(title: "From host", content: .note(Note())))
        service.changed()
        try await waitFor("Expected live update") { try local.read().current[hostEdit.id] != nil }
        original.suspend()
        try service.setPaused(true)
        let mobileEdit = try local.save(Record(title: "On the train", content: .note(Note())))
        let whileAway = try mac.save(Record(title: "While asleep", content: .note(Note())))
        let link = MacLink(store: store, root: root, loopback: true)
        defer { link.suspend() }
        try link.restore()
        link.select(space.id)
        XCTAssertEqual(link.cached, [space])
        XCTAssertNotNil(try local.read().current[mobileEdit.id])
        try service.setPaused(false)
        link.reconnect()
        try await waitFor("Expected two-way catch-up") {
            try mac.read().current[mobileEdit.id] != nil && local.read().current[whileAway.id] != nil
        }
        let later = try local.save(Record(title: "Latest", content: .note(Note())))
        link.localChange(space.id)
        try await waitFor("Expected the local save on the Mac") { try mac.read().current[later.id] != nil }
        XCTAssertEqual(try mac.history(later.id).count, 1)
        try link.forget()
        XCTAssertFalse(link.paired)
        XCTAssertEqual(try local.get(later.id).title, "Latest")
        XCTAssertEqual(try local.vault.checkpoint().stamp, try mac.vault.checkpoint().stamp)
    }

    func testHostResolvesDisjointTextAndPreservesCompetingClaimsOrRequestsReview() async throws {
        let service = host()
        defer { service.stop() }
        let mac = try Library(directory.appendingPathComponent("Lectures"), create: true)
        try service.share(mac)
        let client = try await join(service)
        let item = try await client.list().workspaces[0]
        let url = directory.appendingPathComponent("Tablet")
        _ = try await client.checkout(item, to: url)
        let tablet = try Library(url)
        var settings = AgentOptions(access: .full)
        service.mergePolicy = { DeviceMergePolicy(settings) }
        for mode in ["automatic", "overlap", "review", "scoped", "excluded"] {
            settings.reviewChanges = mode == "review"
            settings.access = mode == "scoped" ? .scoped : .full
            let block = Block(text: "First\nMiddle\nLast")
            let saved = try mac.save(Record(title: mode, content: .note(Note(blocks: [block]))))
            service.mergePolicy = { DeviceMergePolicy(settings, excluding: mode == "excluded" ? [saved.id] : []) }
            _ = try await client.synchronize(tablet)
            var left = saved.record
            var right = saved.record
            try left.edit(text: "One\nMiddle\nLast", block: block.id)
            try right.edit(text: mode == "overlap" ? "Two\nMiddle\nLast" : "First\nMiddle\nThree", block: block.id)
            let a = try mac.save(left, base: saved.revision)
            let b = try tablet.save(right, base: saved.revision)
            _ = try await client.synchronize(tablet)
            let host = try mac.read()
            let peer = try tablet.read()
            XCTAssertEqual(host.current[saved.id], peer.current[saved.id])
            if mode == "automatic" || mode == "overlap" {
                XCTAssertNil(host.conflicts[saved.id])
                let resolved = try mac.get(saved.id)
                XCTAssertEqual(Set(resolved.parents), [a.revision, b.revision])
                XCTAssertEqual(resolved.keptBothVersions, mode == "overlap")
                XCTAssertEqual(resolved.record.text, mode == "automatic" ? "One\nMiddle\nThree" : left.text)
                XCTAssertEqual(try tablet.dereference(b.ref).record, right)
            } else {
                XCTAssertEqual(host.conflicts[saved.id]?.count, 2)
                let proposals = host.records(.proposal).filter { $0.record.content.proposal?.target?.record == saved.id }
                if mode == "excluded" { XCTAssertTrue(proposals.isEmpty); continue }
                XCTAssertEqual(proposals.count, 1)
                let change = try mac.review(XCTUnwrap(proposals.first), accept: true)
                XCTAssertEqual(change?.record.text, "One\nMiddle\nThree")
            }
        }
    }

    func testReviewHoldsStructuralMergesAndAutomaticPreservesChatPreferences() async throws {
        let service = host()
        defer { service.stop() }
        let host = try Library(directory.appendingPathComponent("Host"), create: true)
        try service.share(host)
        let client = try await join(service)
        let space = try await client.list().workspaces[0]
        let url = directory.appendingPathComponent("Tablet")
        _ = try await client.checkout(space, to: url)
        let local = try Library(url)
        for policy in ["review", "scoped", "automatic"] {
            let options = AgentOptions(access: policy == "scoped" ? .scoped : .full, reviewChanges: policy == "review")
            service.mergePolicy = { DeviceMergePolicy(options) }
            let base = try host.save(Record(title: policy, content: .conversation(Dialogue())))
            _ = try await client.synchronize(local)
            var a = base.record
            a.content = .conversation(Dialogue(turns: [Turn(mode: .discuss, question: "Host", status: .finished)], mode: .teach))
            var b = base.record
            b.content = .conversation(Dialogue(turns: [Turn(mode: .discuss, question: "Tablet", status: .finished)], separateStudy: true))
            let first = try host.save(a, base: base.revision)
            let second = try local.save(b, base: base.revision)
            _ = try await client.synchronize(local)
            let heads = [first.revision, second.revision].sorted()
            let state = try Library(host.root).reconcile()
            let remote = try Library(url).reconcile()
            if policy == "automatic" {
                XCTAssertNil(state.conflicts[base.id])
                XCTAssertEqual(try local.get(base.id), try host.get(base.id))
            } else {
                XCTAssertEqual(state.conflicts[base.id]?.map(\.revision), heads)
                XCTAssertEqual(remote.conflicts[base.id]?.map(\.revision), heads)
                let proposal = try XCTUnwrap(state.records(.proposal).first { $0.record.content.proposal?.target?.record == base.id })
                _ = try host.review(proposal, accept: true)
                _ = try await client.synchronize(local)
            }
            for folder in [host, local] {
                let saved = try folder.get(base.id)
                let result = try XCTUnwrap(saved.record.content.conversation)
                XCTAssertEqual(Set(result.turns.map(\.question)), ["Host", "Tablet"])
                XCTAssertEqual(result.mode, .teach)
                XCTAssertEqual(result.separateStudy, true)
                XCTAssertEqual(saved.parents.sorted(), heads)
            }
        }
    }

    func testNewDeviceFetchesOnceThenExchangesOnlyChanges() async throws {
        let service = host()
        defer { service.stop() }
        let mac = try Library(directory.appendingPathComponent("Papers"), create: true)
        let bytes = Data(repeating: 17, count: 2_123_004)
        let file = try mac.vault.put(bytes)
        let old = try mac.save(Record(title: "Reading", content: .source(Source(filename: "old.pdf", original: file))))
        let first = try mac.save(Record(title: "Initial", content: .note(Note(blocks: [Block(text: "Start")], sources: [old.ref]))))
        try service.share(mac)
        let phone = try await join(service, as: .iPhone)
        let listing = try await phone.list()
        let item = try XCTUnwrap(listing.workspaces.first)
        XCTAssertNoThrow(try service.library(mac.id))
        let cache = directory.appendingPathComponent("Phone")
        let receipt = try await phone.checkout(item, to: cache)
        XCTAssertEqual(receipt.sent, 0)
        XCTAssertGreaterThan(receipt.received, Int64(bytes.count))
        let mobile = try Library(cache)
        XCTAssertEqual(try mobile.vault.data(file), bytes)
        XCTAssertEqual(try mobile.get(first.id).record, first.record)
        let unchanged = try await phone.synchronize(mobile)
        XCTAssertEqual(unchanged.sent + unchanged.received, 0)
        var note = first.record
        note.title = "Orbit"
        let edit = try mobile.save(note, base: first.revision, author: "iPhone")
        let change = try mac.save(Record(title: "Another", content: .note(Note())))
        let sync = try await phone.synchronize(mobile)
        XCTAssertGreaterThan(sync.sent, 0)
        XCTAssertGreaterThan(sync.received, 0)
        XCTAssertLessThan(sync.sent + sync.received, 32_768)
        XCTAssertEqual(try mac.get(first.id).revision, edit.revision)
        XCTAssertEqual(try mac.get(first.id).author, "iPhone")
        XCTAssertEqual(try mobile.get(change.id).revision, change.revision)
        XCTAssertEqual(try mac.dereference(old.ref).revision, old.revision)
        let privateLibrary = try Library(directory.appendingPathComponent("Private"), create: true)
        do {
            _ = try await phone.synchronize(privateLibrary)
            XCTFail("Requested a different folder")
        } catch { XCTAssertEqual(error as? HostFailure, .unavailable) }
        try service.hide(mac.id)
        do {
            _ = try await phone.synchronize(mobile)
            XCTFail("Fetched an unshared workspace")
        } catch { XCTAssertEqual(error as? HostFailure, .unavailable) }
        XCTAssertEqual(try mobile.get(first.id).revision, edit.revision)
    }

    func testWorkspaceCreationRecoversAfterTheFolderExistsBeforeFinalSave() async throws {
        let root = directory.appendingPathComponent("Hosted")
        let target = root.appendingPathComponent("Topology")
        var interrupted = false
        let store = DeviceStore.memory {
            if !interrupted && FileManager.default.fileExists(atPath: target.path) {
                interrupted = true
                throw DeviceStore.Failure.unavailable
            }
        }
        let first = MacHost(store: store, directory: root, name: "Study", loopback: true)
        let tablet = try await join(first)
        let operation = UUID()
        do {
            _ = try await tablet.create("Topology", operation: operation)
            XCTFail("Should report the interrupted registration")
        } catch { XCTAssertEqual(error as? HostFailure, .storage) }
        first.stop()
        let pending = try Library(target)
        let saved = try pending.save(Record(title: "Initial work", content: .note(Note())))
        let restored = MacHost(store: store, directory: root, name: "Study", loopback: true)
        defer { restored.stop() }
        try restored.resume()
        let result = try await tablet.create("Topology", operation: operation)
        XCTAssertEqual(result.id, pending.id)
        XCTAssertEqual(restored.shares.map(\.id), [pending.id])
        XCTAssertEqual(try restored.library(pending.id).get(saved.id), saved)
    }

    func testInvitationIsSingleUseAndEachMacOrTabletHasSeparateAccess() async throws {
        let service = host()
        defer { service.stop() }
        let source = try Library(directory.appendingPathComponent("Symmetries"), create: true)
        let other = try Library(directory.appendingPathComponent("Private"), create: true)
        try service.share(source)
        let ticket = try service.invite()
        XCTAssertFalse(ticket.code.contains("Symmetries"))
        XCTAssertThrowsError(try NearbySession(code: ticket.code, workspace: source.id))
        async let first = HostClient.pair(ticket.code, kind: .iPad, loopback: true)
        async let second = HostClient.pair(ticket.code, kind: .iPhone, loopback: true)
        let peers = await [try? first, try? second].compactMap { $0 }
        XCTAssertEqual(peers.count, 1)
        XCTAssertEqual(service.devices.count, 1)
        let tablet = try XCTUnwrap(peers.first)
        XCTAssertTrue(tablet.credential != ticket.code)
        let mac = try await join(service, as: .mac)
        XCTAssertTrue(mac.credential != tablet.credential)
        let initial = try await tablet.list()
        XCTAssertEqual(initial.name, "Study")
        XCTAssertEqual(initial.workspaces.map(\.id), [source.id])
        XCTAssertThrowsError(try service.library(other.id))
        let operation = UUID()
        let made = try await mac.create("Representations", operation: operation)
        let retry = try await mac.create("Representations", operation: operation)
        XCTAssertEqual(retry, made)
        XCTAssertEqual(try service.library(made.id).id, made.id)
        let current = try await tablet.list()
        XCTAssertEqual(current.workspaces.map(\.name).sorted(), ["Representations", "Symmetries"])
        let existing = service.directory.appendingPathComponent("Unrelated")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: false)
        for bad in ["Representations", "Unrelated", "", "..", "../Outside", ".private", "one/two", "a:b", String(repeating: "a", count: 256)] {
            do {
                _ = try await tablet.create(bad)
                XCTFail("Accepted an invalid name")
            } catch { XCTAssertEqual(error as? HostFailure, .name) }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: existing.path).isEmpty)
        try service.hide(source.id)
        XCTAssertThrowsError(try service.library(source.id))
        service.stop()
        let restarted = host()
        try restarted.resume()
        defer { restarted.stop() }
        let after = try await mac.list()
        XCTAssertEqual(after.workspaces.map(\.id), [made.id])
        try restarted.revoke(tablet.id)
        XCTAssertEqual(restarted.devices.map(\.id), [mac.id])
        do {
            _ = try await tablet.list()
            XCTFail("A forgotten device still connected")
        } catch { XCTAssertEqual(error as? HostFailure, .offline) }
        let remaining = try await mac.list()
        XCTAssertEqual(remaining.workspaces, after.workspaces)
    }
}
