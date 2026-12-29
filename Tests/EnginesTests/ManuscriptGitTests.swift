import Foundation
import XCTest
@testable import Engines

final class ManuscriptGitTests: XCTestCase {
    func testExchangePreservesHiddenFilesAndRejectsStalePublications() async throws {
        let scratch = try Scratch(files: [
            "main.tex": Data("Paper".utf8), "figure.pdf": Data([0, 2, 0, 6]), ".gitignore": Data(".DS_Store\n".utf8)
        ])
        defer { scratch.remove() }
        func git(_ args: [String]) async throws -> String {
            let result = try await runTool(ToolCommand(executable: URL(fileURLWithPath: "/usr/bin/git"),
                arguments: ["-c", "user.name=Test", "-c", "user.email=test@localhost", "-c", "core.hooksPath=/dev/null"] + args,
                directory: scratch.root, environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null"],
                limits: RunLimits(timeout: 10)))
            XCTAssertTrue(result.succeeded, result.standardError)
            return result.standardOutput
        }
        _ = try await git(["init", "-b", "main"])
        _ = try await git(["add", "."])
        _ = try await git(["commit", "-m", "Initial"])
        _ = try await git(["clone", "--bare", ".", "peer.git"])
        let remote = try ManuscriptGit(repository: scratch.file("peer.git"))
        let version = try await remote.read()
        XCTAssertEqual(version.files["figure.pdf"], Data([0, 2, 0, 6]))
        XCTAssertEqual(version.files.count, 2)
        let updates = ["main.tex": Data("Draft".utf8), "sections/part 1.tex": Data("Text\n".utf8)]
        let published = try await remote.publish(updates, removing: ["figure.pdf"], against: version)
        XCTAssertEqual(published.files, updates)
        XCTAssertNotEqual(published.commit, version.commit)
        let untouched = try await git(["--git-dir=peer.git", "show", "HEAD:.gitignore"])
        XCTAssertEqual(untouched, ".DS_Store\n")
        do {
            _ = try await remote.publish(["main.tex": Data("Late edit".utf8)], removing: [], against: version)
            XCTFail("Accepted a publication against a stale remote head")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription) }
        let actual = try await remote.read()
        XCTAssertEqual(actual.commit, published.commit)
    }

    func testProjectIdentityIsIndependentOfCredentials() throws {
        XCTAssertEqual(try ManuscriptGit(overleaf: "https://git@git.overleaf.com/1234567").projectID, "1234567")
        XCTAssertThrowsError(try ManuscriptGit(overleaf: "https://git:example@git.overleaf.com/1234567"))
        XCTAssertThrowsError(try ManuscriptGit(overleaf: "https://example.org/1234567"))
    }
}
