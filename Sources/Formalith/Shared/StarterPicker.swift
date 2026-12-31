import SwiftUI

struct StarterPicker: View {
    let language: Project.Kind
    @Binding var selection: ProjectTemplate?

    private var choice: ProjectTemplate { selection ?? language.starters[0] }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 9) {
            Text("Template").subhead()
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(language.starters) { item in
                    let active = choice == item
                    Button {
                        selection = item
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.symbol)
                                .frame(width: 17).foregroundStyle(active ? Color.jade : .secondary)
                            Text(item.name).fontWeight(active ? .medium : .regular)
                            Spacer(minLength: 1)
                            if active { Image(systemName: "checkmark").font(.callout.bold()).foregroundStyle(Color.jade) }
                        }
                        .padding(.horizontal, 11).frame(minHeight: 35)
                        .background(active ? Color.jade.opacity(0.09) : Theme.card, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(active ? Color.jade : Color.rule, lineWidth: 1))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.detail(language))
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Text(choice.detail(language)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        #else
        Section {
            Picker("Template", selection: Binding(get: { choice }, set: { selection = $0 })) {
                ForEach(language.starters) { item in
                    Label(item.name, systemImage: item.symbol).tag(item)
                }
            }.pickerStyle(.navigationLink).accessibilityIdentifier("project-template")
        } footer: {
            Text(choice.detail(language))
        }
        #endif
    }
}

struct NewFilePicker: View {
    let path: String
    @Binding var selection: ProjectTemplate?

    var body: some View {
        let options = ProjectTemplate.options(for: path)
        if options.count > 1 {
            Picker("Template", selection: Binding(
                get: { selection.flatMap { options.contains($0) ? $0 : nil } ?? options[0] },
                set: { selection = $0 }
            )) {
                ForEach(options) { item in Label(item.name, systemImage: item.symbol).tag(item) }
            }
        }
    }
}

extension ProjectTemplate {
    var symbol: String {
        switch self {
        case .formalith: "book.closed"
        case .ams: "doc.plaintext"
        case .elsevier: "doc.text"
        case .ieee: "rectangle.split.2x1"
        case .blank: "doc"
        case .factor, .investigation: "function"
        case .linear, .matrix: "square.grid.3x3"
        case .plot: "chart.xyaxis.line"
        case .permutations: "arrow.triangle.swap"
        case .field: "number"
        case .real, .lemma: "checkmark.seal"
        case .induction: "stairs"
        case .logic: "arrow.left.arrow.right"
        case .sequence: "list.number"
        case .section: "textformat.size"
        case .abstract: "text.alignleft"
        case .bibliography: "books.vertical"
        }
    }
}
