import Combine
import Foundation

@MainActor
final class WorkspaceList: ObservableObject {
    private let defaults: UserDefaults?
    @Published private(set) var folders: [URL]
    @Published var feedback: Feedback?
    @Published private var launchChoice: Bool?

    enum Feedback {
        case added(Int)
        case problem(String)
    }

    var showAtLaunch: Bool {
        get { launchChoice ?? (folders.count > 1) }
        set {
            launchChoice = newValue
            defaults?.set(newValue, forKey: "showWorkspacesOnLaunch")
        }
    }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        var paths = defaults?.stringArray(forKey: "recentFolders") ?? []
        if let recent = defaults?.string(forKey: "recentWorkspace") { paths.insert(recent, at: 0) }
        var seen = Set<String>()
        launchChoice = defaults?.object(forKey: "showWorkspacesOnLaunch") as? Bool
        folders = paths.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    var remembersFolders: Bool { defaults != nil }
    var startup: URL? {
        guard !showAtLaunch, let path = defaults?.string(forKey: "recentWorkspace") else { return nil }
        return folders.first { $0.path == path }
    }

    static func displayName(_ root: URL) -> String {
        let file = root.appendingPathComponent("name.txt")
        guard UUID(uuidString: root.lastPathComponent) != nil, root.deletingLastPathComponent().lastPathComponent == "Connected",
              let facts = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              facts.isRegularFile == true, facts.isSymbolicLink != true, let size = facts.fileSize, size <= 512,
              let data = try? FileHandle(forReadingFrom: file) else {
            return root.lastPathComponent
        }
        defer { try? data.close() }
        guard let name = try? data.read(upToCount: 512), let text = String(data: name, encoding: .utf8)?.nonempty else {
            return root.lastPathComponent
        }
        return text
    }

    func matching(_ query: String) -> [URL] {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return filter.isEmpty ? folders : folders.filter { $0.path.localizedStandardContains(filter) || Self.displayName($0).localizedStandardContains(filter) }
    }

    func register(_ root: URL) {
        guard !folders.contains(where: { $0.path == root.path }) else { return }
        folders.append(root)
        save()
    }

    func opened(_ root: URL) {
        folders = [root] + folders.filter { $0.path != root.path }
        defaults?.set(root.path, forKey: "recentWorkspace")
        save()
    }

    func add(_ urls: [URL]) async throws {
        let roots = try await Task.detached(priority: .userInitiated) {
            try urls.map { url in
                do { return try Library(url).root }
                catch { throw Problem.message("Couldn’t add “\(url.lastPathComponent)”. \(error.localizedDescription)") }
            }
        }.value
        var seen = Set(folders.map(\.path))
        let added = roots.filter { seen.insert($0.path).inserted }
        folders += added
        save()
        feedback = .added(added.count)
    }

    func forget(_ root: URL) {
        folders.removeAll { $0.path == root.path }
        if defaults?.string(forKey: "recentWorkspace") == root.path {
            defaults?.removeObject(forKey: "recentWorkspace")
        }
        save()
    }

    private func save() {
        feedback = nil
        defaults?.set(folders.map(\.path), forKey: "recentFolders")
    }
}
