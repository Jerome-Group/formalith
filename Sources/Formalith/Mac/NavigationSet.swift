import Foundation

struct NavigationSet: Codable, Equatable {
    struct Profile: Identifiable, Codable, Equatable {
        enum Grouping: String, Codable, CaseIterable {
            case hierarchy = "Hierarchy", programme = "Programme", type = "Type", recent = "Recent"
        }
        var id = UUID().uuidString
        var title: String
        var subjectsFirst = false
        var grouping = Grouping.hierarchy
        var focus: Goal.Kind?
        var tag = ""
        var shortcuts: [Reference] = []

        func includes(_ item: Saved) -> Bool {
            if let focus, item.kind == .goal && item.record.content.goal?.kind != focus { return false }
            guard let tag = tag.nonempty else { return true }
            return item.record.tags.contains { $0.localizedCaseInsensitiveCompare(tag) == .orderedSame }
        }
    }

    var selected = "goals"
    var profiles: [Profile] = [
        Profile(id: "goals", title: "Goals first"),
        Profile(id: "subjects", title: "Subjects first", subjectsFirst: true),
        Profile(id: "research", title: "Research", grouping: .recent, focus: .research),
        Profile(id: "modules", title: "Modules", grouping: .programme, focus: .course)
    ]
    var current: Profile {
        get { profiles.first { $0.id == selected } ?? Profile(id: "goals", title: "Goals first") }
        set {
            if let index = profiles.firstIndex(where: { $0.id == newValue.id }) { profiles[index] = newValue }
            else { profiles.append(newValue) }
            selected = newValue.id
        }
    }

    static func load(workspace: UUID) -> NavigationSet {
        if let data = UserDefaults.standard.data(forKey: "navigator.\(workspace)"),
           let value = try? Codec.decode(Self.self, data), value.profiles.contains(where: { $0.id == value.selected }) {
            return value
        }
        var result = NavigationSet()
        if let old = Device.option("navigator.organize"), let group = Profile.Grouping(rawValue: old) {
            result.current.grouping = group
        }
        return result
    }
}

extension LibraryState {
    func shortcut(_ ref: Reference) -> Reference? {
        guard let item = current[ref.record], !item.record.archived else { return nil }
        var updated = ref
        updated.revision = item.revision
        if ref.page != nil || ref.unit != nil {
            guard let source = item.record.content.source else { return nil }
            if source.original != ref.sourceDigest { return readingLocation(ref) }
            if let unit = ref.unit {
                guard let part = source.units.first(where: { $0.id == unit }) else { return nil }
                updated.page = part.first
            }
            if let page = updated.page, page < 1 || page > source.readingPages { return nil }
        }
        return item.contains(updated) ? updated : nil
    }

    func shortcutName(_ ref: Reference) -> String {
        guard let item = current[ref.record] else { return "Unavailable · " + ref.record.uuidString.prefix(6) }
        let part = item.record.content.source?.units.first { $0.id == ref.unit }?.title
        let section = item.record.content.note?.blocks.first { $0.id == ref.block }?.text.nonempty?.clipped(55)
        return [part ?? section ?? ref.locator.nonempty, item.title].compactMap { $0 }.joined(separator: " · ")
    }
}

extension Desk {
    func toggleShortcut(_ ref: Reference) {
        if let index = navigation.current.shortcuts.firstIndex(where: { $0.sameDestination(as: ref) }) {
            navigation.current.shortcuts.remove(at: index)
        } else {
            var target = ref
            target.quote = ""
            target.sourceTitle = nil
            navigation.current.shortcuts.append(target)
        }
    }

    func visitShortcut(_ ref: Reference) {
        if let target = state.shortcut(ref) {
            if target.page != nil { follow(target) }
            else { visit(.item(ref.record), anchor: target) }
        } else {
            attempt { panel = .previous(try store().dereference(ref), ref) }
        }
    }

    func navigationCommand(_ args: CommandArguments) throws -> NavigationSet {
        if args.values.count > 1 {
            let key = try args.argument(1)
            guard navigation.profiles.contains(where: { $0.id == key }) else { throw Problem.message("Unknown navigator view.") }
            navigation.selected = key
        }
        return navigation
    }

    func select(_ args: CommandArguments) throws -> Reference {
        let id = try args.id(args.argument(1))
        guard let item = state.current[id] else { throw Problem.message("Unknown record in the active workspace.") }
        func positive(_ name: String) throws -> Int? {
            guard let value = args.option(name) else { return nil }
            guard let number = Int(value), number > 0 && number <= 10_000_000 else { throw Problem.message("Choose a valid \(name).") }
            return number
        }
        let target = try item.reference(block: args.option("block").map(args.id), page: positive("page"),
                                        unit: args.option("unit").map(args.id), file: args.option("file"), line: positive("line"))
        guard target.line == nil || target.file != nil, target.unit == nil || target.page == nil,
              let ref = state.shortcut(target) else { throw Problem.message("Choose an available page, unit, file or section.") }
        if args.values.contains("--map") {
            guard ![.relation, .proposal].contains(item.kind) else { throw Problem.message("Choose a map object.") }
            visit(.map(id), anchor: ref.mapKey == item.ref.mapKey ? nil : ref)
        } else if args.values.contains("--beside") { openReference(ref) }
        else if ref.page != nil { follow(ref) }
        else { visit(.item(id), anchor: ref) }
        if args.values.contains("--bookmark"), !navigation.current.shortcuts.contains(where: { $0.sameDestination(as: ref) }) {
            toggleShortcut(ref)
        }
        return ref
    }
}

extension Reference {
    func sameDestination(as other: Reference) -> Bool {
        record == other.record && block == other.block && file == other.file && line == other.line &&
        unit == other.unit && (unit != nil || page == other.page) &&
        (page == nil && unit == nil || sourceDigest == other.sourceDigest)
    }
}
