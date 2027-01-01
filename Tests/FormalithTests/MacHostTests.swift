import CoreImage
import Providers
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

    private func scan(_ value: String) throws -> String {
        let code = try XCTUnwrap(value.pairingImage)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil))
        let text = try XCTUnwrap((detector.features(in: CIImage(cgImage: code)).first as? CIQRCodeFeature)?.messageString)
        return text
    }

    func testScannerAcceptsHostAndGuestImagesButNeverDeviceCredentials() throws {
        let service = host()
        defer { service.stop() }
        let ticket = try service.invite()
        guard case .invitation(let invitation) = PairingCode(try scan(ticket.code)) else {
            return XCTFail("The scanner ignored the host invitation")
        }
        XCTAssertTrue(invitation == ticket.code)
        let guest = NearbySession(workspace: UUID())
        guard case .guest(let reading) = PairingCode(try scan(guest.code)) else {
            return XCTFail("The scanner ignored the guest code")
        }
        XCTAssertTrue(reading == guest.code)
        guard case .invitation = PairingCode("  " + invitation + "\n") else { return XCTFail("Pasted invitation") }
        for invalid in [DeviceChannel(.device, scope: UUID()).code, "Formalith1.bad", "Formalith2.bad", "https://example.org"] {
            XCTAssertTrue(PairingCode(invalid) == nil)
        }
    }

    private func join(_ host: MacHost, as kind: ClientKind = .iPad) async throws -> HostClient {
        let text = try scan(host.invite().code)
        return try await HostClient.pair(text, kind: kind, loopback: true)
    }

    func testPairedQuestionsNeverExpandScopeOrRetryTools() async throws {
        let service = host()
        defer { service.stop() }
        let mac = try Library(directory.appendingPathComponent("Host"), create: true)
        try service.share(mac)
        let restricted = UUID()
        service.exclusions = { [restricted] }
        service.options = { AgentOptions(access: .scoped, model: "Chosen", reviewChanges: true) }
        var asks = 0
        service.answer = { library, question, hooks in
            asks += 1
            XCTAssertEqual(library.id, mac.id)
            XCTAssertEqual(question.options.access, .scoped)
            XCTAssertEqual(question.options.model, "Chosen")
            XCTAssertTrue(question.options.reviewChanges)
            XCTAssertTrue(question.excluded.contains(restricted))
            try await hooks.prepare()
            await hooks.progress("Thinking")
            await hooks.delta("Group action")
            let chat = try library.get(question.chat)
            var entry = chat.record
            let turn = Turn(id: question.id, mode: question.mode, question: question.text, answer: "Group action", status: .finished)
            entry.content = .conversation(Dialogue(turns: [turn]))
            let saved = try library.save(entry, base: chat.revision)
            await hooks.changed(saved)
            return Answer(conversation: saved, turn: turn)
        }
        let client = MacLink(store: .memory(), root: directory.appendingPathComponent("iPhone"), loopback: true)
        defer { client.suspend() }
        try await client.pair(service.invite().code, as: .iPhone)
        let item = try XCTUnwrap(client.spaces.first)
        XCTAssertEqual(client.directory?.services?.model?.id, "Chosen")
        XCTAssertEqual(client.directory?.services?.fullAccess, false)
        let local = try await client.open(item)
        client.select(item.id)
        let interrupted = Turn(mode: .teach, question: "Interrupted before closing.", status: .started)
        let chat = try Library(local).save(Record(title: "Orbits", content: .conversation(Dialogue(turns: [interrupted]))))
        var prompt = HostQuestion(chat: chat.id, base: chat.revision, text: "Why?", mode: .teach, fullAccess: true)
        let work = HostWork(workspace: item.id, action: .ask(prompt))
        let events = EventLog()
        service.canStart = { $0.chat != chat.id }
        do {
            _ = try await client.perform(work)
            XCTFail("Sent a second question while the Mac was still answering")
        } catch { XCTAssertEqual(error as? HostFailure, .busy) }
        XCTAssertEqual(asks, 0)
        service.canStart = { _ in true }
        let reply = try await client.perform(work) { await events.observe($0) }
        let progress = await events.values
        XCTAssertEqual(progress, ["Thinking", "Group action"])
        XCTAssertEqual(reply.record.content.conversation?.turns.first?.id, work.id)
        XCTAssertEqual(try mac.get(chat.id), reply)
        XCTAssertEqual(asks, 1)
        do {
            _ = try await client.perform(work)
            XCTFail("Repeated an earlier submission")
        } catch { XCTAssertEqual(error as? HostFailure, .stale) }
        prompt.base = reply.revision
        prompt.model = HostModel(id: "Not in catalog")
        do {
            _ = try await client.perform(HostWork(workspace: item.id, action: .ask(prompt)))
            XCTFail("Selected an unavailable model")
        } catch { XCTAssertEqual(error as? HostFailure, .account) }
        try service.setAllowsWork(false)
        do {
            _ = try await client.perform(work)
            XCTFail("Used a disabled service")
        } catch { XCTAssertEqual(error as? HostFailure, .declined) }
        XCTAssertEqual(asks, 1)
        try await client.sync(item.id)
    }

    private actor EventLog {
        var values: [String] = []
        func observe(_ event: HostEvent) {
            switch event {
            case .progress(let message), .delta(let message): values.append(message)
            case .model(let model): values.append(model.label)
            }
        }
    }

    func testHostRunsOnlyTheCodeTheOwnerReviewedAndReturnsAReceipt() async throws {
        let service = host()
        defer { service.stop() }
        let mac = try Library(directory.appendingPathComponent("Host"), create: true)
        try service.share(mac)
        let project = Project.starter(.script, title: "Example")
        let saved = try mac.save(Record(title: "Example", content: .project(project)))
        let client = try await join(service)
        let step = HostProject(item: saved.id, revision: saved.revision)
        let job = HostWork(workspace: mac.id, action: .execute(step))
        do {
            _ = try await client.perform(job)
            XCTFail("Ran without consent")
        } catch { XCTAssertEqual(error as? HostFailure, .declined) }
        service.approve = { addition in
            XCTAssertEqual(addition.code, project.reviewSource)
            XCTAssertEqual(addition.grant.revision, saved.revision)
            var copy = saved.record
            copy.title = "Renamed"
            do { _ = try mac.save(copy, base: saved.revision) } catch { XCTFail(error.localizedDescription) }
            return true
        }
        do {
            _ = try await client.perform(job)
            XCTFail("Ran a newer version")
        } catch { XCTAssertEqual(error as? HostFailure, .stale) }
        XCTAssertTrue(try mac.read().records(.result).isEmpty)
        guard ProcessInfo.processInfo.environment["FORMALITH_TEST_PYTHON"] != nil else { return }
        service.approve = { _ in true }
        let item = try mac.get(saved.id)
        let accepted = HostProject(item: item.id, revision: item.revision)
        let repeatable = HostWork(workspace: mac.id, action: .execute(accepted))
        let reply = try await client.perform(repeatable)
        guard case .saved(let id, let revision) = reply else { return XCTFail("No result") }
        let outcome = try mac.get(id)
        XCTAssertEqual(outcome.revision, revision)
        guard case .result(let result) = outcome.record.content else { return XCTFail("Wrong receipt") }
        XCTAssertEqual(result.state, .completed, result.output.clipped(60))
        service.approve = { _ in XCTFail("Should reuse the completed receipt"); return false }
        let again = try await client.perform(repeatable)
        guard case .saved(let priorID, let priorRevision) = again else { return XCTFail("Missing replay receipt") }
        XCTAssertEqual(priorID, id)
        XCTAssertEqual(priorRevision, revision)
        XCTAssertEqual(try mac.history(id).count, 2)
        XCTAssertEqual(try mac.read().records(.result).count, 1)
        let assistant = MacAssistant.host(client, mac.id)
        let calculation = try await assistant.calculate(.evaluate("integrate(x^2, (x, 0, 1))"))
        guard case .computed(let answer) = calculation else { return XCTFail("No integral") }
        XCTAssertEqual(answer.value, "1/3")
    }

    func testInterruptedRunReportsItsReservationAndRefusesChangedWorkAfterReopening() async throws {
        let url = directory.appendingPathComponent("Interrupted")
        let mac = try Library(url, create: true)
        let request = RunReceipt(id: UUID(), signature: "python-v1")
        let start = ResultRecord(source: "print(1)", action: "Python", state: .incomplete, runRequest: request.signature)
        let pending = try mac.save(Record(id: request.id, title: "Counting", content: .result(start)),
                                   author: "Tool", operation: request.id)
        let reopened = try Library(url)
        let saved = try await request.perform(in: reopened, target: nil, source: start.source, action: start.action) { _ in
            XCTFail("An interrupted run must not run twice")
            throw CancellationError()
        }
        XCTAssertEqual(saved.revision, pending.revision)
        XCTAssertThrowsError(try RunReceipt(id: request.id, signature: "python-v2").previous(in: reopened))
        XCTAssertEqual(try reopened.history(request.id).count, 1)
    }

    func testLiveCodexAnswerOnHostArrivesWithItsUsageAndRevision() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FORMALITH_CODEX_LIVE_TEST"] == "1")
        let service = host()
        defer { service.stop() }
        service.options = { AgentOptions(access: .scoped, model: "gpt-6-luna", effort: "max") }
        let mac = try Library(directory.appendingPathComponent("Host"), create: true)
        try service.share(mac)
        let tablet = MacLink(store: .memory(), root: directory.appendingPathComponent("Tablet"), loopback: true)
        defer { tablet.suspend() }
        try await tablet.pair(service.invite().code, as: .iPad)
        let space = try XCTUnwrap(tablet.spaces.first)
        let url = try await tablet.open(space)
        tablet.select(space.id)
        let local = try Library(url)
        var record = Record(title: "Permutations", content: .conversation(Dialogue()))
        let excerpt = "S_4 acts on subsets of size two."
        let block = Block(text: excerpt + " Compare this with the action on ordered pairs.")
        let note = try local.save(Record(title: "Actions", content: .note(Note(blocks: [block]))))
        let question = Turn(mode: .teach,
                            question: "For the action in the attached passage, what is the size of the stabilizer of {1,2}? Use orbit-stabilizer and check directly in under 80 words. No tools.",
                            passage: note.reference(block: block.id), status: .finished, chatID: record.id, submittedExcerpt: excerpt)
        var dialogue = Dialogue()
        dialogue.turns.append(question)
        record.content = .conversation(dialogue)
        let chat = try local.save(record)
        let persisted = try XCTUnwrap(chat.record.content.conversation?.turns.first)
        XCTAssertTrue(persisted.matchesDraft(question))
        var other = question
        other.question += " Changed"
        XCTAssertFalse(persisted.matchesDraft(other))
        let prompt = HostQuestion(chat: chat.id, base: chat.revision, text: question.question, mode: .teach,
                                  selection: question.passage, draft: question.id)
        let log = EventLog()
        let work = HostWork(id: question.id, workspace: space.id, action: .ask(prompt))
        let answer = try await tablet.perform(work) { await log.observe($0) }
        let observed = await log.values
        XCTAssertTrue(observed.contains(where: { $0.contains("gpt-6-luna") }))
        XCTAssertEqual(answer.record.content.conversation?.turns.map(\.id), [question.id])
        XCTAssertEqual(chat.record.content.conversation?.turns.first?.isSavedQuestion, true)
        let turn = try XCTUnwrap(answer.record.content.conversation?.turns.first)
        XCTAssertEqual(turn.id, work.id)
        XCTAssertEqual(turn.passage, question.passage)
        XCTAssertEqual(turn.submittedExcerpt, excerpt)
        XCTAssertEqual(turn.status, .finished)
        XCTAssertTrue(turn.answer.contains("4") || turn.answer.contains("four"))
        XCTAssertNotNil(turn.usage)
        XCTAssertEqual(try mac.get(chat.id), answer)
        XCTAssertEqual(try local.get(chat.id), answer)
    }

    func testPairedSimulatorsSaveOfflineAskRunAndCreateOnTheMac() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let raw = environment["FORMALITH_SKETCH_SIMULATORS"], environment["FORMALITH_CODEX_LIVE_TEST"] == "1",
              environment["FORMALITH_TEST_PYTHON"] != nil else { throw XCTSkip("Needs iPhone, iPad, Python and live Codex") }
        let devices = raw.split(separator: " ").map(String.init)
        XCTAssertEqual(Set(devices).count, 2)
        var clients = Set<String>()
        for device in devices {
            let simulator = try SimulatorApp(device)
            let id = UUID().uuidString
            let temp = simulator.cache.appendingPathComponent("Formalith-host-" + id, isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: temp) }
            let root = directory.appendingPathComponent(id)
            let service = MacHost(store: .memory(), directory: root.appendingPathComponent("Hosted"),
                                  name: "Study", loopback: true)
            defer { service.stop() }
            let mac = try Library(root.appendingPathComponent("Counting"), create: true)
            let project = Project.starter(.script, title: "Check")
            let script = try mac.save(Record(title: "Check", content: .project(project)))
            let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let sample = repo.appendingPathComponent("Resources/Examples/Orbit.pdf")
            let paper = try mac.save(XCTUnwrap(Catalog.importFile(sample, into: mac.vault, kind: .paper).first))
            try service.share(mac)
            service.options = { AgentOptions(access: .scoped, model: "gpt-6-luna", effort: "max") }
            service.approve = { $0.grant.revision == script.revision && $0.code == project.reviewSource }
            let scanned = try scan(service.invite().code)
            try scanned.write(to: temp.appendingPathComponent("invite"), atomically: true, encoding: .utf8)
            try simulator.launch(["--formalith-check-host", id])
            let data = try await simulator.waitFor(temp.appendingPathComponent("receipt.json"), timeout: .seconds(145))
            let report = try Codec.decode([String: String].self, data)
            guard report["step"] == "done" else { return XCTFail("\(report)") }
            let received = try mac.read()
            let chats = received.records(.conversation)
            XCTAssertEqual(chats.count, 2)
            let personal = try XCTUnwrap(chats.first { $0.revision == report["plan"] })
            let direct = try XCTUnwrap(personal.record.content.conversation?.turns.first)
            XCTAssertEqual(direct.provider, "ChatGPT · sample")
            XCTAssertEqual(direct.usage?.samples.first?.total, 10)
            XCTAssertEqual(try mac.history(personal.id).count, 2)
            let chat = try XCTUnwrap(chats.first { $0.revision == report["answer"] })
            let turns = try XCTUnwrap(chat.record.content.conversation?.turns)
            XCTAssertEqual(turns.count, 1)
            XCTAssertNotNil(turns.first?.usage)
            XCTAssertEqual(turns.first?.status, .finished)
            let hosted = try XCTUnwrap(turns.first)
            XCTAssertEqual(hosted.readings, direct.readings)
            XCTAssertEqual(ReadingRange(images: hosted.readings)?.pages, 1...2)
            XCTAssertEqual(direct.context, hosted.readings)
            for ref in hosted.readings {
                XCTAssertEqual(ref.revision, paper.revision)
                let png = try mac.vault.data(XCTUnwrap(ref.region?.snapshot))
                XCTAssertNotNil(CalculationImage.preview(png))
            }
            XCTAssertEqual(try mac.history(chat.id).filter { $0.revision == report["draft"] }.count, 1)
            XCTAssertEqual(chat.revision, report["answer"])
            XCTAssertEqual(received.records(.result).map(\.revision), [try XCTUnwrap(report["result"])])
            let result = try XCTUnwrap(received.records(.result).first)
            guard case .result(let output) = result.record.content else { return XCTFail("No result") }
            XCTAssertEqual(output.state, .completed)
            XCTAssertEqual(output.input?.revision, script.revision)
            let created = try XCTUnwrap(service.shares.first { $0.id.uuidString == report["workspace"] })
            XCTAssertEqual(try Library(created.root).id, created.id)
            clients.insert(created.root.lastPathComponent)
            XCTAssertNil(service.invitation)
        }
        XCTAssertEqual(clients, ["Tablet", "Phone"])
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

    func testTwoDesksCoordinateActiveWritersChatsAndHostedCreation() async throws {
        let main = Desk(isolated: true)
        let guest = Desk(isolated: true)
        main.host = host()
        guest.link = MacLink(store: .memory(), root: directory.appendingPathComponent("Viewer"), loopback: true)
        for desk in [main, guest] {
            desk.startDevices()
            desk.host.catalog = { [] }
            desk.host.options = { AgentOptions(access: .scoped, model: "gpt-6-luna", effort: "max") }
        }
        defer {
            for desk in [guest, main] {
                desk.link.suspend()
                desk.host.stop()
                desk.quitting = true
                desk.writer = nil
            }
        }
        let mac = try Library(directory.appendingPathComponent("Main"), create: true)
        main.open(mac.root)
        try await waitFor("Host did not open") { !main.loading && main.library?.id == mac.id }
        try main.host.share(try main.store())
        let first = try main.add(Record(title: "On Mac", content: .note(Note())))
        main.mutate(first.id) { $0.title = "Saved before sharing" }
        try await guest.link.pair(main.host.invite().code, as: .mac)
        let shared = try XCTUnwrap(guest.link.spaces.first)
        try await guest.openConnected(shared)
        try await waitFor("Viewer did not open") { !guest.loading && guest.connectedSpace?.id == mac.id }
        XCTAssertEqual(guest.state.current[first.id]?.title, "Saved before sharing")
        XCTAssertEqual(main.writer == nil, false)
        XCTAssertEqual(guest.writer == nil, false)
        let added = try guest.add(Record(title: "From laptop", content: .note(Note())))
        try await waitFor("Host did not receive new note") { main.state.current[added.id]?.revision == added.revision }
        guest.mutate(added.id) { $0.title = "Laptop edit" }
        main.mutate(first.id) { $0.title = "Desktop edit" }
        try await guest.link.sync(mac.id)
        try await waitFor("An active edit was lost") {
            main.state.current[added.id]?.title == "Laptop edit" && guest.state.current[first.id]?.title == "Desktop edit"
        }
        XCTAssertTrue(main.dirty.isEmpty && guest.dirty.isEmpty)
        guest.access = .full
        guest.visit(.item(added.id))
        XCTAssertEqual(guest.link.services?.fullAccess, false)
        XCTAssertFalse(guest.nextContext.fullWorkspace)
        XCTAssertNil(guest.openMaterial)
        XCTAssertNil(guest.nextContext.selection)
        XCTAssertEqual(guest.access, .full)
        guest.newChat(expanded: true)
        let chat = try XCTUnwrap(guest.chat?.id)
        let chosen = Turn(mode: .discuss, question: "How many pairs?", passage: added.reference(),
                          status: .finished, chatID: chat, submittedExcerpt: "Choose two from four.")
        guest.mutate(chat) { $0.content = .conversation(Dialogue(turns: [chosen])) }
        try guest.flush()
        try await guest.link.sync(mac.id)
        var requests = 0
        main.host.answer = { library, question, hooks in
            requests += 1
            XCTAssertEqual(library.root.path, mac.root.path)
            XCTAssertEqual(question.options.access, .scoped)
            XCTAssertTrue(main.activity[question.chat] != nil)
            let saved = try library.get(question.chat)
            XCTAssertEqual(question.id, chosen.id)
            XCTAssertEqual(question.selection, chosen.passage)
            XCTAssertEqual(question.draft, saved.reference(block: chosen.id))
            XCTAssertTrue(saved.record.content.conversation?.turns.first?.matchesDraft(chosen) == true)
            var updated = saved.record
            let turn = Turn(id: question.id, mode: question.mode, question: question.text, answer: "There are six.",
                            status: .finished, provider: "Fixture", chatID: question.chat)
            updated.content = .conversation(Dialogue(turns: [turn]))
            let result = try library.save(updated, base: saved.revision)
            await hooks.changed(result)
            return Answer(conversation: result, turn: turn)
        }
        guest.prepareQuestion(try XCTUnwrap(guest.chat?.record.content.conversation?.turns.first))
        XCTAssertEqual(guest.attachment, chosen.passage)
        guest.link.suspend()
        guest.send(annotate: false)
        XCTAssertEqual(guest.notice?.message, HostFailure.offline.localizedDescription)
        XCTAssertEqual(guest.composer, chosen.question)
        XCTAssertEqual(guest.attachment, chosen.passage)
        XCTAssertEqual(guest.preparedQuestion?.id, chosen.id)
        XCTAssertTrue(guest.jobs.isEmpty)
        guest.notice = nil
        guest.link.resume()
        try await waitFor("Viewer did not reconnect") { guest.link.connected }
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(guest.preparedQuestion?.id, chosen.id)
        guest.send(annotate: false)
        try await waitFor("Remote answer not visible on both desks") {
            [guest, main].allSatisfy { $0.jobs.isEmpty && $0.state.current[chat]?.record.content.conversation?.turns.first?.answer == "There are six." }
        }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(guest.chat?.record.content.conversation?.turns.map(\.id), [chosen.id])
        XCTAssertEqual(main.state.current[chat]?.revision, guest.state.current[chat]?.revision)
        XCTAssertNil(main.activity[chat])
        XCTAssertNil(guest.activity[chat])
        try await checkNewPageImages(from: guest, to: main)
        let created = try await guest.link.create("Combinatorics")
        try await guest.openConnected(created)
        try await waitFor("Viewer did not enter the new workspace") { guest.connectedSpace?.id == created.id }
        XCTAssertEqual(main.library?.id, mac.id)
        let remote = try XCTUnwrap(main.host.shares.first { $0.id == created.id })
        let remoteNote = try guest.add(Record(title: "From laptop", content: .note(Note())))
        try await guest.link.sync(created.id)
        XCTAssertEqual(try Library(remote.root).get(remoteNote.id).revision, remoteNote.revision)
        XCTAssertNil(main.state.current[remoteNote.id])
    }

    func testAnswerDeadlineAllowsTimeToSaveAndReturnTheFinalRevision() throws {
        let prompt = HostQuestion(chat: UUID(), base: "base", text: "Explain", mode: .teach)
        let request = HostWork(workspace: UUID(), action: .ask(prompt))
        XCTAssertGreaterThan(HostRequest.work(request).deadline, .seconds(ProviderRequest.longestAnswerSeconds))
        XCTAssertGreaterThan(request.replyDeadline, HostRequest.work(request).deadline)
        let library = try Library(directory.appendingPathComponent("Owner"), create: true)
        XCTAssertGreaterThan(Duration.seconds(Invocation(library: library, arguments: ["ask"]).replySeconds), request.replyDeadline)
        XCTAssertEqual(Invocation(library: library, arguments: ["list"]).replySeconds, 660)
        let run = HostWork(workspace: library.id, action: .execute(HostProject(item: UUID(), revision: "current")))
        XCTAssertEqual(HostRequest.work(run).deadline, .seconds(600))
        XCTAssertEqual(run.replyDeadline, .seconds(630))
        XCTAssertEqual(HostRequest.follow.deadline, .seconds(86_400))
        XCTAssertEqual(HostRequest.list.deadline, .seconds(600))
    }

    func testStagedImageQuestionKeepsOneIdentityAndRejectsChangedImages() throws {
        let library = try Library(directory.appendingPathComponent("Guest"), create: true)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Resources/Examples/Orbit.pdf")
        let paper = try library.save(XCTUnwrap(Catalog.importFile(file, into: library.vault, kind: .paper).first))
        let images = try library.pageImages(paper.reference(page: 1), through: 2)
        let chat = try library.save(Record(title: "Reading", content: .conversation(Dialogue())))
        var request = Question(chat: chat.id, text: "Why does this follow?", mode: .discuss, options: AgentOptions())
        XCTAssertEqual(try library.stageHostImages(request, in: chat), chat)
        request.selection = images.first
        request.companions = images.rest
        request.excluded = [paper.id]
        XCTAssertThrowsError(try library.stageHostImages(request, in: chat))
        request.excluded = []
        var missing = request
        missing.companions[0].region?.snapshot = String(repeating: "f", count: 64)
        XCTAssertThrowsError(try library.stageHostImages(missing, in: chat))
        XCTAssertEqual(try library.get(chat.id), chat)
        let saved = try library.stageHostImages(request, in: chat)
        XCTAssertEqual(try library.stageHostImages(request, in: saved), saved)
        XCTAssertEqual(saved.record.content.conversation?.turns.count, 1)
        let draft = try XCTUnwrap(saved.record.content.conversation?.turns.first)
        var changed = draft
        changed.companions = nil
        XCTAssertFalse(changed.matchesDraft(draft))
        request.companions = []
        XCTAssertThrowsError(try library.stageHostImages(request, in: saved))
        XCTAssertEqual(try library.get(chat.id), saved)
    }

    private func checkNewPageImages(from guest: Desk, to main: Desk) async throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = folder.appendingPathComponent("Resources/Examples/Orbit.pdf")
        let library = try guest.store()
        let paper = try guest.add(XCTUnwrap(Catalog.importFile(file, into: library.vault, kind: .paper).first))
        try await guest.link.sync(library.id)
        guest.newChat(expanded: true)
        let id = try XCTUnwrap(guest.activeChat)
        let range = try XCTUnwrap(ReadingRange(paper.reference(page: 1), through: 2))
        try guest.prepareReading(range)
        let pages = [try XCTUnwrap(guest.attachment)] + guest.visibleReadings
        let bytes = try pages.map { try library.vault.data(XCTUnwrap($0.region?.snapshot)) }
        XCTAssertEqual(bytes.count, 2)
        let unrelated = try library.vault.put(Data("A different unsent crop".utf8))
        try await guest.link.sync(library.id)
        for page in pages {
            let key = try XCTUnwrap(page.region?.snapshot)
            XCTAssertThrowsError(try main.store().vault.data(key))
        }
        var count = 0
        main.host.answer = { remote, question, hooks in
            count += 1
            let chat = try remote.get(question.chat)
            var dialogue = try XCTUnwrap(chat.record.content.conversation)
            for page in pages {
                let digest = try XCTUnwrap(page.region?.snapshot)
                XCTAssertNoThrow(try remote.vault.data(digest), "The host request references a missing page image")
            }
            var turn = try XCTUnwrap(dialogue.turns.first)
            XCTAssertTrue(turn.isSavedQuestion)
            XCTAssertEqual(turn.id, question.id)
            XCTAssertEqual(turn.passage, pages[0])
            XCTAssertEqual(turn.companions, [pages[1]])
            let context = ContextRequest(selection: question.selection, chat: chat.id, companions: question.companions)
            let manifest = try context.assemble(in: remote, state: remote.read())
            let request = try Session(library: remote).makeRequest(question, manifest: manifest, history: "")
            let received: [Data] = request.input.compactMap {
                guard case .image(let image) = $0 else { return nil }
                return image.data
            }
            XCTAssertEqual(received, bytes)
            XCTAssertThrowsError(try remote.vault.data(unrelated))
            turn.answer = "Images received."
            turn.provider = "Fixture"
            dialogue.turns[0] = turn
            var record = chat.record
            record.content = .conversation(dialogue)
            let result = try remote.save(record, base: chat.revision)
            await hooks.changed(result)
            return Answer(conversation: result, turn: turn)
        }
        guest.send(annotate: false)
        try await waitFor("Fresh page images did not reach the host") {
            [guest, main].allSatisfy { $0.jobs.isEmpty && $0.state.current[id]?.record.content.conversation?.turns.first?.answer == "Images received." }
        }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(guest.chat?.record.content.conversation?.turns.count, 1)
        XCTAssertEqual(guest.chat?.revision, main.state.current[id]?.revision)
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
