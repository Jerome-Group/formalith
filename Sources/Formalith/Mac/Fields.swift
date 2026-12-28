extension Content {
    var subject: Subject? {
        get { if case .subject(let value) = self { return value }; return nil }
        set { if let newValue { self = .subject(newValue) } }
    }
    var goal: Goal? {
        get { if case .goal(let value) = self { return value }; return nil }
        set { if let newValue { self = .goal(newValue) } }
    }
    var source: Source? {
        get { if case .source(let value) = self { return value }; return nil }
        set { if let newValue { self = .source(newValue) } }
    }
    var note: Note? {
        get { if case .note(let value) = self { return value }; return nil }
        set { if let newValue { self = .note(newValue) } }
    }
    var annotation: Annotation? {
        get { if case .annotation(let value) = self { return value }; return nil }
        set { if let newValue { self = .annotation(newValue) } }
    }
    var conversation: Dialogue? {
        get { if case .conversation(let value) = self { return value }; return nil }
        set { if let newValue { self = .conversation(newValue) } }
    }
    var relation: Relation? {
        get { if case .relation(let value) = self { return value }; return nil }
        set { if let newValue { self = .relation(newValue) } }
    }
    var exercise: Exercise? {
        get { if case .exercise(let value) = self { return value }; return nil }
        set { if let newValue { self = .exercise(newValue) } }
    }
    var project: Project? {
        get { if case .project(let value) = self { return value }; return nil }
        set { if let newValue { self = .project(newValue) } }
    }
    var proposal: Proposal? {
        get { if case .proposal(let value) = self { return value }; return nil }
        set { if let newValue { self = .proposal(newValue) } }
    }
}
